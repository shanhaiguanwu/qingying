import 'dart:async';

// ignore_for_file: invalid_use_of_protected_member

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/movie_page.dart';

const _fixtureBase = String.fromEnvironment(
  'QINGYING_RECOVERY_BASE',
  defaultValue: 'http://10.0.2.2:18765',
);

class _ScriptedProvider extends EmptyProvider {
  _ScriptedProvider({required this.onResolve, this.onRefresh});
  final Future<Episode> Function(Film, PlayLine, Episode) onResolve;
  final Future<Film> Function(Film)? onRefresh;
  int resolveCalls = 0;
  int refreshCalls = 0;

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) {
    resolveCalls++;
    return onResolve(film, line, episode);
  }

  @override
  Future<Film> refreshForRecovery(Film film) {
    refreshCalls++;
    return onRefresh?.call(film) ?? Future.value(film);
  }
}

/// Two backup lines stay busy in the verification service while the main
/// player fails. Recovery must still publish its prompt within 2 s.
class _BusyBackgroundProvider extends EmptyProvider {
  final Map<String, Completer<Episode>> gates = {};
  final List<String> started = [];
  final List<String> resolved = [];
  final Completer<Episode> recoveryGate = Completer<Episode>();
  bool recovering = false;
  bool recoverySucceeds = true;
  bool holdRecovery = false;
  int currentCalls = 0;

  @override
  Future<Episode> resolveEpisode(Film film, PlayLine line, Episode episode) {
    resolved.add('${line.name}:${episode.name}:$recovering');
    if (line.name == '当前线路') {
      currentCalls++;
      if (!recovering && currentCalls == 1) return Future.value(episode);
      return Future.error(const FormatException('当前线路故障'));
    }
    if (line.name == '备用A' || line.name == '备用B') {
      if (!recovering) {
        started.add(line.name);
        return (gates[line.name] ??= Completer<Episode>()).future;
      }
      if (line.name == '备用A' && holdRecovery) {
        return recoveryGate.future.then<Episode>((_) {
          if (recoverySucceeds) return episode;
          throw const FormatException('备用线路故障');
        });
      }
      if (recoverySucceeds) return Future.value(episode);
      return Future.error(const FormatException('备用线路故障'));
    }
    return Future.error(const FormatException('未知线路'));
  }

  @override
  Future<Film> refreshForRecovery(Film film) async => film;

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async => CatalogPage(const [], page, 1);
}

Future<void> _until(
  WidgetTester tester,
  bool Function() ready, {
  int seconds = 30,
  String reason = '播放恢复中心验收等待超时',
}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ready()) {
    if (DateTime.now().isAfter(end)) {
      final texts = tester.allWidgets
          .whereType<Text>()
          .map((v) => v.data)
          .whereType<String>()
          .take(24)
          .join(' / ');
      throw TestFailure('$reason: $texts');
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<AppState> _appWith(
  CatalogProvider provider,
  Film film, {
  int? savedPositionMs,
  int savedLine = 0,
  int savedEpisode = 0,
}) async {
  SharedPreferences.setMockInitialValues({});
  final app = AppState(
    await SharedPreferences.getInstance(),
    await LibraryStore.open(),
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
      60000,
    );
  }
  return app;
}

Future<void> _mount(WidgetTester tester, AppState app, Film film) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: MoviePage(app: app, initial: film),
    ),
  );
}

Future<void> _release(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _showControls(WidgetTester tester) async {
  if (find.byKey(const ValueKey('player-progress')).evaluate().isEmpty &&
      find.byTooltip('解锁触控').evaluate().isEmpty) {
    final box = tester.getRect(
      find.byKey(const ValueKey('player-gesture-surface')),
    );
    await tester.tapAt(
      Offset(box.left + box.width * .35, box.top + box.height * .4),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _click(WidgetTester tester, Finder finder) async {
  await _until(
    tester,
    () {
      try {
        return finder.hitTestable().evaluate().isNotEmpty;
      } on StateError {
        return false;
      }
    },
    reason: '找不到可点击控件 $finder',
  );
  await tester.tap(finder.hitTestable().first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const lineProbeEnabled = bool.fromEnvironment('LINE_PROBE');

  testWidgets('当前线路连接超时后刷新新媒体地址并实际续播', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-timeout-refresh',
      title: '连接超时刷新验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('超时线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?timeout-old=1'),
        ]),
      ],
    );
    var oldResolveCalls = 0;
    late _ScriptedProvider provider;
    provider = _ScriptedProvider(
      onResolve: (film, line, episode) async {
        if (episode.url.contains('timeout-old')) {
          oldResolveCalls++;
          if (oldResolveCalls == 1) {
            throw TimeoutException('初始线路连接超时');
          }
          await Future<void>.delayed(const Duration(seconds: 12));
          throw TimeoutException('当前线路连接超时');
        }
        return episode;
      },
      onRefresh: (film) async => film.withLines([
        PlayLine('超时线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?timeout-refreshed=1'),
        ]),
      ]),
    );
    final app = await _appWith(
      provider,
      film,
      savedPositionMs: 12000,
    );
    final stopwatch = Stopwatch()..start();
    await _mount(tester, app, film);
    await _until(
      tester,
      () => find.text('正在恢复播放').evaluate().isNotEmpty,
      seconds: 5,
      reason: '没有显示恢复提示',
    );
    final promptMs = stopwatch.elapsedMilliseconds;
    debugPrint('ACCEPT_RECOVERY_PROMPT visible_ms=$promptMs');
    expect(promptMs, lessThan(2000));
    await _until(
      tester,
      () => find.text('已切换至 超时线路，已保留集数和进度').evaluate().isNotEmpty,
      seconds: 35,
      reason: '超时刷新后没有恢复成功',
    );
    expect(find.textContaining('线路：超时线路'), findsOneWidget);
    await _click(
      tester,
      find.byKey(const ValueKey('recovery-details-toggle')),
    );
    expect(find.textContaining('检查超时'), findsOneWidget);
    final player = tester
        .widget<Video>(find.byType(Video).first)
        .controller
        .player;
    await _until(
      tester,
      () =>
          player.state.playlist.medias.isNotEmpty &&
          player.state.playlist.medias.first.uri.contains('timeout-refreshed') &&
          player.state.position.inSeconds >= 11 &&
          player.state.playing,
      seconds: 20,
      reason: '刷新后的媒体没有实际续播',
    );
    expect(
      oldResolveCalls,
      lineProbeEnabled ? 3 : 2,
      reason: 'LINE_PROBE adds one background probe for the restored old line',
    );
    expect(provider.refreshCalls, 1);
    debugPrint(
      'ACCEPT_TIMEOUT_REFRESH stage=timeout->refresh->playback->succeeded '
      'oldAttempts=2 refreshCalls=1 positionMs=${player.state.position.inMilliseconds}',
    );
    await _release(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('当前线路媒体检查失败后跳过候选并尝试下一线路', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-media-check-skip',
      title: '媒体检查跳过验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('坏媒体线路', [
          Episode('第1集', '$_fixtureBase/missing.mp4?probe=1'),
        ]),
        PlayLine('好线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?media-ok=1'),
        ]),
      ],
    );
    var badCalls = 0;
    final provider = _ScriptedProvider(
      onResolve: (film, line, episode) async {
        if (line.name == '坏媒体线路') {
          badCalls++;
          // The first immediate failure triggers recovery; the candidate is
          // parsed successfully on the recovery attempt, then fails MediaProbe.
          if (badCalls == 1) throw const FormatException('初始线路解析失败');
        }
        return episode;
      },
    );
    final app = await _appWith(
      provider,
      film,
      savedPositionMs: 12000,
    );
    await _mount(tester, app, film);
    await _until(
      tester,
      () => find.text('已切换至 好线路，已保留集数和进度').evaluate().isNotEmpty,
      seconds: 35,
      reason: '媒体检查失败后没有切到下一线路',
    );
    await _click(
      tester,
      find.byKey(const ValueKey('recovery-details-toggle')),
    );
    expect(find.textContaining('坏媒体线路'), findsWidgets);
    expect(find.textContaining('媒体检查失败'), findsOneWidget);
    final player = tester
        .widget<Video>(find.byType(Video).first)
        .controller
        .player;
    await _until(
      tester,
      () =>
          player.state.playlist.medias.isNotEmpty &&
          player.state.playlist.medias.first.uri.contains('media-ok=1') &&
          player.state.position.inSeconds >= 11 &&
          player.state.playing,
      seconds: 15,
      reason: '跳到下一线路后没有实际续播',
    );
    expect(
      badCalls,
      lineProbeEnabled ? 3 : 2,
      reason: '相同失败候选不应重复请求；LINE_PROBE 恢复后仅后台复验一次',
    );
    debugPrint(
      'ACCEPT_MEDIA_CHECK_SKIP current=坏媒体线路 result=mediaCheck '
      'next=好线路 positionMs=${player.state.position.inMilliseconds}',
    );
    await _release(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('恢复期间下一集会取消旧任务且迟到结果不回写', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-switch-episode',
      title: '恢复中切集验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('当前线路', [
          Episode('第1集', 'opaque-old-episode-1'),
          Episode('第2集', '$_fixtureBase/bee.mp4?switch-episode=2'),
        ]),
        PlayLine('备用线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?switch-backup=1'),
          Episode('第2集', '$_fixtureBase/bee.mp4?switch-backup=2'),
        ]),
      ],
    );
    var oldResolveCalls = 0;
    final provider = _ScriptedProvider(
      onResolve: (film, line, episode) async {
        if (line.name == '当前线路' && episode.name == '第1集') {
          oldResolveCalls++;
          if (oldResolveCalls == 1) throw const FormatException('初始线路故障');
          await Future<void>.delayed(const Duration(seconds: 6));
          throw const FormatException('迟到的旧线路恢复');
        }
        return episode;
      },
    );
    final app = await _appWith(
      provider,
      film,
      savedPositionMs: 4000,
    );
    await _mount(tester, app, film);
    await _until(
      tester,
      () => find.text('正在恢复播放').evaluate().isNotEmpty,
      seconds: 5,
      reason: '没有进入恢复状态',
    );
    final player = tester
        .widget<Video>(find.byType(Video).first)
        .controller
        .player;
    await _showControls(tester);
    await _click(tester, find.byTooltip('全屏播放'));
    await _until(
      tester,
      () => find.byTooltip('退出全屏播放').evaluate().isNotEmpty,
      reason: '没有进入全屏',
    );
    await _showControls(tester);
    await _click(tester, find.byTooltip('下一集'));
    await _until(
      tester,
      () =>
          player.state.playlist.medias.isNotEmpty &&
          player.state.playlist.medias.first.uri.contains('switch-episode=2') &&
          player.state.position > const Duration(milliseconds: 500) &&
          player.state.playing,
      seconds: 20,
      reason: '恢复中下一集没有实际播放',
    );
    final beforeLate = player.state.position;
    await tester.pump(const Duration(seconds: 7));
    final afterLate = player.state.position;
    expect(
      player.state.playlist.medias.first.uri,
      contains('switch-episode=2'),
    );
    expect(afterLate, greaterThan(beforeLate));
    expect(find.text('已恢复播放'), findsNothing);
    expect(find.textContaining('switch-backup'), findsNothing);
    expect(oldResolveCalls, 2, reason: '取消后不应再次启动旧任务');
    debugPrint(
      'ACCEPT_SWITCH_DURING_RECOVERY oldTask=ignored episode=2 '
      'positionMs=${afterLate.inMilliseconds}',
    );
    await _release(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('恢复期间退出页面后迟到请求不触发异常', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-exit-during-recovery',
      title: '恢复中退出页面验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('迟到线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?exit-old=1'),
        ]),
      ],
    );
    var calls = 0;
    final provider = _ScriptedProvider(
      onResolve: (film, line, episode) async {
        calls++;
        if (calls == 1) throw const FormatException('初始线路故障');
        await Future<void>.delayed(const Duration(seconds: 6));
        throw const FormatException('迟到的恢复请求');
      },
    );
    final app = await _appWith(provider, film);
    await _mount(tester, app, film);
    await _until(
      tester,
      () => find.text('正在恢复播放').evaluate().isNotEmpty,
      seconds: 5,
      reason: '没有进入恢复状态',
    );
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(find.byType(MoviePage), findsNothing);
    expect(calls, 2);
    debugPrint('ACCEPT_EXIT_DURING_RECOVERY disposed=true lateExceptions=0');
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('恢复期间应用进入后台不启动额外恢复任务', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-background-during-recovery',
      title: '恢复中后台验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('慢线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?background-old=1'),
        ]),
      ],
    );
    var calls = 0;
    final provider = _ScriptedProvider(
      onResolve: (film, line, episode) async {
        calls++;
        if (calls == 1) throw const FormatException('初始线路故障');
        await Future<void>.delayed(const Duration(seconds: 6));
        throw const FormatException('后台中的线路故障');
      },
    );
    final app = await _appWith(provider, film);
    await _mount(tester, app, film);
    await _until(
      tester,
      () => find.text('正在恢复播放').evaluate().isNotEmpty,
      seconds: 5,
      reason: '没有进入恢复状态',
    );
    expect(calls, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    try {
      // Do not pump while paused: the live test binding stops scheduling
      // frames. Real elapsed time still lets the in-flight recovery finish.
      await Future<void>.delayed(const Duration(seconds: 7));
      expect(calls, 2, reason: '后台停留不应启动额外恢复请求');
      expect(find.byType(MoviePage), findsOneWidget);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }
    expect(find.text('已恢复播放'), findsNothing);
    expect(calls, 2);
    debugPrint(
      'ACCEPT_BACKGROUND_DURING_RECOVERY suspended=true extraAttempts=0',
    );
    await _release(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('恢复期间切换片源后旧任务不能提交候选', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-provider-change-during-recovery',
      title: '恢复中切源验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('旧片源线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?old-provider=1'),
        ]),
      ],
    );
    var oldCalls = 0;
    final oldProvider = _ScriptedProvider(
      onResolve: (film, line, episode) async {
        oldCalls++;
        if (oldCalls == 1) throw const FormatException('初始线路故障');
        await Future<void>.delayed(const Duration(seconds: 6));
        return episode;
      },
    );
    final app = await _appWith(oldProvider, film);
    await _mount(tester, app, film);
    await _until(
      tester,
      () => find.text('正在恢复播放').evaluate().isNotEmpty,
      seconds: 5,
      reason: '没有进入恢复状态',
    );
    expect(oldCalls, 2);
    final player = tester
        .widget<Video>(find.byType(Video).first)
        .controller
        .player;
    // Use the production switch path so AppState replaces and notifies with a
    // different provider object; assigning the field alone would not notify.
    await app.setPrimary(false);
    await tester.pump();
    await _until(
      tester,
      () => find.text('已取消恢复').evaluate().isNotEmpty,
      seconds: 5,
      reason: '切换片源没有取消旧恢复任务',
    );
    // The old provider's delayed resolve would succeed if its callback were
    // still allowed to commit. It must not open playback or change the UI.
    await tester.pump(const Duration(seconds: 7));
    expect(oldCalls, 2);
    expect(find.text('已恢复播放'), findsNothing);
    expect(find.text('已取消恢复'), findsOneWidget);
    expect(
      player.state.playlist.medias.where((m) => m.uri.contains('old-provider')),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
    debugPrint(
      'ACCEPT_PROVIDER_CHANGE_DURING_RECOVERY oldCalls=2 cancelled=true',
    );
    await _release(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('两条后台检查繁忙时故障恢复提示小于 2000 毫秒并重启新探测轮', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-probe-busy-recovery',
      title: '探测忙时恢复验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('当前线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?probe-main=1'),
        ]),
        PlayLine('备用A', [
          Episode('第1集', '$_fixtureBase/bee.mp4?probe-backup-a=1'),
        ]),
        PlayLine('备用B', [
          Episode('第1集', '$_fixtureBase/bee.mp4?probe-backup-b=1'),
        ]),
      ],
    );
    final provider = _BusyBackgroundProvider();
    final app = await _appWith(provider, film, savedPositionMs: 12000);
    await _mount(tester, app, film);
    final dynamic movie = tester.state(find.byType(MoviePage));
    final session = movie.lineProbe;
    // Wait until both background media resolutions are in flight.
    await _until(
      tester,
      () => provider.started.length == 2 && session.checking,
      seconds: 20,
      reason: '两条后台检查没有同时进入进行中',
    );
    expect(session.totalCount, 2);
    expect(session.checkedCount, 0);
    final player = tester
        .widget<Video>(find.byType(Video).first)
        .controller
        .player;
    await _until(
      tester,
      () => player.state.playing && player.state.position > Duration.zero,
      seconds: 15,
      reason: '主播放器没有开始播放',
    );
    DateTime? faultAt;
    void onHealth() {
      if (faultAt == null && movie.health.failure != null) {
        faultAt = DateTime.now();
        provider.recovering = true;
      }
    }
    movie.health.addListener(onHealth);
    addTearDown(() => movie.health.removeListener(onHealth));
    // Induce a real playback fault: decoder error plus a stalled position.
    player.platform!.errorController.add('decoder failure for acceptance');
    await player.pause();
    await _until(
      tester,
      () => faultAt != null,
      seconds: 25,
      reason: '主播放器故障没有触发恢复',
    );
    await _until(
      tester,
      () => find.text('正在恢复播放').evaluate().isNotEmpty,
      seconds: 5,
      reason: '没有显示恢复提示',
    );
    final promptMs = DateTime.now().difference(faultAt!).inMilliseconds;
    debugPrint(
      'ACCEPT_RECOVERY_PROMPT_BUSY backgroundChecks=2 visible_ms=$promptMs',
    );
    expect(promptMs, lessThan(2000));
    // Old background requests finish late; they must not affect recovery.
    for (final gate in provider.gates.values) {
      if (!gate.isCompleted) gate.complete(film.lines.first.episodes.first);
    }
    await _until(
      tester,
      () => find.text('已切换至 备用A，已保留集数和进度').evaluate().isNotEmpty,
      seconds: 30,
      reason: '没有恢复到备用A',
    );
    await _until(
      tester,
      () =>
          player.state.playlist.medias.isNotEmpty &&
          player.state.playlist.medias.first.uri.contains('probe-backup-a') &&
          player.state.position.inSeconds >= 11 &&
          player.state.playing,
      seconds: 20,
      reason: '恢复后的线路没有按原进度续播',
    );
    expect(session.currentLine, 1);
    expect(session.currentEpisode, 0);
    await _until(
      tester,
      () =>
          session.totalCount == 2 &&
          session.checkedCount == 2 &&
          !session.checking,
      seconds: 45,
      reason: '恢复后没有启动并完成新的探测轮',
    );
    expect(session.totalCount, 2);
    expect(session.checkedCount, 2);
    debugPrint(
      'ACCEPT_RECOVERY_PROBE_ROUND line=1 episode=0 total=${session.totalCount} '
      'checked=${session.checkedCount} backupAllowed=${session.allowLine(2)} '
      'positionMs=${player.state.position.inMilliseconds}',
    );
    await _release(tester);
  }, skip: !lineProbeEnabled, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('恢复失败或取消后迟到后台检查与旧请求不会重启扫描', (tester) async {
    MediaKit.ensureInitialized();
    final film = Film(
      id: 'accept-probe-busy-failure',
      title: '探测忙时失败验收',
      year: '2025',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('当前线路', [
          Episode('第1集', '$_fixtureBase/bee.mp4?probe-fail-main=1'),
        ]),
        PlayLine('备用A', [
          Episode('第1集', '$_fixtureBase/bee.mp4?probe-fail-a=1'),
        ]),
        PlayLine('备用B', [
          Episode('第1集', '$_fixtureBase/bee.mp4?probe-fail-b=1'),
        ]),
      ],
    );
    for (final cancelCase in [false, true]) {
      final provider = _BusyBackgroundProvider()
        ..recoverySucceeds = cancelCase
        ..holdRecovery = true;
      final app = await _appWith(provider, film, savedPositionMs: 12000);
      await _mount(tester, app, film);
      final dynamic movie = tester.state(find.byType(MoviePage));
      final session = movie.lineProbe;
      await _until(
        tester,
        () => provider.started.length == 2 && session.checking,
        seconds: 20,
        reason: '两条后台检查没有同时进入进行中',
      );
      final player = tester
          .widget<Video>(find.byType(Video).first)
          .controller
          .player;
      DateTime? faultAt;
      void onHealth() {
        if (faultAt == null && movie.health.failure != null) {
          faultAt = DateTime.now();
          provider.recovering = true;
        }
      }
      movie.health.addListener(onHealth);
      player.platform!.errorController.add('decoder failure for acceptance');
      await player.pause();
      await _until(
        tester,
        () => faultAt != null,
        seconds: 25,
        reason: '主播放器故障没有触发恢复',
      );
      await _until(
        tester,
        () => find.text('正在恢复播放').evaluate().isNotEmpty,
        seconds: 5,
        reason: '没有显示恢复提示',
      );
      final promptMs = DateTime.now().difference(faultAt!).inMilliseconds;
      debugPrint(
        'ACCEPT_RECOVERY_PROMPT_BUSY backgroundChecks=2 visible_ms=$promptMs '
        'cancel=$cancelCase',
      );
      expect(promptMs, lessThan(2000));
      if (cancelCase) {
        await _click(tester, find.byKey(const ValueKey('recovery-cancel')));
        await _until(
          tester,
          () => find.text('已取消恢复').evaluate().isNotEmpty,
          seconds: 10,
          reason: '没有取消恢复',
        );
      }
      if (!provider.recoveryGate.isCompleted) {
        provider.recoveryGate.complete(film.lines.first.episodes.first);
      }
      if (!cancelCase) {
        await _until(
          tester,
          () => find.text('恢复失败').evaluate().isNotEmpty,
          seconds: 30,
          reason: '恢复没有按预期失败',
        );
      }
      final callsAfterRecovery = provider.resolved.length;
      expect(session.totalCount, 0);
      expect(session.currentLine, -1);
      expect(session.checking, isFalse);
      // Late completion of the two old background requests must not write a
      // result or restart a background round.
      for (final gate in provider.gates.values) {
        if (!gate.isCompleted) gate.complete(film.lines.first.episodes.first);
      }
      await tester.pump(const Duration(seconds: 2));
      expect(provider.resolved.length, callsAfterRecovery);
      expect(session.totalCount, 0);
      expect(session.currentLine, -1);
      expect(session.checking, isFalse);
      debugPrint(
        'ACCEPT_NO_RESTART_AFTER_RECOVERY cancel=$cancelCase '
        'lateCalls=${provider.resolved.length} total=0',
      );
      await _release(tester);
    }
  }, skip: !lineProbeEnabled, timeout: const Timeout(Duration(minutes: 3)));
}
