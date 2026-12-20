import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'release_update.dart';

class DownloadedUpdate {
  const DownloadedUpdate({
    required this.path,
    required this.bytes,
    required this.sha256,
  });

  final String path;
  final int bytes;
  final String sha256;
}

/// A valid, resumable prefix was written, but the response did not finish the
/// requested range. The partial file must survive so a retry can continue it.
class IncompleteDownloadException extends UpdateException {
  const IncompleteDownloadException(super.message);
}

abstract interface class UpdateDownloader {
  Future<String> checksum(
    ReleaseInfo release,
    UpdateChannel channel, {
    CancelToken? cancelToken,
  });

  Future<DownloadedUpdate> download(
    ReleaseInfo release,
    UpdateChannel channel, {
    required String expectedSha256,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  });

  /// Deletes finished and partial installers in the update cache directory,
  /// except for [keepPath] when it is still waiting to be installed.
  Future<void> pruneCache({String? keepPath, bool includePartials = false});
}

class DioUpdateDownloader implements UpdateDownloader {
  DioUpdateDownloader({
    Dio? dio,
    Future<Directory> Function()? directory,
    ReleasePlatform? platform,
    this.maxUpdateBytes = 256 * 1024 * 1024,
  }) : assert(maxUpdateBytes > 0),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 60),
             ),
           ),
       _directory = directory ?? (() => updateCacheDirectory(platform));

  final Dio _dio;
  final Future<Directory> Function() _directory;
  final int maxUpdateBytes;

  static Map<String, String> _headers(ReleasePlatform platform) => {
    'User-Agent': 'Qingying/${ReleaseVersion.current.name} (${platform.label})',
  };

  @override
  Future<String> checksum(
    ReleaseInfo release,
    UpdateChannel channel, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<String>(
        release.checksumUri(channel).toString(),
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            ..._headers(release.platform),
            'Accept': 'text/plain, application/octet-stream;q=0.8, */*;q=0.1',
          },
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      final text = response.data ?? '';
      if (text.length > 8192) {
        throw const UpdateException('更新校验文件异常');
      }
      if (release.platform == ReleasePlatform.windows) {
        final digest = parseWindowsSetupChecksum(
          text,
          assetName: release.assetName,
        );
        final expected = release.assetSha256;
        if (expected != null && expected.toLowerCase() != digest) {
          throw const UpdateException('GitHub Release 摘要与校验文件不一致，请稍后重试。');
        }
        return digest;
      }
      final digest = parseReleaseChecksum(text, assetName: release.assetName);
      final expected = release.assetSha256;
      if (expected != null && expected.toLowerCase() != digest) {
        throw const UpdateException('GitHub Release 摘要与校验文件不一致，请稍后重试。');
      }
      return digest;
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) rethrow;
      throw UpdateException('获取更新校验文件失败：${describeDioError(error)}');
    }
  }

  @override
  Future<DownloadedUpdate> download(
    ReleaseInfo release,
    UpdateChannel channel, {
    required String expectedSha256,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final root = await _directory();
    final directory = Directory(p.join(root.path, 'updates'));
    await directory.create(recursive: true);
    final target = File(p.join(directory.path, release.assetName));
    final uri = release.assetUri(channel);
    // Bind a partial file to both the URL and the expected content hash. An
    // interrupted mirror download can never be appended to an official file or
    // to a different release that happens to use the same asset name.
    final partKey = sha256
        .convert(utf8.encode('$uri\n${expectedSha256.toLowerCase()}'))
        .toString()
        .substring(0, 16);
    final part = File('${target.path}.$partKey.part');
    try {
      final existing = await part.exists() ? await part.length() : 0;
      if (existing > maxUpdateBytes) {
        await _delete(part);
        throw UpdateException(_tooLargeMessage);
      }
      final requestingRange = existing > 0;
      final response = await _dio.get<ResponseBody>(
        uri.toString(),
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: {
            ..._headers(release.platform),
            'Accept': switch (release.platform) {
              ReleasePlatform.android => 'application/vnd.android.package-archive, application/octet-stream;q=0.9, */*;q=0.1',
              ReleasePlatform.windows => 'application/vnd.microsoft.portable-executable, application/octet-stream;q=0.9, */*;q=0.1',
            },
            if (requestingRange) 'Range': 'bytes=$existing-',
          },
          receiveTimeout: const Duration(seconds: 60),
          validateStatus: (status) =>
              status != null &&
              ((status >= 200 && status < 300) || status == 416),
        ),
      );
      if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
      final body = response.data;
      if (body == null) throw const UpdateException('更新源没有返回安装包');
      final status = response.statusCode;
      if (status == 416 && requestingRange) {
        await _cancelBody(body);
        await _delete(part);
        throw const UpdateException('续传位置已失效，未完成的文件已清理，请重试下载。');
      }
      if (status != 200 && status != 206) {
        await _cancelBody(body);
        throw UpdateException('更新源返回了异常响应（HTTP $status）。');
      }
      final contentType =
          response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ??
          '';
      if (contentType.contains('text/html')) {
        await _cancelBody(body);
        throw const UpdateException('镜像返回了网页，没有拿到安装包。请切换更新通道后重试。');
      }
      final int receivedBefore;
      final int total;
      final int? responseLength;
      if (status == 206) {
        final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(response.headers.value('content-range')?.trim() ?? '');
        final start = range == null ? null : int.tryParse(range.group(1)!);
        final end = range == null ? null : int.tryParse(range.group(2)!);
        final rangeTotal = range == null ? null : int.tryParse(range.group(3)!);
        final contentLength = body.contentLength;
        final validRange =
            requestingRange &&
            rangeTotal != null &&
            start != null &&
            start == existing &&
            end != null &&
            end >= start &&
            end < rangeTotal &&
            (contentLength < 0 || contentLength == end - start + 1);
        if (!validRange) {
          await _cancelBody(body);
          throw const UpdateException('更新源返回的续传范围无效，已清理未完成的文件。');
        }
        if (rangeTotal > maxUpdateBytes ||
            (contentLength >= 0 && existing + contentLength > maxUpdateBytes)) {
          await _cancelBody(body);
          throw UpdateException(_tooLargeMessage);
        }
        receivedBefore = existing;
        total = rangeTotal;
        responseLength = contentLength >= 0 ? contentLength : end - start + 1;
      } else {
        // When a server ignores Range the file below is truncated: old partial
        // bytes must never be prepended to a fresh full response.
        total = body.contentLength;
        if (total > maxUpdateBytes) {
          await _cancelBody(body);
          throw UpdateException(_tooLargeMessage);
        }
        receivedBefore = 0;
        responseLength = body.contentLength >= 0 ? body.contentLength : null;
      }
      var received = receivedBefore;
      final sink = part.openWrite(
        mode: status == 206 ? FileMode.append : FileMode.write,
      );
      try {
        await for (final chunk in body.stream) {
          if (cancelToken?.isCancelled ?? false) {
            throw cancelToken!.cancelError!;
          }
          received += chunk.length;
          if (received > maxUpdateBytes) {
            throw UpdateException(_tooLargeMessage);
          }
          sink.add(chunk);
          onProgress(received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
      final responseBytes = received - receivedBefore;
      if (responseLength != null && responseBytes > responseLength) {
        throw const UpdateException('更新源返回的响应长度超过声明范围，已清理未完成的文件。');
      }
      if (responseLength != null && responseBytes < responseLength) {
        throw const IncompleteDownloadException('下载响应提前结束，已保留分片，请重试继续下载。');
      }
      if (total >= 0 && received < total) {
        throw const IncompleteDownloadException('更新源仅返回了部分续传范围，已保留分片，请重试继续下载。');
      }
      final bytes = await part.length();
      if (bytes == 0 || !await _looksLikeInstaller(part, release.platform)) {
        throw const UpdateException('下载的文件不是有效安装包，可能被镜像返回了错误页面。');
      }
      final expectedSize = release.assetSize;
      if (expectedSize != null && bytes != expectedSize) {
        throw const UpdateException('安装包大小与 GitHub Release 不一致，已删除下载的文件。');
      }
      final digest = await sha256.bind(part.openRead()).first;
      final actual = digest.toString().toLowerCase();
      if (actual != expectedSha256.toLowerCase()) {
        throw const UpdateException('安装包 SHA-256 校验失败，已删除下载的文件。');
      }
      // Hashing a 100 MB APK can take a while on a phone; a cancel in that
      // window must not rename the verified file and report it as ready.
      if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      return DownloadedUpdate(path: target.path, bytes: bytes, sha256: actual);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel ||
          (cancelToken?.isCancelled ?? false)) {
        await _delete(part);
        rethrow;
      }
      if (error.type == DioExceptionType.badResponse) await _delete(part);
      throw UpdateException('下载更新失败：${describeDioError(error)}');
    } on IncompleteDownloadException {
      // Keep the prefix for Range resume instead of reporting it as a bad
      // checksum or a corrupt range.
      rethrow;
    } on UpdateException {
      // Size limits, bad ZIP headers and checksum mismatches describe an
      // unusable partial. Network failures take the DioException path above
      // and deliberately retain the partial for a later Range request.
      await _delete(part);
      rethrow;
    } on FileSystemException catch (error) {
      await _delete(part);
      throw UpdateException('保存更新安装包失败：${error.message}');
    }
  }

  String get _tooLargeMessage =>
      '安装包超过 ${(maxUpdateBytes / (1024 * 1024)).ceil()} MiB 大小上限，已取消下载。';

  @override
  Future<void> pruneCache({
    String? keepPath,
    bool includePartials = false,
  }) async {
    try {
      final root = await _directory();
      final directory = Directory(p.join(root.path, 'updates'));
      if (!await directory.exists()) return;
      final keep = keepPath == null
          ? null
          : p.normalize(File(keepPath).absolute.path);
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final isFinal = name.endsWith('.apk') || name.endsWith('.exe');
        final isPartial = includePartials && name.endsWith('.part');
        if (!isFinal && !isPartial) continue;
        if (keep != null && p.equals(p.normalize(entity.absolute.path), keep)) {
          continue;
        }
        await _delete(entity);
      }
    } on FileSystemException {
      // The cache is best-effort; Android may also clear it independently.
    }
  }
}

/// The cache root used by both the downloader and the updater's restore
/// validation. Windows keeps pending installers in its app-specific data
/// folder; Android keeps the existing cache-directory layout.
Future<Directory> updateCacheDirectory(ReleasePlatform? platform) async {
  if ((platform ?? defaultReleasePlatform) == ReleasePlatform.windows) {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) {
      throw const FileSystemException('无法定位 Windows 应用数据目录');
    }
    return Directory(p.join(local, 'Qingying', 'update-cache'));
  }
  return getTemporaryDirectory();
}

Future<void> _cancelBody(ResponseBody body) async {
  try {
    final subscription = body.stream.listen((_) {});
    await subscription.cancel();
  } on Object {
    // The response is already unusable; closing it is best-effort cleanup.
  }
}

Future<void> _delete(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // A stale partial file will be overwritten or cleaned on the next attempt.
  }
}

Future<bool> _looksLikeInstaller(File file, ReleasePlatform platform) async {
  final handle = await file.open();
  try {
    if (platform == ReleasePlatform.android) {
      final header = await handle.read(4);
      return header.length == 4 &&
          header[0] == 0x50 &&
          header[1] == 0x4B &&
          ((header[2] == 0x03 && header[3] == 0x04) ||
              (header[2] == 0x05 && header[3] == 0x06));
    }
    // A Windows installer is a PE executable. Check both the DOS MZ header and
    // the PE signature pointed to by e_lfanew, not just the two leading bytes.
    final header = await handle.read(64);
    if (header.length < 64 || header[0] != 0x4D || header[1] != 0x5A) {
      return false;
    }
    final peOffset =
        header[0x3C] |
        (header[0x3D] << 8) |
        (header[0x3E] << 16) |
        (header[0x3F] << 24);
    if (peOffset < 0) return false;
    await handle.setPosition(peOffset);
    final signature = await handle.read(4);
    return signature.length == 4 &&
        signature[0] == 0x50 &&
        signature[1] == 0x45 &&
        signature[2] == 0 &&
        signature[3] == 0;
  } finally {
    await handle.close();
  }
}
