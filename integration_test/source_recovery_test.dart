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
import 'package:qingying/ui/line_probe_session.dart';
import 'package:qingying/ui/movie_page.dart';

const recoveryTestBase = String.fromEnvironment(
  'QINGYING_RECOVERY_BASE',
  defaultValue: 'http://10.0.2.2:18765',
);

const target = Film(
  id: 'recover-target',
  title: '同片找源验收 第二季',
  year: '2025',
  actors: '甲,乙',
  director: '丙',
  lines: [
    PlayLine('原线路一', [Episode('第1集', 'bad1'), Episode('第2集', 'bad2')]),
    PlayLine('原线路二', [Episode('第1集', 'bad3'), Episode('第2集', 'bad4')]),
  ],
);

class SearchProvider extends MacCmsProvider {
  final bool playable;
  int searches = 0;
  final queries = <String>[];
  final resolved = <String>[];
  SearchProvider(this.playable)
    : super(
        const SourceConfig(
          name: '自动同片找源验收',
          endpoint: '$recoveryTestBase/api',
        ),
      );
  @override
  Future<Film> detail(Film film) async {
    return film;
  }

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    searches++;
    queries.add(query);
    return CatalogPage(
      [
        Film.fromJson({...target.toJson(), 'id': 'wrong-year', 'year': '2024'}),
        Film.fromJson({
          ...target.toJson(),
          'id': 'wrong-season',
          'title': '同片找源验收 第三季',
        }),
        Film.fromJson({
          ...target.toJson(),
          'id': 'missing-current-episode',
          'lines': [
            PlayLine('缺当前集候选', [
              Episode('第1集', '$recoveryTestBase/bee.mp4?missing-current=1'),
            ]).toJson(),
          ],
        }),
        Film.fromJson({
          ...target.toJson(),
          'id': 'replacement',
          'lines': [
            const PlayLine('HTTP成功但不是视频', [
              Episode('特辑', 'invalid'),
              Episode('第1集', 'invalid'),
              Episode('额外特辑', 'invalid'),
              Episode('第2集', '$recoveryTestBase/api'),
            ]).toJson(),
            PlayLine('新增资源', [
              const Episode('特辑', '$recoveryTestBase/bee.mp4?extra=1'),
              const Episode(
                '第01集',
                '$recoveryTestBase/bee.mp4?recovered=1',
              ),
              Episode(
                '第02集',
                '$recoveryTestBase/${playable ? 'bee.mp4?recovered=2' : 'missing.mp4'}',
              ),
            ]).toJson(),
          ],
        }),
      ],
      1,
      1,
    );
  }

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    resolved.add('${film.id}:${episode.name}');
    if (episode.url.startsWith('bad')) throw const FormatException('HTTP 403');
    return episode;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  Future<void> until(WidgetTester tester, bool Function() ready) async {
    final end = DateTime.now().add(const Duration(seconds: 35));
    while (!ready()) {
      if (DateTime.now().isAfter(end)) {
        throw TestFailure(
          '自动找源等待超时: ${tester.allWidgets.whereType<Text>().map((v) => v.data).whereType<String>().take(20).join(" / ")}',
        );
      }
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  for (final playable in [true, false]) {
    testWidgets(playable ? '全部原线路失败后搜索同片同集并实际续播' : '同片资源全失败后停止自动搜索且保留原影片', (
      tester,
    ) async {
      MediaKit.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final app = AppState(
        await SharedPreferences.getInstance(),
        await LibraryStore.open(),
      );
      final provider = SearchProvider(playable);
      app.provider = provider;
      app.autoNext = false;
      await app.library.remember(app.sourceId, target, 0, 1, 12000, 60000);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: MoviePage(app: app, initial: target),
        ),
      );
      if (playable) {
        await until(
          tester,
          () => find.text('已切换至 新增资源，已保留集数和进度').evaluate().isNotEmpty,
        );
        expect(find.textContaining('线路：新增资源'), findsOneWidget);
        final player = tester
            .widget<Video>(find.byType(Video).first)
            .controller
            .player;
        expect(player.state.playlist.medias.first.uri, contains('recovered=2'));
        expect(player.state.position.inSeconds, greaterThanOrEqualTo(12));
        expect(player.state.width, greaterThan(0));
        final before = player.state.position;
        await tester.pump(const Duration(seconds: 3));
        expect(player.state.position, greaterThan(before));
        expect(find.textContaining('新增资源'), findsWidgets);
        final watch = await app.library.lastWatch(app.sourceId, target);
        final saved = watch!;
        // Current playback context after same-film cross-resource recovery:
        // the page stays on the target film with the recovered line and the
        // matching episode name, and the visible title is exact (no prefix).
        final movieFinder = find.byType(MoviePage);
        final visibleTexts = tester
            .widgetList<Text>(
              find.descendant(of: movieFinder, matching: find.byType(Text)),
            )
            .map((widget) => widget.data)
            .whereType<String>()
            .toList();
        final expectedFull =
            '${target.title} · ${saved.film.lines[saved.line].episodes[saved.episode].name}';
        final width =
            MediaQuery.sizeOf(tester.element(movieFinder.first)).width;
        if (width >= 1000) {
          expect(visibleTexts, contains(expectedFull));
          expect(visibleTexts.where((v) => v == target.title), isEmpty);
        } else {
          expect(visibleTexts, contains(target.title));
          expect(visibleTexts.where((v) => v == expectedFull), isEmpty);
        }
        expect(saved.film.lines[saved.line].name, '自动找源 · 新增资源');
        expect(saved.film.lines[saved.line].episodes[saved.episode].name, '第02集');
        if (const bool.fromEnvironment('LINE_PROBE')) {
          final dynamic movie = tester.state(movieFinder);
          final LineProbeSession session = movie.lineProbe as LineProbeSession;
          expect(session.currentLine, saved.line);
          expect(session.currentEpisode, saved.episode);
        }
        expect(watch.film.id, target.id);
        expect(watch.episode, 2);
        expect(
          watch.film.lines[watch.line].metadata['search_film_id'],
          'replacement',
        );
        expect(provider.resolved, contains('replacement:第02集'));
        // Reopening fetches the original detail again: saved index 2 must map
        // back to original index 1 by episode identity, then recover episode 2.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: MoviePage(app: app, initial: target),
          ),
        );
        await until(
          tester,
          () => find.text('已切换至 新增资源，已保留集数和进度').evaluate().isNotEmpty,
        );
        final reopened = tester
            .widget<Video>(find.byType(Video).first)
            .controller
            .player;
        expect(
          reopened.state.playlist.medias.first.uri,
          contains('recovered=2'),
        );
        expect(reopened.state.position.inSeconds, greaterThanOrEqualTo(12));
        debugPrint(
          'ACCEPT_SEARCH_RECOVERY sameFilm=true sameEpisode=2 resume=12 actualDecode=true',
        );
      } else {
        await until(
          tester,
          () =>
              find.text('恢复失败').evaluate().isNotEmpty &&
              find.textContaining('播放确认失败').evaluate().isNotEmpty,
        );
        final count = provider.searches;
        await tester.pump(const Duration(seconds: 4));
        expect(provider.searches, count);
        expect(find.text('自动找源 · 新增资源'), findsNothing);
        // Exact visible title in the applicable layout; never accept an
        // arbitrary prefix or a bare substring.
        final movieFinder = find.byType(MoviePage);
        final visibleTexts = tester
            .widgetList<Text>(
              find.descendant(of: movieFinder, matching: find.byType(Text)),
            )
            .map((widget) => widget.data)
            .whereType<String>()
            .toList();
        final expectedFull =
            '${target.title} · ${target.lines[0].episodes[1].name}';
        final width =
            MediaQuery.sizeOf(tester.element(movieFinder.first)).width;
        if (width >= 1000) {
          expect(visibleTexts, contains(expectedFull));
          expect(visibleTexts.where((v) => v == target.title), isEmpty);
        } else {
          expect(visibleTexts, contains(target.title));
          expect(visibleTexts.where((v) => v == expectedFull), isEmpty);
        }
        final watch = await app.library.lastWatch(app.sourceId, target);
        expect(watch?.film.id, target.id);
        expect(watch?.line, 0);
        expect(watch?.episode, 1);
        expect(watch?.positionMs, 12000);
        debugPrint('ACCEPT_SEARCH_EXHAUSTED noLoop=true originalFilm=true');
      }
      expect(provider.searches, playable ? 2 : 1);
      expect(provider.queries.every((v) => v == target.title), isTrue);
      expect(find.text('自动找源 · HTTP成功但不是视频'), findsNothing);
      expect(provider.resolved.any((v) => v.startsWith('wrong-')), isFalse);
      expect(
        provider.resolved.any((v) => v.startsWith('missing-current-episode')),
        isFalse,
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump(const Duration(milliseconds: 500));
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
