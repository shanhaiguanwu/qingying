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
    });

    test(
      'availability gates emulator, non-native backends, and Android shaders',
      () {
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
}
