import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/release_update.dart';
import 'package:qingying/data/update_downloader.dart';

import 'update_test_support.dart';

class _DownloadAdapter implements HttpClientAdapter {
  _DownloadAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final requested = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requested.add(options.uri.toString());
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Dio _dio(_DownloadAdapter adapter) => Dio()..httpClientAdapter = adapter;

ResponseBody _response(
  List<int> bytes, {
  required String contentType,
  int status = 200,
}) {
  return ResponseBody.fromBytes(
    bytes,
    status,
    headers: {
      Headers.contentTypeHeader: [contentType],
      Headers.contentLengthHeader: ['${bytes.length}'],
    },
  );
}

void main() {
  late Directory temp;
  final apkBytes = Uint8List.fromList([
    0x50,
    0x4b,
    0x03,
    0x04,
    ...List<int>.generate(4093, (index) => index % 251),
  ]);
  final apkSha = sha256.convert(apkBytes).toString();

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qingying_update_test_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('下载走所选镜像，写入缓存目录并校验 SHA-256 后保存 APK', () async {
    final adapter = _DownloadAdapter((options) async {
      if (options.uri.path.endsWith('.sha256')) {
        return _response(
          '${apkSha.toUpperCase()}  ${testNewerRelease.assetName}\r\n'
              .codeUnits,
          contentType: 'text/plain',
        );
      }
      return _response(
        apkBytes,
        contentType: 'application/vnd.android.package-archive',
      );
    });
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );

    final checksum = await downloader.checksum(
      testNewerRelease,
      UpdateChannel.domestic,
    );
    expect(checksum, apkSha);
    final progress = <(int, int)>[];
    final result = await downloader.download(
      testNewerRelease,
      UpdateChannel.domestic,
      expectedSha256: checksum,
      onProgress: (received, total) => progress.add((received, total)),
    );

    expect(result.sha256, apkSha);
    expect(result.bytes, apkBytes.length);
    expect(result.path, endsWith(testNewerRelease.assetName));
    expect(
      result.path,
      contains('${Platform.pathSeparator}updates${Platform.pathSeparator}'),
    );
    expect(await File(result.path).readAsBytes(), apkBytes);
    expect(await File('${result.path}.part').exists(), false);
    expect(progress, isNotEmpty);
    expect(progress.last.$1, apkBytes.length);
    expect(progress.last.$2, apkBytes.length);
    expect(adapter.requested, hasLength(2));
    expect(
      adapter.requested[0],
      testNewerRelease.checksumUri(UpdateChannel.domestic).toString(),
    );
    expect(
      adapter.requested[1],
      testNewerRelease.assetUri(UpdateChannel.domestic).toString(),
    );
    expect(adapter.requested[0], startsWith('https://gh-proxy.com/'));
    expect(adapter.requested[1], startsWith('https://gh-proxy.com/'));
  });

  test('SHA-256 不一致时丢弃下载文件，绝不返回可安装路径', () async {
    final adapter = _DownloadAdapter(
      (options) async => _response(
        apkBytes,
        contentType: 'application/vnd.android.package-archive',
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    final wrong = sha256.convert([1, 2, 3]).toString();
    await expectLater(
      downloader.download(
        testNewerRelease,
        UpdateChannel.official,
        expectedSha256: wrong,
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<UpdateException>().having(
          (error) => error.message,
          'message',
          contains('SHA-256 校验失败'),
        ),
      ),
    );
    final directory = Directory('${temp.path}/updates');
    expect(await directory.exists(), true);
    expect(await directory.list().toList(), isEmpty);
    expect(
      adapter.requested.single,
      testNewerRelease.assetUri(UpdateChannel.official).toString(),
    );
  });

  test('镜像返回 HTML 错误页时按无效安装包拒绝并清理临时文件', () async {
    final adapter = _DownloadAdapter(
      (options) async => _response(
        '<html><body>mirror error</body></html>'.codeUnits,
        contentType: 'text/html; charset=utf-8',
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    await expectLater(
      downloader.download(
        testNewerRelease,
        UpdateChannel.domestic,
        expectedSha256: apkSha,
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<UpdateException>().having(
          (error) => error.message,
          'message',
          contains('镜像返回了网页'),
        ),
      ),
    );
    final directory = Directory('${temp.path}/updates');
    expect(await directory.list().toList(), isEmpty);
  });

  test('下载完成时取消不会保存 APK，也不会留下未完成文件', () async {
    final adapter = _DownloadAdapter(
      (options) async => _response(
        apkBytes,
        contentType: 'application/vnd.android.package-archive',
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    final cancelToken = CancelToken();
    await expectLater(
      downloader.download(
        testNewerRelease,
        UpdateChannel.domestic,
        expectedSha256: apkSha,
        onProgress: (received, total) {
          if (received == total) cancelToken.cancel('用户取消');
        },
        cancelToken: cancelToken,
      ),
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    final directory = Directory('${temp.path}/updates');
    expect(await directory.list().toList(), isEmpty);
  });

  test('校验文件中的安装包名称不符时不会下载', () async {
    final adapter = _DownloadAdapter(
      (options) async => _response(
        '${_repeat('a', 64)}  another.apk\n'.codeUnits,
        contentType: 'text/plain',
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    await expectLater(
      downloader.checksum(testNewerRelease, UpdateChannel.domestic),
      throwsA(isA<UpdateException>()),
    );
    expect(adapter.requested, hasLength(1));
    expect(adapter.requested.single, endsWith('.apk.sha256'));
  });
}

String _repeat(String value, int times) => List.filled(times, value).join();
