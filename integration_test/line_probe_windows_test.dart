import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qingying/data/line_probe.dart';
import 'package:qingying/data/line_probe_player.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/platform/video_output.dart';

const _stepTimeout = Duration(seconds: 25);

/// Runs one named step with a hard timeout so a hang names itself.
Future<T> _step<T>(String name, Future<T> Function() run) async {
  final watch = Stopwatch()..start();
  debugPrint('▶ $name');
  final value = await run().timeout(
    _stepTimeout,
    onTimeout: () => throw TimeoutException('步骤超时：$name', _stepTimeout),
  );
  debugPrint('✔ $name（${watch.elapsedMilliseconds} ms）');
  return value;
}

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
    } on Object catch (error) {
      debugPrint('本地服务响应失败：$error');
    }
  });
  return server;
}

/// Uri.file needs an absolute path; a relative one resolves against the root.
String _fileUri(String path) =>
    Uri.file(File(path).absolute.path, windows: true).toString();

/// Keeps pumping while a real asynchronous operation runs, the way the app's
/// own playback tests observe the player.
Future<T> _pumpUntil<T>(
  WidgetTester tester,
  Future<T> future, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  T? value;
  Object? error;
  var done = false;
  future.then(
    (v) {
      value = v;
      done = true;
    },
    onError: (Object e) {
      error = e;
      done = true;
    },
  );
  final deadline = DateTime.now().add(timeout);
  while (!done && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  if (!done) throw TimeoutException('等待完成超时', timeout);
  if (error != null) throw error!;
  return value as T;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('本地文件：后台静音验证播放器取得画面时主播放器继续播放', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final main = File('verification/.fixtures/social-long.mp4');
    final alt = File('verification/.fixtures/video-quality/1080.mp4');
    expect(main.existsSync(), isTrue, reason: '缺少主播放夹具 ${main.path}');
    expect(alt.existsSync(), isTrue, reason: '缺少探测夹具 ${alt.path}');

    final player = await _step('创建主播放器', () async {
      final created = Player(
        configuration: const PlayerConfiguration(
          title: '清影',
          bufferSize: 64 * 1024 * 1024,
        ),
      );
      return created;
    });
    final controller = await _step('创建主 VideoController', () async {
      final configuration = await VideoOutput.configuration();
      return VideoController(player, configuration: configuration);
    });
    addTearDown(() async {
      try {
        await VideoOutput.disposePlayer(
          player,
          controller: controller,
        ).timeout(const Duration(seconds: 10));
      } on Object catch (error) {
        debugPrint('主播放器释放失败：$error');
      }
    });
    final errors = <String>[];
    final subscription = player.stream.error.listen(errors.add);
    addTearDown(subscription.cancel);

    // Do not await open(): this harness never completes it. Poll the playback
    // state instead, exactly like the app's own playback tests do.
    unawaited(player.open(Media(_fileUri(main.path)), play: true));
    debugPrint('▶ 主播放器已发起打开本地文件');
    await _step('等待主播放器开始前进', () async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (player.state.position < const Duration(seconds: 1) &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      debugPrint(
        '主播放器状态：playing=${player.state.playing} '
        'position=${player.state.position} duration=${player.state.duration} '
        'width=${player.state.width}',
      );
    });
    expect(player.state.playing, isTrue);

    final before = player.state.position;
    final started = DateTime.now();
    final result = await _step('后台探测另一条媒体', () async {
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          Episode('正片', _fileUri(alt.path)),
          alive: () => true,
        ),
      );
    });
    final elapsed = DateTime.now().difference(started);
    final after = player.state.position;

    expect(result, LineProbePlayback.confirmed);
    // The main player must keep playing without a restart or a seek.
    expect(after, greaterThan(before));
    expect(player.state.playing, isTrue);

    final rejected = await _step('探测不存在的媒体', () async {
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          const Episode('正片', 'file:///Z:/qingying-missing.mp4'),
          alive: () => true,
        ),
      );
    });
    expect(rejected, LineProbePlayback.rejected);

    final cancelled = await _step('探测被取消', () async {
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          Episode('正片', _fileUri(alt.path)),
          alive: () => false,
        ),
      );
    });
    expect(cancelled, LineProbePlayback.unavailable);
    expect(player.state.playing, isTrue);

    debugPrint(
      '线路探测：确认耗时 ${elapsed.inMilliseconds} ms；'
      '主播放器期间前进 ${(after - before).inMilliseconds} ms；'
      '主播放器错误事件 ${errors.length} 条',
    );
  }, skip: !Platform.isWindows, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('本地 HTTP：探测路径走真实网络媒体', (tester) async {
    MediaKit.ensureInitialized();
    final alt = File('verification/.fixtures/video-quality/1080.mp4');
    expect(alt.existsSync(), isTrue, reason: '缺少探测夹具 ${alt.path}');
    final server = await _serve({'/alt.mp4': alt});
    addTearDown(() => server.close(force: true));
    final base = 'http://127.0.0.1:${server.port}';

    await _step('本地服务自检', () async {
      final client = HttpClient();
      try {
        final request = await client.getUrl(Uri.parse('$base/alt.mp4'));
        request.headers.set('Range', 'bytes=0-1023');
        final response = await request.close();
        final length = await response.fold<int>(0, (sum, chunk) => sum + chunk.length);
        debugPrint('自检：HTTP ${response.statusCode}，读取 $length 字节');
        expect(response.statusCode, HttpStatus.partialContent);
        expect(length, 1024);
      } finally {
        client.close(force: true);
      }
    });

    final confirmed = await _step('HTTP 探测通过', () async {
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          Episode('正片', '$base/alt.mp4'),
          alive: () => true,
        ),
      );
    });
    expect(confirmed, LineProbePlayback.confirmed);

    final rejected = await _step('HTTP 404 探测失败', () async {
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          Episode('正片', '$base/missing.mp4'),
          alive: () => true,
        ),
      );
    });
    expect(rejected, LineProbePlayback.rejected);
  }, skip: !Platform.isWindows, timeout: const Timeout(Duration(minutes: 3)));
}
