import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/platform/video_quality.dart';
import 'package:qingying/ui/playback_panels.dart';

const film = Film(
  id: 'layout',
  title: '布局测试',
  lines: [
    PlayLine('线路一', [
      Episode('第一集', '1'),
      Episode('第二集', '2'),
      Episode('第三集', '3'),
    ]),
    PlayLine('线路二', [Episode('第一集', '4'), Episode('第二集', '5')]),
    PlayLine('空线路', []),
  ],
);

void main() {
  PlaybackSelection? selection;

  Future<void> open(
    WidgetTester tester, {
    bool fullscreen = true,
    bool light = false,
    bool chooseSource = false,
    int episode = 1,
    Size size = const Size(800, 450),
    double scale = 1,
  }) async {
    selection = null;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: light
            ? ThemeData.light(useMaterial3: true)
            : ThemeData.dark(useMaterial3: true),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  selection = await showPlaybackPicker(
                    context: context,
                    film: film,
                    line: 0,
                    episode: episode,
                    fullscreen: fullscreen,
                    chooseSource: chooseSource,
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('浅色应用中的全屏选集和换线面板均使用深色背景', (tester) async {
    for (final chooseSource in [true, false]) {
      await open(tester, chooseSource: chooseSource, light: true);
      expect(
        tester.getSize(find.byKey(const ValueKey('player-right-panel'))).width,
        360,
      );
      expect(
        Theme.of(tester.element(find.byType(ChoiceChip).first)).brightness,
        Brightness.dark,
      );
      expect(
        Theme.of(tester.element(find.byType(ChoiceChip).first)).chipTheme.side,
        BorderSide.none,
      );
      final material = tester.widget<Material>(
        find
            .descendant(
              of: find.byKey(const ValueKey('player-right-panel')),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(material.type, MaterialType.transparency);
      final decoration =
          tester
                  .widget<DecoratedBox>(
                    find.byKey(const ValueKey('player-panel-gradient')),
                  )
                  .decoration
              as BoxDecoration;
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.begin, Alignment.centerLeft);
      expect(gradient.end, Alignment.centerRight);
      expect(gradient.colors.first.a, lessThan(.25));
      expect(gradient.colors.last.a, inExclusiveRange(.8, 1));
      for (var i = 1; i < gradient.colors.length; i++) {
        expect(gradient.colors[i].a, greaterThan(gradient.colors[i - 1].a));
        expect(
          ThemeData.estimateBrightnessForColor(
            gradient.colors[i].withValues(alpha: 1),
          ),
          Brightness.dark,
        );
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('全屏播放源从右侧展开为独立竖向列表，换源返回续播选择', (tester) async {
    await open(tester, chooseSource: true);
    final panel = tester.getRect(
      find.byKey(const ValueKey('player-right-panel')),
    );
    expect(panel, const Rect.fromLTWH(440, 0, 360, 450));
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byKey(const ValueKey('player-episode-list')), findsNothing);
    final first = tester.getRect(find.byKey(const ValueKey('player-source-0')));
    final second = tester.getRect(
      find.byKey(const ValueKey('player-source-1')),
    );
    expect(first.left, closeTo(second.left, .01));
    expect(first.bottom, lessThan(second.top));
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('player-source-0')))
          .selected,
      isTrue,
    );
    expect(find.text('当前线路'), findsOneWidget);
    expect(find.text('备用线路'), findsOneWidget);
    expect(find.text('空线路'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('player-source-1')));
    await tester.pumpAndSettle();
    expect(selection, (1, 1, true));
    expect(find.byKey(const ValueKey('player-right-panel')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('当前线路置顶，移除同地址和缺集项，保留不同请求头与解析器', () {
    const sample = Film(
      id: 'a',
      title: '片名',
      lines: [
        PlayLine('重复', [Episode('第2集', 'shared')], {'siteId': '1'}),
        PlayLine('缺集', [Episode('第1集', 'other')]),
        PlayLine(
          '当前',
          [Episode('第1集', 'first'), Episode('第02集', 'shared')],
          {'siteId': '2'},
        ),
        PlayLine('备用', [Episode('EP2', 'different'), Episode('EP1', 'second')]),
        PlayLine(
          '请求头',
          [
            Episode('第2集', 'shared', {'Referer': 'other'}),
          ],
          {'siteId': '3'},
        ),
        PlayLine('解析一', [Episode('第2集', 'id')], {'parse_api': 'a'}),
        PlayLine('解析二', [Episode('第2集', 'id')], {'parse_api': 'b'}),
      ],
    );
    expect(playbackSources(sample, 2, 1), [
      (2, 1, true),
      (3, 0, true),
      (4, 0, true),
      (5, 0, true),
      (6, 0, true),
    ]);
  });

  testWidgets('只展示对应集数，当前集无备选时不显示备用分组', (tester) async {
    await open(
      tester,
      chooseSource: true,
      episode: 2,
      fullscreen: false,
      size: const Size(360, 720),
    );
    expect(find.text('线路一'), findsOneWidget);
    expect(find.text('线路二'), findsNothing);
    expect(find.text('备用线路'), findsNothing);
    expect(tester.getSize(find.byType(BottomSheet)).height, lessThan(360));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('选集单列排序不混入线路，倒序选择仍返回真实集索引', (tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('player-source-list')), findsNothing);
    final first = tester.getRect(
      find.byKey(const ValueKey('player-episode-0')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('player-episode-1')),
    );
    expect(first.left, closeTo(second.left, .01));
    expect(first.bottom, lessThan(second.top));
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('player-episode-1')))
          .selected,
      isTrue,
    );
    await tester.tap(find.byTooltip('正序'));
    await tester.pump();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('player-episode-2'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('player-episode-0'))).dy,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('player-episode-2')));
    await tester.pumpAndSettle();
    expect(selection, (0, 2, false));
    expect(tester.takeException(), isNull);
  });

  testWidgets('选集保留上一集功能，关闭面板不触发选择', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('上一集'));
    await tester.pumpAndSettle();
    expect(selection, (0, 0, false));
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await tester.tapAt(const Offset(100, 200));
    await tester.pumpAndSettle();
    expect(selection, isNull);
    expect(find.byKey(const ValueKey('player-right-panel')), findsNothing);
  });

  testWidgets('选集面板可切到播放源并切回', (tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('player-source-list')), findsNothing);
    await tester.tap(find.byTooltip('切换播放源'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-source-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-episode-list')), findsNothing);
    await tester.tap(find.byTooltip('切换选集'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-episode-list')), findsOneWidget);
    expect(selection, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('竖屏保留底部展开，窄屏大字的右侧面板不会溢出', (tester) async {
    await open(
      tester,
      fullscreen: false,
      chooseSource: true,
      size: const Size(360, 720),
      scale: 1.6,
    );
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('player-right-panel')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await open(tester, size: const Size(480, 270), scale: 1.6);
    final panel = tester.getRect(
      find.byKey(const ValueKey('player-right-panel')),
    );
    expect(panel.right, 480);
    expect(panel.height, 270);
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  final sampleQualities = [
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

  void expectDrawerChrome(WidgetTester tester) {
    final drawer = find.byKey(const ValueKey('fullscreen_side_drawer'));
    expect(drawer, findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('player-right-panel'))).width,
      360,
    );
    expect(
      Theme.of(tester.element(find.byTooltip('关闭面板'))).brightness,
      Brightness.dark,
    );
    final closeButton = tester.widget<IconButton>(
      find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '关闭面板'),
    );
    expect(closeButton.style?.side?.resolve({}), BorderSide.none);
    final decoration =
        tester
                .widget<DecoratedBox>(
                  find.byKey(const ValueKey('player-panel-gradient')),
                )
                .decoration
            as BoxDecoration;
    final gradient = decoration.gradient! as LinearGradient;
    expect(gradient.begin, Alignment.centerLeft);
    expect(gradient.end, Alignment.centerRight);
    expect(gradient.colors.first.a, lessThan(.25));
    expect(gradient.colors.last.a, inExclusiveRange(.8, 1));
    final cards = find.descendant(
      of: drawer,
      matching: find.byWidgetPredicate(
        (w) => w is Material && w.type != MaterialType.transparency,
      ),
    );
    expect(cards, findsWidgets);
    for (final widget in tester.widgetList<Material>(cards)) {
      final shape = widget.shape;
      if (shape is OutlinedBorder) {
        expect(shape.side, BorderSide.none);
      }
    }
  }

  testWidgets('全屏清晰度、画质、倍速均走右侧渐变透明无描边抽屉并可切换或关闭', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 450);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    HlsQualityOption? pickedQuality;
    var qualityPicked = false;
    VideoRenderProfile? pickedProfile;
    double? pickedSpeed;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(useMaterial3: true),
        home: Scaffold(
          body: Builder(
            builder: (context) => Row(
              children: [
                TextButton(
                  onPressed: () => showQualityPicker(
                    context: context,
                    options: sampleQualities,
                    mode: HlsQualityMode.fixed,
                    selected: sampleQualities[1],
                    fullscreen: true,
                    onSelected: (option) {
                      qualityPicked = true;
                      pickedQuality = option;
                    },
                  ),
                  child: const Text('打开清晰度'),
                ),
                TextButton(
                  onPressed: () => showRenderProfilePicker(
                    context: context,
                    current: VideoRenderProfile.highQuality,
                    availabilityOf: (profile) =>
                        profile == VideoRenderProfile.fsrUpscale
                        ? const VideoProfileAvailability(
                            available: false,
                            reason: '当前设备暂不支持 FSR',
                          )
                        : VideoProfileAvailability.ok,
                    fullscreen: true,
                    onSelected: (profile) => pickedProfile = profile,
                  ),
                  child: const Text('打开画质'),
                ),
                TextButton(
                  onPressed: () async {
                    pickedSpeed = await showPlaybackSpeedPicker(
                      context: context,
                      currentRate: 1.25,
                      fullscreen: true,
                    );
                  },
                  child: const Text('打开倍速'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // 1. 清晰度抽屉
    await tester.tap(find.text('打开清晰度'));
    await tester.pumpAndSettle();
    expectDrawerChrome(tester);
    expect(
      find.byKey(const ValueKey('fullscreen_quality_drawer')),
      findsOneWidget,
    );
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('1080p · 5.8 Mbps'), findsOneWidget);
    expect(find.text('720p · 2.4 Mbps'), findsOneWidget);
    expect(find.text('480p · 900 Kbps'), findsOneWidget);
    await tester.tap(find.text('1080p · 5.8 Mbps'));
    await tester.pumpAndSettle();
    expect(qualityPicked, isTrue);
    expect(pickedQuality?.shortLabel, '1080p');
    expect(find.byKey(const ValueKey('fullscreen_side_drawer')), findsNothing);

    // 2. 画质抽屉（含不可用档位提示）
    await tester.tap(find.text('打开画质'));
    await tester.pumpAndSettle();
    expectDrawerChrome(tester);
    expect(
      find.byKey(const ValueKey('fullscreen_render_profile_drawer')),
      findsOneWidget,
    );
    for (final profile in VideoRenderProfile.values) {
      expect(find.text(profile.label), findsOneWidget);
    }
    expect(find.text('当前设备暂不支持 FSR'), findsOneWidget);
    await tester.tap(find.text(VideoRenderProfile.fsrUpscale.label));
    await tester.pumpAndSettle();
    expect(pickedProfile, isNull);
    expect(
      find.byKey(const ValueKey('fullscreen_render_profile_drawer')),
      findsOneWidget,
    );
    await tester.tap(find.text(VideoRenderProfile.sharpenEnhanced.label));
    await tester.pumpAndSettle();
    expect(pickedProfile, VideoRenderProfile.sharpenEnhanced);
    expect(find.byKey(const ValueKey('fullscreen_side_drawer')), findsNothing);

    // 3. 倍速抽屉（8 档，点击左侧关闭 + 选择切换）
    await tester.tap(find.text('打开倍速'));
    await tester.pumpAndSettle();
    expectDrawerChrome(tester);
    expect(
      find.byKey(const ValueKey('fullscreen_speed_drawer')),
      findsOneWidget,
    );
    for (final rate in playbackRates) {
      expect(find.text('$rate×'), findsOneWidget);
    }
    await tester.tapAt(const Offset(100, 200));
    await tester.pumpAndSettle();
    expect(pickedSpeed, isNull);
    expect(find.byKey(const ValueKey('fullscreen_side_drawer')), findsNothing);

    await tester.tap(find.text('打开倍速'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2.0×'));
    await tester.pumpAndSettle();
    expect(pickedSpeed, 2.0);
    expect(find.byKey(const ValueKey('fullscreen_side_drawer')), findsNothing);
  });

  testWidgets('非全屏竖屏下清晰度、画质、倍速均保持底部弹窗形态', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    HlsQualityOption? pickedQuality;
    VideoRenderProfile? pickedProfile;
    double? pickedSpeed;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(useMaterial3: true),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => showQualityPicker(
                    context: context,
                    options: sampleQualities,
                    mode: HlsQualityMode.automatic,
                    selected: null,
                    fullscreen: false,
                    onSelected: (option) => pickedQuality = option,
                  ),
                  child: const Text('竖屏清晰度'),
                ),
                TextButton(
                  onPressed: () => showRenderProfilePicker(
                    context: context,
                    current: VideoRenderProfile.standard,
                    availabilityOf: (_) => VideoProfileAvailability.ok,
                    fullscreen: false,
                    onSelected: (profile) => pickedProfile = profile,
                  ),
                  child: const Text('竖屏画质'),
                ),
                TextButton(
                  onPressed: () async {
                    pickedSpeed = await showPlaybackSpeedPicker(
                      context: context,
                      currentRate: 1.0,
                      fullscreen: false,
                    );
                  },
                  child: const Text('竖屏倍速'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('竖屏清晰度'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('fullscreen_side_drawer')), findsNothing);
    await tester.tap(find.text('720p · 2.4 Mbps'));
    await tester.pumpAndSettle();
    expect(pickedQuality?.shortLabel, '720p');

    await tester.tap(find.text('竖屏画质'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('fullscreen_side_drawer')), findsNothing);
    await tester.tap(find.text(VideoRenderProfile.highQuality.label));
    await tester.pumpAndSettle();
    expect(pickedProfile, VideoRenderProfile.highQuality);

    await tester.tap(find.text('竖屏倍速'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('fullscreen_side_drawer')), findsNothing);
    await tester.tap(find.text('1.5×'));
    await tester.pumpAndSettle();
    expect(pickedSpeed, 1.5);
  });
}
