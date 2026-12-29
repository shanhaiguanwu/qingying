import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/direct_catalog.dart';
import 'package:qingying/data/hybrid_catalog.dart';
import 'package:qingying/data/line_probe.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/data/source_recovery.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/line_probe_session.dart';
import 'package:qingying/ui/playback_panels.dart';
import 'package:qingying/ui/speed_test.dart';

import 'original_catalog_test.dart' show FixtureAdapter;
import 'direct_catalog_test.dart' show row;
import 'source_recovery_test.dart' show RecoveryProvider;

class _Main extends OriginalProvider {
  bool offline = false, noLines = false;
  String? code;
  int calls = 0;
  @override
  Future<List<Category>> categories() async => [const Category('7', '剧集')];
  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    if (offline) throw const SocketException('offline');
    return CatalogPage(
      [
        Film(
          id: '77',
          title: '剧集 第二季',
          year: query.isEmpty ? '' : '2026',
          actors: '甲',
        ),
      ],
      page,
      2,
    );
  }

  @override
  Future<Film> detail(Film f) async {
    if (offline) throw const SocketException('offline');
    return Film(
      id: f.id,
      title: f.title,
      year: '2026',
      actors: '甲',
      lines: noLines
          ? []
          : const [
              PlayLine(
                '主线',
                [Episode('第1集', 'opaque1'), Episode('第3集', 'opaque3')],
                {'code': 'tx'},
              ),
            ],
    );
  }

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    calls++;
    if (episode.url == 'slow') {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (episode.url == 'bad') throw const FormatException('bad');
    code = line.metadata['code'];
    expect(film.id, '77');
    return episode;
  }
}


class _CacheMain extends OriginalProvider {
  int calls = 0;
  Future<Episode> Function(int call, Episode episode)? onResolve;

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) {
    calls++;
    final call = calls;
    return onResolve?.call(call, episode) ??
        Future.value(
          Episode(episode.name, 'https://media.test/v$call.mp4', episode.headers),
        );
  }
}

class _CacheTimer {
  final Duration delay;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;
  _CacheTimer(this.delay, this.callback);
  void cancel() => cancelled = true;
  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }
}

class _CacheTimers {
  final timers = <_CacheTimer>[];
  void Function() schedule(Duration delay, void Function() callback) {
    final timer = _CacheTimer(delay, callback);
    timers.add(timer);
    return timer.cancel;
  }

  _CacheTimer? get active {
    for (final timer in timers.reversed) {
      if (!timer.cancelled && !timer.fired) return timer;
    }
    return null;
  }
}

Film _cacheFilm() => const Film(
  id: 'cache-film',
  title: '缓存测试',
  lines: [
    PlayLine('主线', [Episode('正片', 'opaque')], {
      'primaryId': '77',
      'code': 'tx',
    }),
  ],
);

void main() {
  late _Main main;
  late HybridCatalog catalog;
  final queries = <String>[];
  Completer<void>? waiting;
  setUp(() {
    main = _Main();
    queries.clear();
    waiting = null;
    catalog = HybridCatalog(
      main,
      filterAds: () => true,
      disabled: {'bfzym3u8', 'xiguam3u8'},
      client: Dio()
        ..httpClientAdapter = FixtureAdapter((o) async {
          await waiting?.future;
          if (o.queryParameters['ac'] == 'list') {
            return {
              'class': [
                {'type_id': 17, 'type_name': '连续剧'},
              ],
            };
          }
          if (o.queryParameters['wd'] != null) {
            queries.add(o.queryParameters['wd']);
          }
          return {
            'pagecount': 5,
            'list': [
              row(
                'lzm3u8',
                episodes: r'第03集$https://sample.test/3.mp4#EP02$https://sample.test/2.mp4#第1集$https://sample.test/1.mp4',
              ),
              row('lzm3u8', title: '补充片名'),
              row('lzm3u8', year: '2023'),
            ],
          };
        }),
    );
  });

  test('混合目录成功缓存、失败冷却、按键刷新与广告选项隔离', () async {
    final main = _CacheMain();
    var ads = true;
    final catalog = HybridCatalog(
      main,
      filterAds: () => ads,
      failedCooldown: const Duration(milliseconds: 30),
    );
    final film = _cacheFilm();
    final line = film.lines.single;
    final episode = line.episodes.single;
    final first = await catalog.resolveEpisode(film, line, episode);
    expect(first.url, 'https://media.test/v1.mp4');
    final cached = await catalog.resolveEpisode(film, line, episode);
    expect(cached.url, 'https://media.test/v1.mp4');
    expect(main.calls, 1);
    // Ad-filter option is part of the key.
    ads = false;
    final otherAds = await catalog.resolveEpisode(film, line, episode);
    expect(otherAds.url, 'https://media.test/v2.mp4');
    expect(main.calls, 2);
    ads = true;
    expect((await catalog.resolveEpisode(film, line, episode)).url,
        'https://media.test/v1.mp4');
    expect(main.calls, 2);
    // Explicit per-candidate invalidation refreshes only that key.
    catalog.invalidate(film, line, episode);
    final refreshed = await catalog.resolveEpisode(film, line, episode);
    expect(refreshed.url, 'https://media.test/v3.mp4');
    expect(main.calls, 3);

    // Failure cooldown of 5s (injected 30ms for the test) blocks automatic
    // checks, then allows a later check.
    final failingMain = _CacheMain()
      ..onResolve = (call, episode) => call == 1
          ? Future<Episode>.error(const FormatException('parse failed'))
          : Future.value(
              Episode(episode.name, 'https://media.test/ok.mp4', episode.headers),
            );
    final failingCatalog = HybridCatalog(
      failingMain,
      filterAds: () => true,
      failedCooldown: const Duration(milliseconds: 30),
    );
    await expectLater(
      failingCatalog.resolveEpisode(film, line, episode),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'message', 'parse failed'),
      ),
    );
    expect(failingMain.calls, 1);
    await expectLater(
      failingCatalog.resolveEpisode(film, line, episode),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('刚刚解析失败'),
        ),
      ),
    );
    expect(failingMain.calls, 1);
    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(
      (await failingCatalog.resolveEpisode(film, line, episode)).url,
      'https://media.test/ok.mp4',
    );
    expect(failingMain.calls, 2);
    // invalidate clears a failure cooldown immediately.
    failingCatalog.invalidate(film, line, episode);
    failingMain.calls = 0;
    failingMain.onResolve = (call, episode) =>
        Future<Episode>.error(const FormatException('parse failed'));
    await expectLater(
      failingCatalog.resolveEpisode(film, line, episode),
      throwsFormatException,
    );
    failingCatalog.invalidate(film, line, episode);
    failingMain.onResolve = (call, episode) async =>
        Episode(episode.name, 'https://media.test/after-invalidate.mp4', episode.headers);
    expect(
      (await failingCatalog.resolveEpisode(film, line, episode)).url,
      'https://media.test/after-invalidate.mp4',
    );
  });

  test('同键正常并发只解析一次，旧 pending 晚成功/晚失败不污染也不移除新结果', () async {
    final film = _cacheFilm();
    final line = film.lines.single;
    final episode = line.episodes.single;

    // Normal concurrent same-key calls share one pending resolution.
    final gates1 = <int, Completer<Episode>>{};
    final main1 = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates1[call] = gate;
        return gate.future;
      };
    final catalog1 = HybridCatalog(main1, filterAds: () => true);
    final a = catalog1.resolveEpisode(film, line, episode);
    final b = catalog1.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main1.calls, 1);
    gates1[1]!.complete(
      Episode(episode.name, 'https://media.test/shared.mp4', episode.headers),
    );
    expect((await a).url, 'https://media.test/shared.mp4');
    expect((await b).url, 'https://media.test/shared.mp4');
    expect(main1.calls, 1);

    // Old pending fails late: it must not create a failure cooldown or remove
    // the newer pending entry; a same-key call still joins the new request.
    final gates2 = <int, Completer<Episode>>{};
    final main2 = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates2[call] = gate;
        return gate.future;
      };
    final catalog2 = HybridCatalog(
      main2,
      filterAds: () => true,
      failedCooldown: const Duration(milliseconds: 30),
    );
    final oldPending = catalog2.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main2.calls, 1);
    catalog2.invalidate(film, line, episode);
    final newPending = catalog2.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main2.calls, 2);
    final joined = catalog2.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main2.calls, 2, reason: 'same-key call joins the new pending future');
    gates2[1]!.completeError(const FormatException('old late failure'));
    await expectLater(oldPending, throwsFormatException);
    final joinedAfterOldFailure =
        catalog2.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main2.calls, 2, reason: 'old failure must not remove newer pending');
    gates2[2]!.complete(
      Episode(episode.name, 'https://media.test/new.mp4', episode.headers),
    );
    expect((await newPending).url, 'https://media.test/new.mp4');
    expect((await joined).url, 'https://media.test/new.mp4');
    expect((await joinedAfterOldFailure).url, 'https://media.test/new.mp4');
    expect((await catalog2.resolveEpisode(film, line, episode)).url,
        'https://media.test/new.mp4');
    expect(main2.calls, 2);

    // Old pending success arriving after the newer result must not overwrite
    // the cache; its own caller still receives its own result.
    final gates3 = <int, Completer<Episode>>{};
    final main3 = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates3[call] = gate;
        return gate.future;
      };
    final catalog3 = HybridCatalog(main3, filterAds: () => true);
    final oldPending3 = catalog3.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main3.calls, 1);
    catalog3.invalidate(film, line, episode);
    final newPending3 = catalog3.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main3.calls, 2);
    gates3[2]!.complete(
      Episode(episode.name, 'https://media.test/newer.mp4', episode.headers),
    );
    expect((await newPending3).url, 'https://media.test/newer.mp4');
    gates3[1]!.complete(
      Episode(episode.name, 'https://media.test/very-old.mp4', episode.headers),
    );
    expect((await oldPending3).url, 'https://media.test/very-old.mp4');
    expect((await catalog3.resolveEpisode(film, line, episode)).url,
        'https://media.test/newer.mp4');
    expect(main3.calls, 2);
  });


  test('手动重试与到期复验通过混合目录失效真正更换地址', () async {
    final main = _CacheMain();
    final catalog = HybridCatalog(main, filterAds: () => true);
    final timers = _CacheTimers();
    var now = Duration.zero;
    const film = Film(
      id: 'probe-film',
      title: '重试换址',
      lines: [
        PlayLine('当前线路', [Episode('第1集', 'main')]),
        PlayLine(
          '独家5',
          [Episode('第1集', 'opaque')],
          {'primaryId': '77', 'code': 'covip'},
        ),
      ],
    );
    final session = LineProbeSession(
      resolve: (f, l, e) =>
          catalog.resolveEpisode(recoveryFilmForLine(f, l), l, e),
      freshResolve: (f, l, e) {
        final target = recoveryFilmForLine(f, l);
        catalog.invalidate(target, l, e);
        return catalog.resolveEpisode(target, l, e);
      },
      mediaCheck: (e) async => e,
      confirmPlayback: (_, _) async => LineProbePlayback.confirmed,
      sourceId: () => 'source',
      filterAds: () => true,
      enabled: true,
      clock: () => now,
      scheduleTimer: timers.schedule,
    );
    session.start(film, 0, 0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(session.allowLine(1), isTrue);
    expect(session.resultFor(1)?.media?.url, 'https://media.test/v1.mp4');
    expect(main.calls, 1);
    // Manual retry uses fresh: invalidate + resolve, address really changes.
    session.retry();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(session.allowLine(1), isTrue);
    expect(session.resultFor(1)?.media?.url, 'https://media.test/v2.mp4');
    expect(main.calls, 2);
    // Expiry at 45s triggers fresh revalidation and a third address.
    now = const Duration(seconds: 45);
    expect(session.allowLine(1), isFalse);
    timers.active!.fire();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(session.allowLine(1), isTrue);
    expect(session.resultFor(1)?.media?.url, 'https://media.test/v3.mp4');
    expect(main.calls, 3);
    session.dispose();
  });


  test('本地校验失败不静默回落原始清单，fresh 解析绕过缓存并真正刷新地址', () async {
    final main = _CacheMain();
    final catalog = HybridCatalog(main, filterAds: () => true);
    const film = Film(id: 'local-check', title: '校验测试');

    // Direct line without site metadata fails locally instead of returning the
    // raw episode URL.
    const badDirect = PlayLine('直连坏线', [
      Episode('第1集', 'https://media.test/raw.m3u8'),
    ]);
    await expectLater(
      catalog.resolveEpisode(film, badDirect, badDirect.episodes.single),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('不支持直连播放'),
        ),
      ),
    );
    expect(main.calls, 0);

    // A primary line with corrupted primaryId metadata must not silently fall
    // back to the direct/super resolution path.
    const badPrimary = PlayLine(
      '原始坏元数据',
      [Episode('第1集', 'opaque-id')],
      {'primaryId': 123, 'code': 'covip'},
    );
    await expectLater(
      catalog.resolveEpisode(film, badPrimary, badPrimary.episodes.single),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('原始标识'),
        ),
      ),
    );
    expect(main.calls, 0, reason: 'local validation failures never call the primary');

    // A parser-driven line returning the unchanged opaque identifier is a fake
    // refresh and must fail instead of caching the raw episode.
    final staleMain = _CacheMain()
      ..onResolve = (call, episode) async =>
          Episode(episode.name, episode.url, episode.headers);
    final staleCatalog = HybridCatalog(staleMain, filterAds: () => true);
    const parsed = PlayLine(
      '解析线路',
      [Episode('第1集', 'opaque-original-id')],
      {
        'primaryId': '77',
        'code': 'covip',
        'parse_api': 'https://parser.test/?url=',
      },
    );
    await expectLater(
      staleCatalog.resolveEpisode(film, parsed, parsed.episodes.single),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('未刷新媒体地址'),
        ),
      ),
    );
    expect(staleMain.calls, 1);

    // Fresh resolution bypasses ready cache and failure cooldown, and really
    // changes the resolved media address.
    final refreshingMain = _CacheMain();
    final refreshing = HybridCatalog(refreshingMain, filterAds: () => true);
    final line = _cacheFilm().lines.single;
    final episode = line.episodes.single;
    final first = await refreshing.resolveEpisode(
      _cacheFilm(),
      line,
      episode,
    );
    expect(first.url, 'https://media.test/v1.mp4');
    expect(
      (await refreshing.resolveEpisode(_cacheFilm(), line, episode)).url,
      'https://media.test/v1.mp4',
    );
    expect(refreshingMain.calls, 1);
    final refreshed = await refreshing.resolveEpisodeFresh(
      _cacheFilm(),
      line,
      episode,
    );
    expect(refreshed.url, 'https://media.test/v2.mp4');
    expect(refreshingMain.calls, 2);
    expect(
      (await refreshing.resolveEpisode(_cacheFilm(), line, episode)).url,
      'https://media.test/v2.mp4',
    );
    expect(refreshingMain.calls, 2);
  });

  test('解析任务绑定发起时的广告过滤快照并写入对应键', () async {
    final gates = <int, Completer<Episode>>{};
    final main = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates[call] = gate;
        return gate.future;
      };
    var ads = true;
    final catalog = HybridCatalog(main, filterAds: () => ads);
    final film = _cacheFilm();
    final line = film.lines.single;
    final episode = line.episodes.single;

    final p1 = catalog.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main.calls, 1);
    // Settings change while the task is in flight: result still belongs to the
    // ads snapshot captured at launch.
    ads = false;
    gates[1]!.complete(
      Episode(episode.name, 'https://media.test/ads-true.mp4', episode.headers),
    );
    expect((await p1).url, 'https://media.test/ads-true.mp4');
    final p2 = catalog.resolveEpisode(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main.calls, 2, reason: 'different ad option has an independent key');
    gates[2]!.complete(
      Episode(episode.name, 'https://media.test/ads-false.mp4', episode.headers),
    );
    expect((await p2).url, 'https://media.test/ads-false.mp4');
    ads = true;
    expect(
      (await catalog.resolveEpisode(film, line, episode)).url,
      'https://media.test/ads-true.mp4',
    );
    expect(main.calls, 2);

    // Fresh resolution captures the current ad option and writes only to its
    // own key even when the setting toggles before completion.
    ads = false;
    final fresh = catalog.resolveEpisodeFresh(film, line, episode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(main.calls, 3);
    ads = true;
    gates[3]!.complete(
      Episode(episode.name, 'https://media.test/ads-false-fresh.mp4', episode.headers),
    );
    expect((await fresh).url, 'https://media.test/ads-false-fresh.mp4');
    expect(
      (await catalog.resolveEpisode(film, line, episode)).url,
      'https://media.test/ads-true.mp4',
    );
    expect(main.calls, 3);
    ads = false;
    expect(
      (await catalog.resolveEpisode(film, line, episode)).url,
      'https://media.test/ads-false-fresh.mp4',
    );
    expect(main.calls, 3);
  });

  test('旧请求 A 晚成功/晚失败不覆盖、不删除新请求 B 的 ready/pending/failed 缓存', () async {
    Future<void> flush() => Future<void>.delayed(const Duration(milliseconds: 10));

    // Scenario 1: A pending -> invalidate -> B pending; A late success must
    // not remove B pending or write A into ready.
    final gates1 = <int, Completer<Episode>>{};
    final main1 = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates1[call] = gate;
        return gate.future;
      };
    final catalog1 = HybridCatalog(main1, filterAds: () => true);
    final film = _cacheFilm();
    final line = film.lines.single;
    final episode = line.episodes.single;
    final oldA = catalog1.resolveEpisode(film, line, episode);
    await flush();
    expect(main1.calls, 1);
    catalog1.invalidate(film, line, episode);
    final newB = catalog1.resolveEpisode(film, line, episode);
    await flush();
    expect(main1.calls, 2);
    gates1[1]!.complete(
      Episode(episode.name, 'https://media.test/old-a.mp4', episode.headers),
    );
    expect((await oldA).url, 'https://media.test/old-a.mp4');
    final joinedB = catalog1.resolveEpisode(film, line, episode);
    await flush();
    expect(main1.calls, 2, reason: 'new B pending must remain intact after old A');
    gates1[2]!.complete(
      Episode(episode.name, 'https://media.test/new-b.mp4', episode.headers),
    );
    expect((await newB).url, 'https://media.test/new-b.mp4');
    expect((await joinedB).url, 'https://media.test/new-b.mp4');
    expect(
      (await catalog1.resolveEpisode(film, line, episode)).url,
      'https://media.test/new-b.mp4',
    );
    expect(main1.calls, 2);

    // Scenario 2: A pending -> invalidate -> B pending; A late failure must
    // not delete B pending, create failedRecently or start another request.
    final gates2 = <int, Completer<Episode>>{};
    final main2 = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates2[call] = gate;
        return gate.future;
      };
    final catalog2 = HybridCatalog(
      main2,
      filterAds: () => true,
      failedCooldown: const Duration(milliseconds: 30),
    );
    final oldFail = catalog2.resolveEpisode(film, line, episode);
    await flush();
    catalog2.invalidate(film, line, episode);
    final newPending = catalog2.resolveEpisode(film, line, episode);
    await flush();
    expect(main2.calls, 2);
    gates2[1]!.completeError(const FormatException('old late failure'));
    await expectLater(oldFail, throwsFormatException);
    final joinedAfterFailure = catalog2.resolveEpisode(film, line, episode);
    await flush();
    expect(main2.calls, 2, reason: 'old failure must not remove new pending');
    gates2[2]!.complete(
      Episode(episode.name, 'https://media.test/newer.mp4', episode.headers),
    );
    expect((await newPending).url, 'https://media.test/newer.mp4');
    expect((await joinedAfterFailure).url, 'https://media.test/newer.mp4');
    expect(
      (await catalog2.resolveEpisode(film, line, episode)).url,
      'https://media.test/newer.mp4',
    );

    // Scenario 3: B fails (failedRecently) -> old A late success must not
    // overwrite ready or clear B's failure cooldown.
    final gates3 = <int, Completer<Episode>>{};
    final main3 = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates3[call] = gate;
        return gate.future;
      };
    final catalog3 = HybridCatalog(
      main3,
      filterAds: () => true,
      failedCooldown: const Duration(milliseconds: 80),
    );
    final oldSuccess = catalog3.resolveEpisode(film, line, episode);
    await flush();
    catalog3.invalidate(film, line, episode);
    final newFailed = catalog3.resolveEpisode(film, line, episode);
    await flush();
    gates3[2]!.completeError(const FormatException('new B failed'));
    await expectLater(newFailed, throwsFormatException);
    gates3[1]!.complete(
      Episode(episode.name, 'https://media.test/old-success.mp4', episode.headers),
    );
    expect((await oldSuccess).url, 'https://media.test/old-success.mp4');
    await expectLater(
      catalog3.resolveEpisode(film, line, episode),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('刚刚解析失败'),
        ),
      ),
    );
    expect(main3.calls, 2);

    // Scenario 4: invalidated old A failure without a new task must not create
    // a failure cooldown for the next request.
    final gates4 = <int, Completer<Episode>>{};
    final main4 = _CacheMain()
      ..onResolve = (call, episode) {
        final gate = Completer<Episode>();
        gates4[call] = gate;
        return gate.future;
      };
    final catalog4 = HybridCatalog(main4, filterAds: () => true);
    final staleFailure = catalog4.resolveEpisode(film, line, episode);
    await flush();
    catalog4.invalidate(film, line, episode);
    gates4[1]!.completeError(const FormatException('stale failure'));
    await expectLater(staleFailure, throwsFormatException);
    final next = catalog4.resolveEpisode(film, line, episode);
    await flush();
    expect(main4.calls, 2);
    gates4[2]!.complete(
      Episode(episode.name, 'https://media.test/after-stale.mp4', episode.headers),
    );
    expect((await next).url, 'https://media.test/after-stale.mp4');
  });

  test('慢站未返回前显示主源并在随后补齐', () async {
    waiting = Completer<void>();
    final preview = Completer<CatalogPage>();
    final result = catalog.browse(query: '剧集', onPreview: preview.complete);
    expect(
      (await preview.future.timeout(const Duration(seconds: 1))).items,
      hasLength(1),
    );
    waiting!.complete();
    expect((await result).items, hasLength(3));
  });
  test('并行同集选线、失败隔离和解析复用', () async {
    final f = Film(
      id: 'test',
      title: '剧集',
      lines: [
        for (final name in ['slow', 'fast', 'bad'])
          PlayLine(
            name,
            [Episode('第1集', name)],
            {'primaryId': '77', 'originalCode': name},
          ),
      ],
    );
    final best = await catalog.fastest(f, playbackSources(f, 0, 0));
    expect(best?.$1, 1);
    expect(main.calls, 2);
    final line = f.lines[1];
    await catalog.resolveEpisode(f, line, line.episodes.first);
    expect(main.calls, 2);
    catalog.invalidate(f, line, line.episodes.first);
    expect((await catalog.fastest(f, [(2, 0, true), (1, 0, true)]))?.$1, 1);
    expect(main.calls, 4);
    await catalog.resolveEpisode(
      f,
      f.lines.first,
      f.lines.first.episodes.first,
    );
    expect(main.calls, 4);
  });
  test('推荐先到时允许滚动接续迟到的直连第一页，并保持分页顺序', () async {
    waiting = Completer<void>();
    final home = await catalog.browse();
    expect(home.items, hasLength(1));
    expect(home.hasMore, isTrue);
    waiting!.complete();
    final next = await catalog.browse(page: 2);
    expect(next.items, hasLength(3));
    expect(next.pages, 6);
    expect((await catalog.browse(page: 6)).hasMore, isFalse);
    expect((await catalog.browse()).pages, 5);
  });
  test('两端搜索合并，保留不同年份及慢站页数，主线使用原始代码', () async {
    final result = await catalog.browse(query: '剧集');
    expect(catalog.config.identity, directSource.identity);
    expect(result.pages, 5);
    expect(result.items, hasLength(3));
    final f = await catalog.detail(result.items.first);
    expect(f.id, 'vod:剧集第二季:2026');
    expect(f.lines.first.name, contains('大师兄'));
    expect(f.lines.last.name, '量子资源');
    await catalog.resolveEpisode(
      f,
      f.lines.first,
      f.lines.first.episodes.first,
    );
    expect(main.code, 'tx');
    expect(episodeChoices(f, 0), [(0, 0, false), (1, 1, false), (0, 1, false)]);
    expect(playbackSources(f, 0, 1), [(0, 1, true), (1, 0, true)]);
  });
  test('无年份推荐先取主源详情，主源先开播，慢站自动补齐缺集', () async {
    final selected = (await catalog.browse()).items.first;
    waiting = Completer<void>();
    final (first, extra) = await catalog
        .open(selected)
        .timeout(const Duration(seconds: 1));
    expect(first.lines, hasLength(1));
    expect(first.year, '2026');
    waiting!.complete();
    final complete = supplement(first, await extra);
    expect(complete.lines, hasLength(2));
    expect(queries, contains('剧集 第二季'));
    expect(episodeChoices(complete, 0), hasLength(3));
    expect(
      supplement(first, Film.fromJson({...complete.toJson(), 'actors': '乙'})),
      same(first),
    );
  });
  test('主站空线路或失效均自动回退，主站恢复后从直连片名反查', () async {
    main.noLines = true;
    final item = (await catalog.browse(query: '剧集')).items.first;
    expect((await catalog.detail(item)).lines.single.name, '量子资源');
    main.offline = true;
    final fallback = await catalog.browse(query: '剧集');
    final direct = await catalog.detail(fallback.items.first);
    expect(direct.lines.single.name, '量子资源');
    main.offline = false;
    main.noLines = false;
    expect((await catalog.detail(direct)).lines.first.name, contains('大师兄'));
  });
  test('慢站未返回时，保留已命中的直连线路，主源失败后优先验证直连', () async {
    final stalled = Completer<void>();
    final mixed = HybridCatalog(
      main,
      filterAds: () => true,
      disabled: {'xiguam3u8'},
      client: Dio()
        ..httpClientAdapter = FixtureAdapter((o) async {
          if (o.uri.host.contains('bfzy')) await stalled.future;
          return {
            'list': [row('lzm3u8')],
          };
        }),
    );
    final first = (await main.detail(const Film(id: '77', title: '剧集 第二季')));
    final backup = await mixed.directDetail(
      first,
      waitForAll: true,
      deadline: const Duration(milliseconds: 100),
    );
    stalled.complete();
    expect(backup.lines.single.name, '量子资源');
    final primary = (await catalog.detail((await catalog.browse()).items.first))
        .lines
        .first;
    final film = first.withLines([
      primary,
      const PlayLine('备用解析', [Episode('第1集', 'opaque2')]),
      ...backup.lines,
    ]);
    final result =
        await SourceRecovery(
          RecoveryProvider([]),
          mediaCheck: (e) async => e,
        ).run(
          film: film,
          line: 0,
          episode: 0,
          active: () => true,
          progress: (_) {},
          // The current primary line fails; only the remembered direct backup
          // is playable in this fixture.
          tryPlay: (candidate) async => candidate.line.name == '量子资源',
        );
    expect(result?.line.name, '量子资源');
  });

  testWidgets('线路测速逐条执行，失败隔离，选中可用线路返回名称', (tester) async {
    String? result;
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showSpeedTest(
                  context,
                  title: '线路测速',
                  media: true,
                  tasks: {
                    '主线': () async {
                      calls.add('a');
                      throw const SocketException('offline');
                    },
                    '备线': () async {
                      calls.add('b');
                      return 9.8;
                    },
                  },
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(calls, ['a', 'b']);
    expect(find.text('未连通'), findsOneWidget);
    expect(find.text('9.80 Mbps'), findsOneWidget);
    expect(find.text('最快'), findsOneWidget);
    await tester.tap(find.text('备线'));
    await tester.pumpAndSettle();
    expect(result, '备线');
  });
}
