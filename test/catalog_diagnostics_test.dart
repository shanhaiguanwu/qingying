import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/catalog_diagnostics.dart';
import 'package:qingying/data/direct_catalog.dart';
import 'package:qingying/data/hybrid_catalog.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/common.dart';
import 'package:qingying/ui/speed_test.dart';

import 'direct_catalog_test.dart' show row;
import 'original_catalog_test.dart' show FixtureAdapter;

class _SlowPrimary extends OriginalProvider {
  final Duration delay;
  final Object? failure;
  final String poster;
  _SlowPrimary({
    this.delay = Duration.zero,
    this.failure,
    this.poster = '',
  });

  @override
  Future<List<Category>> categories() async => const [Category('1', '电影')];

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (failure != null) throw failure!;
    return CatalogPage(
      [
        Film(
          id: '100',
          title: '剧集 第二季',
          year: '2026',
          actors: '甲',
          poster: poster,
        ),
      ],
      page,
      1,
    );
  }
}

void main() {
  test('classifyNetworkError 准确分类各类网络/证书/HTTP 错误且不泄露地址', () {
    final tls = classifyNetworkError(
      const HandshakeException('CERTIFICATE_VERIFY_FAILED: https://secret.test'),
    );
    expect(tls.kind, NetworkErrorKind.tlsCertificate);
    expect(tls.label, '证书/时间异常');
    expect(tls.hint, isNot(contains('secret.test')));

    final dns = classifyNetworkError(
      const SocketException("Failed host lookup: 'hidden.example.com'"),
    );
    expect(dns.kind, NetworkErrorKind.dnsLookup);
    expect(dns.label, 'DNS 解析失败');
    expect(dns.shortText, isNot(contains('hidden.example.com')));

    final connTimeout = classifyNetworkError(
      DioException.connectionTimeout(
        timeout: const Duration(seconds: 5),
        requestOptions: RequestOptions(path: 'https://secret.test/api'),
      ),
    );
    expect(connTimeout.kind, NetworkErrorKind.connectTimeout);

    final recvTimeout = classifyNetworkError(
      DioException.receiveTimeout(
        timeout: const Duration(seconds: 12),
        requestOptions: RequestOptions(path: 'https://secret.test/api'),
      ),
    );
    expect(recvTimeout.kind, NetworkErrorKind.receiveTimeout);

    final blocked = classifyNetworkError(
      const SocketException('Connection reset by peer'),
    );
    expect(blocked.kind, NetworkErrorKind.connectionBlocked);

    final redirect = classifyNetworkError(
      DioException.badResponse(
        statusCode: 302,
        requestOptions: RequestOptions(path: 'https://secret.test/api'),
        response: Response(
          statusCode: 302,
          requestOptions: RequestOptions(path: 'https://secret.test/api'),
        ),
      ),
    );
    expect(redirect.kind, NetworkErrorKind.httpRedirect);
    expect(redirect.shortText, contains('302'));

    final forbidden = classifyNetworkError(
      Exception(
        'HTTP request failed, statusCode: 403, https://img.secret.test/a.jpg',
      ),
    );
    expect(forbidden.kind, NetworkErrorKind.httpForbidden);
    expect(forbidden.shortText, contains('403'));
    expect(forbidden.shortText, isNot(contains('secret.test')));
    expect(forbidden.hint, isNot(contains('https://')));

    final empty = classifyNetworkError(const FormatException('目录为空'));
    expect(empty.kind, NetworkErrorKind.emptyData);

    final badFormat = classifyNetworkError(const FormatException('非 JSON'));
    expect(badFormat.kind, NetworkErrorKind.invalidResponse);
  });

  test('normalizePosterUrl 清理空白、补全协议相对地址并拒绝非法地址', () {
    expect(
      normalizePosterUrl('  //cdn.example.com/pic/1.jpg \n'),
      'https://cdn.example.com/pic/1.jpg',
    );
    expect(
      normalizePosterUrl(' https://cdn.example.com/pic/2.jpg '),
      'https://cdn.example.com/pic/2.jpg',
    );
    expect(
      normalizePosterUrl('http://cdn.example.com/pic/3.jpg'),
      'http://cdn.example.com/pic/3.jpg',
    );
    expect(normalizePosterUrl('ftp://cdn.example.com/a.jpg'), '');
    expect(normalizePosterUrl('not-a-url'), '');
    expect(normalizePosterUrl('https://cdn.example.com/a\nb.jpg'), '');

    final film = MacCmsProvider.parseFilm({
      'vod_id': '1',
      'vod_name': '测试影片',
      'vod_pic': '  //img.test/poster.jpg ',
    }, const {});
    expect(film.poster, 'https://img.test/poster.jpg');
  });

  test('DirectCatalog 放宽建连超时并记录脱敏站点错误，probeSite 抛出真实错误分类', () async {
    final p = DirectCatalog(
      filterAds: () => true,
      disabled: const {'bfzym3u8', 'jinyingm3u8', 'slm3u8', 'sdm3u8', 'zuidam3u8'},
      client: Dio()
        ..httpClientAdapter = FixtureAdapter((o) async {
          throw const HandshakeException('CERTIFICATE_VERIFY_FAILED');
        }),
    );
    Object? caught;
    try {
      await p.probeSite(resourceSites.first);
    } catch (e) {
      caught = e;
    }
    expect(caught, isNotNull);
    expect(classifyNetworkError(caught!).kind, NetworkErrorKind.tlsCertificate);
    expect(p.siteErrors['lzm3u8']?.kind, NetworkErrorKind.tlsCertificate);
  });

  test('HybridCatalog 主源慢时由直连先预览，合片时补齐空封面并记录加载摘要', () async {
    final primary = _SlowPrimary(
      delay: const Duration(milliseconds: 220),
      poster: '',
    );
    final hybrid = HybridCatalog(
      primary,
      filterAds: () => true,
      disabled: const {'bfzym3u8', 'jinyingm3u8', 'slm3u8', 'sdm3u8', 'zuidam3u8'},
      client: Dio()
        ..httpClientAdapter = FixtureAdapter((o) async {
          return {
            'list': [
              {
                ...row('lzm3u8'),
                'vod_pic': '//img.direct.test/cover.jpg',
              },
            ],
          };
        }),
    );
    final previews = <CatalogPage>[];
    final result = await hybrid.browse(onPreview: previews.add);
    expect(previews, hasLength(1), reason: '直连先返回时应只触发一次预览');
    expect(result.items, hasLength(1));
    expect(
      result.items.single.poster,
      'https://img.direct.test/cover.jpg',
      reason: '主片源封面为空时应保留直连补充的合法封面',
    );
    expect(hybrid.lastLoad, isNotNull);
    expect(hybrid.lastLoad!.primarySucceeded, isTrue);
    expect(hybrid.lastLoad!.directSucceededSites, 1);
    expect(hybrid.lastLoad!.usingBackup, isFalse);
  });

  test('HybridCatalog 主源证书失败时记录分类并自动降级直连补充', () async {
    final primary = _SlowPrimary(
      failure: const HandshakeException('CERTIFICATE_VERIFY_FAILED'),
    );
    final hybrid = HybridCatalog(
      primary,
      filterAds: () => true,
      disabled: const {'bfzym3u8', 'jinyingm3u8', 'slm3u8', 'sdm3u8', 'zuidam3u8'},
      client: Dio()
        ..httpClientAdapter = FixtureAdapter((o) async {
          return {
            'list': [row('lzm3u8')],
          };
        }),
    );
    final page = await hybrid.browse();
    expect(page.items, hasLength(1));
    expect(hybrid.usingBackup, isTrue);
    expect(hybrid.lastLoad?.primarySucceeded, isFalse);
    expect(hybrid.lastLoad?.primaryError?.kind, NetworkErrorKind.tlsCertificate);
    expect(hybrid.lastLoad?.directSucceededSites, 1);
  });

  test('PosterDiagnostics 与 formatCatalogDiagnostics 输出完整脱敏摘要且无敏感链接', () {
    final posters = PosterDiagnostics.instance..reset();
    posters.recordRetry();
    posters.recordLoaded(afterRetry: true);
    posters.recordFailure(const HandshakeException('bad cert https://secret.test'));
    posters.recordFailure(const SocketException("Failed host lookup: 'x.test'"));

    final report = formatCatalogDiagnostics(
      appVersion: '1.1.0.42',
      hasPrimaryConfig: true,
      usePrimary: true,
      autoUpdateSource: true,
      filterAds: true,
      enabledDirectSites: 6,
      totalDirectSites: 6,
      lastLoad: CatalogLoadSummary(
        isSearch: false,
        primaryAttempted: true,
        primarySucceeded: false,
        primaryItems: 0,
        primaryError: classifyNetworkError(const HandshakeException('cert')),
        directSucceededSites: 2,
        directTotalSites: 6,
        directItems: 35,
        usingBackup: true,
        at: DateTime(2026, 12, 31, 14, 0),
      ),
      speedResults: const {'大师兄': null, '量子资源': 412.4},
      speedErrors: {
        '大师兄': classifyNetworkError(const HandshakeException('cert')),
      },
      posters: posters,
      now: DateTime(2026, 12, 31, 14, 0),
    );
    expect(report, contains('应用版本：1.1.0.42'));
    expect(report, contains('本机时间：'));
    expect(report, contains('主片源配置：已内置'));
    expect(report, contains('证书/时间异常'));
    expect(report, contains('重试恢复 1'));
    expect(report, contains('已降级为直连补充'));
    expect(report, isNot(contains('http://')));
    expect(report, isNot(contains('https://')));
    expect(report, isNot(contains('secret.test')));
    posters.reset();
  });

  test('readableError 对网络和证书错误返回清晰的中文分类提示', () {
    expect(
      readableError(const HandshakeException('bad cert')),
      contains('证书/时间异常'),
    );
    expect(
      readableError(const SocketException('Failed host lookup: test')),
      contains('DNS 解析失败'),
    );
    expect(readableError(const FormatException('自定义提示')), '自定义提示');
  });

  testWidgets('目录测速弹窗展示分类报错原因并支持复制脱敏诊断', (tester) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSpeedTest(
                context,
                title: '片源测速与诊断',
                media: false,
                tasks: {
                  '大师兄': () async => throw const HandshakeException('cert'),
                  '量子资源': () async => 320.0,
                },
                diagnosticsBuilder: (results, errors) =>
                    formatCatalogDiagnostics(
                      appVersion: '1.1.0.42',
                      hasPrimaryConfig: true,
                      usePrimary: true,
                      autoUpdateSource: true,
                      filterAds: true,
                      enabledDirectSites: 1,
                      totalDirectSites: 6,
                      speedResults: results,
                      speedErrors: errors,
                    ),
              ),
              child: const Text('打开诊断'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开诊断'));
    await tester.pumpAndSettle();

    expect(find.textContaining('证书/时间异常'), findsWidgets);
    expect(find.text('320 ms'), findsOneWidget);
    expect(find.byKey(const ValueKey('catalog-diagnostics-summary')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('catalog-diagnostics-copy')));
    await tester.pumpAndSettle();
    expect(copied, isNotNull);
    expect(copied, contains('【清影目录与封面脱敏诊断】'));
    expect(copied, contains('证书/时间异常'));
    expect(copied, contains('量子资源：可用 (320 ms)'));
  });
}
