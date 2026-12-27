import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:qingying/ui/movie_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:qingying/platform/native_bridge.dart';
import 'package:qingying/ui/player_controls.dart';

// A layout test must not start a native decoder or access media/network services.
class _LayoutPlayer implements Player {
  final rates = <double>[];

  _LayoutPlayer({PlayerState? state})
    : state =
          state ??
          PlayerState(
            playing: true,
            position: const Duration(minutes: 5),
            duration: const Duration(minutes: 42),
          );

  @override
  Future<void> setRate(double value) async => rates.add(value);

  @override
  PlayerState state;
  final volumes = <double>[];
  @override
  Future<void> setVolume(double value) async {
    volumes.add(value);
    state = PlayerState(volume: value);
  }

  @override
  final stream = _LayoutStreams();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LayoutStreams implements PlayerStream {
  @override
  Stream<Duration> get position => const Stream.empty();
  @override
  Stream<Duration> get buffer => const Stream.empty();
  @override
  Stream<Duration> get duration => const Stream.empty();
  @override
  Stream<bool> get playing => const Stream.empty();
  @override
  Stream<bool> get buffering => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final boundaryKey = GlobalKey();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          NativeBridge.channel,
          (_) async => {'brightness': .5, 'volume': .5},
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, null);
  });

  Future<void> show(
    WidgetTester tester,
    PlaybackPresentation presentation, {
    required bool fullscreen,
    Size size = const Size(800, 450),
    double scale = 1,
    VoidCallback? onFull,
    VoidCallback? onNext,
    ValueChanged<Duration>? onSeek,
    VoidCallback? onChooseQuality,
    VoidCallback? onChooseRenderProfile,
    String? qualityLabel,
    String? renderProfileLabel,
    bool switchingQuality = false,
    bool sleepActive = false,
    Player? player,
    Widget Function(Widget)? wrap,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controls = Material(
      color: Colors.black,
      child: PlayerControls(
        player: player ?? _LayoutPlayer(),
        presentation: presentation,
        title: '清影播放布局 · 测试影片 第一集',
        fullscreen: fullscreen,
        onFullscreen: onFull ?? () {},
        onChoose: () {},
        onChooseSource: () {},
        onNext: onNext ?? () {},
        onPictureInPicture: () {},
        onSleep: () {},
        sleepActive: sleepActive,
        onCast: () {},
        onSkipSegments: () {},
        onChooseQuality: onChooseQuality,
        onChooseRenderProfile: onChooseRenderProfile,
        qualityLabel: qualityLabel,
        renderProfileLabel: renderProfileLabel,
        switchingQuality: switchingQuality,
        onSeek: onSeek ?? (_) {},
        onPlaying: (_) {},
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(scale),
          ),
          child: RepaintBoundary(
            key: boundaryKey,
            child: wrap?.call(controls) ?? controls,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  final mini = find.byKey(const ValueKey('fullscreen_mini_progress'));
  double opacity(WidgetTester tester) =>
      tester.widget<AnimatedOpacity>(mini).opacity;
  testWidgets('全屏观看时底边通栏显示只读进度，点击底边唤起主控件', (tester) async {
    final presentation = PlaybackPresentation();
    await show(
      tester,
      presentation,
      fullscreen: true,
      player: _LayoutPlayer(
        state: PlayerState(
          position: const Duration(seconds: 25),
          buffer: const Duration(seconds: 70),
          duration: const Duration(seconds: 100),
        ),
      ),
    );
    expect(opacity(tester), 0);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(tester), 1);
    expect(find.byKey(const ValueKey('player-progress')), findsNothing);
    final rect = tester.getRect(mini);
    final surface = tester.getRect(
      find.byKey(const ValueKey('player-gesture-surface')),
    );
    expect(
      rect,
      Rect.fromLTWH(surface.left, surface.bottom - 2, surface.width, 2),
    );
    Color segmentColor(String key) {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return (box.decoration as BoxDecoration).color!;
    }

    expect(
      segmentColor('fullscreen_mini_track'),
      Colors.white.withValues(alpha: 0.12),
    );
    expect(
      segmentColor('fullscreen_mini_buffer'),
      Colors.white.withValues(alpha: 0.18),
    );
    expect(
      segmentColor('fullscreen_mini_played'),
      Colors.white.withValues(alpha: 0.45),
    );
    expect(
      tester.widget<AnimatedOpacity>(mini).duration,
      const Duration(milliseconds: 160),
    );
    for (final entry in {
      'fullscreen_mini_buffer': .7,
      'fullscreen_mini_played': .25,
    }.entries) {
      expect(
        tester
            .widget<FractionallySizedBox>(find.byKey(ValueKey(entry.key)))
            .widthFactor,
        entry.value,
      );
    }
    expect(mini.hitTestable(), findsNothing);
    await tester.tapAt(rect.center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(tester), 0);
    expect(find.byKey(const ValueKey('player-progress')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });
  testWidgets('内嵌播放器隐藏主控件后仍不显示底边进度', (tester) async {
    final presentation = PlaybackPresentation();
    await show(tester, presentation, fullscreen: false);
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const ValueKey('player-progress')), findsNothing);
    expect(mini, findsNothing);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  for (final full in [false, true]) {
    testWidgets('播放、缓冲和底轨在拖动前后同为 4px（全屏 $full）', (tester) async {
      final presentation = PlaybackPresentation();
      await show(
        tester,
        presentation,
        fullscreen: full,
        size: full ? const Size(800, 450) : const Size(390, 220),
        player: _LayoutPlayer(
          state: PlayerState(
            position: const Duration(seconds: 20),
            buffer: const Duration(seconds: 70),
            duration: const Duration(seconds: 100),
          ),
        ),
      );
      final slider = find.byKey(const ValueKey('player-progress'));
      final rect = tester.getRect(slider);
      expect(rect.height, greaterThanOrEqualTo(44));
      Future<void> checkTracks() async {
        expect(
          tester.getSize(find.byKey(const ValueKey('player-buffer'))).height,
          4,
        );
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundaryKey),
        );
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          } finally {
            image.dispose();
          }
        });
        // 黑色画布上沿纵向取样，核对实际绘制的高度和三段的亮度。
        final levels = <int>[];
        for (final fraction in [.1, .55, .85]) {
          final x = (rect.left + rect.width * fraction).floor();
          final column = [
            for (var y = rect.top.ceil(); y < rect.bottom.floor(); y++)
              bytes!.getUint8((y * boundary.size.width.round() + x) * 4),
          ];
          expect(column.where((v) => v > 0), hasLength(4));
          levels.add(column.reduce((a, b) => a > b ? a : b));
        }
        expect(levels[0], greaterThan(levels[1]));
        expect(levels[1], greaterThan(levels[2]));
      }

      await checkTracks();
      final drag = await tester.startGesture(
        Offset(rect.left + rect.width * .2, rect.center.dy),
      );
      await drag.moveBy(Offset(rect.width * .2, 0));
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, greaterThan(20000));
      await checkTracks();
      await drag.up();
      await tester.pump(const Duration(milliseconds: 350));
      await checkTracks();
      await tester.pumpWidget(const SizedBox());
      presentation.dispose();
    });
  }

  testWidgets('宽屏提示留在侧栏，进度条和全屏按钮仍可操作', (tester) async {
    final presentation = PlaybackPresentation();
    final notices = PlaybackNotices();
    var entered = false;
    await show(
      tester,
      presentation,
      fullscreen: false,
      size: const Size(1280, 720),
      onFull: () => entered = true,
      wrap: (controls) => Scaffold(
        body: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 48, bottom: 36),
                child: controls,
              ),
            ),
            notices.sidebar(const SizedBox.expand()),
          ],
        ),
      ),
    );
    final surface = find.byKey(const ValueKey('player-gesture-surface'));
    const text = '已切换为 720p · 测试';
    notices.show(tester.element(surface), text, fullscreen: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text(text), findsOneWidget);
    final snack = tester.getRect(find.byType(SnackBar));
    expect(snack.left, greaterThanOrEqualTo(tester.getRect(surface).right));
    expect(
      find.byKey(const ValueKey('player-progress')).hitTestable(),
      findsOneWidget,
    );
    final full = find.byTooltip('全屏播放');
    expect(full.hitTestable(), findsOneWidget);
    await tester.tap(full);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text(text), findsOneWidget);
    expect(entered, isTrue);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });
  testWidgets('浅色应用全屏恢复入口和片头尾弹窗使用深色配色', (tester) async {
    final intro = TextEditingController(), outro = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: Column(
            children: [
              PlaybackRecoverySummary(
                fullscreen: true,
                lineName: '测试',
                onPressed: () {},
              ),
              Expanded(
                child: SkipSegmentsDialog(
                  fullscreen: true,
                  intro: intro,
                  outro: outro,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final summary = find.byKey(const ValueKey('recovery-summary'));
    expect(Theme.of(tester.element(summary)).brightness, Brightness.dark);
    final style = tester.widget<TextButton>(summary).style!;
    expect(style.backgroundColor!.resolve({}), const Color(0xc209090b));
    expect(style.foregroundColor!.resolve({}), Colors.white);
    expect(style.side!.resolve({}), BorderSide.none);
    final cancel = find.widgetWithText(TextButton, '取消');
    final theme = Theme.of(tester.element(cancel));
    expect(theme.brightness, Brightness.dark);
    expect(
      tester.widget<TextButton>(cancel).style!.backgroundColor!.resolve({}),
      theme.colorScheme.onSurface.withValues(alpha: .06),
    );
    await tester.pumpWidget(const SizedBox());
    intro.dispose();
    outro.dispose();
  });
  if (Platform.isWindows) {
    testWidgets('桌面 M 静音并恢复原音量，锁定阻止快捷键', (tester) async {
      final presentation = PlaybackPresentation();
      final player = _LayoutPlayer(state: PlayerState(volume: 36));
      await show(tester, presentation, fullscreen: true, player: player);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      expect(player.volumes, [0, 36]);
      presentation.lock(true);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      expect(player.volumes, [0, 36]);
      await tester.pumpWidget(const SizedBox());
      presentation.dispose();
    });
  }
  testWidgets('非全屏只显示底部播放、进度和全屏入口', (tester) async {
    final presentation = PlaybackPresentation();
    var entered = false;
    await show(
      tester,
      presentation,
      fullscreen: false,
      size: const Size(360, 203),
      onFull: () => entered = true,
    );
    expect(find.byKey(const ValueKey('player-top-bar')), findsNothing);
    expect(find.byTooltip('下一集'), findsNothing);
    expect(find.byTooltip('画面比例'), findsNothing);
    expect(find.byTooltip('锁定触控'), findsNothing);
    final play = tester.getCenter(find.byTooltip('暂停播放'));
    final progress = tester.getCenter(
      find.byKey(const ValueKey('player-progress')),
    );
    final full = tester.getCenter(find.byTooltip('全屏播放'));
    final track = tester.getRect(find.byKey(const ValueKey('player-progress')));
    expect(track.left - tester.getRect(find.text('05:00')).right, 8);
    expect(tester.getRect(find.text('42:00')).left - track.right, 8);
    expect(play.dx, lessThan(progress.dx));
    expect(progress.dx, lessThan(full.dx));
    expect((play.dy - full.dy).abs(), lessThan(2));
    expect(play.dy, greaterThan(160));
    await tester.tap(find.byTooltip('全屏播放'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(entered, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  for (final full in [true, false]) {
    testWidgets('播放控制按钮无描边并保留触控区域与交互反馈（全屏 $full）', (tester) async {
      final presentation = PlaybackPresentation();
      await show(
        tester,
        presentation,
        fullscreen: full,
        onChooseQuality: () {},
        onChooseRenderProfile: () {},
      );
      void checkButtons() {
        final buttons = find.byWidgetPredicate(
          (w) => w is IconButton || w is TextButton,
        );
        expect(
          buttons,
          findsNWidgets(
            presentation.locked
                ? 1
                : full
                ? 14
                : 3,
          ),
        );
        for (final element in buttons.evaluate()) {
          final button = element.widget;
          final style = (button is IconButton
              ? button.style
              : (button as TextButton).style)!;
          final size = element.size!;
          expect(
            size.width,
            greaterThanOrEqualTo(44),
            reason: button.toStringShort(),
          );
          expect(
            size.height,
            greaterThanOrEqualTo(44),
            reason: button.toStringShort(),
          );
          expect(style.side!.resolve({}), BorderSide.none);
          final lock =
              button is IconButton && ['锁定触控', '解锁触控'].contains(button.tooltip);
          expect(
            style.backgroundColor!.resolve({}),
            lock ? const Color(0x8009090b) : Colors.transparent,
          );
          for (final state in [WidgetState.hovered, WidgetState.pressed]) {
            final color = style.overlayColor!.resolve({state})!;
            expect(color.a, inExclusiveRange(0, .3));
            expect(color.withValues(alpha: 1), Colors.white);
          }
        }
      }

      checkButtons();
      if (full) {
        final target = find.byTooltip('画面比例');
        final size = tester.getSize(target);
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
        final container = tester.widget<Container>(
          find.descendant(of: target, matching: find.byType(Container)).first,
        );
        final decoration = container.decoration! as BoxDecoration;
        expect(decoration.border, isNull);
        expect(decoration.color, Colors.transparent);
        await tester.tap(find.byTooltip('锁定触控'));
        await tester.pump(const Duration(milliseconds: 350));
        checkButtons();
      }
      await tester.pumpWidget(const SizedBox());
      presentation.dispose();
    });
  }
  testWidgets('定时开启与非默认比例使用无描边高亮', (tester) async {
    final presentation = PlaybackPresentation()..layout(VideoFitMode.wide);
    await show(tester, presentation, fullscreen: true, sleepActive: true);
    final timer = tester.widget<IconButton>(
      find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '定时停止'),
    );
    expect(timer.style!.side!.resolve({}), BorderSide.none);
    expect(
      timer.style!.backgroundColor!.resolve({}),
      isNot(Colors.transparent),
    );
    final fit = tester.widget<PopupMenuButton<VideoFitMode>>(
      find.byType(PopupMenuButton<VideoFitMode>),
    );
    final decoration = (fit.child! as Container).decoration! as BoxDecoration;
    expect(decoration.border, isNull);
    expect(decoration.color, isNot(Colors.transparent));
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  for (final size in const [Size(800, 450), Size(1280, 720)]) {
    testWidgets('全屏轨道靠近按钮，拖动热区与下一集互不干扰 $size', (tester) async {
      final presentation = PlaybackPresentation();
      var next = 0;
      final seeks = <Duration>[];
      await show(
        tester,
        presentation,
        fullscreen: true,
        size: size,
        onNext: () => next++,
        onSeek: seeks.add,
        player: _LayoutPlayer(
          state: PlayerState(
            duration: const Duration(minutes: 42),
            buffer: const Duration(minutes: 14),
          ),
        ),
      );
      final slider = tester.getRect(
        find.byKey(const ValueKey('player-progress')),
      );
      final track = tester.getRect(find.byKey(const ValueKey('player-buffer')));
      final actions = tester.getRect(
        find.byKey(const ValueKey('player-full-actions')),
      );
      final button = tester.getRect(find.byTooltip('下一集'));
      expect(slider.height, 44);
      expect(slider.bottom, lessThanOrEqualTo(actions.top));
      expect(track.height, 4);
      expect(button.top - track.bottom, inInclusiveRange(8, 12));
      expect(
        tester.getCenter(find.text('42:00')).dy,
        closeTo(track.center.dy, 1),
      );
      // 用相同横坐标点击轨道与相邻按钮，避开时间文字。
      final x = slider
          .intersect(
            Rect.fromLTRB(button.left, slider.top, button.right, slider.bottom),
          )
          .center
          .dx;
      expect(x, inInclusiveRange(slider.left, slider.right));
      await tester.tapAt(Offset(x, track.center.dy));
      await tester.pump(const Duration(milliseconds: 350));
      expect(seeks, hasLength(1));
      expect(next, 0);
      await tester.tapAt(Offset(x, button.top + 6));
      await tester.pump(const Duration(milliseconds: 350));
      expect(next, 1);
      expect(seeks, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      presentation.dispose();
    });
  }

  testWidgets('全屏顶部工具、左侧锁按钮和底部操作排列与证据一致', (tester) async {
    final presentation = PlaybackPresentation();
    var next = 0;
    await show(tester, presentation, fullscreen: true, onNext: () => next++);
    final top = tester.getRect(find.byKey(const ValueKey('player-top-bar')));
    final lock = tester.getCenter(find.byTooltip('锁定触控'));
    final progress = tester.getRect(
      find.byKey(const ValueKey('player-progress')),
    );
    final progressRow = tester.getRect(
      find.byKey(const ValueKey('player-full-progress-row')),
    );
    final actionRow = tester.getRect(
      find.byKey(const ValueKey('player-full-actions')),
    );
    expect(progressRow.bottom, actionRow.top);
    final currentTime = tester.getRect(find.text('05:00'));
    final totalTime = tester.getRect(find.text('42:00'));
    expect(currentTime.left - progressRow.left, closeTo(16, .01));
    expect(progress.left - currentTime.right, closeTo(16, .01));
    expect(totalTime.left - progress.right, closeTo(16, .01));
    expect(progressRow.right - totalTime.right, closeTo(12, .01));
    expect(top.bottom, lessThan(80));
    expect(lock.dx, lessThan(60));
    expect(lock.dy, closeTo(225, 1));
    final tools = ['小窗播放', '定时停止', '画面比例', '投屏'];
    expect(tester.getSize(find.byTooltip('画面比例')), const Size(44, 44));
    for (var i = 0; i < tools.length; i++) {
      final center = tester.getCenter(find.byTooltip(tools[i]));
      expect(center.dy, lessThan(80));
      if (i > 0) {
        expect(
          center.dx,
          greaterThan(tester.getCenter(find.byTooltip(tools[i - 1])).dx),
        );
      }
    }
    expect(find.textContaining('弹幕'), findsNothing);
    expect(find.textContaining('说点什么'), findsNothing);
    final actions = [
      find.byTooltip('暂停播放'),
      find.byTooltip('下一集'),
      find.byTooltip('跳过片头片尾'),
      find.byTooltip('播放器倍速'),
      find.byTooltip('切换播放源'),
      find.byTooltip('选集'),
    ];
    for (var i = 0; i < actions.length; i++) {
      final center = tester.getCenter(actions[i]);
      expect(center.dy, greaterThan(progress.bottom));
      if (i > 0) {
        expect(center.dx, greaterThan(tester.getCenter(actions[i - 1]).dx));
      }
    }
    expect(find.byTooltip('暂停播放'), findsOneWidget);
    await tester.tap(find.byTooltip('下一集'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(next, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  testWidgets('长按提示在顶部居中且使用轻透明背景，松手恢复选定倍速', (tester) async {
    final presentation = PlaybackPresentation()..speed(1.5);
    final player = _LayoutPlayer();
    await show(tester, presentation, fullscreen: true, player: player);
    final gesture = await tester.startGesture(const Offset(350, 210));
    await tester.pump(const Duration(milliseconds: 800));
    final hint = tester.getRect(find.byKey(const ValueKey('player-hold-hint')));
    expect(hint.center.dx, closeTo(400, .01));
    expect(hint.top, closeTo(64, .01));
    expect(hint.bottom, lessThan(450 / 2));
    final decoration =
        tester
                .widget<DecoratedBox>(
                  find.byKey(const ValueKey('player-hold-hint')),
                )
                .decoration
            as BoxDecoration;
    expect(decoration.color!.a, lessThanOrEqualTo(.27));
    expect(find.text('3x快进中'), findsOneWidget);
    expect(find.byKey(const ValueKey('player-top-bar')), findsNothing);
    expect(player.rates.last, 3);
    await gesture.up();
    await tester.pump();
    expect(find.byKey(const ValueKey('player-hold-hint')), findsNothing);
    expect(player.rates.last, 1.5);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  testWidgets('锁定仅保留左侧解锁入口，隐藏后点击画面可唤出', (tester) async {
    final presentation = PlaybackPresentation();
    await show(tester, presentation, fullscreen: true);
    await tester.tap(find.byTooltip('锁定触控'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('player-top-bar')), findsNothing);
    expect(find.byKey(const ValueKey('player-full-bottom-bar')), findsNothing);
    expect(find.byTooltip('解锁触控'), findsOneWidget);
    expect(opacity(tester), 1);
    await tester.pump(const Duration(seconds: 5));
    expect(find.byTooltip('解锁触控'), findsNothing);
    expect(opacity(tester), 1);
    await tester.tapAt(const Offset(600, 200));
    await tester.pump();
    await tester.tap(find.byTooltip('解锁触控'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(presentation.locked, isFalse);
    expect(opacity(tester), 0);
    expect(
      find.byKey(const ValueKey('player-full-bottom-bar')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  testWidgets('窄横屏大字体无溢出且可以滚动到选集', (tester) async {
    final presentation = PlaybackPresentation();
    await show(
      tester,
      presentation,
      fullscreen: true,
      size: const Size(480, 270),
      scale: 1.6,
    );
    expect(tester.takeException(), isNull);
    final scroll = find.descendant(
      of: find.byKey(const ValueKey('player-full-bottom-bar')),
      matching: find.byType(SingleChildScrollView),
    );
    await tester.drag(scroll, const Offset(-650, 0));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byTooltip('选集').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  testWidgets('时长未知时不画缓冲段', (tester) async {
    final presentation = PlaybackPresentation();
    await show(
      tester,
      presentation,
      fullscreen: true,
      player: _LayoutPlayer(
        state: PlayerState(
          playing: true,
          position: Duration.zero,
          duration: Duration.zero,
          buffer: const Duration(minutes: 3),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('player-buffer')), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    expect(mini, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  testWidgets('普通页单清晰度提示、切换禁用与失败后重试', (tester) async {
    final actions = <String>[];
    Future<void> open({bool multiple = true, bool switching = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PopupMenuButton<String>(
              tooltip: '播放设置',
              onSelected: actions.add,
              itemBuilder: (_) => qualityMenuItems(
                multiple: multiple,
                switching: switching,
                qualityLabel: '自动',
                profileLabel: '高质量缩放',
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('播放设置'));
      await tester.pumpAndSettle();
    }

    await open(multiple: false);
    expect(find.text('当前片源只有一个清晰度'), findsOneWidget);
    await tester.tap(find.text('清晰度（自动）'));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
    await tester.tap(find.text('画质（高质量缩放）'));
    await tester.pumpAndSettle();
    await open(switching: true);
    expect(find.text('正在切换清晰度…'), findsOneWidget);
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();
    await open();
    await tester.tap(find.text('清晰度（自动）'));
    await tester.pumpAndSettle();
    expect(actions, ['renderProfile', 'quality']);
  });

  testWidgets('全屏清晰度与画质入口在切换中禁用且锁定时隐藏', (tester) async {
    final presentation = PlaybackPresentation();
    var qualityTaps = 0;
    var renderTaps = 0;
    await show(
      tester,
      presentation,
      fullscreen: true,
      onChooseQuality: () => qualityTaps++,
      onChooseRenderProfile: () => renderTaps++,
      qualityLabel: '720p',
      renderProfileLabel: '高质量',
    );
    expect(find.text('720p'), findsOneWidget);
    expect(find.text('高质量'), findsOneWidget);
    await tester.tap(find.byTooltip('清晰度'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byTooltip('画质'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(qualityTaps, 1);
    expect(renderTaps, 1);

    await show(
      tester,
      presentation,
      fullscreen: true,
      onChooseQuality: () => qualityTaps++,
      onChooseRenderProfile: () => renderTaps++,
      qualityLabel: '720p',
      renderProfileLabel: '高质量',
      switchingQuality: true,
    );
    expect(find.text('切换中'), findsOneWidget);
    final qualityButton = tester.widget<TextButton>(
      find.ancestor(
        of: find.byTooltip('清晰度'),
        matching: find.byType(TextButton),
      ),
    );
    final renderButton = tester.widget<TextButton>(
      find.ancestor(
        of: find.byTooltip('画质'),
        matching: find.byType(TextButton),
      ),
    );
    expect(qualityButton.onPressed, isNull);
    expect(renderButton.onPressed, isNull);
    expect(qualityTaps, 1);
    expect(renderTaps, 1);

    await tester.tap(find.byTooltip('锁定触控'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byTooltip('清晰度'), findsNothing);
    expect(find.byTooltip('画质'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });

  testWidgets('全屏点击倍速打开右侧渐变透明抽屉并无描边切换倍速', (tester) async {
    final presentation = PlaybackPresentation();
    final player = _LayoutPlayer();
    await show(tester, presentation, fullscreen: true, player: player);
    await tester.tap(find.byTooltip('播放器倍速'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    final drawer = find.byKey(const ValueKey('fullscreen_side_drawer'));
    expect(drawer, findsOneWidget);
    expect(
      find.byKey(const ValueKey('fullscreen_speed_drawer')),
      findsOneWidget,
    );
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.getSize(drawer).width, 360);
    for (final rate in playbackRates) {
      expect(
        find.descendant(of: drawer, matching: find.text('$rate×')),
        findsOneWidget,
      );
    }
    await tester.tap(find.descendant(of: drawer, matching: find.text('1.5×')));
    await tester.pumpAndSettle();
    expect(presentation.rate, 1.5);
    expect(player.rates.last, 1.5);
    expect(drawer, findsNothing);
    final speedBtn = tester.widget<TextButton>(
      find.ancestor(
        of: find.byTooltip('播放器倍速'),
        matching: find.byType(TextButton),
      ),
    );
    expect(speedBtn.style!.side!.resolve({}), BorderSide.none);
    expect(
      speedBtn.style!.backgroundColor!.resolve({}),
      isNot(Colors.transparent),
    );
    await tester.pumpWidget(const SizedBox());
    presentation.dispose();
  });
}
