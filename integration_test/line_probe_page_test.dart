import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/line_probe_session.dart';
import 'package:qingying/ui/movie_page.dart';

/// Serves the local fixtures with byte ranges so the players can seek.
Future<HttpServer> _serve(Map<String, File> files) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final file = files[request.uri.path];
    final response = request.response;
    try {
      if (file == null || !file.existsSync()) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final length = file.lengthSync();
      var start = 0;
      var end = length - 1;
      final range = request.headers.value('range');
      if (range != null && range.startsWith('bytes=')) {
        final parts = range.substring(6).split('-');
        start = int.tryParse(parts.first) ?? 0;
        if (parts.length > 1 && parts[1].isNotEmpty) {
          end = int.tryParse(parts[1]) ?? end;
        }
        if (start > end || start >= length) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          await response.close();
          return;
        }
        response.statusCode = HttpStatus.partialContent;
        response.headers.set('Content-Range', 'bytes $start-$end/$length');
      }
      response.headers.set('Accept-Ranges', 'bytes');
      response.headers.contentType = ContentType('video', 'mp4');
      response.contentLength = end - start + 1;
      // openRead's end is exclusive, so an inclusive range needs end + 1.
      await response.addStream(file.openRead(start, end + 1));
      await response.close();
    } on Object {
      // The player closed the connection while switching media.
    }
  });
  return server;
}

/// 独家5 (`covip`) is a normal candidate again: it passes when its media
/// plays and disappears when it does not.
class _ProbeProvider extends OriginalProvider {
  final String Function(String name) url;
  _ProbeProvider(this.url);

  @override
  Future<Film> detail(Film film) async => OriginalProvider.parseDetail({
    'vod_id': film.id,
    'vod_name': film.title,
    'vod_url_with_player': [
      {
        'code': 'NBY',
        'name': '当前线路',
        'url': '第1集\$${url('main')}#第2集\$${url('main2')}',
      },
      {
        'code': 'covip',
        'name': '独家5',
        'url': '第1集\$${url('good')}#第2集\$${url('good')}',
      },
      {
        'code': 'Dong',
        'name': '坏线路',
        'url': '第1集\$${url('missing')}#第2集\$${url('missing')}',
      },
    ],
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('LINE_PROBE');
  // Android reaches the host fixture server through 10.0.2.2; otherwise this
  // process serves the repository fixtures itself.
  const hostBase = String.fromEnvironment('PROBE_BASE');

  testWidgets('播放页只提供已通过线路，换集后重新检查', (tester) async {
    MediaKit.ensureInitialized();
    HttpServer? server;
    late final String base;
    if (hostBase.isNotEmpty) {
      base = hostBase;
    } else {
      final main = File('verification/.fixtures/social-long.mp4');
      final good = File('verification/.fixtures/video-quality/1080.mp4');
      expect(main.existsSync(), isTrue, reason: '缺少主播放夹具 ${main.path}');
      expect(good.existsSync(), isTrue, reason: '缺少探测夹具 ${good.path}');
      server = await _serve({
        '/main.mp4': main,
        '/main2.mp4': main,
        '/good.mp4': good,
      });
      base = 'http://127.0.0.1:${server.port}';
    }
    String url(String name) => hostBase.isNotEmpty
        ? (name == 'missing'
              ? '$base/missing.mp4'
              : '$base/bee.mp4?line=$name')
        : '$base/$name.mp4';

    SharedPreferences.setMockInitialValues({});
    final dir = hostBase.isNotEmpty
        ? null
        : await Directory.systemTemp.createTemp('qingying-probe-page-');
    final app = AppState(
      await SharedPreferences.getInstance(),
      dir == null
          ? await LibraryStore.open()
          : await LibraryStore.open(databasePath: '${dir.path}/qingying.db'),
    );
    addTearDown(() async {
      // Wait for the real database close and avoid a second close.
      await app.library.close();
      await server?.close(force: true);
      if (dir != null) {
        try {
          await dir.delete(recursive: true);
        } on FileSystemException {
          // The database file may still be held by the open store.
        }
      }
    });
    app.provider = _ProbeProvider(url);
    app.autoNext = false;

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: MoviePage(
          app: app,
          initial: const Film(id: '1', title: '探测验收'),
        ),
      ),
    );

    final dynamic movie = tester.state(find.byType(MoviePage));
    final LineProbeSession session = movie.lineProbe as LineProbeSession;

    // Bounded pumping: pumpAndSettle can wait forever on a page that keeps
    // animating while media is playing.
    Future<void> settle() async {
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> waitForRound() async {
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
        if (session.totalCount > 0 && !session.checking) return;
      }
      fail('后台检查未在 60 秒内完成（${session.checkedCount}/${session.totalCount}）');
    }

    // The main player must start first; background checks never block it.
    debugPrint('步骤：等待主播放器起播');
    final start = DateTime.now();
    while (movie.player.state.position < const Duration(seconds: 1) &&
        DateTime.now().difference(start) < const Duration(seconds: 30)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    debugPrint(
      '主播放器：playing=${movie.player.state.playing} '
      'position=${movie.player.state.position} '
      'duration=${movie.player.state.duration} width=${movie.player.state.width}',
    );
    expect(movie.player.state.playing, isTrue);

    debugPrint('步骤：等待第 1 集后台检查');
    await waitForRound();
    expect(session.totalCount, 2);
    expect(session.allowLine(1), isTrue, reason: '独家5 应通过');
    expect(session.allowLine(2), isFalse, reason: '坏线路应隐藏');
    debugPrint(
      '第 1 集：候选 ${session.totalCount} 条，已检查 ${session.checkedCount} 条，'
      '独家5=${session.allowLine(1)}，坏线路=${session.allowLine(2)}',
    );

    debugPrint('步骤：打开播放源面板');
    await tester.tap(find.byKey(const ValueKey('current-source')));
    await settle();
    expect(find.text('独家5'), findsOneWidget);
    expect(find.text('坏线路'), findsNothing);
    expect(find.textContaining('正在检查'), findsNothing);
    expect(find.text('重新检测'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await settle();

    // Switching episode starts a new round for the target episode.
    debugPrint('步骤：切换到第 2 集');
    await tester.tap(find.text('第2集').first);
    await settle();
    final switched = DateTime.now();
    while (movie.player.state.position < const Duration(seconds: 1) &&
        DateTime.now().difference(switched) < const Duration(seconds: 30)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(
      movie.player.state.playlist.medias.first.uri,
      contains('main2'),
    );

    await waitForRound();
    expect(session.totalCount, 2);
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isFalse);
    debugPrint(
      '第 2 集：候选 ${session.totalCount} 条，已检查 ${session.checkedCount} 条，'
      '独家5=${session.allowLine(1)}，坏线路=${session.allowLine(2)}',
    );

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(milliseconds: 500));
  }, skip: !enabled, timeout: const Timeout(Duration(minutes: 6)));
}
