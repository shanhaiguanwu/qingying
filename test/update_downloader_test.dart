import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/release_update.dart';
import 'package:qingying/data/update_downloader.dart';

import 'update_test_support.dart';

Dio _dio(TestHttpAdapter adapter) => Dio()..httpClientAdapter = adapter;

Future<File> _leaveInterruptedPart(
  Directory root,
  Uint8List apkBytes,
  int cut,
) async {
  final adapter = TestHttpAdapter((options) async {
    expect(options.headers['Range'], isNull);
    Stream<Uint8List> broken() async* {
      yield Uint8List.fromList(apkBytes.sublist(0, cut));
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.unknown,
        error: 'connection reset',
      );
    }

    return ResponseBody(
      broken(),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/vnd.android.package-archive'],
        Headers.contentLengthHeader: ['${apkBytes.length}'],
      },
    );
  });
  final downloader = DioUpdateDownloader(
    dio: _dio(adapter),
    directory: () async => root,
  );
  await expectLater(
    downloader.download(
      testNewerRelease,
      UpdateChannel.domestic,
      expectedSha256: sha256.convert(apkBytes).toString(),
      onProgress: (_, _) {},
    ),
    throwsA(
      isA<UpdateException>().having(
        (error) => error.message,
        'message',
        startsWith('下载更新失败'),
      ),
    ),
  );
  final parts = await Directory('${root.path}/updates')
      .list()
      .where((entity) => entity is File && entity.path.endsWith('.part'))
      .toList();
  expect(parts, hasLength(1));
  final part = parts.single as File;
  expect(await part.length(), cut);
  return part;
}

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
    final adapter = TestHttpAdapter((options) async {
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
    final adapter = TestHttpAdapter(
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
    final adapter = TestHttpAdapter(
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
    final adapter = TestHttpAdapter(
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
    final adapter = TestHttpAdapter(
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

  test('响应声明的大小超过上限时立即拒绝且不留下文件', () async {
    final adapter = TestHttpAdapter(
      (options) async => _response(
        apkBytes,
        contentType: 'application/vnd.android.package-archive',
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
      maxUpdateBytes: 1024,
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
          contains('大小上限'),
        ),
      ),
    );
    final directory = Directory('${temp.path}/updates');
    expect(await directory.list().toList(), isEmpty);
  });

  test('未声明 Content-Length 的响应仍在流式累计超限时取消并清理', () async {
    final adapter = TestHttpAdapter(
      (options) async => ResponseBody(
        Stream.fromIterable([
          Uint8List.fromList(apkBytes.sublist(0, 2048)),
          Uint8List.fromList(apkBytes.sublist(2048)),
        ]),
        200,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
        },
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
      maxUpdateBytes: 1024,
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
          contains('大小上限'),
        ),
      ),
    );
    final directory = Directory('${temp.path}/updates');
    expect(await directory.list().toList(), isEmpty);
  });

  test('清理缓存时保留可续传分片，只在安装包就绪或取消后清分片', () async {
    final updates = Directory('${temp.path}/updates');
    await updates.create(recursive: true);
    final keep = File('${updates.path}/current.apk');
    final old = File('${updates.path}/old.apk');
    final partial = File('${updates.path}/broken.apk.part');
    final unrelated = File('${updates.path}/note.txt');
    await keep.writeAsBytes([1]);
    await old.writeAsBytes([2]);
    await partial.writeAsBytes([3]);
    await unrelated.writeAsBytes([4]);
    final downloader = DioUpdateDownloader(
      dio: Dio(),
      directory: () async => temp,
    );

    await downloader.pruneCache(keepPath: keep.path);
    expect(await keep.exists(), true);
    expect(await old.exists(), false);
    expect(await partial.exists(), true, reason: '中断的下载分片需要留作续传');
    expect(await unrelated.exists(), true);

    await downloader.pruneCache(keepPath: keep.path, includePartials: true);
    expect(await keep.exists(), true);
    expect(await partial.exists(), false);
    expect(await unrelated.exists(), true);

    await downloader.pruneCache();
    expect(await keep.exists(), false);
    expect(await unrelated.exists(), true);
  });

  test('网络中断保留校验绑定分片，重启后用 Range 续传并核对完整 APK', () async {
    const cut = 1000;
    final part = await _leaveInterruptedPart(temp, apkBytes, cut);

    final adapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=$cut-');
      final rest = Uint8List.fromList(apkBytes.sublist(cut));
      return ResponseBody(
        Stream.fromIterable([rest.sublist(0, 500), rest.sublist(500)]),
        206,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
          Headers.contentLengthHeader: ['${rest.length}'],
          'content-range': [
            'bytes $cut-${apkBytes.length - 1}/${apkBytes.length}',
          ],
        },
      );
    });
    final progress = <(int, int)>[];
    // A fresh downloader simulates restarting the app with the same cache.
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    final result = await downloader.download(
      testNewerRelease,
      UpdateChannel.domestic,
      expectedSha256: apkSha,
      onProgress: (received, total) => progress.add((received, total)),
    );

    expect(result.bytes, apkBytes.length);
    expect(result.sha256, apkSha);
    expect(await File(result.path).readAsBytes(), apkBytes);
    expect(progress.last, (apkBytes.length, apkBytes.length));
    expect(progress.every((event) => event.$2 == apkBytes.length), true);
    expect(await part.exists(), false);
    final remaining = await Directory('${temp.path}/updates')
        .list()
        .map((entity) => entity.path)
        .toList();
    expect(remaining, hasLength(1));
    expect(await File(remaining.single).readAsBytes(), apkBytes);
  });

  test('服务器忽略 Range 时从零截断重写，不把完整响应拼在旧分片后', () async {
    const cut = 1000;
    final part = await _leaveInterruptedPart(temp, apkBytes, cut);
    final adapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=$cut-');
      return _response(
        apkBytes,
        contentType: 'application/vnd.android.package-archive',
      );
    });
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    final result = await downloader.download(
      testNewerRelease,
      UpdateChannel.domestic,
      expectedSha256: apkSha,
      onProgress: (_, _) {},
    );

    expect(result.bytes, apkBytes.length);
    expect(await File(result.path).readAsBytes(), apkBytes);
    expect(await part.exists(), false);
  });

  test('续传响应起点与本地分片不一致时拒绝拼接并清理分片', () async {
    const cut = 1000;
    final part = await _leaveInterruptedPart(temp, apkBytes, cut);
    final adapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=$cut-');
      final wrongRest = Uint8List.fromList(apkBytes.sublist(500));
      return ResponseBody(
        Stream.fromIterable([wrongRest]),
        206,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
          Headers.contentLengthHeader: ['${wrongRest.length}'],
          'content-range': [
            'bytes 500-${apkBytes.length - 1}/${apkBytes.length}',
          ],
        },
      );
    });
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
          contains('续传范围无效'),
        ),
      ),
    );
    expect(await part.exists(), false);
    expect(await Directory('${temp.path}/updates').list().toList(), isEmpty);
  });

  test('206 只返回部分续传范围时保留已收前缀，下一次重试继续到文件尾', () async {
    const cut = 1000;
    const chunk = 500;
    final part = await _leaveInterruptedPart(temp, apkBytes, cut);
    final partialAdapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=$cut-');
      final bytes = Uint8List.fromList(apkBytes.sublist(cut, cut + chunk));
      return ResponseBody(
        Stream.fromIterable([bytes]),
        206,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
          Headers.contentLengthHeader: ['$chunk'],
          'content-range': ['bytes $cut-${cut + chunk - 1}/${apkBytes.length}'],
        },
      );
    });
    final first = DioUpdateDownloader(
      dio: _dio(partialAdapter),
      directory: () async => temp,
    );
    await expectLater(
      first.download(
        testNewerRelease,
        UpdateChannel.domestic,
        expectedSha256: apkSha,
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<IncompleteDownloadException>().having(
          (error) => error.message,
          'message',
          contains('仅返回了部分续传范围'),
        ),
      ),
    );
    expect(await part.exists(), true);
    expect(await part.length(), cut + chunk);
    final finalPath = '${temp.path}/updates/${testNewerRelease.assetName}';
    expect(await File(finalPath).exists(), false);

    final resumedAdapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=${cut + chunk}-');
      final rest = Uint8List.fromList(apkBytes.sublist(cut + chunk));
      return ResponseBody(
        Stream.fromIterable([rest]),
        206,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
          Headers.contentLengthHeader: ['${rest.length}'],
          'content-range': [
            'bytes ${cut + chunk}-${apkBytes.length - 1}/${apkBytes.length}',
          ],
        },
      );
    });
    final second = DioUpdateDownloader(
      dio: _dio(resumedAdapter),
      directory: () async => temp,
    );
    final result = await second.download(
      testNewerRelease,
      UpdateChannel.domestic,
      expectedSha256: apkSha,
      onProgress: (_, _) {},
    );
    expect(result.sha256, apkSha);
    expect(await File(result.path).readAsBytes(), apkBytes);
    expect(await part.exists(), false);
  });

  test('206 声明完整剩余范围但响应提前结束时保留已写前缀，不误报哈希错误', () async {
    const cut = 1000;
    const delivered = 600;
    final part = await _leaveInterruptedPart(temp, apkBytes, cut);
    final adapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=$cut-');
      return ResponseBody(
        Stream.fromIterable([
          Uint8List.fromList(apkBytes.sublist(cut, cut + delivered)),
        ]),
        206,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
          Headers.contentLengthHeader: ['${apkBytes.length - cut}'],
          'content-range': [
            'bytes $cut-${apkBytes.length - 1}/${apkBytes.length}',
          ],
        },
      );
    });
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
        isA<IncompleteDownloadException>().having(
          (error) => error.message,
          'message',
          contains('提前结束'),
        ),
      ),
    );
    expect(await part.exists(), true);
    expect(await part.length(), cut + delivered);
    expect(
      await File('${temp.path}/updates/${testNewerRelease.assetName}').exists(),
      false,
    );
  });

  test('已有分片时收到 404 等确定性 HTTP 拒绝会清理分片', () async {
    const cut = 1000;
    final part = await _leaveInterruptedPart(temp, apkBytes, cut);
    final adapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=$cut-');
      return ResponseBody.fromBytes(
        'not found'.codeUnits,
        404,
        headers: {
          Headers.contentTypeHeader: ['text/plain'],
          Headers.contentLengthHeader: ['9'],
        },
      );
    });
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
          contains('HTTP 404'),
        ),
      ),
    );
    expect(await part.exists(), false);
    expect(await Directory('${temp.path}/updates').list().toList(), isEmpty);
  });

  test('不足四字节的 PK 前缀即使是源声明的哈希也不能作为 APK 通过', () async {
    final short = Uint8List.fromList([0x50, 0x4B]);
    final adapter = TestHttpAdapter(
      (options) async => _response(
        short,
        contentType: 'application/vnd.android.package-archive',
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
        expectedSha256: sha256.convert(short).toString(),
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<UpdateException>().having(
          (error) => error.message,
          'message',
          contains('不是有效安装包'),
        ),
      ),
    );
    expect(await Directory('${temp.path}/updates').list().toList(), isEmpty);
  });

  test('响应字节超过 Content-Length 声明时拒绝并清理分片', () async {
    final adapter = TestHttpAdapter((options) async {
      return ResponseBody(
        Stream.fromIterable([apkBytes]),
        200,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
          Headers.contentLengthHeader: ['${apkBytes.length - 10}'],
        },
      );
    });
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
          contains('响应长度超过声明范围'),
        ),
      ),
    );
    expect(await Directory('${temp.path}/updates').list().toList(), isEmpty);
  });

  test('206 使用星号未知总长时按无效续传拒绝，不把部分范围当成完整文件', () async {
    const cut = 1000;
    const chunk = 500;
    final part = await _leaveInterruptedPart(temp, apkBytes, cut);
    final adapter = TestHttpAdapter((options) async {
      expect(options.headers['Range'], 'bytes=$cut-');
      return ResponseBody.fromBytes(
        apkBytes.sublist(cut, cut + chunk),
        206,
        headers: {
          Headers.contentTypeHeader: [
            'application/vnd.android.package-archive',
          ],
          Headers.contentLengthHeader: ['$chunk'],
          'content-range': ['bytes $cut-${cut + chunk - 1}/*'],
        },
      );
    });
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
          contains('续传范围无效'),
        ),
      ),
    );
    expect(await part.exists(), false);
    expect(await Directory('${temp.path}/updates').list().toList(), isEmpty);
  });

  test('Windows 安装包通过 SHA256SUMS 校验并检查 PE 头后保存为 exe', () async {
    final peBytes = Uint8List(256);
    peBytes[0] = 0x4D;
    peBytes[1] = 0x5A;
    peBytes[0x3C] = 0x80;
    peBytes[0x80] = 0x50;
    peBytes[0x81] = 0x45;
    peBytes[0x82] = 0;
    peBytes[0x83] = 0;
    for (var i = 0x84; i < peBytes.length; i++) {
      peBytes[i] = i % 251;
    }
    final peSha = sha256.convert(peBytes).toString();
    final otherSha = sha256.convert([1, 2, 3]).toString();
    final adapter = TestHttpAdapter((options) async {
      if (options.uri.path.endsWith('SHA256SUMS.txt')) {
        return _response(
          '$otherSha  Qingying-1.1.0-windows-x64-setup.exe\n'
                  '$peSha  ${testWindowsRelease.assetName}\n'
              .codeUnits,
          contentType: 'text/plain',
        );
      }
      return _response(
        peBytes,
        contentType: 'application/vnd.microsoft.portable-executable',
      );
    });
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    final checksum = await downloader.checksum(
      testWindowsRelease,
      UpdateChannel.official,
    );
    expect(checksum, peSha);
    final result = await downloader.download(
      testWindowsRelease,
      UpdateChannel.official,
      expectedSha256: checksum,
      onProgress: (_, _) {},
    );
    expect(result.path, endsWith(testWindowsRelease.assetName));
    expect(result.sha256, peSha);
    expect(await File(result.path).readAsBytes(), peBytes);
    expect(
      adapter.requested[0],
      endsWith('/qingying-windows-v1.2.0-220/SHA256SUMS.txt'),
    );
    expect(
      adapter.requested[1],
      endsWith(
        '/qingying-windows-v1.2.0-220/Qingying-1.2.0-windows-x64-setup.exe',
      ),
    );
    expect(adapter.requested[0], startsWith('https://github.com/'));
    expect(adapter.requested[1], startsWith('https://github.com/'));
  });

  test('Windows 安装包不是有效 PE 文件时拒绝并清理，不把 MZ 前缀当作安装程序', () async {
    final fake = Uint8List.fromList([0x4D, 0x5A, ...List<int>.filled(200, 0)]);
    final adapter = TestHttpAdapter(
      (options) async => _response(
        fake,
        contentType: 'application/vnd.microsoft.portable-executable',
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    await expectLater(
      downloader.download(
        testWindowsRelease,
        UpdateChannel.official,
        expectedSha256: sha256.convert(fake).toString(),
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<UpdateException>().having(
          (error) => error.message,
          'message',
          contains('不是有效安装包'),
        ),
      ),
    );
    expect(await Directory('${temp.path}/updates').list().toList(), isEmpty);
  });

  test('Windows 下载清理旧 exe 安装包，不把 APK 当作 Windows 更新', () async {
    final updates = Directory('${temp.path}/updates');
    await updates.create(recursive: true);
    final oldExe = File('${updates.path}/old.exe');
    await oldExe.writeAsBytes([1, 2, 3]);
    final adapter = TestHttpAdapter(
      (options) async => _response(
        apkBytes,
        contentType: 'application/vnd.android.package-archive',
      ),
    );
    final downloader = DioUpdateDownloader(
      dio: _dio(adapter),
      directory: () async => temp,
    );
    await downloader.pruneCache();
    expect(await oldExe.exists(), false);
    await expectLater(
      downloader.download(
        testWindowsRelease,
        UpdateChannel.official,
        expectedSha256: apkSha,
        onProgress: (_, _) {},
      ),
      throwsA(isA<UpdateException>()),
    );
    expect(await updates.list().toList(), isEmpty);
  });
}

String _repeat(String value, int times) => List.filled(times, value).join();
