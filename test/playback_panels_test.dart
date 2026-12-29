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


class _CountingUpdates extends ChangeNotifier {
  int listeners = 0;
  void notify() => notifyListeners();

  @override
  void addListener(VoidCallback listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (listeners > 0) listeners--;
    super.removeListener(listener);
  }
}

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


  testWidgets('常开面板双路由：U03 单次订阅原地刷新与滚动保持，U04 失效项不关闭，U08 append-only 补源可选原集', (tester) async {
    for (final fullscreen in [true, false]) {
      final size = fullscreen ? const Size(800, 450) : const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      Film buildFilm({int backups = 10}) => Film(
        id: 'u03-film',
        title: '动态面板',
        lines: [
          const PlayLine('当前线路', [
            Episode('第1集', 'c-0'),
            Episode('第2集', 'c-1'),
          ]),
          for (var i = 1; i <= backups; i++)
            PlayLine(
              '备用$i',
              [Episode('第1集', 'u-$i-0'), Episode('第2集', 'u-$i-1')],
              {'code': 'L$i'},
            ),
        ],
      );

      var snapshotFilm = buildFilm();
      final allowed = <int>{for (var i = 0; i <= 10; i++) i};
      final blockedClick = <int>{};
      final updates = _CountingUpdates();
      String? status = '正在检查播放线路…（0/10）';
      var retryA = 0, retryB = 0;
      VoidCallback? onRetry = () => retryA++;
      PlaybackSelection? picked;

      Future<void> openPanel() async {
        picked = null;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () async {
                      picked = await showPlaybackPicker(
                        context: context,
                        film: snapshotFilm,
                        line: 0,
                        episode: 1,
                        fullscreen: fullscreen,
                        chooseSource: true,
                        allowLine: (lineIndex) => allowed.contains(lineIndex),
                        updates: updates,
                        statusText: status,
                        onRetry: onRetry,
                        readSnapshot: () => PlaybackPickerSnapshot(
                          film: snapshotFilm,
                          line: 0,
                          episode: 1,
                          statusText: status,
                          onRetry: onRetry,
                        ),
                        validateSelection: (selection, snapshot) =>
                            allowed.contains(selection.$1) &&
                            !blockedClick.contains(selection.$1) &&
                            snapshot.film.id == snapshotFilm.id,
                      );
                    },
                    child: const Text('打开面板'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开面板'));
        await tester.pumpAndSettle();
      }

      await openPanel();
      // Production path subscribes exactly once while the panel stays open.
      expect(updates.listeners, 1, reason: 'fullscreen=$fullscreen');
      expect(find.byKey(const ValueKey('player-source-list')), findsOneWidget);
      if (!fullscreen) {
        expect(find.byType(BottomSheet), findsOneWidget);
      } else {
        expect(
          tester
              .getSize(find.byKey(const ValueKey('player-right-panel')))
              .width,
          360,
        );
      }
      // Order: current line first, backups in original index order; current
      // chip remains selected after updates.
      final row0 = tester.getRect(
        find.byKey(const ValueKey('player-source-0')),
      );
      final row1 = tester.getRect(
        find.byKey(const ValueKey('player-source-1')),
      );
      expect(row0.top, lessThan(row1.top));
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('player-source-0')))
            .selected,
        isTrue,
      );

      // Footer status and retry callback update in place while scrolled.
      await tester.dragUntilVisible(
        find.text(status),
        find.byKey(const ValueKey('player-source-list')),
        const Offset(0, -180),
      );
      await tester.pump();
      final scrollable = find.descendant(
        of: find.byKey(const ValueKey('player-source-list')),
        matching: find.byType(Scrollable),
      );
      final pixelsBefore = tester
          .state<ScrollableState>(scrollable.first)
          .position
          .pixels;
      expect(pixelsBefore, greaterThan(0));
      status = '正在检查播放线路…（4/10）';
      onRetry = () => retryB++;
      updates.notify();
      await tester.pump();
      expect(find.text('正在检查播放线路…（0/10）'), findsNothing);
      expect(find.text('正在检查播放线路…（4/10）'), findsOneWidget);
      expect(
        tester.state<ScrollableState>(scrollable.first).position.pixels,
        pixelsBefore,
        reason: 'same list state and scroll offset across updates',
      );
      await tester.tap(find.text('重新检测'));
      await tester.pump();
      expect(retryA, 0);
      expect(retryB, 1);
      // Scroll back to the top; the same list state still holds the selection.
      tester
          .state<ScrollableState>(scrollable.first)
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('player-source-0')))
            .selected,
        isTrue,
        reason: 'current selection stays selected',
      );

      // U04: an invalid row disappears on allowLine change while the row key
      // still maps to its original line index; clicking a stale/invalid row
      // does not close the panel or call back.
      allowed.remove(1);
      updates.notify();
      await tester.pump();
      expect(find.byKey(const ValueKey('player-source-1')), findsNothing);
      expect(find.byKey(const ValueKey('player-source-2')), findsOneWidget);
      expect(find.text('备用2'), findsOneWidget);
      blockedClick.add(2);
      // Keyboard activation path uses the same onSelected callback as taps.
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('player-source-2')))
          .onSelected!(true);
      await tester.pumpAndSettle();
      expect(picked, isNull);
      expect(find.byKey(const ValueKey('player-source-list')), findsOneWidget);

      // U08: append-only supplement replaces the Film object with the same
      // context; the new unique candidate appears at its original index and
      // selecting it resolves to the matched episode of the current line.
      snapshotFilm = buildFilm(backups: 10);
      snapshotFilm = Film(
        id: snapshotFilm.id,
        title: snapshotFilm.title,
        lines: [
          ...snapshotFilm.lines,
          const PlayLine(
            '补源线路',
            [Episode('特辑', 'p-0'), Episode('第2集', 'p-1')],
            {'code': 'P'},
          ),
        ],
      );
      allowed.add(11);
      updates.notify();
      await tester.pump();
      await tester.dragUntilVisible(
        find.text('补源线路'),
        find.byKey(const ValueKey('player-source-list')),
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-source-11')), findsOneWidget);
      expect(find.text('补源线路'), findsOneWidget);
      blockedClick.remove(2);
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('player-source-11')))
          .onSelected!(true);
      await tester.pumpAndSettle();
      expect(picked, (11, 1, true));
      expect(find.byKey(const ValueKey('player-source-list')), findsNothing);
      expect(updates.listeners, 0);

      // Reopen and verify a valid current-line row keeps the original episode.
      status = null;
      onRetry = null;
      await openPanel();
      expect(updates.listeners, 1);
      expect(find.text('重新检测'), findsNothing);
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('player-source-0')))
          .onSelected!(true);
      await tester.pumpAndSettle();
      expect(picked, (0, 1, true));
      await tester.pumpWidget(const SizedBox());
      updates.dispose();
    }
  });


  test('稳定身份映射：重排、集序变化、移除与过期都不按旧索引误选', () {
    const oldFilm = Film(
      id: 'f',
      title: '稳定身份',
      lines: [
        PlayLine('当前', [Episode('第1集', 'c0'), Episode('第2集', 'c1')]),
        PlayLine(
          'A',
          [Episode('第1集', 'a0'), Episode('第2集', 'a1')],
          {'code': 'A'},
        ),
        PlayLine(
          'B',
          [Episode('第1集', 'b0'), Episode('第2集', 'b1')],
          {'code': 'B'},
        ),
      ],
    );
    const latest = Film(
      id: 'f',
      title: '稳定身份',
      lines: [
        PlayLine('当前', [Episode('第1集', 'c0'), Episode('第2集', 'c1')]),
        PlayLine(
          'B',
          [Episode('第2集', 'b1'), Episode('第1集', 'b0')],
          {'code': 'B'},
        ),
      ],
    );
    const snapshot = PlaybackPickerSnapshot(
      film: latest,
      line: 0,
      episode: 1,
    );
    // Old B at index 2 (第2集 index 1) maps to latest B at index 1 (第2集
    // index 0), never to the old display index or old episode index.
    expect(
      resolvePlaybackSelection(
        latest: snapshot,
        fromFilm: oldFilm,
        selection: (2, 1, true),
      ),
      (1, 0, true),
    );
    // Removed line A no longer resolves.
    expect(
      resolvePlaybackSelection(
        latest: snapshot,
        fromFilm: oldFilm,
        selection: (1, 1, true),
      ),
      isNull,
    );
    // Expired/unavailable line (allowLine false) no longer resolves.
    expect(
      resolvePlaybackSelection(
        latest: snapshot,
        fromFilm: oldFilm,
        selection: (2, 1, true),
        allowLine: (line) => line == 0,
      ),
      isNull,
    );
    // Current line selection stays canonical for the current episode only.
    expect(
      resolvePlaybackSelection(
        latest: snapshot,
        fromFilm: oldFilm,
        selection: (0, 1, true),
      ),
      (0, 1, true),
    );
    expect(
      resolvePlaybackSelection(
        latest: snapshot,
        fromFilm: oldFilm,
        selection: (0, 0, true),
      ),
      isNull,
    );
    // Episode selection maps by stable media identity even when episodes swap.
    const swappedCurrent = Film(
      id: 'f',
      title: '稳定身份',
      lines: [
        PlayLine('当前', [Episode('第2集', 'c1'), Episode('第1集', 'c0')]),
      ],
    );
    expect(
      resolvePlaybackSelection(
        latest: const PlaybackPickerSnapshot(
          film: swappedCurrent,
          line: 0,
          episode: 0,
        ),
        fromFilm: oldFilm,
        selection: (0, 1, false),
      ),
      (0, 0, false),
    );
    // Episode choice from a removed line resolves to null.
    expect(
      resolvePlaybackSelection(
        latest: snapshot,
        fromFilm: oldFilm,
        selection: (1, 1, false),
      ),
      isNull,
    );
  });

  testWidgets('常开面板失效项原手势不切换，重排后旧手势按稳定身份返回正确线路与集数', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 450);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    const baseFilm = Film(
      id: 'stable-panel',
      title: '稳定面板',
      lines: [
        PlayLine('当前', [Episode('第1集', 'c0'), Episode('第2集', 'c1')]),
        PlayLine(
          'A',
          [Episode('第1集', 'a0'), Episode('第2集', 'a1')],
          {'code': 'A'},
        ),
        PlayLine(
          'B',
          [Episode('第1集', 'b0'), Episode('第2集', 'b1')],
          {'code': 'B'},
        ),
      ],
    );
    const remappedFilm = Film(
      id: 'stable-panel',
      title: '稳定面板',
      lines: [
        PlayLine('当前', [Episode('第1集', 'c0'), Episode('第2集', 'c1')]),
        PlayLine(
          'B',
          [Episode('第2集', 'b1'), Episode('第1集', 'b0')],
          {'code': 'B'},
        ),
      ],
    );
    var snapshotFilm = baseFilm;
    final allowed = <int>{0, 1, 2};
    final updates = _CountingUpdates();
    PlaybackSelection? picked;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  picked = await showPlaybackPicker(
                    context: context,
                    film: snapshotFilm,
                    line: 0,
                    episode: 1,
                    fullscreen: true,
                    chooseSource: true,
                    allowLine: (line) => allowed.contains(line),
                    updates: updates,
                    readSnapshot: () => PlaybackPickerSnapshot(
                      film: snapshotFilm,
                      line: 0,
                      episode: 1,
                      statusText: 'checking',
                    ),
                    validateSelection: (selection, snapshot) =>
                        allowed.contains(selection.$1) &&
                        identical(snapshot.film, snapshotFilm),
                  );
                },
                child: const Text('打开面板'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();

    // Capture the B row callback as rendered from the old snapshot.
    final oldChipB = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('player-source-2')),
    );
    // Expire/remove B: the row disappears on the next snapshot, and invoking
    // the old gesture must not select or close the panel.
    allowed.remove(2);
    updates.notify();
    await tester.pump();
    expect(find.byKey(const ValueKey('player-source-2')), findsNothing);
    oldChipB.onSelected!(true);
    await tester.pump();
    expect(picked, isNull);
    expect(find.byKey(const ValueKey('player-source-list')), findsOneWidget);

    // Restore B and capture a fresh gesture callback from the base snapshot.
    allowed.add(2);
    updates.notify();
    await tester.pump();
    final chipB = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('player-source-2')),
    );
    // The latest snapshot removes A, moves B to index 1 and swaps B episode
    // order so 第2集 is at index 0.
    snapshotFilm = remappedFilm;
    allowed
      ..remove(1)
      ..remove(2)
      ..add(1);
    updates.notify();
    await tester.pump();
    chipB.onSelected!(true);
    await tester.pumpAndSettle();
    expect(picked, (1, 0, true));
    expect(find.byKey(const ValueKey('player-source-list')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    updates.dispose();
  });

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
