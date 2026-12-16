import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app_version.dart';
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
}

class DioUpdateDownloader implements UpdateDownloader {
  DioUpdateDownloader({Dio? dio, Future<Directory> Function()? directory})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
            ),
          ),
      _directory = directory ?? getTemporaryDirectory;

  final Dio _dio;
  final Future<Directory> Function() _directory;

  static const _headers = {'User-Agent': 'Qingying/$appVersionName (Android)'};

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
            ..._headers,
            'Accept': 'text/plain, application/octet-stream;q=0.8, */*;q=0.1',
          },
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      final text = response.data ?? '';
      if (text.length > 8192) {
        throw const UpdateException('更新校验文件异常');
      }
      return parseReleaseChecksum(text, assetName: release.assetName);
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
    final part = File('${target.path}.part');
    await _delete(part);
    try {
      final response = await _dio.download(
        release.assetUri(channel).toString(),
        part.path,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        deleteOnError: true,
        options: Options(
          headers: {
            ..._headers,
            'Accept': 'application/vnd.android.package-archive, application/octet-stream;q=0.9, */*;q=0.1',
          },
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      final contentType =
          response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ??
          '';
      if (contentType.contains('text/html')) {
        throw const UpdateException('镜像返回了网页，没有拿到安装包。请切换更新通道后重试。');
      }
      if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
      final bytes = await part.length();
      if (bytes == 0 || !await _looksLikeZip(part)) {
        throw const UpdateException('下载的文件不是有效安装包，可能被镜像返回了错误页面。');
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
      await _delete(part);
      if (error.type == DioExceptionType.cancel) rethrow;
      throw UpdateException('下载更新失败：${describeDioError(error)}');
    } finally {
      if (await part.exists()) await _delete(part);
    }
  }
}

Future<void> _delete(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // A stale partial file will be overwritten or cleaned on the next attempt.
  }
}

Future<bool> _looksLikeZip(File file) async {
  final handle = await file.open();
  try {
    final header = await handle.read(4);
    return header.length >= 2 &&
        header[0] == 0x50 &&
        header[1] == 0x4B &&
        (header.length < 4 ||
            (header[2] == 0x03 && header[3] == 0x04) ||
            (header[2] == 0x05 && header[3] == 0x06));
  } finally {
    await handle.close();
  }
}
