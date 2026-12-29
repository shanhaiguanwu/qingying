import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/movie_page.dart';

/// 独家5 (`covip`) takes part again, so a saved record must resume the line it
/// was saved on instead of falling back to the first available line.
const _fixtureBase = String.fromEnvironment(
  'QINGYING_FIXTURE_BASE',
  defaultValue: 'http://10.0.2.2:18765',
);
class RestoredLineProvider extends OriginalProvider {
  @override
  Future<Film> detail(Film film) async => OriginalProvider.parseDetail({
    'vod_id': film.id,
    'vod_name': film.title,
    'vod_url_with_player': [
      {
        'code': 'covip',
        'name': '独家5',
        'url': '正片\$$_fixtureBase/bee.mp4?line=covip',
      },
      {
        'code': 'NBY',
        'name': '独家3',
        'url': '正片\$$_fixtureBase/bee.mp4?line=NBY',
      },
      {
        'code': 'Dong',
        'name': '其他可用',
        'url': '正片\$$_fixtureBase/bee.mp4?line=Dong',
      },
    ],
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const expectations = {0: 'line=covip', 1: 'line=NBY'};
  for (final savedLine in expectations.keys) {
    testWidgets('旧线路记录按代码恢复 $savedLine，实际续播', (tester) async {
      MediaKit.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final app = AppState(
        await SharedPreferences.getInstance(),
        await LibraryStore.open(),
      );
      app.provider = RestoredLineProvider();
      app.autoNext = false;
      final old = Film(
        id: 'restored-line-$savedLine',
        title: '升级续播验收',
        lines: const [
          PlayLine('独家5', [Episode('正片', 'a')], {'code': 'covip'}),
          PlayLine('独家3', [Episode('正片', 'b')], {'code': 'NBY'}),
          PlayLine('其他可用', [Episode('正片', 'c')], {'code': 'Dong'}),
        ],
      );
      await app.library.remember(app.sourceId, old, savedLine, 0, 12000, 60000);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: MoviePage(app: app, initial: old),
        ),
      );
      final end = DateTime.now().add(const Duration(seconds: 30));
      Video? video;
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 250));
        if (find.byType(Video).evaluate().isNotEmpty) {
          video = tester.widget<Video>(find.byType(Video).first);
          if (video.controller.player.state.position.inSeconds >= 12) break;
        }
      }
      expect(video, isNotNull);
      expect(
        video!.controller.player.state.position.inSeconds,
        greaterThanOrEqualTo(12),
      );
      expect(
        video.controller.player.state.playlist.medias.first.uri,
        contains(expectations[savedLine]!),
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump(const Duration(milliseconds: 500));
    });
  }
}
