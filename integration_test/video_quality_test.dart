import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/media_probe.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/platform/video_output.dart';
import 'package:qingying/platform/video_quality.dart';
import 'package:qingying/ui/movie_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Hold a real recovery attempt at the provider boundary until the user
// chooses a variant. No public source or network catalog is involved.
class _QualityProvider extends MacCmsProvider {
  _QualityProvider()
    : super(const SourceConfig(name: '验收', endpoint: 'http://127.0.0.1:18769'));
  final release = Completer<void>();
  int resolutions = 0;
  @override
  Future<Film> detail(Film film) async => film;
  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    if (++resolutions > 1 && episode.name == '第一集') await release.future;
    return episode;
  }
}

void main() => runVideoQualityTests();

void runVideoQualityTests() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const base = String.fromEnvironment(
    'QUALITY_BASE',
    defaultValue: 'http://127.0.0.1:18769',
  );
  Future<void> until(WidgetTester tester, bool Function() ready) async {
    final timer = Stopwatch()..start();
    while (!ready()) {
      if (timer.elapsed.inSeconds > 20) throw TestFailure('等待播放状态超时');
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await until(tester, () => finder.hitTestable().evaluate().isNotEmpty);
    await tester.tap(finder.hitTestable().first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('Q01/Q07–Q12/Q20 主清单、下载计划和异常变体', (tester) async {
    Future<CheckedEpisode> probe(String name) async =>
        await MediaProbe.check(Episode('fixture', '$base/$name.m3u8'))
            as CheckedEpisode;
    expect((await probe('single')).qualityOptions.length, lessThan(2));
    final redirected = await probe('redirect');
    expect(redirected.qualityOptions.first.uri.path, '/nested/1080/index.m3u8');
    expect(
      redirected.downloadPlan?.selectedVariant?.uri.path,
      '/nested/1080/index.m3u8',
    );
    expect((await probe('duplicate')).qualityOptions, hasLength(3));
    expect(
      (await probe('bandwidth')).qualityOptions.first.label,
      contains('Mbps'),
    );
    expect((await probe('audio')).qualityOptions, isEmpty);
    expect((await probe('ads')).playlist, isNull);
    expect((await probe('720/marked')).playlist?.removedMs, 4000);
    for (final name in ['403', 'html', '404']) {
      await expectLater(probe('$name/index'), throwsFormatException);
    }
  });

  for (final fixture in ['master', '403', 'slow', 'recovery', 'exit']) {
    testWidgets('Q02–Q07/Q13–Q17 R01–R03/R12/R14/R16/R18–R20 $fixture', (
      tester,
    ) async {
      MediaKit.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final state = AppState(
        await SharedPreferences.getInstance(),
        await LibraryStore.open(),
      );
      state.autoNext = false;
      final provider = _QualityProvider();
      state.provider = provider;
      final manifest = switch (fixture) {
        'recovery' => 'master',
        'exit' => 'slow',
        _ => fixture,
      };
      final film = Film(
        id: 'quality-$fixture-${DateTime.now().microsecondsSinceEpoch}',
        title: '画质验收',
        lines: [
          PlayLine('验收', [
            Episode('第一集', '$base/$manifest.m3u8'),
            Episode('第二集', '$base/chart.mp4'),
          ]),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MoviePage(app: state, initial: film),
        ),
      );
      await until(tester, () => find.byType(Video).evaluate().isNotEmpty);
      final player = tester
          .widget<Video>(find.byType(Video).first)
          .controller
          .player;
      final native = player.platform as NativePlayer;
      await until(
        tester,
        () =>
            player.state.position.inMilliseconds >= 1500 &&
            (player.state.width ?? 0) > 0,
      );
      Future<void> menu(String label) async {
        await tap(tester, find.byTooltip('播放设置'));
        await tap(tester, find.text(label));
      }

      Finder pickerScope() {
        final drawer = find.byKey(const ValueKey('fullscreen_side_drawer'));
        return drawer.evaluate().isNotEmpty ? drawer : find.byType(BottomSheet);
      }

      Future<void> quality(String old, String next) async {
        await menu('清晰度（$old）');
        await until(tester, () => pickerScope().evaluate().isNotEmpty);
        final sheet = pickerScope();
        for (final h in [1080, 720, 480]) {
          expect(
            find.descendant(
              of: sheet,
              matching: find.textContaining('${h}p ·'),
            ),
            findsOneWidget,
          );
        }
        await tap(
          tester,
          find.descendant(
            of: sheet,
            matching: next == '自动'
                ? find.text(next)
                : find.textContaining('$next ·'),
          ),
        );
      }

      final dynamic page = tester.state(find.byType(MoviePage));
      if (fixture == 'recovery') {
        page.health.openFailed('测试恢复');
        await until(tester, () => provider.resolutions > 1);
        expect(page.findingSource, isTrue);
      }
      final before = player.state.position;
      await quality('自动', '720p');
      if (fixture == 'exit') {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 4));
        expect(tester.takeException(), isNull);
        return;
      } else if (fixture == 'recovery') {
        expect(page.findingSource, isFalse);
        provider.release.complete();
        await until(tester, () => page.openedUrl == '$base/720/index.m3u8');
        await tester.pump(const Duration(seconds: 2));
        expect(page.openedUrl, '$base/720/index.m3u8');
      } else if (fixture == 'slow') {
        page.health.openFailed('切换期间的瞬时错误');
        expect(provider.resolutions, 1);
        expect(page.findingSource, isFalse);
        await tester.ensureVisible(find.widgetWithText(ChoiceChip, '第二集'));
        await tap(tester, find.widgetWithText(ChoiceChip, '第二集'));
        await until(
          tester,
          () =>
              player.state.playlist.medias.isNotEmpty &&
              player.state.playlist.medias.first.uri.endsWith('chart.mp4'),
        );
        await tester.pump(const Duration(seconds: 4));
        expect(player.state.playlist.medias.first.uri, endsWith('chart.mp4'));
      } else if (fixture == '403') {
        await until(
          tester,
          () => find.textContaining('切换清晰度失败').evaluate().isNotEmpty,
        );
        expect(player.state.playlist.medias.first.uri, endsWith('403.m3u8'));
        expect(provider.resolutions, 1);
        await quality('自动', '480p');
        await until(tester, () => player.state.height == 480);
      } else {
        await until(
          tester,
          () =>
              player.state.height == 720 &&
              page.openedUrl == '$base/720/index.m3u8',
        );
        expect(
          player.state.position,
          greaterThanOrEqualTo(before - const Duration(seconds: 1)),
        );
        if (find.byTooltip('全屏播放').evaluate().isEmpty) {
          await tap(
            tester,
            find.byKey(const ValueKey('player-gesture-surface')),
          );
        }
        await tap(tester, find.byTooltip('全屏播放'));
        await until(tester, () => find.byTooltip('清晰度').evaluate().isNotEmpty);
        expect(find.text('720p'), findsWidgets);
        await tap(tester, find.byTooltip('清晰度'));
        final qualityDrawer = find.byKey(
          const ValueKey('fullscreen_side_drawer'),
        );
        await until(tester, () => qualityDrawer.evaluate().isNotEmpty);
        expect(find.byType(BottomSheet), findsNothing);
        expect(
          find.descendant(
            of: qualityDrawer,
            matching: find.textContaining('720p ·'),
          ),
          findsOneWidget,
        );
        await tap(tester, find.byTooltip('关闭面板'));
        await until(tester, () => qualityDrawer.evaluate().isEmpty);
        if (find.byTooltip('退出全屏播放').evaluate().isEmpty) {
          await tap(
            tester,
            find.byKey(const ValueKey('player-gesture-surface')),
          );
        }
        await tap(tester, find.byTooltip('退出全屏播放'));
        var current = '720p';
        for (final next in ['480p', '1080p', '720p', '自动']) {
          await quality(current, next);
          final expected = next == '自动'
              ? '$base/master.m3u8'
              : '$base/${next.replaceAll('p', '')}/index.m3u8';
          await until(tester, () => page.openedUrl == expected);
          expect(player.state.playlist.medias.first.uri, expected);
          current = next;
        }
        await tester.pump(const Duration(seconds: 2));
        final url = player.state.playlist.medias.first.uri;
        final emulator = await VideoOutput.isEmulator();
        for (final profile in VideoRenderProfile.values) {
          if (profile.requiresShader && emulator) {
            await menu('画质（高清）');
            await until(tester, () => pickerScope().evaluate().isNotEmpty);
            final scope = pickerScope();
            expect(
              find.descendant(
                of: scope,
                matching: find.textContaining('模拟器兼容输出'),
              ),
              findsWidgets,
            );
            Navigator.pop(
              tester.element(
                find
                    .descendant(of: scope, matching: find.text(profile.label))
                    .first,
              ),
            );
            await tester.pump(const Duration(milliseconds: 400));
            break;
          }
          if (profile != VideoRenderProfile.standard) {
            await menu('画质（${state.renderProfile.label}）');
            await until(tester, () => pickerScope().evaluate().isNotEmpty);
            await tap(
              tester,
              find.descendant(
                of: pickerScope(),
                matching: find.text(profile.label),
              ),
            );
            await until(tester, () => state.renderProfile == profile);
          }
          for (final entry in profile.mpvProperties.entries) {
            expect(await native.getProperty(entry.key), entry.value);
          }
          if (profile.requiresShader) {
            final shader = await native.getProperty('glsl-shaders');
            expect(shader, endsWith(profile.shaders.single.fileName));
            expect(File(shader).existsSync(), isTrue);
          }
          expect(player.state.playlist.medias.first.uri, url);
        }
        if (state.renderProfile.requiresShader) {
          // Inject only a decoder event, without adding an app-side debug API.
          // ignore: invalid_use_of_protected_member
          native.errorController.add('GLSL shader compile failed');
          await until(
            tester,
            () => state.renderProfile == VideoRenderProfile.highQuality,
          );
          expect(await native.getProperty('glsl-shaders'), isEmpty);
          expect(provider.resolutions, 1);
          expect(page.openedUrl, url);
        }
        await menu('画质（${state.renderProfile.label}）');
        await until(tester, () => pickerScope().evaluate().isNotEmpty);
        await tap(
          tester,
          find.descendant(of: pickerScope(), matching: find.text('标准')),
        );
        await until(
          tester,
          () => state.renderProfile == VideoRenderProfile.standard,
        );
        expect(await native.getProperty('glsl-shaders'), isEmpty);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    });
  }
}
