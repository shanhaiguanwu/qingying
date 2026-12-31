import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// ignore_for_file: invalid_use_of_protected_member

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/line_probe.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/line_probe_session.dart';
import 'package:qingying/ui/movie_page.dart';
import 'package:qingying/ui/playback_recovery_panel.dart';

const _qualityBase = String.fromEnvironment(
  'QUALITY_BASE',
  defaultValue: 'http://127.0.0.1:18769',
);
const _selectedCase = String.fromEnvironment('ACCEPT_CASE');

bool _runCase(String name) =>
    _selectedCase.isEmpty || _selectedCase.split(',').contains(name);

/// Local loopback HTTP server that produces deterministic VOD HLS manifests
/// (pointing at the 128-second segments served by quality-server) as well as
/// middle-segment 403 (checkingMedia failure) and undecodable binary streams
/// (confirmingPlayback failure). Runs inside the test process so it works
/// identically on Windows and Android without extra port forwarding.
class _AcceptanceServer {
  final HttpServer server;
  final Map<String, int> hits = {};
  _AcceptanceServer._(this.server);

  String get base => 'http://127.0.0.1:${server.port}';

  static String _vod128(String qualityBase) {
    final buf = StringBuffer()
      ..writeln('#EXTM3U')
      ..writeln('#EXT-X-VERSION:3')
      ..writeln('#EXT-X-TARGETDURATION:4')
      ..writeln('#EXT-X-MEDIA-SEQUENCE:0')
      ..writeln('#EXT-X-PLAYLIST-TYPE:VOD');
    for (var i = 0; i < 32; i++) {
      buf.writeln('#EXTINF:4.000000,');
      buf.writeln('$qualityBase/720/index$i.ts');
    }
    buf.writeln('#EXT-X-ENDLIST');
    return buf.toString();
  }

  static String _mid403Manifest(String base) => '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:4
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:4.000000,
$base/c/seg0.ts
#EXTINF:4.000000,
$base/c/seg1.ts
#EXTINF:4.000000,
$base/c/seg2.ts
#EXTINF:4.000000,
$base/c/seg3.ts
#EXT-X-ENDLIST
''';

  static Future<_AcceptanceServer> start({String qualityBase = _qualityBase}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = _AcceptanceServer._(server);
    final vod = _vod128(qualityBase);
    final junk = Uint8List.fromList(List<int>.generate(4096, (i) => (i * 37 + 13) & 0xff));
    final fakeTs = Uint8List.fromList(List<int>.filled(4096, 0x47));
    server.listen((req) async {
      final path = req.uri.path;
      instance.hits[path] = (instance.hits[path] ?? 0) + 1;
      final res = req.response;
      try {
        res.headers.set('Cache-Control', 'no-store');
        if (path == '/ep2/a.m3u8' ||
            path == '/ep3/a.m3u8' ||
            path == '/ep2/b.m3u8' ||
            path == '/ep2/e.m3u8' ||
            path == '/stable/main.m3u8' ||
            path == '/stable/backup.m3u8' ||
            path == '/ttl/main.m3u8' ||
            path == '/ttl/backup.m3u8') {
          res.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          res.write(vod);
          await res.close();
          return;
        }
        if (path == '/ep3/b.m3u8') {
          res.statusCode = HttpStatus.forbidden;
          res.write('forbidden');
          await res.close();
          return;
        }
        if (path == '/ep2/c.m3u8') {
          res.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          res.write(_mid403Manifest(instance.base));
          await res.close();
          return;
        }
        if (path == '/c/seg0.ts' || path == '/c/seg1.ts' || path == '/c/seg3.ts') {
          res.headers.contentType = ContentType('video', 'mp2t');
          res.add(fakeTs);
          await res.close();
          return;
        }
        if (path == '/c/seg2.ts') {
          res.statusCode = HttpStatus.forbidden;
          res.write('segment denied');
          await res.close();
          return;
        }
        if (path == '/ep2/d.mp4') {
          res.headers.contentType = ContentType('video', 'mp4');
          res.headers.set('Accept-Ranges', 'bytes');
          res.contentLength = junk.length;
          res.add(junk);
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.notFound;
        await res.close();
      } on Object {
        try {
          await res.close();
        } on Object {
          // Ignore closed socket errors when a player aborts.
        }
      }
    });
    return instance;
  }

  Future<void> close() => server.close(force: true);
}

class _AcceptanceProvider extends EmptyProvider {
  _AcceptanceProvider({required this.onResolve});
  final Future<Episode> Function(Film, PlayLine, Episode) onResolve;

  @override
  Future<Episode> resolveEpisode(Film film, PlayLine line, Episode episode) =>
      onResolve(film, line, episode);

  @override
  Future<Film> refreshForRecovery(Film film) => Future.value(film);

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async => CatalogPage(const [], page, 1);
}

Future<AppState> _openApp(
  CatalogProvider provider,
  Film film, {
  int? savedPositionMs,
  int savedLine = 0,
  int savedEpisode = 0,
}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = Platform.isWindows
      ? await Directory.systemTemp.createTemp('qingying-lp-accept-')
      : null;
  final app = AppState(
    await SharedPreferences.getInstance(),
    dir == null
        ? await LibraryStore.open()
        : await LibraryStore.open(databasePath: '${dir.path}/qingying.db'),
  );
  app.provider = provider;
  app.autoNext = false;
  await app.library.db.delete(
    'history',
    where: 'key=?',
    whereArgs: [app.library.key(app.sourceId, film)],
  );
  if (savedPositionMs != null) {
    await app.library.remember(
      app.sourceId,
      film,
      savedLine,
      savedEpisode,
      savedPositionMs,
      128000,
    );
  }
  return app;
}

Future<void> _until(
  WidgetTester tester,
  bool Function() ready, {
  int seconds = 45,
  String reason = '验收条件等待超时',
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      final texts = tester.allWidgets
          .whereType<Text>()
          .map((w) => w.data)
          .whereType<String>()
          .take(24)
          .join(' / ');
      throw TestFailure('$reason: $texts');
    }
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _settle(WidgetTester tester, {int ticks = 10}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

List<String> _visibleSourceLines(WidgetTester tester) {
  final listFinder = find.byKey(const ValueKey('player-source-list'));
  if (listFinder.evaluate().isEmpty) return const [];
  final rows = <MapEntry<double, String>>[];
  for (var i = 0; i < 10; i++) {
    final row = find.byKey(ValueKey('player-source-$i'));
    if (row.evaluate().isEmpty) continue;
    final top = tester.getTopLeft(row.first).dy;
    final label = find
        .descendant(of: row.first, matching: find.byType(Text))
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .firstWhere((t) => t.isNotEmpty, orElse: () => '#$i');
    rows.add(MapEntry(top, '$i:$label'));
  }
  rows.sort((a, b) => a.key.compareTo(b.key));
  return rows.map((e) => e.value).toList();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('LINE_PROBE');

  testWidgets('T01 贯穿用例：五线路增量面板、中段403与解码拒绝分层、选E续播、切第3集', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final srv = await _AcceptanceServer.start();
    final gateB = Completer<void>();
    var ep3RequestsForE = 0;
    final film = Film(
      id: 'accept-t01',
      title: 'T01贯穿验收',
      lines: [
        PlayLine('NBY', [
          Episode('第1集', '${srv.base}/ep2/a.m3u8?ep=1'),
          Episode('第2集', '${srv.base}/ep2/a.m3u8'),
          Episode('第3集', '${srv.base}/ep3/a.m3u8'),
        ], const {'code': 'NBY'}),
        PlayLine('独家5', [
          Episode('第1集', '${srv.base}/ep2/b.m3u8?ep=1'),
          Episode('第2集', '${srv.base}/ep2/b.m3u8'),
          Episode('第3集', '${srv.base}/ep3/b.m3u8'),
        ], const {'code': 'covip'}),
        PlayLine('中段403线路', [
          Episode('第1集', '${srv.base}/ep2/c.m3u8?ep=1'),
          Episode('第2集', '${srv.base}/ep2/c.m3u8'),
        ], const {'code': 'mid403'}),
        PlayLine('解码失败线路', [
          Episode('第1集', '${srv.base}/ep2/d.mp4?ep=1'),
          Episode('第2集', '${srv.base}/ep2/d.mp4'),
        ], const {'code': 'baddec'}),
        PlayLine('备用E', [
          Episode('第1集', '${srv.base}/ep2/e.m3u8?ep=1'),
          Episode('第2集', '${srv.base}/ep2/e.m3u8'),
        ], const {'code': 'lineE'}),
      ],
    );
    final provider = _AcceptanceProvider(
      onResolve: (f, line, ep) async {
        if (line.name == '独家5' && ep.name == '第2集') {
          await gateB.future;
        }
        if (line.name == '备用E' && ep.name == '第3集') {
          ep3RequestsForE++;
        }
        return ep;
      },
    );
    final app = await _openApp(
      provider,
      film,
      savedLine: 0,
      savedEpisode: 1, // 第2集
      savedPositionMs: 12000,
    );
    addTearDown(() async {
      await app.library.close();
      await srv.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: MoviePage(app: app, initial: film),
      ),
    );
    final dynamic movie = tester.state(find.byType(MoviePage));
    final LineProbeSession session = movie.lineProbe as LineProbeSession;
    final Player player = movie.player as Player;

    // 1. A (NBY) starts immediately without waiting for B.
    await _until(
      tester,
      () =>
          player.state.playing &&
          player.state.position.inSeconds >= 12 &&
          (player.state.width ?? 0) > 0,
      seconds: 30,
      reason: 'A(NBY) 未能在第2集12秒处独立起播',
    );
    expect(session.allowLine(0), isTrue);

    // 2. Wait for C (checkingMedia 403), D (confirmingPlayback reject), E (pass)
    //    while B is still held at gateB.
    await _until(
      tester,
      () =>
          session.resultFor(2)?.status == LineProbeStatus.failed &&
          session.resultFor(3)?.status == LineProbeStatus.failed &&
          session.allowLine(4),
      seconds: 45,
      reason: 'C/D 失败与 E 通过未在预期时间内完成',
    );
    final cStage = session.resultFor(2)?.failure?.stage;
    final dStage = session.resultFor(3)?.failure?.stage;
    expect(cStage, LineProbeStage.checkingMedia, reason: 'C 应在媒体检查阶段因中段403失败');
    expect(
      dStage,
      LineProbeStage.confirmingPlayback,
      reason: 'D 应在播放确认阶段因解码失败被拒绝',
    );
    expect(session.allowLine(1), isFalse, reason: 'B 放行前不应提前可见');
    expect(session.allowLine(2), isFalse);
    expect(session.allowLine(3), isFalse);
    expect(session.allowLine(4), isTrue);

    // 3. Open playback source panel and keep it open: must show [A, E].
    await tester.tap(find.byKey(const ValueKey('current-source')));
    await _settle(tester, ticks: 8);
    final beforeRelease = _visibleSourceLines(tester);
    debugPrint('T01_PANEL_BEFORE_B lines=$beforeRelease');
    expect(beforeRelease, ['0:NBY', '4:备用E']);

    // 4. Release B while panel remains open -> inserts in candidate order: [A, B, E].
    gateB.complete();
    await _until(
      tester,
      () => session.allowLine(1) && !session.checking,
      seconds: 40,
      reason: '放行后 B(独家5) 未通过验证',
    );
    await _settle(tester, ticks: 5);
    final afterRelease = _visibleSourceLines(tester);
    debugPrint('T01_PANEL_AFTER_B lines=$afterRelease');
    expect(afterRelease, ['0:NBY', '1:独家5', '4:备用E']);

    // 5. Select E from the open panel -> switches to /ep2/e.m3u8, keeps ep2 & ~12s+ pos.
    final beforeSwitchPos = player.state.position;
    await tester.tap(find.byKey(const ValueKey('player-source-4')));
    await _settle(tester, ticks: 8);
    await _until(
      tester,
      () =>
          player.state.playlist.medias.isNotEmpty &&
          player.state.playlist.medias.first.uri.contains('/ep2/e.m3u8') &&
          player.state.playing &&
          player.state.position.inSeconds >= beforeSwitchPos.inSeconds - 2,
      seconds: 30,
      reason: '选E后未保持第2集和进度播放',
    );
    debugPrint(
      'T01_SWITCHED_E posBefore=${beforeSwitchPos.inMilliseconds}ms '
      'posAfter=${player.state.position.inMilliseconds}ms',
    );

    // Reopen panel: E is on top, followed by A and B in candidate order -> [E, A, B].
    await tester.tap(find.byKey(const ValueKey('current-source')));
    await _settle(tester, ticks: 6);
    final afterSwitchE = _visibleSourceLines(tester);
    debugPrint('T01_PANEL_AFTER_E lines=$afterSwitchE');
    expect(afterSwitchE, ['4:备用E', '0:NBY', '1:独家5']);
    await tester.binding.handlePopRoute();
    await _settle(tester, ticks: 5);

    // 6. Switch back to A then switch to 第3集 (E has no ep3; B returns 403 on ep3).
    await tester.tap(find.byKey(const ValueKey('current-source')));
    await _settle(tester, ticks: 5);
    await tester.tap(find.byKey(const ValueKey('player-source-0')));
    await _settle(tester, ticks: 6);
    await _until(
      tester,
      () =>
          player.state.playlist.medias.isNotEmpty &&
          player.state.playlist.medias.first.uri.contains('/ep2/a.m3u8'),
      seconds: 25,
    );

    final hitsEBeforeEp3 = srv.hits['/ep2/e.m3u8'] ?? 0;
    await tester.tap(find.text('第3集').first);
    await _settle(tester, ticks: 6);
    await _until(
      tester,
      () =>
          player.state.playlist.medias.isNotEmpty &&
          player.state.playlist.medias.first.uri.contains('/ep3/a.m3u8') &&
          player.state.playing &&
          player.state.position > const Duration(milliseconds: 500),
      seconds: 30,
      reason: '切至第3集后未播放 A 第3集',
    );
    await _until(
      tester,
      () => session.currentEpisode == 2 && !session.checking,
      seconds: 30,
      reason: '第3集后台探测未结束',
    );
    expect(session.allowLine(0), isTrue);
    expect(session.allowLine(1), isFalse, reason: '第3集 B 返回403必须不可选');
    expect(session.allowLine(4), isFalse, reason: '第3集 E 无匹配集数必须不可选');
    expect(ep3RequestsForE, 0);
    expect(srv.hits['/ep2/e.m3u8'] ?? 0, hitsEBeforeEp3);
    expect(srv.hits['/ep3/b.m3u8'] ?? 0, greaterThanOrEqualTo(1));
    debugPrint(
      'ACCEPT_T01 passed=true cStage=$cStage dStage=$dStage '
      'ep3B403Hits=${srv.hits['/ep3/b.m3u8']} ep3EHits=0',
    );

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await _settle(tester, ticks: 5);
    expect(tester.takeException(), isNull);
  }, skip: !enabled || !_runCase('t01'), timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('K02 实机缓存命中与 45 秒 TTL 到期自动复验', (tester) async {
    MediaKit.ensureInitialized();
    final srv = await _AcceptanceServer.start();
    var backupResolves = 0;
    final film = Film(
      id: 'accept-k02-ttl',
      title: 'K02缓存与到期验收',
      lines: [
        PlayLine('主线', [
          Episode('第1集', '${srv.base}/ttl/main.m3u8'),
        ], const {'code': 'NBY'}),
        PlayLine('备用TTL', [
          Episode('第1集', '${srv.base}/ttl/backup.m3u8'),
        ], const {'code': 'covip'}),
      ],
    );
    final provider = _AcceptanceProvider(
      onResolve: (f, line, ep) async {
        if (line.name == '备用TTL') backupResolves++;
        return ep;
      },
    );
    final app = await _openApp(provider, film);
    addTearDown(() async {
      await app.library.close();
      await srv.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: MoviePage(app: app, initial: film),
      ),
    );
    final dynamic movie = tester.state(find.byType(MoviePage));
    final LineProbeSession session = movie.lineProbe as LineProbeSession;
    final Player player = movie.player as Player;

    await _until(
      tester,
      () => player.state.playing && player.state.position > const Duration(seconds: 1),
      seconds: 30,
    );
    await _until(
      tester,
      () => session.allowLine(1) && !session.checking,
      seconds: 35,
    );
    final passAt = Stopwatch()..start();
    expect(backupResolves, 1);

    // Within TTL: open & close panel twice; cache hit must not trigger new resolve.
    final hitWatch = Stopwatch()..start();
    await tester.tap(find.byKey(const ValueKey('current-source')));
    await _settle(tester, ticks: 4);
    expect(_visibleSourceLines(tester), ['0:主线', '1:备用TTL']);
    final cacheHitMs = hitWatch.elapsedMilliseconds;
    await tester.binding.handlePopRoute();
    await _settle(tester, ticks: 4);
    expect(backupResolves, 1, reason: '45秒有效期内开关面板应命中缓存，不重复解析');

    // Reopen panel and wait past the 45s TTL boundary.
    await tester.tap(find.byKey(const ValueKey('current-source')));
    await _settle(tester, ticks: 3);
    var sawExpiredOrRefreshing = false;
    final ttlDeadline = DateTime.now().add(const Duration(seconds: 65));
    while (DateTime.now().isBefore(ttlDeadline)) {
      await tester.pump(const Duration(milliseconds: 250));
      if (!session.allowLine(1) || backupResolves >= 2) {
        sawExpiredOrRefreshing = true;
      }
      if (backupResolves >= 2 && session.allowLine(1) && !session.checking) {
        break;
      }
    }
    expect(
      sawExpiredOrRefreshing,
      isTrue,
      reason: '45秒 TTL 到期后必须触发失效与重新校验',
    );
    expect(backupResolves, greaterThanOrEqualTo(2));
    expect(session.allowLine(1), isTrue, reason: '到期后 fresh 复验应重新通过');
    expect(player.state.playing, isTrue, reason: 'TTL 到期复验期间主播放不得中断');
    debugPrint(
      'ACCEPT_K02 cacheHitPanelMs=$cacheHitMs elapsedToReverifyMs=${passAt.elapsedMilliseconds} '
      'backupResolves=$backupResolves mainPosMs=${player.state.position.inMilliseconds}',
    );

    await tester.binding.handlePopRoute();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await _settle(tester, ticks: 5);
    expect(tester.takeException(), isNull);
  }, skip: !enabled || !_runCase('k02'), timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('120 秒主播放持续稳定性（含 3 轮后台验证）', (tester) async {
    MediaKit.ensureInitialized();
    final srv = await _AcceptanceServer.start();
    final film = Film(
      id: 'accept-stability-120s',
      title: '120秒主播放稳定性验收',
      lines: [
        PlayLine('主线120s', [
          Episode('第1集', '${srv.base}/stable/main.m3u8'),
        ], const {'code': 'NBY'}),
        PlayLine('备用120s', [
          Episode('第1集', '${srv.base}/stable/backup.m3u8'),
        ], const {'code': 'covip'}),
      ],
    );
    final provider = _AcceptanceProvider(
      onResolve: (f, line, ep) async => ep,
    );
    final app = await _openApp(provider, film);
    addTearDown(() async {
      await app.library.close();
      await srv.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: MoviePage(app: app, initial: film),
      ),
    );
    final dynamic movie = tester.state(find.byType(MoviePage));
    final LineProbeSession session = movie.lineProbe as LineProbeSession;
    final Player player = movie.player as Player;
    var mainErrors = 0;
    final errorSub = player.stream.error.listen((e) {
      mainErrors++;
      debugPrint('STABILITY_MAIN_ERROR $e');
    });
    final logSub = player.stream.log.listen((log) {
      debugPrint('STABILITY_MPV_LOG [${log.level}] ${log.prefix}: ${log.text}');
    });
    addTearDown(() async {
      await errorSub.cancel();
      await logSub.cancel();
    });

    await _until(
      tester,
      () =>
          player.state.playing &&
          (player.state.width ?? 0) > 0 &&
          player.state.position > const Duration(milliseconds: 500),
      seconds: 30,
      reason: '120秒主播放器未能在30秒内起播',
    );
    final startPos = player.state.position;
    var lastPos = startPos;
    var maxPos = startPos;
    var lastAdvanceAt = Stopwatch()..start();
    var maxStallMs = 0;
    var backwardJumps = 0;
    var nextLogSec = 15;
    final totalWatch = Stopwatch()..start();
    final retryAtSeconds = [15, 50, 85];
    var triggeredRetries = 0;
    var completedRounds = 0;
    var wasChecking = session.checking;
    debugPrint(
      'STABILITY_START startPosMs=${startPos.inMilliseconds} '
      'durationMs=${player.state.duration.inMilliseconds} '
      'rate=${player.state.rate}',
    );

    while (totalWatch.elapsed < const Duration(seconds: 120)) {
      await tester.pump(const Duration(milliseconds: 500));
      final nowPos = player.state.position;
      if (nowPos < lastPos) {
        backwardJumps++;
        if (backwardJumps <= 3) {
          debugPrint(
            'STABILITY_JUMP_BACK #$backwardJumps t=${totalWatch.elapsedMilliseconds}ms '
            'lastPosMs=${lastPos.inMilliseconds} nowPosMs=${nowPos.inMilliseconds} '
            'durationMs=${player.state.duration.inMilliseconds} '
            'buffering=${player.state.buffering} completed=${player.state.completed} '
            'mainHits=${srv.hits['/stable/main.m3u8']} '
            'backupHits=${srv.hits['/stable/backup.m3u8']} '
            'healthFailure=${movie.health.failure}',
          );
        }
      }
      if (nowPos > maxPos) maxPos = nowPos;
      if (nowPos > lastPos) {
        final stall = lastAdvanceAt.elapsedMilliseconds;
        if (stall > maxStallMs) maxStallMs = stall;
        lastPos = nowPos;
        lastAdvanceAt
          ..reset()
          ..start();
      } else {
        final stall = lastAdvanceAt.elapsedMilliseconds;
        if (stall > maxStallMs) maxStallMs = stall;
      }
      if (totalWatch.elapsed.inSeconds >= nextLogSec) {
        debugPrint(
          'STABILITY_TICK t=${totalWatch.elapsed.inSeconds}s '
          'posMs=${nowPos.inMilliseconds} maxPosMs=${maxPos.inMilliseconds} '
          'maxStallMs=$maxStallMs buffering=${player.state.buffering} '
          'checking=${session.checking}',
        );
        nextLogSec += 15;
      }
      if (wasChecking && !session.checking && session.allowLine(1)) {
        completedRounds++;
      }
      wasChecking = session.checking;
      if (triggeredRetries < retryAtSeconds.length &&
          totalWatch.elapsed.inSeconds >= retryAtSeconds[triggeredRetries] &&
          !session.checking) {
        triggeredRetries++;
        session.retry();
        wasChecking = true;
      }
      expect(player.state.playing, isTrue, reason: '120秒期间发生非预期暂停');
      expect(player.state.width ?? 0, greaterThan(0), reason: '120秒期间视频宽度归零');
      expect(player.state.height ?? 0, greaterThan(0), reason: '120秒期间视频高度归零');
    }
    if (session.checking) {
      await _until(tester, () => !session.checking, seconds: 30);
    }
    if (session.allowLine(1)) completedRounds++;
    final advancedMs = (player.state.position - startPos).inMilliseconds;
    debugPrint(
      'ACCEPT_STABILITY_120S elapsedMs=${totalWatch.elapsedMilliseconds} '
      'startPosMs=${startPos.inMilliseconds} endPosMs=${player.state.position.inMilliseconds} '
      'maxPosMs=${maxPos.inMilliseconds} backwardJumps=$backwardJumps '
      'advancedMs=$advancedMs maxStallMs=$maxStallMs mainErrors=$mainErrors '
      'width=${player.state.width} height=${player.state.height} '
      'retries=$triggeredRetries completedRounds=$completedRounds '
      'backupAllowed=${session.allowLine(1)}',
    );
    expect(mainErrors, 0, reason: '120秒主播放期间出现错误');
    expect(advancedMs, greaterThanOrEqualTo(105000), reason: '120秒期间实际推进不足');
    expect(maxStallMs, lessThanOrEqualTo(2000), reason: '主播放出现超过2秒停滞');
    expect(triggeredRetries, 3);
    expect(session.allowLine(1), isTrue);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await _settle(tester, ticks: 5);
    expect(tester.takeException(), isNull);
  }, skip: !enabled || !_runCase('stability'), timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('L07 资源压力：连续10次进入验证中退出 + 连续20次恢复交替取消', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final srv = await _AcceptanceServer.start();
    final filmBase = Film(
      id: 'accept-l07-enter-exit',
      title: 'L07进退压力验收',
      lines: [
        PlayLine('主线', [
          Episode('第1集', '${srv.base}/stable/main.m3u8'),
        ], const {'code': 'NBY'}),
        PlayLine('慢备用1', [
          Episode('第1集', '${srv.base}/stable/backup.m3u8?slow=1'),
        ], const {'code': 'covip'}),
        PlayLine('慢备用2', [
          Episode('第1集', '${srv.base}/stable/backup.m3u8?slow=2'),
        ], const {'code': 'slow2'}),
      ],
    );
    final pendingGates = <Completer<Episode>>[];
    final enterExitProvider = _AcceptanceProvider(
      onResolve: (f, line, ep) {
        if (line.name == '主线') return Future.value(ep);
        final c = Completer<Episode>();
        pendingGates.add(c);
        return c.future;
      },
    );
    final app = await _openApp(enterExitProvider, filmBase);
    addTearDown(() async {
      for (final c in pendingGates) {
        if (!c.isCompleted) c.complete(filmBase.lines.first.episodes.first);
      }
      await app.library.close();
      await srv.close();
    });

    // Part A: 10 consecutive mount -> checking active -> unmount cycles.
    var maxExitMs = 0;
    for (var i = 0; i < 10; i++) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey('l07-mount-$i'),
          home: MoviePage(app: app, initial: filmBase),
        ),
      );
      final dynamic movie = tester.state(find.byType(MoviePage));
      final LineProbeSession session = movie.lineProbe as LineProbeSession;
      await _until(
        tester,
        () => session.checking,
        seconds: 15,
        reason: '第 ${i + 1} 次进入未启动后台检查',
      );
      final exitWatch = Stopwatch()..start();
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump(const Duration(milliseconds: 350));
      if (exitWatch.elapsedMilliseconds > maxExitMs) {
        maxExitMs = exitWatch.elapsedMilliseconds;
      }
      expect(tester.takeException(), isNull, reason: '第 ${i + 1} 次退出出现异常');
    }
    // Release late resolves after all 10 exits; zero exceptions allowed.
    for (final c in pendingGates) {
      if (!c.isCompleted) c.complete(filmBase.lines.first.episodes.first);
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull, reason: '10次退出后迟到回调出现异常');
    debugPrint(
      'ACCEPT_L07_ENTER_EXIT cycles=10 maxExitMs=$maxExitMs lateGates=${pendingGates.length} exceptions=0',
    );

    // Part B: 20 consecutive recovery triggers alternating cancel and exhaust/complete.
    final recoveryFilm = Film(
      id: 'accept-l07-recovery',
      title: 'L07恢复压力验收',
      lines: [
        PlayLine('故障线', [
          Episode('第1集', '${srv.base}/stable/main.m3u8?rec=1'),
        ], const {'code': 'NBY'}),
      ],
    );
    Completer<Episode>? holdGate;
    var holdDuringRecovery = true;
    var isFirstInitialOpen = true;
    final recProvider = _AcceptanceProvider(
      onResolve: (f, line, ep) {
        if (isFirstInitialOpen) {
          isFirstInitialOpen = false;
          return Future.error(const FormatException('L07初始打开故障'));
        }
        if (holdDuringRecovery) {
          final c = Completer<Episode>();
          holdGate = c;
          return c.future;
        }
        return Future.error(const FormatException('L07恢复耗尽'));
      },
    );
    app.provider = recProvider;
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('l07-recovery-page'),
        home: MoviePage(app: app, initial: recoveryFilm),
      ),
    );
    int currentAttemptId() {
      final panels = find.byType(PlaybackRecoveryPanel);
      if (panels.evaluate().isEmpty) return 0;
      return tester.widget<PlaybackRecoveryPanel>(panels.first).snapshot.attemptId;
    }

    bool recoveryIsActive() {
      final panels = find.byType(PlaybackRecoveryPanel);
      if (panels.evaluate().isEmpty) return false;
      return tester.widget<PlaybackRecoveryPanel>(panels.first).snapshot.isActive;
    }

    var cancelledCount = 0;
    var completedCount = 0;
    var lastAttemptId = 0;

    for (var i = 0; i < 20; i++) {
      final doCancel = i.isEven;
      holdDuringRecovery = doCancel;
      if (i > 0) {
        final searchMore = find.byKey(const ValueKey('recovery-search-more'));
        await _until(
          tester,
          () => searchMore.hitTestable().evaluate().isNotEmpty,
          seconds: 10,
          reason: 'L07 第 ${i + 1} 次找不到继续搜索按钮',
        );
        await tester.tap(searchMore.hitTestable().first);
        await tester.pump(const Duration(milliseconds: 200));
      }
      await _until(
        tester,
        () =>
            currentAttemptId() > lastAttemptId &&
            (find.text('正在恢复播放').evaluate().isNotEmpty ||
                find.text('恢复失败').evaluate().isNotEmpty),
        seconds: 15,
        reason: 'L07 第 ${i + 1} 次恢复未启动',
      );
      lastAttemptId = currentAttemptId();
      if (doCancel) {
        final cancelBtn = find.byKey(const ValueKey('recovery-cancel'));
        await _until(
          tester,
          () => cancelBtn.hitTestable().evaluate().isNotEmpty,
          seconds: 10,
          reason: 'L07 第 ${i + 1} 次找不到取消恢复按钮',
        );
        await tester.tap(cancelBtn.hitTestable().first);
        await tester.pump(const Duration(milliseconds: 250));
        await _until(
          tester,
          () => find.text('已取消恢复').evaluate().isNotEmpty,
          seconds: 10,
          reason: 'L07 第 ${i + 1} 次取消未生效',
        );
        final g = holdGate;
        holdGate = null;
        if (g != null && !g.isCompleted) {
          g.completeError(const FormatException('cancelled late'));
        }
        cancelledCount++;
      } else {
        await _until(
          tester,
          () => find.text('恢复失败').evaluate().isNotEmpty,
          seconds: 15,
          reason: 'L07 第 ${i + 1} 次恢复未结束',
        );
        completedCount++;
      }
      expect(tester.takeException(), isNull, reason: 'L07 第 ${i + 1} 次恢复出现异常');
    }
    expect(recoveryIsActive(), isFalse);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await _settle(tester, ticks: 5);
    expect(tester.takeException(), isNull);
    debugPrint(
      'ACCEPT_L07_RECOVERY cycles=20 attempts=$lastAttemptId cancelled=$cancelledCount completed=$completedCount exceptions=0',
    );
  }, skip: !enabled || !_runCase('l07'), timeout: const Timeout(Duration(minutes: 6)));
}
