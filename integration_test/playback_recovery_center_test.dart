import 'dart:async';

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
  _ScriptedProvider provider,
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
    expect(oldResolveCalls, 2);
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
    expect(badCalls, 2, reason: '相同失败候选不应重复请求');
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
}
