import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/platform/dlna.dart';

void main() {
  test('discover 在 RawDatagramSocket.bind 失败时仍对称释放 multicast 锁', () async {
    final events = <bool>[];
    final client = DlnaClient(
      setMulticast: (enabled) async => events.add(enabled),
      bindSocket: (_, _) async => throw const SocketException('bind failed'),
    );
    addTearDown(client.dispose);

    await expectLater(client.discover(), throwsA(isA<SocketException>()));
    expect(events, [true, false]);
  });

  test('fetchDescription 与 query 在响应体挂起时按超时中止', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final openResponses = <HttpResponse>[];
    final sub = server.listen((request) async {
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType(
        'text',
        'xml',
        charset: 'utf-8',
      );
      request.response.write('<root>');
      await request.response.flush();
      openResponses.add(request.response);
    });
    final client = DlnaClient(
      descriptionTimeout: const Duration(milliseconds: 200),
      actionTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(() async {
      client.dispose();
      for (final res in openResponses) {
        try {
          await res.close();
        } catch (_) {}
      }
      await sub.cancel();
      await server.close(force: true);
    });

    await expectLater(
      client.fetchDescription('http://127.0.0.1:${server.port}/device.xml'),
      throwsA(isA<TimeoutException>()),
    );
    final device = CastDevice(
      '超时电视',
      'http://127.0.0.1:${server.port}/control',
      'urn:schemas-upnp-org:service:AVTransport:1',
    );
    await expectLater(
      client.query(device, 'GetTransportInfo', {}),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('fetchDescription 与 query 对超过最大字节上限的响应直接拒绝', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sub = server.listen((request) async {
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType(
        'text',
        'xml',
        charset: 'utf-8',
      );
      if (request.uri.path == '/known-large.xml') {
        final payload = utf8.encode('<root>${'a' * 1024}</root>');
        request.response.contentLength = payload.length;
        request.response.add(payload);
      } else {
        // Chunked response without Content-Length header.
        request.response.bufferOutput = false;
        request.response.write('<root>');
        for (var i = 0; i < 8; i++) {
          request.response.write('x' * 200);
          await request.response.flush();
        }
        request.response.write('</root>');
      }
      await request.response.close();
    });
    final client = DlnaClient(maxResponseBytes: 512);
    addTearDown(() async {
      client.dispose();
      await sub.cancel();
      await server.close(force: true);
    });

    await expectLater(
      client.fetchDescription(
        'http://127.0.0.1:${server.port}/known-large.xml',
      ),
      throwsA(
        isA<HttpException>().having((e) => e.message, 'message', contains('超过限制')),
      ),
    );
    await expectLater(
      client.fetchDescription('http://127.0.0.1:${server.port}/chunked.xml'),
      throwsA(
        isA<HttpException>().having((e) => e.message, 'message', contains('超过限制')),
      ),
    );
    final device = CastDevice(
      '大响应电视',
      'http://127.0.0.1:${server.port}/control',
      'urn:schemas-upnp-org:service:AVTransport:1',
    );
    await expectLater(
      client.query(device, 'GetPositionInfo', {}),
      throwsA(
        isA<HttpException>().having((e) => e.message, 'message', contains('超过限制')),
      ),
    );
  });

  test('play 传入自定义请求头时返回清晰不支持提示且不发 SOAP 请求', () async {
    var soapCalls = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sub = server.listen((request) async {
      soapCalls++;
      request.response.headers.contentType = ContentType(
        'text',
        'xml',
        charset: 'utf-8',
      );
      request.response.write(
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body/></s:Envelope>',
      );
      await request.response.close();
    });
    final client = DlnaClient();
    addTearDown(() async {
      client.dispose();
      await sub.cancel();
      await server.close(force: true);
    });
    final device = CastDevice(
      '测试电视',
      'http://127.0.0.1:${server.port}/control',
      'urn:schemas-upnp-org:service:AVTransport:1',
    );

    await expectLater(
      client.play(
        device,
        'https://example.test/video.m3u8',
        '测试影片',
        headers: const {'Referer': 'https://example.test/', 'Cookie': 'a=1'},
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          allOf(contains('暂不支持携带请求头'), contains('Referer'), contains('Cookie')),
        ),
      ),
    );
    expect(soapCalls, 0);

    // Empty or blank headers proceed normally.
    await client.play(
      device,
      'https://example.test/video.m3u8',
      '测试影片',
      headers: const {'Referer': '   '},
    );
    expect(soapCalls, 2);
  });
}
