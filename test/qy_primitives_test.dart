import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/ui/qy_primitives.dart';
import 'package:qingying/ui/theme.dart';
import 'package:qingying/ui/player_controls.dart';

void main() {
  test('Zinc 语义色覆盖两种亮度，倍速档位共用', () {
    for (final b in Brightness.values) {
      final t = buildTheme(b).extension<QyTokens>()!;
      expect(ThemeData.estimateBrightnessForColor(t.background), b);
      for (final tone in QyTone.values) {
        final (bg, fg, border) = tone.colors(t);
        expect(bg, isNot(border));
        expect(
          ThemeData.estimateBrightnessForColor(bg),
          isNot(ThemeData.estimateBrightnessForColor(fg)),
        );
      }
    }
    expect(playbackRates, [.5, .75, 1, 1.25, 1.5, 1.75, 2, 3]);
  });
  testWidgets('双 Tab 切换内容，支持键盘焦点和触控', (tester) async {
    var index = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  QyTabs(
                    labels: const ['选集', '简介与演职员'],
                    index: index,
                    onChanged: (i) => setState(() => index = i),
                  ),
                  QyCard(child: QyBadge(index == 0 ? '第一集' : '主演')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(QyButton).first).height,
      greaterThanOrEqualTo(44),
    );
    await tester.tap(find.text('简介与演职员'));
    await tester.pumpAndSettle();
    expect(find.text('主演'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNotNull);
    final style = tester
        .widget<TextButton>(find.byType(TextButton).first)
        .style!;
    expect(style.side!.resolve({}), BorderSide.none);
    expect(style.side!.resolve({WidgetState.focused})!.width, 2);
    await tester.tap(find.text('选集'));
    await tester.pumpAndSettle();
    expect(find.text('第一集'), findsOneWidget);
  });
  testWidgets('浅色应用全屏弹窗使用深色主题和四像素滑轨', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => QyButton(
              onPressed: () => showQySheet<void>(
                context: context,
                fullscreen: true,
                builder: (_) =>
                    QySliderTheme(child: Slider(value: .5, onChanged: (_) {})),
              ),
              child: const Text('亮度'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('亮度'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(QySheetContainer), findsOneWidget);
    final c = tester.element(find.byType(Slider));
    expect(Theme.of(c).brightness, Brightness.dark);
    expect(QyTokens.of(c).card, QyTokens.dark.card);
    expect(SliderTheme.of(c).trackHeight, 4);
  });
}
