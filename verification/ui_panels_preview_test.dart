// 一次性预览：渲染选集与播放源面板（全屏右侧面板与竖屏底部面板）。核对后即可删除。
// 用法：PREVIEW_TAG=panels flutter test --update-goldens verification/ui_panels_preview_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/playback_panels.dart';
import 'package:qingying/ui/theme.dart';

final film = Film(
  id: 'preview',
  title: '预览影片',
  lines: [
    PlayLine('线路一', [
      for (var i = 1; i <= 12; i++)
        Episode('第${i.toString().padLeft(2, '0')}集', '$i'),
    ]),
    PlayLine('线路二', [
      for (var i = 1; i <= 12; i++)
        Episode('第${i.toString().padLeft(2, '0')}集', 'b$i'),
    ]),
    PlayLine('线路三', [
      for (var i = 1; i <= 12; i++)
        Episode('第${i.toString().padLeft(2, '0')}集', 'c$i'),
    ]),
  ],
);

void main() {
  final tag = Platform.environment['PREVIEW_TAG'] ?? 'panels';

  setUpAll(() async {
    final bytes = await File(r'C:\Windows\Fonts\simhei.ttf').readAsBytes();
    await (FontLoader(
      'SimHei',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  Future<void> open(
    WidgetTester tester, {
    required bool fullscreen,
    required bool chooseSource,
    required Size size,
    required Brightness brightness,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = buildTheme(brightness);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'SimHei'),
        ),
        home: Scaffold(
          // 用有明暗变化的模拟画面检查抽屉透色，避免纯黑背景掩盖渐变。
          body: fullscreen
              ? const DecoratedBox(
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
                )
              : const ColoredBox(color: Colors.black, child: SizedBox.expand()),
        ),
      ),
    );
    showPlaybackPicker(
      context: tester.element(find.byType(Scaffold)),
      film: film,
      line: 0,
      episode: 2,
      fullscreen: fullscreen,
      chooseSource: chooseSource,
    );
    await tester.pumpAndSettle();
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('.fixtures/panels/$tag/$name.png'),
    );
  }

  testWidgets('全屏选集面板', (tester) async {
    await open(
      tester,
      fullscreen: true,
      chooseSource: false,
      size: const Size(800, 450),
      brightness: Brightness.dark,
    );
    await shoot(tester, 'episodes-fullscreen');
  });

  testWidgets('全屏播放源面板', (tester) async {
    await open(
      tester,
      fullscreen: true,
      chooseSource: true,
      size: const Size(800, 450),
      brightness: Brightness.dark,
    );
    await shoot(tester, 'sources-fullscreen');
  });

  testWidgets('竖屏选集底部面板', (tester) async {
    await open(
      tester,
      fullscreen: false,
      chooseSource: false,
      size: const Size(390, 844),
      brightness: Brightness.light,
    );
    await shoot(tester, 'episodes-portrait');
  });

  testWidgets('选集面板切到播放源', (tester) async {
    await open(
      tester,
      fullscreen: true,
      chooseSource: false,
      size: const Size(800, 450),
      brightness: Brightness.dark,
    );
    await tester.tap(find.byTooltip('切换播放源'));
    await tester.pumpAndSettle();
    await shoot(tester, 'switched-to-sources');
  });
}
