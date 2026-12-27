import 'dart:async';

import '../data/hls_manifest.dart';

enum HlsQualityMode { automatic, fixed }

enum VideoRenderProfile { standard, highQuality, sharpenEnhanced, fsrUpscale }

/// Immutable descriptor for an optional mpv GLSL shader asset.
class VideoShaderSpec {
  const VideoShaderSpec({
    required this.id,
    required this.fileName,
    required this.assetPath,
    required this.licenseId,
    required this.sourceUrl,
    this.sha256,
    this.requiresRealGpu = true,
    this.windowsEnabled = true,
    this.androidRealDeviceEnabled = false,
    this.emulatorEnabled = false,
  });

  final String id;
  final String fileName;
  final String assetPath;
  final String licenseId;
  final String sourceUrl;
  final String? sha256;
  final bool requiresRealGpu;
  final bool windowsEnabled;
  final bool androidRealDeviceEnabled;
  final bool emulatorEnabled;
}

class VideoProfileAvailability {
  const VideoProfileAvailability({required this.available, this.reason});

  final bool available;
  final String? reason;

  static const ok = VideoProfileAvailability(available: true);
}

const casScaledShaderSpec = VideoShaderSpec(
  id: 'cas_scaled',
  fileName: 'CAS-scaled.glsl',
  assetPath: 'assets/shaders/CAS-scaled.glsl',
  licenseId: 'MIT (AMD FidelityFX CAS Fragment Shader vo_gpu port)',
  sourceUrl: 'https://gist.github.com/agyild/bbb4e58298b2f86aa24da3032a0d2ee6',
  sha256: 'f24bc6e91fe66cb2519eeabde55c57c6e7060f44e48bc7ac7f48475c8bd447e9',
  androidRealDeviceEnabled: true,
);

const fsrUpscaleShaderSpec = VideoShaderSpec(
  id: 'fsr_upscale',
  fileName: 'FSR.glsl',
  assetPath: 'assets/shaders/FSR.glsl',
  licenseId: 'MIT (AMD FidelityFX FSR v1.0 Fragment Shader vo_gpu port)',
  sourceUrl: 'https://gist.github.com/agyild/82219c545228d70c5604f865ce0b0ce5',
  sha256: '003308f545b03fba6fa649adc209cc950ba4a50a2545f6fa0d2842d8cb88cb49',
  androidRealDeviceEnabled: true,
);

extension VideoRenderProfileInfo on VideoRenderProfile {
  String get key => switch (this) {
    VideoRenderProfile.standard => 'standard',
    VideoRenderProfile.highQuality => 'high_quality',
    VideoRenderProfile.sharpenEnhanced => 'sharpen_enhanced',
    VideoRenderProfile.fsrUpscale => 'fsr_upscale',
  };

  String get label => switch (this) {
    VideoRenderProfile.standard => '标准',
    VideoRenderProfile.highQuality => '高质量缩放',
    VideoRenderProfile.sharpenEnhanced => '锐化增强（实验）',
    VideoRenderProfile.fsrUpscale => 'FSR 放大（实验）',
  };

  String get shortLabel => switch (this) {
    VideoRenderProfile.standard => '标准',
    VideoRenderProfile.highQuality => '高质量',
    VideoRenderProfile.sharpenEnhanced => '锐化',
    VideoRenderProfile.fsrUpscale => 'FSR',
  };

  String get description => switch (this) {
    VideoRenderProfile.standard => '兼容优先，使用基础缩放渲染（不切换片源清晰度）',
    VideoRenderProfile.highQuality => 'mpv 内置 spline36 / mitchell 高质量缩放渲染（不切换片源码率）',
    VideoRenderProfile.sharpenEnhanced => 'AMD CAS 对比度自适应锐化，原分辨率与缩放均可生效（不与高质量缩放叠加）',
    VideoRenderProfile.fsrUpscale => 'AMD FSR 边缘重建放大与 RCAS 锐化，放大与原分辨率均可生效（不与其他档位叠加）',
  };

  bool get isExperimental =>
      this == VideoRenderProfile.sharpenEnhanced ||
      this == VideoRenderProfile.fsrUpscale;

  bool get requiresShader => shaders.isNotEmpty;

  List<VideoShaderSpec> get shaders => switch (this) {
    VideoRenderProfile.standard => const [],
    VideoRenderProfile.highQuality => const [],
    VideoRenderProfile.sharpenEnhanced => const [casScaledShaderSpec],
    VideoRenderProfile.fsrUpscale => const [fsrUpscaleShaderSpec],
  };

  /// Built-in mpv scaling properties for each profile.
  ///
  /// Experimental shader profiles keep baseline built-in scaling so shaders
  /// do not double-upscale or over-sharpen on top of `highQuality`.
  Map<String, String> get mpvProperties => switch (this) {
    VideoRenderProfile.highQuality => const {
      'scale': 'spline36',
      'cscale': 'spline36',
      'dscale': 'mitchell',
      'correct-downscaling': 'yes',
      'sigmoid-upscaling': 'yes',
    },
    VideoRenderProfile.standard ||
    VideoRenderProfile.sharpenEnhanced ||
    VideoRenderProfile.fsrUpscale => const {
      'scale': 'bilinear',
      'cscale': 'bilinear',
      'dscale': 'bilinear',
      'correct-downscaling': 'no',
      'sigmoid-upscaling': 'no',
    },
  };

  VideoProfileAvailability availability({
    required bool isWindows,
    required bool isAndroid,
    required bool isEmulator,
    required bool hasNativePlayer,
    bool shadersAvailable = true,
    bool androidShaderVerified = false,
  }) {
    if (!hasNativePlayer) {
      return const VideoProfileAvailability(
        available: false,
        reason: '当前播放后端不支持画质参数调整',
      );
    }
    if (this == VideoRenderProfile.standard) return VideoProfileAvailability.ok;
    if (isEmulator) {
      return VideoProfileAvailability(
        available: false,
        reason: isExperimental
            ? 'Android 模拟器兼容输出不支持实验 shader'
            : 'Android 模拟器兼容输出不支持高质量缩放渲染',
      );
    }
    if (!isExperimental) return VideoProfileAvailability.ok;
    if (!shadersAvailable) {
      return const VideoProfileAvailability(
        available: false,
        reason: '当前构建未内置实验 shader 资源',
      );
    }
    if (isWindows) {
      return VideoProfileAvailability.ok;
    }
    if (isAndroid) {
      if (androidShaderVerified &&
          shaders.every((s) => s.androidRealDeviceEnabled)) {
        return VideoProfileAvailability.ok;
      }
      return const VideoProfileAvailability(
        available: false,
        reason: '当前 Android 设备尚未通过实验 shader 能力校验',
      );
    }
    return const VideoProfileAvailability(
      available: false,
      reason: '当前平台暂不支持该实验画质档位',
    );
  }
}

VideoRenderProfile videoRenderProfileFromKey(String? key) =>
    switch (key?.trim()) {
      'high_quality' => VideoRenderProfile.highQuality,
      'sharpen_enhanced' => VideoRenderProfile.sharpenEnhanced,
      'fsr_upscale' => VideoRenderProfile.fsrUpscale,
      _ => VideoRenderProfile.standard,
    };

class HlsQualityOption {
  const HlsQualityOption({
    required this.uri,
    required this.bandwidth,
    this.width,
    this.height,
    this.averageBandwidth,
    this.codecs,
    this.hasIndependentAudio = false,
  });

  final Uri uri;
  final int? width;
  final int? height;
  final int bandwidth;
  final int? averageBandwidth;
  final String? codecs;
  final bool hasIndependentAudio;

  int get effectiveBandwidth =>
      averageBandwidth != null && averageBandwidth! > 0
      ? averageBandwidth!
      : (bandwidth > 0 ? bandwidth : 0);

  bool get hasResolution =>
      width != null && height != null && width! > 0 && height! > 0;

  String get normalizedUri => normalizeQualityUri(uri);

  /// Stable UI identity combining normalized URI, resolution, and bandwidth.
  String get key =>
      '$normalizedUri|${hasResolution ? '${width}x$height' : 'unknown'}|$effectiveBandwidth';

  String get resolutionLabel {
    if (!hasResolution) return '';
    return '${height!}p';
  }

  String get bitrateLabel => formatBitrate(effectiveBandwidth);

  String get shortLabel {
    if (hasResolution) return resolutionLabel;
    if (effectiveBandwidth > 0) return bitrateLabel;
    return '未知清晰度';
  }

  String get label {
    final res = resolutionLabel;
    final rate = bitrateLabel;
    if (res.isNotEmpty && rate.isNotEmpty) return '$res · $rate';
    if (res.isNotEmpty) return res;
    if (rate.isNotEmpty) return rate;
    return '未知清晰度';
  }

  static String formatBitrate(int bitsPerSecond) {
    if (bitsPerSecond <= 0) return '';
    if (bitsPerSecond >= 1000000) {
      final mbps = bitsPerSecond / 1000000;
      return '${mbps >= 10 ? mbps.toStringAsFixed(0) : mbps.toStringAsFixed(1)} Mbps';
    }
    final kbps = (bitsPerSecond / 1000).round();
    return '$kbps Kbps';
  }

  static String normalizeQualityUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final isDefaultPort =
        !uri.hasPort ||
        (scheme == 'http' && uri.port == 80) ||
        (scheme == 'https' && uri.port == 443);
    final normalized = uri.replace(
      scheme: scheme.isEmpty ? null : scheme,
      host: host.isEmpty ? null : host,
      port: isDefaultPort ? null : uri.port,
      fragment: '',
    );
    return normalized.toString().replaceFirst(RegExp(r'#$'), '');
  }

  static (int, int)? parseResolution(String? value) {
    if (value == null) return null;
    final match = RegExp(r'^\s*(\d+)\s*[xX]\s*(\d+)\s*$').firstMatch(value);
    if (match == null) return null;
    final w = int.tryParse(match.group(1)!);
    final h = int.tryParse(match.group(2)!);
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return (w, h);
  }
}

class HlsQualityCatalog {
  /// Builds an ordered, deduplicated quality catalog from a master playlist.
  ///
  /// Returns an empty list when the master playlist declares independent
  /// `#EXT-X-MEDIA` renditions or audio/subtitle groups so mpv keeps full
  /// control over track association.
  static List<HlsQualityOption> fromMaster(HlsMasterPlaylist? master) {
    if (master == null || master.hasMediaRenditions) return const [];
    final hasIndependentTracks = master.variants.any(
      (variant) =>
          (variant.audioGroup?.trim().isNotEmpty ?? false) ||
          (variant.subtitlesGroup?.trim().isNotEmpty ?? false),
    );
    if (hasIndependentTracks) return const [];

    final byResolution = <String, HlsQualityOption>{};
    final withoutResolution = <String, HlsQualityOption>{};

    for (final variant in master.variants) {
      if (variant.uri.toString().trim().isEmpty) continue;
      final res = HlsQualityOption.parseResolution(variant.resolution);
      final option = HlsQualityOption(
        uri: variant.uri,
        width: res?.$1,
        height: res?.$2,
        bandwidth: variant.bandwidth > 0 ? variant.bandwidth : 0,
        averageBandwidth:
            variant.averageBandwidth != null && variant.averageBandwidth! > 0
            ? variant.averageBandwidth
            : null,
        codecs: variant.codecs,
        hasIndependentAudio: false,
      );
      if (option.hasResolution) {
        final bucket = '${option.width}x${option.height}';
        final existing = byResolution[bucket];
        if (existing == null || _isBetterVariant(option, existing)) {
          byResolution[bucket] = option;
        }
      } else {
        final bucket = option.normalizedUri;
        final existing = withoutResolution[bucket];
        if (existing == null || _isBetterVariant(option, existing)) {
          withoutResolution[bucket] = option;
        }
      }
    }

    final resolved = byResolution.values.toList()
      ..sort((a, b) {
        final heightCmp = (b.height ?? 0).compareTo(a.height ?? 0);
        if (heightCmp != 0) return heightCmp;
        final widthCmp = (b.width ?? 0).compareTo(a.width ?? 0);
        if (widthCmp != 0) return widthCmp;
        final avgCmp = (b.averageBandwidth ?? 0).compareTo(
          a.averageBandwidth ?? 0,
        );
        if (avgCmp != 0) return avgCmp;
        final bwCmp = b.bandwidth.compareTo(a.bandwidth);
        if (bwCmp != 0) return bwCmp;
        return a.key.compareTo(b.key);
      });

    final unresolved = withoutResolution.values.toList()
      ..sort((a, b) {
        final avgCmp = (b.averageBandwidth ?? 0).compareTo(
          a.averageBandwidth ?? 0,
        );
        if (avgCmp != 0) return avgCmp;
        final bwCmp = b.bandwidth.compareTo(a.bandwidth);
        if (bwCmp != 0) return bwCmp;
        return a.key.compareTo(b.key);
      });

    return List.unmodifiable([...resolved, ...unresolved]);
  }

  static bool _isBetterVariant(
    HlsQualityOption candidate,
    HlsQualityOption current,
  ) {
    final candidateAvg = candidate.averageBandwidth ?? 0;
    final currentAvg = current.averageBandwidth ?? 0;
    if (candidateAvg != currentAvg) return candidateAvg > currentAvg;
    if (candidate.bandwidth != current.bandwidth) {
      return candidate.bandwidth > current.bandwidth;
    }
    return false;
  }
}

/// Sample after probing, immediately before opening the target playlist.
class QualitySwitchProgress {
  QualitySwitchProgress({
    required this.targetUri,
    required this.wasPlaying,
    required Duration position,
    required Duration lastPosition,
  }) : start = position > Duration.zero ? position : lastPosition;

  final String targetUri;
  final bool wasPlaying;
  final Duration start;
  Duration? _firstPosition;

  bool confirmed({
    required String? uri,
    required bool hasFrame,
    required Duration position,
  }) {
    if (uri != targetUri || !hasFrame) {
      _firstPosition = null;
      return false;
    }
    if (!wasPlaying) return true;
    // The playlist can update before the old position is reset. Never count
    // that first sample as progress, even if it is already ahead of start.
    if (_firstPosition == null || position < _firstPosition!) {
      _firstPosition = position;
    }
    const advance = Duration(milliseconds: 500);
    return position >= start + advance && position >= _firstPosition! + advance;
  }
}

class VideoProfileCancelled implements Exception {
  const VideoProfileCancelled();
}

/// Checks whether a free-form error string indicates a GLSL/user-shader failure.
bool looksLikeShaderErrorText(String value) {
  final lower = value.toLowerCase();
  return lower.contains('glsl') ||
      lower.contains('shader') ||
      lower.contains('libplacebo') ||
      lower.contains('pass has no hooked textures') ||
      lower.contains('failed to compile') ||
      lower.contains('shader link log') ||
      lower.contains('unrecognized param');
}

/// Classifies an mpv log line as a render/shader failure that must trigger
/// fallback while testing or running an experimental shader profile.
bool isRenderShaderErrorLog({
  required String level,
  required String prefix,
  required String text,
}) {
  final normalizedLevel = level.trim().toLowerCase();
  final normalizedPrefix = prefix.trim().toLowerCase();
  final lowerText = text.trim().toLowerCase();
  final isRenderPrefix =
      normalizedPrefix == 'libmpv_render' ||
      normalizedPrefix == 'vo/gpu' ||
      normalizedPrefix == 'vo/gpu-next' ||
      normalizedPrefix == 'opengl' ||
      normalizedPrefix.startsWith('vo/gpu');

  if (normalizedLevel == 'error' || normalizedLevel == 'fatal') {
    if (isRenderPrefix) return true;
    return looksLikeShaderErrorText('$prefix $text') ||
        (normalizedPrefix.isEmpty && lowerText.contains('unrecognized'));
  }
  if (normalizedLevel == 'warn') {
    if (lowerText.contains('pass has no hooked textures') ||
        lowerText.contains('failed to compile') ||
        lowerText.contains('shader link log') ||
        lowerText.contains('glsl')) {
      return true;
    }
    if ((isRenderPrefix || normalizedPrefix.isEmpty) &&
        lowerText.contains('unrecognized')) {
      return true;
    }
  }
  return false;
}

class VideoRenderSize {
  const VideoRenderSize(this.width, this.height);

  final int width;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is VideoRenderSize &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => '${width}x$height';
}

/// Computes an even-aligned physical-pixel FBO size for Windows `video.setSize`.
///
/// Fits the video's native aspect ratio when [videoWidth] and [videoHeight] are
/// known so mpv does not bake letterbox bars into the texture (preserving
/// Flutter BoxFit modes), while clamping to [minWidth]..[maxWidth] and
/// [minHeight]..[maxHeight].
VideoRenderSize? computeWindowsRenderTargetSize({
  required double logicalWidth,
  required double logicalHeight,
  required double devicePixelRatio,
  int? videoWidth,
  int? videoHeight,
  bool cover = false,
  int minWidth = 320,
  int minHeight = 180,
  int maxWidth = 3840,
  int maxHeight = 2160,
}) {
  if (!logicalWidth.isFinite ||
      !logicalHeight.isFinite ||
      !devicePixelRatio.isFinite ||
      logicalWidth <= 0 ||
      logicalHeight <= 0 ||
      devicePixelRatio <= 0) {
    return null;
  }

  final physW = logicalWidth * devicePixelRatio;
  final physH = logicalHeight * devicePixelRatio;
  if (!physW.isFinite || !physH.isFinite || physW <= 0 || physH <= 0) {
    return null;
  }

  double targetW = physW;
  double targetH = physH;
  if (videoWidth != null &&
      videoHeight != null &&
      videoWidth > 0 &&
      videoHeight > 0) {
    final videoAspect = videoWidth / videoHeight;
    final viewAspect = physW / physH;
    if (cover) {
      if (viewAspect >= videoAspect) {
        targetW = physW;
        targetH = physW / videoAspect;
      } else {
        targetH = physH;
        targetW = physH * videoAspect;
      }
    } else {
      if (viewAspect >= videoAspect) {
        targetH = physH;
        targetW = physH * videoAspect;
      } else {
        targetW = physW;
        targetH = physW / videoAspect;
      }
    }
  }

  if (targetW > maxWidth || targetH > maxHeight) {
    final scale = (maxWidth / targetW) < (maxHeight / targetH)
        ? (maxWidth / targetW)
        : (maxHeight / targetH);
    targetW *= scale;
    targetH *= scale;
  }

  int alignEven(double value, int min, int max) {
    final clamped = value.round().clamp(min, max);
    if (clamped.isEven) return clamped;
    return clamped + 1 <= max ? clamped + 1 : clamped - 1;
  }

  return VideoRenderSize(
    alignEven(targetW, minWidth, maxWidth),
    alignEven(targetH, minHeight, maxHeight),
  );
}

/// Debounces Windows render target size updates and avoids redundant calls.
class VideoViewportSizeSyncer {
  VideoViewportSizeSyncer({
    required this.onSync,
    this.delay = const Duration(milliseconds: 150),
  });

  final Future<void> Function(VideoRenderSize size, {required bool force})
  onSync;
  final Duration delay;

  Timer? _timer;
  VideoRenderSize? _lastApplied;
  VideoRenderSize? _pending;
  bool _pendingForce = false;
  bool _disposed = false;

  VideoRenderSize? get lastApplied => _lastApplied;

  void schedule(VideoRenderSize? size, {bool force = false}) {
    if (_disposed || size == null) return;
    if (!force &&
        _pending == null &&
        _lastApplied == size &&
        !_pendingForce) {
      return;
    }
    if (!force && _pending == size && !_pendingForce) {
      return;
    }
    _pending = size;
    _pendingForce = _pendingForce || force;
    _timer?.cancel();
    _timer = Timer(delay, () {
      if (_disposed) return;
      final next = _pending;
      final mustForce = _pendingForce;
      _pending = null;
      _pendingForce = false;
      if (next == null) return;
      if (!mustForce && _lastApplied == next) return;
      _lastApplied = next;
      unawaited(onSync(next, force: mustForce));
    });
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}

Future<void> confirmShaderOutput({
  required String fileName,
  required bool wasPlaying,
  required Duration Function() position,
  required Future<void> firstFrame,
  required bool Function() hasVideo,
  required Future<String> Function(String) getProperty,
  required bool Function() isCurrent,
  required bool Function() failed,
}) async {
  const limit = Duration(seconds: 7);
  final clock = Stopwatch()..start();
  final start = position();
  var rendered = false;
  var frameFailed = false;
  if (wasPlaying) {
    unawaited(
      firstFrame.then<void>(
        (_) {
          rendered = true;
        },
        onError: (Object _) {
          frameFailed = true;
        },
      ),
    );
  }
  void checkActive() {
    if (!isCurrent()) throw const VideoProfileCancelled();
    if (failed() || frameFailed) throw StateError('实验画质输出失败');
    if (clock.elapsed >= limit) throw TimeoutException('实验画质未能确认视频输出');
  }

  Future<String?> read(String key) async {
    checkActive();
    try {
      return await getProperty(key).timeout(limit - clock.elapsed);
    } catch (_) {
      // mpv may not expose properties until the output has initialized.
      return null;
    }
  }

  final frame = wasPlaying
      ? int.tryParse(await read('estimated-frame-number') ?? '')
      : null;
  while (true) {
    checkActive();
    final advanced =
        rendered &&
        hasVideo() &&
        position() >= start + const Duration(milliseconds: 500) &&
        (frame == null ||
            (int.tryParse(await read('estimated-frame-number') ?? '') ??
                    frame) >
                frame);
    if ((!wasPlaying || advanced) &&
        await read('vo-configured') == 'yes' &&
        (await read('glsl-shaders'))?.contains(fileName) == true) {
      checkActive();
      return;
    }
    checkActive();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Abstract bridge for setting mpv properties and GLSL shader lists.
abstract interface class VideoCommandTarget {
  Future<void> setProperty(String name, String value);
  Future<void> command(List<String> command);
}

typedef ShaderPathResolver = Future<List<String>> Function(
  List<VideoShaderSpec> specs,
);

class VideoProfileApplyResult {
  const VideoProfileApplyResult({
    required this.appliedProfile,
    required this.didFallback,
    this.error,
  });

  final VideoRenderProfile appliedProfile;
  final bool didFallback;
  final Object? error;
}

/// Applies built-in mpv scaling properties and optional experimental shaders.
///
/// Clears `glsl-shaders` before switching so experimental shaders never stack
/// with each other or with `highQuality` built-in upscaling.
class VideoRenderProfileApplier {
  const VideoRenderProfileApplier({required this.target, this.resolveShaders});

  final VideoCommandTarget target;
  final ShaderPathResolver? resolveShaders;

  Future<VideoProfileApplyResult> apply(
    VideoRenderProfile profile, {
    VideoRenderProfile fallback = VideoRenderProfile.standard,
    Future<void> Function()? verifyShader,
    bool Function()? isCurrent,
  }) async {
    try {
      await _applyUnsafe(profile, isCurrent);
      if (profile.requiresShader) await verifyShader?.call();
      return VideoProfileApplyResult(
        appliedProfile: profile,
        didFallback: false,
      );
    } on VideoProfileCancelled {
      rethrow;
    } catch (error) {
      if (isCurrent?.call() == false) throw const VideoProfileCancelled();
      final safeFallback = fallback.requiresShader
          ? VideoRenderProfile.standard
          : fallback;
      try {
        await clearShaders();
        for (final entry in safeFallback.mpvProperties.entries) {
          await target.setProperty(entry.key, entry.value);
        }
      } catch (_) {
        // Keep the original failure as the primary diagnostic.
      }
      return VideoProfileApplyResult(
        appliedProfile: safeFallback,
        didFallback: true,
        error: error,
      );
    }
  }

  Future<void> clearShaders() =>
      target.command(const ['change-list', 'glsl-shaders', 'clr', '']);

  Future<void> _applyUnsafe(
    VideoRenderProfile profile,
    bool Function()? isCurrent,
  ) async {
    void checkActive() {
      if (isCurrent?.call() == false) throw const VideoProfileCancelled();
    }

    checkActive();
    await clearShaders();
    for (final entry in profile.mpvProperties.entries) {
      checkActive();
      await target.setProperty(entry.key, entry.value);
    }
    if (profile.shaders.isEmpty) return;
    final resolver = resolveShaders;
    if (resolver == null) {
      throw StateError('未配置实验 shader 资源加载器');
    }
    final paths = await resolver(profile.shaders);
    if (paths.length != profile.shaders.length ||
        paths.any((path) => path.trim().isEmpty)) {
      throw StateError('实验 shader 资源不完整');
    }
    for (final path in paths) {
      checkActive();
      await target.command(['change-list', 'glsl-shaders', 'append', path]);
    }
  }
}
