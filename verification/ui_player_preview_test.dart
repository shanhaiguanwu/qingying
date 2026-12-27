// 一次性预览：渲染播放控件（内嵌与全屏），用于核对播放界面设计。核对后即可删除。
// 用法：PREVIEW_TAG=player flutter test --update-goldens verification/ui_player_preview_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:qingying/platform/native_bridge.dart';
import 'package:qingying/platform/video_quality.dart';
import 'package:qingying/ui/playback_panels.dart';
import 'package:qingying/ui/player_controls.dart';
import 'package:qingying/ui/theme.dart';

class _FakePlayer implements Player {
  @override
  Future<void> setRate(double value) async {}
  @override
  final state = PlayerState(
    playing: true,
    position: const Duration(minutes: 5),
    duration: const Duration(minutes: 42),
    buffer: const Duration(minutes: 14),
  );
  @override
  final stream = _FakeStreams();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStreams implements PlayerStream {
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
  final tag = Platform.environment['PREVIEW_TAG'] ?? 'player';

  setUpAll(() async {
    final bytes = await File(r'C:\Windows\Fonts\simhei.ttf').readAsBytes();
    await (FontLoader(
      'SimHei',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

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
    WidgetTester tester, {
    required bool fullscreen,
    required Size size,
    bool locked = false,
    bool watching = false,
  }) async {
    final presentation = PlaybackPresentation();
    if (locked) presentation.lock(true);
    addTearDown(presentation.dispose);
    final theme = buildTheme(Brightness.dark);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'SimHei'),
        ),
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: RepaintBoundary(
            key: const ValueKey('preview'),
            child: Material(
              color: Colors.black,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: watching
                      ? const LinearGradient(
                          begin: Alignment.bottomLeft,
                          end: Alignment.topRight,
                          colors: [
                            Color(0xff10121b),
                            Color(0xff344962),
                            Color(0xffb6a799),
                            Color(0xff292b38),
                          ],
                          stops: [0, .32, .69, 1],
                        )
                      : null,
                ),
                child: PlayerControls(
                  player: _FakePlayer(),
                  presentation: presentation,
                  title: '清影播放布局 · 测试影片 第一集',
                  fullscreen: fullscreen,
                  onFullscreen: () {},
                  onChoose: () {},
                  onChooseSource: () {},
                  onChooseQuality: () {},
                  qualityLabel: '1080p',
                  onChooseRenderProfile: () {},
                  renderProfileLabel: '标准',
                  onMarkAd: () {},
                  onNext: () {},
                  onPictureInPicture: () {},
                  onSleep: () {},
                  onCast: () {},
                  onSkipSegments: () {},
                  onSeek: (_) {},
                  onPlaying: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    await expectLater(
      find.byKey(const ValueKey('preview')),
      matchesGoldenFile('.fixtures/player/$tag/$name.png'),
    );
  }

  Future<void> openDrawerScene(
    WidgetTester tester,
    void Function(BuildContext context) openDrawer,
  ) async {
    const size = Size(800, 450);
    final theme = buildTheme(Brightness.dark);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'SimHei'),
        ),
        home: const Scaffold(
          // 模拟明暗视频画面背景，便于验收右侧渐变透明抽屉的透底效果。
          body: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xff243042),
                  Color(0xff8196b0),
                  Color(0xff303949),
                ],
              ),
            ),
            child: SizedBox.expand(),
          ),
        ),
      ),
    );
    openDrawer(tester.element(find.byType(Scaffold)));
    await tester.pumpAndSettle();
  }

  Future<void> shootApp(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('.fixtures/player/$tag/$name.png'),
    );
  }

  testWidgets('全屏横屏', (tester) async {
    await show(tester, fullscreen: true, size: const Size(800, 450));
    await shoot(tester, 'fullscreen');
  });

  testWidgets('全屏正常观看', (tester) async {
    await show(
      tester,
      fullscreen: true,
      size: const Size(800, 450),
      watching: true,
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('player-progress')), findsNothing);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('fullscreen_mini_progress')),
          )
          .opacity,
      1,
    );
    await shoot(tester, 'fullscreen-watching');
  });

  testWidgets('桌面宽屏', (tester) async {
    await show(tester, fullscreen: true, size: const Size(1280, 720));
    await shoot(tester, 'desktop');
  });

  testWidgets('全屏锁定', (tester) async {
    await show(
      tester,
      fullscreen: true,
      size: const Size(800, 450),
      locked: true,
    );
    await shoot(tester, 'fullscreen-locked');
  });

  testWidgets('内嵌竖屏视频区', (tester) async {
    await show(tester, fullscreen: false, size: const Size(390, 219));
    await shoot(tester, 'inline');
  });

  testWidgets('全屏清晰度抽屉', (tester) async {
    final options = [
      HlsQualityOption(
        uri: Uri.parse('https://example.test/1080/index.m3u8'),
        width: 1920,
        height: 1080,
        bandwidth: 5800000,
      ),
      HlsQualityOption(
        uri: Uri.parse('https://example.test/720/index.m3u8'),
        width: 1280,
        height: 720,
        bandwidth: 2400000,
      ),
      HlsQualityOption(
        uri: Uri.parse('https://example.test/480/index.m3u8'),
        width: 854,
        height: 480,
        bandwidth: 900000,
      ),
    ];
    await openDrawerScene(
      tester,
      (context) => showQualityPicker(
        context: context,
        options: options,
        mode: HlsQualityMode.fixed,
        selected: options[1],
        fullscreen: true,
        onSelected: (_) {},
      ),
    );
    await shootApp(tester, 'quality-fullscreen');
  });

  testWidgets('全屏画质抽屉', (tester) async {
    await openDrawerScene(
      tester,
      (context) => showRenderProfilePicker(
        context: context,
        current: VideoRenderProfile.highQuality,
        availabilityOf: (profile) => profile == VideoRenderProfile.fsrUpscale
            ? const VideoProfileAvailability(
                available: false,
                reason: '当前设备暂不支持该实验画质档位',
              )
            : VideoProfileAvailability.ok,
        fullscreen: true,
        onSelected: (_) {},
      ),
    );
    await shootApp(tester, 'shader-fullscreen');
  });

  testWidgets('全屏倍速抽屉', (tester) async {
    await openDrawerScene(
      tester,
      (context) => showPlaybackSpeedPicker(
        context: context,
        currentRate: 1.5,
        fullscreen: true,
      ),
    );
    await shootApp(tester, 'speed-fullscreen');
  });
}
