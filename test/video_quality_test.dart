import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/hls_manifest.dart';
import 'package:qingying/platform/video_quality.dart';

class _FakeCommandTarget implements VideoCommandTarget {
  final log = <String>[];
  final properties = <String, String>{};
  final shaders = <String>[];
  Object? failOnShaderAppend;
  String? failOnProperty;

  @override
  Future<void> setProperty(String name, String value) async {
    log.add('set:$name=$value');
    if (failOnProperty == name) throw StateError('property rejected: $name');
    properties[name] = value;
  }

  @override
  Future<void> command(List<String> command) async {
    log.add('cmd:${command.join(' ')}');
    if (command.length >= 3 &&
        command[0] == 'change-list' &&
        command[1] == 'glsl-shaders') {
      if (command[2] == 'clr') {
        shaders.clear();
      } else if (command[2] == 'append') {
        if (failOnShaderAppend != null) throw failOnShaderAppend!;
        shaders.add(command[3]);
      }
    }
  }
}

void main() {
  group('切换播放确认', () {
    test('探测后采样最新位置，忽略旧 URI 和新列表中残留的位置', () {
      const target = 'https://fixture.test/720.m3u8';
      final progress = QualitySwitchProgress(
        targetUri: target,
        wasPlaying: true,
        position: const Duration(seconds: 17),
        lastPosition: const Duration(seconds: 10),
      );
      expect(progress.start, const Duration(seconds: 17));
      bool observe(int ms, {String uri = target, bool frame = true}) =>
          progress.confirmed(
            uri: uri,
            hasFrame: frame,
            position: Duration(milliseconds: ms),
          );
      expect(observe(18000, uri: 'https://fixture.test/master.m3u8'), isFalse);
      expect(observe(18100), isFalse);
      expect(observe(17000, frame: false), isFalse);
      expect(observe(17100), isFalse);
      expect(observe(17599), isFalse);
      expect(observe(17600), isTrue);
    });

    test('暂停切清晰度仍需匹配新流和有效视频帧', () {
      final progress = QualitySwitchProgress(
        targetUri: 'new',
        wasPlaying: false,
        position: Duration.zero,
        lastPosition: const Duration(seconds: 3),
      );
      expect(progress.start, const Duration(seconds: 3));
      bool observe(String uri, bool frame) => progress.confirmed(
        uri: uri,
        hasFrame: frame,
        position: progress.start,
      );
      expect(observe('old', true), isFalse);
      expect(observe('new', false), isFalse);
      expect(observe('new', true), isTrue);
    });

    for (final profile in [
      VideoRenderProfile.sharpenEnhanced,
      VideoRenderProfile.fsrUpscale,
    ]) {
      test('暂停切 ${profile.label} 不等待推进，属性暂未就绪时重试', () async {
        final target = _FakeCommandTarget();
        final seen = <String>{};
        final result =
            await VideoRenderProfileApplier(
              target: target,
              resolveShaders: (specs) async => [specs.single.fileName],
            ).apply(
              profile,
              verifyShader: () => confirmShaderOutput(
                fileName: profile.shaders.single.fileName,
                wasPlaying: false,
                position: () => Duration.zero,
                firstFrame: Completer<void>().future,
                hasVideo: () => false,
                getProperty: (key) async {
                  if (seen.add(key)) throw StateError('not ready');
                  return key == 'vo-configured' ? 'yes' : target.shaders.single;
                },
                isCurrent: () => true,
                failed: () => false,
              ),
            );
        expect(seen, unorderedEquals(['vo-configured', 'glsl-shaders']));
        expect(result.didFallback, isFalse);
        expect(result.appliedProfile, profile);
      });
    }

    test('切集使待确认的 shader 失效，不清除 shader 或回写旧档位', () async {
      final target = _FakeCommandTarget();
      var current = true;
      final result =
          VideoRenderProfileApplier(
            target: target,
            resolveShaders: (specs) async => [specs.single.fileName],
          ).apply(
            VideoRenderProfile.fsrUpscale,
            isCurrent: () => current,
            fallback: VideoRenderProfile.highQuality,
            verifyShader: () => confirmShaderOutput(
              fileName: 'FSR.glsl',
              wasPlaying: true,
              position: () => Duration.zero,
              firstFrame: Future.value(),
              hasVideo: () => true,
              getProperty: (key) async {
                current = false;
                throw StateError('old player');
              },
              isCurrent: () => current,
              failed: () => false,
            ),
          );
      await expectLater(result, throwsA(isA<VideoProfileCancelled>()));
      expect(target.shaders, ['FSR.glsl']);
      expect(target.log.where((line) => line.contains(' clr ')), hasLength(1));
      expect(target.properties['scale'], 'bilinear');
    });

    test('播放态需推进 500ms 并收到新帧，帧号读取瞬时失败可重试', () async {
      var samples = 0;
      var frames = 0;
      await confirmShaderOutput(
        fileName: 'FSR.glsl',
        wasPlaying: true,
        position: () => Duration(milliseconds: 250 * samples++),
        firstFrame: Future.value(),
        hasVideo: () => true,
        getProperty: (key) async {
          if (key == 'estimated-frame-number') {
            frames++;
            if (frames == 2) throw StateError('not ready');
            return frames == 1 ? '10' : '11';
          }
          return key == 'vo-configured' ? 'yes' : 'FSR.glsl';
        },
        isCurrent: () => true,
        failed: () => false,
      );
      expect(frames, 3);
      expect(samples, greaterThanOrEqualTo(4));
    });
  });

  group('HlsQualityCatalog', () {
    test('sorts by resolution descending and formats labels cleanly', () {
      final parsed = HlsManifestParser.parse(
        Uri.parse('https://cdn.test/video/master.m3u8'),
        '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=854x480\n480p.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=5800000,RESOLUTION=1920x1080\n1080p.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720\n720p.m3u8\n',
      );
      final options = HlsQualityCatalog.fromMaster(parsed.master);
      expect(options.map((o) => o.label).toList(), [
        '1080p · 5.8 Mbps',
        '720p · 2.4 Mbps',
        '480p · 900 Kbps',
      ]);
      expect(options.map((o) => o.shortLabel).toList(), [
        '1080p',
        '720p',
        '480p',
      ]);
    });

    test('deduplicates same resolution by average then peak bandwidth', () {
      final parsed = HlsManifestParser.parse(
        Uri.parse('https://cdn.test/master.m3u8'),
        '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=3000000,AVERAGE-BANDWIDTH=2000000,RESOLUTION=1280x720\n720_a.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=2800000,AVERAGE-BANDWIDTH=2400000,RESOLUTION=1280x720\n720_b.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=3500000,AVERAGE-BANDWIDTH=2400000,RESOLUTION=1280x720\n720_c.m3u8\n',
      );
      final options = HlsQualityCatalog.fromMaster(parsed.master);
      expect(options, hasLength(1));
      expect(options.single.uri.path, '/720_c.m3u8');
    });

    test('places variants without resolution after resolved ones sorted by bandwidth', () {
      final parsed = HlsManifestParser.parse(
        Uri.parse('https://cdn.test/master.m3u8'),
        '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=800000\nlow.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=bad\nmid.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=0\nunknown.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720\nhd.m3u8\n',
      );
      final options = HlsQualityCatalog.fromMaster(parsed.master);
      expect(options.map((o) => o.label).toList(), [
        '720p · 2.5 Mbps',
        '1.5 Mbps',
        '800 Kbps',
        '未知清晰度',
      ]);
    });

    test(
      'returns empty list when master has EXT-X-MEDIA or audio/subtitle groups',
      () {
        final withMedia = HlsManifestParser.parse(
          Uri.parse('https://cdn.test/master.m3u8'),
          '#EXTM3U\n'
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="zh",URI="audio.m3u8"\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720,AUDIO="aud"\n720.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=854x480,AUDIO="aud"\n480.m3u8\n',
        );
        expect(HlsQualityCatalog.fromMaster(withMedia.master), isEmpty);

        final withSubtitleAttr = HlsManifestParser.parse(
          Uri.parse('https://cdn.test/master.m3u8'),
          '#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720,SUBTITLES="subs"\n720.m3u8\n',
        );
        expect(HlsQualityCatalog.fromMaster(withSubtitleAttr.master), isEmpty);
      },
    );

    test('normalizes URI scheme, host, default port, and fragment in key', () {
      final a = HlsQualityOption(
        uri: Uri.parse('HTTPS://CDN.TEST:443/v/720.m3u8#frag'),
        width: 1280,
        height: 720,
        bandwidth: 2400000,
      );
      final b = HlsQualityOption(
        uri: Uri.parse('https://cdn.test/v/720.m3u8'),
        width: 1280,
        height: 720,
        bandwidth: 2400000,
      );
      expect(a.key, b.key);
    });
  });

  group('VideoRenderProfile', () {
    test('maps profiles to non-stacking mpv properties', () {
      expect(VideoRenderProfile.standard.mpvProperties, {
        'scale': 'bilinear',
        'cscale': 'bilinear',
        'dscale': 'bilinear',
        'correct-downscaling': 'no',
        'sigmoid-upscaling': 'no',
      });
      expect(VideoRenderProfile.highQuality.mpvProperties, {
        'scale': 'spline36',
        'cscale': 'spline36',
        'dscale': 'mitchell',
        'correct-downscaling': 'yes',
        'sigmoid-upscaling': 'yes',
      });
      expect(
        VideoRenderProfile.sharpenEnhanced.mpvProperties,
        VideoRenderProfile.standard.mpvProperties,
      );
      expect(
        VideoRenderProfile.fsrUpscale.mpvProperties,
        VideoRenderProfile.standard.mpvProperties,
      );
      expect(videoRenderProfileFromKey('invalid'), VideoRenderProfile.standard);
      for (final profile in VideoRenderProfile.values) {
        expect(videoRenderProfileFromKey(profile.key), profile);
      }
      expect(VideoRenderProfile.highQuality.label, '高质量缩放');
      expect(VideoRenderProfile.highQuality.shortLabel, '高质量');
      expect(VideoRenderProfile.highQuality.description, contains('不切换片源码率'));
      expect(VideoRenderProfile.standard.description, contains('不切换片源清晰度'));
    });

    test(
      'availability gates emulator (including highQuality), non-native backends, and Android shaders',
      () {
        expect(
          VideoRenderProfile.standard
              .availability(
                isWindows: false,
                isAndroid: true,
                isEmulator: true,
                hasNativePlayer: true,
              )
              .available,
          isTrue,
        );
        final emulatorHq = VideoRenderProfile.highQuality.availability(
          isWindows: false,
          isAndroid: true,
          isEmulator: true,
          hasNativePlayer: true,
        );
        expect(emulatorHq.available, isFalse);
        expect(emulatorHq.reason, contains('模拟器兼容输出'));
        expect(
          VideoRenderProfile.sharpenEnhanced
              .availability(
                isWindows: false,
                isAndroid: true,
                isEmulator: true,
                hasNativePlayer: true,
              )
              .available,
          isFalse,
        );
        expect(
          VideoRenderProfile.fsrUpscale
              .availability(
                isWindows: true,
                isAndroid: false,
                isEmulator: false,
                hasNativePlayer: true,
              )
              .available,
          isTrue,
        );
        expect(
          VideoRenderProfile.highQuality
              .availability(
                isWindows: false,
                isAndroid: true,
                isEmulator: true,
                hasNativePlayer: false,
              )
              .available,
          isFalse,
        );
        expect(
          VideoRenderProfile.sharpenEnhanced
              .availability(
                isWindows: false,
                isAndroid: true,
                isEmulator: false,
                hasNativePlayer: true,
                androidShaderVerified: false,
              )
              .available,
          isFalse,
        );
      },
    );

    test('真机 GPU 可试用实验档，模拟器始终禁用', () {
      for (final profile in VideoRenderProfile.values.where(
        (p) => p.requiresShader,
      )) {
        for (final emulator in [true, false]) {
          expect(
            profile
                .availability(
                  isWindows: false,
                  isAndroid: true,
                  isEmulator: emulator,
                  hasNativePlayer: true,
                  androidShaderVerified: true,
                )
                .available,
            !emulator,
          );
        }
      }
    });

    test('shader 已追加但首帧或推进失败时恢复高清', () async {
      final target = _FakeCommandTarget();
      final result =
          await VideoRenderProfileApplier(
            target: target,
            resolveShaders: (specs) async =>
                specs.map((s) => '/shaders/${s.fileName}').toList(),
          ).apply(
            VideoRenderProfile.sharpenEnhanced,
            fallback: VideoRenderProfile.highQuality,
            verifyShader: () async {
              expect(target.shaders, isNotEmpty);
              throw StateError('no frame');
            },
          );
      expect(result.didFallback, isTrue);
      expect(result.appliedProfile, VideoRenderProfile.highQuality);
      expect(target.shaders, isEmpty);
      expect(target.properties['scale'], 'spline36');
    });

    test('applier clears old shaders before applying new profile and avoids stacking', () async {
      final target = _FakeCommandTarget();
      final applier = VideoRenderProfileApplier(
        target: target,
        resolveShaders: (specs) async =>
            specs.map((s) => '/shaders/${s.fileName}').toList(),
      );

      final cas = await applier.apply(VideoRenderProfile.sharpenEnhanced);
      expect(cas.didFallback, isFalse);
      expect(target.shaders, ['/shaders/CAS-scaled.glsl']);
      expect(target.properties['scale'], 'bilinear');

      target.log.clear();
      final fsr = await applier.apply(VideoRenderProfile.fsrUpscale);
      expect(fsr.didFallback, isFalse);
      expect(target.log.first, 'cmd:change-list glsl-shaders clr ');
      expect(target.shaders, ['/shaders/FSR.glsl']);

      final hq = await applier.apply(VideoRenderProfile.highQuality);
      expect(hq.didFallback, isFalse);
      expect(target.shaders, isEmpty);
      expect(target.properties['scale'], 'spline36');
    });

    test('applier clears shaders and rolls back on failure', () async {
      final target = _FakeCommandTarget()
        ..failOnShaderAppend = StateError('compile failed');
      final applier = VideoRenderProfileApplier(
        target: target,
        resolveShaders: (specs) async =>
            specs.map((s) => '/shaders/${s.fileName}').toList(),
      );

      final result = await applier.apply(
        VideoRenderProfile.fsrUpscale,
        fallback: VideoRenderProfile.highQuality,
      );
      expect(result.didFallback, isTrue);
      expect(result.appliedProfile, VideoRenderProfile.highQuality);
      expect(target.shaders, isEmpty);
      expect(target.properties['scale'], 'spline36');
    });
  });

  group('Shader 错误日志识别', () {
    test('捕获 libmpv_render / vo/gpu / opengl 报错及无挂钩纹理告警', () {
      final fatalCases = [
        ('error', 'libmpv_render', "Unrecognized PARAM TYPE: 'CONSTANT float'!"),
        ('error', 'libmpv_render', "Unrecognized PARAM TYPE: 'DYNAMIC float'!"),
        ('warn', 'libmpv_render', 'Pass has no hooked textures (will be ignored)!'),
        ('error', 'vo/gpu', "Unrecognized command 'PARAM'!"),
        ('error', 'vo/gpu-next', 'Failed to compile shader'),
        ('fatal', 'opengl', 'OpenGL error INVALID_ENUM'),
        ('error', 'libmpv_render', 'shader link log (status=0): No compiled shaders.'),
        ('error', 'cplayer', 'GLSL shader compile failed'),
        ('warn', 'vo/gpu', 'Unrecognized directive'),
      ];
      for (final (level, prefix, text) in fatalCases) {
        expect(
          isRenderShaderErrorLog(level: level, prefix: prefix, text: text),
          isTrue,
          reason: 'Expected shader error for [$level] ($prefix) $text',
        );
      }
      // Unrelated warnings/info logs must not trigger false fallback.
      expect(
        isRenderShaderErrorLog(
          level: 'warn',
          prefix: 'ffmpeg',
          text: 'Unrecognized metadata tag in stream',
        ),
        isFalse,
      );
      expect(
        isRenderShaderErrorLog(
          level: 'v',
          prefix: 'libmpv_render',
          text: 'Disabling HDR peak computation',
        ),
        isFalse,
      );
      expect(looksLikeShaderErrorText('Pass has no hooked textures'), isTrue);
      expect(looksLikeShaderErrorText('Failed to compile fragment'), isTrue);
    });
  });

  group('Windows 渲染目标尺寸计算与防抖同步', () {
    test('按物理像素与视频比例计算并裁剪为偶数尺寸', () {
      expect(
        computeWindowsRenderTargetSize(
          logicalWidth: 1280,
          logicalHeight: 720,
          devicePixelRatio: 1.0,
          videoWidth: 640,
          videoHeight: 360,
        ),
        const VideoRenderSize(1280, 720),
      );
      // 4:3 viewport with 16:9 video avoids letterboxing inside FBO and aligns even.
      expect(
        computeWindowsRenderTargetSize(
          logicalWidth: 1200,
          logicalHeight: 900,
          devicePixelRatio: 1.0,
          videoWidth: 640,
          videoHeight: 360,
        ),
        const VideoRenderSize(1200, 676),
      );
      // Cover mode fills height while keeping 16:9 ratio.
      expect(
        computeWindowsRenderTargetSize(
          logicalWidth: 1200,
          logicalHeight: 900,
          devicePixelRatio: 1.0,
          videoWidth: 640,
          videoHeight: 360,
          cover: true,
        ),
        const VideoRenderSize(1600, 900),
      );
      // Clamps down proportionally to 4K ceiling.
      expect(
        computeWindowsRenderTargetSize(
          logicalWidth: 2560,
          logicalHeight: 1440,
          devicePixelRatio: 2.0,
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        const VideoRenderSize(3840, 2160),
      );
      // Clamps up to minimum 320x180.
      expect(
        computeWindowsRenderTargetSize(
          logicalWidth: 200,
          logicalHeight: 112,
          devicePixelRatio: 1.0,
          videoWidth: 640,
          videoHeight: 360,
        ),
        const VideoRenderSize(320, 180),
      );
      // Rejects invalid dimensions.
      expect(
        computeWindowsRenderTargetSize(
          logicalWidth: 0,
          logicalHeight: 720,
          devicePixelRatio: 1.0,
        ),
        isNull,
      );
      expect(
        computeWindowsRenderTargetSize(
          logicalWidth: double.infinity,
          logicalHeight: 720,
          devicePixelRatio: 1.0,
        ),
        isNull,
      );
    });

    test('防抖合并连续尺寸变化，过滤重复尺寸，force 时强制同步', () async {
      final calls = <(VideoRenderSize, bool)>[];
      final syncer = VideoViewportSizeSyncer(
        delay: const Duration(milliseconds: 30),
        onSync: (size, {required bool force}) async {
          calls.add((size, force));
        },
      );
      addTearDown(syncer.dispose);

      syncer.schedule(const VideoRenderSize(800, 450));
      syncer.schedule(const VideoRenderSize(1280, 720));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls, [(const VideoRenderSize(1280, 720), false)]);

      // Identical size without force is ignored.
      syncer.schedule(const VideoRenderSize(1280, 720));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls, hasLength(1));

      // Identical size with force=true re-applies after videoParams reset.
      syncer.schedule(const VideoRenderSize(1280, 720), force: true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls, [
        (const VideoRenderSize(1280, 720), false),
        (const VideoRenderSize(1280, 720), true),
      ]);
    });
  });
}
