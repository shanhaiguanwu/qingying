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

const _base = String.fromEnvironment(
  'QINGYING_FIXTURE_BASE',
  defaultValue: 'http://10.0.2.2:18765',
);

const _stepTimeout = Duration(seconds: 25);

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

  testWidgets('Android 模拟器播放器级冒烟：帧证据、主播放连续、缺失拒绝与取消释放', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final player = await _step('创建主播放器', () async {
      return Player(
        configuration: const PlayerConfiguration(
          title: '清影',
          bufferSize: 64 * 1024 * 1024,
        ),
      );
    });
    final configuration = await _step('读取视频输出配置', VideoOutput.configuration);
    final controller = await _step('创建主 VideoController', () async {
      return VideoController(player, configuration: configuration);
    });
    final platformWatch = Stopwatch()..start();
    while (!controller.platform.isCompleted &&
        platformWatch.elapsed < const Duration(seconds: 8)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      controller.platform.isCompleted,
      isTrue,
      reason: '驱动帧后 Android 视频输出应完成初始化',
    );
    addTearDown(() async {
      try {
        await VideoOutput.disposePlayer(player, controller: controller).timeout(
          const Duration(seconds: 10),
        );
      } on Object catch (error) {
        debugPrint('主播放器释放失败：$error');
      }
    });
    final errors = <String>[];
    final subscription = player.stream.error.listen(errors.add);
    addTearDown(subscription.cancel);
    await player.setVolume(0).timeout(const Duration(seconds: 5));
    unawaited(player.open(Media('$_base/bee.mp4?android-smoke-main=1'), play: true));
    await _step('等待主播放器开始前进', () async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (player.state.position < const Duration(seconds: 1) &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    });
    debugPrint(
      'ANDROID_MAIN playing=${player.state.playing} '
      'positionMs=${player.state.position.inMilliseconds} '
      'durationMs=${player.state.duration.inMilliseconds} '
      'width=${player.state.width} height=${player.state.height}',
    );
    expect(player.state.playing, isTrue);
    expect((player.state.width ?? 0) > 0, isTrue);
    expect((player.state.height ?? 0) > 0, isTrue);

    final before = player.state.position;
    final confirmWatch = Stopwatch()..start();
    final confirmed = await _step('后台验证另一条媒体', () async {
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          Episode('正片', '$_base/bee.mp4?android-smoke-alt=1'),
          alive: () => true,
        ),
      );
    });
    final confirmMs = confirmWatch.elapsedMilliseconds;
    final after = player.state.position;
    expect(confirmed, LineProbePlayback.confirmed);
    expect(after, greaterThan(before), reason: '主播放器必须保持连续播放');
    expect(player.state.playing, isTrue);

    final rejected = await _step('探测不存在的媒体', () async {
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          const Episode('正片', '$_base/missing.mp4'),
          alive: () => true,
        ),
      );
    });
    expect(rejected, LineProbePlayback.rejected);

    final cancelWatch = Stopwatch()..start();
    final cancelled = await _step('验证中取消并等待释放', () async {
      final aliveWatch = Stopwatch()..start();
      return _pumpUntil(
        tester,
        LineProbePlayer.confirm(
          Episode('正片', '$_base/bee.mp4?android-smoke-cancel=1'),
          alive: () => aliveWatch.elapsed < const Duration(milliseconds: 250),
        ),
      );
    });
    final cancelMs = cancelWatch.elapsedMilliseconds;
    expect(cancelled, LineProbePlayback.unavailable);
    expect(player.state.playing, isTrue);
    expect(player.state.position, greaterThan(after));
    debugPrint(
      'ANDROID_SMOKE confirm=$confirmed confirmMs=$confirmMs '
      'mainAdvanceMs=${(after - before).inMilliseconds} '
      'errors=${errors.length} cancel=$cancelled cancelMs=$cancelMs '
      'vo=${configuration.vo} hwdec=${configuration.hwdec} '
      'mainPlaying=${player.state.playing}',
    );
  }, skip: !Platform.isAndroid, timeout: const Timeout(Duration(minutes: 3)));
}
