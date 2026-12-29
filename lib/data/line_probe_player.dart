import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../domain/models.dart';
import '../platform/video_output.dart';
import 'hls_ads.dart';
import 'line_probe.dart';
import 'media_probe.dart';

/// Evidence observed for one confirmation attempt. Kept as a pure value so
/// every boundary can be verified without a decoder.
class LineProbePlaybackEvidence {
  final bool alive;
  final bool hasVideoFrame;
  final num? width;
  final num? height;
  final Duration duration;
  final bool playing;
  final Duration position;
  final Duration baseline;
  final bool hasError;
  final Duration naturalProgress;

  const LineProbePlaybackEvidence({
    required this.alive,
    required this.hasVideoFrame,
    required this.width,
    required this.height,
    required this.duration,
    required this.playing,
    required this.position,
    required this.baseline,
    required this.hasError,
    this.naturalProgress = const Duration(milliseconds: 500),
  });
}

/// A muted verification player confirms only when this exact open produced a
/// real frame, positive size and duration, is still playing without errors,
/// and advanced naturally for strictly more than 500 ms after its baseline.
bool lineProbePlaybackConfirmed(LineProbePlaybackEvidence evidence) {
  if (!evidence.alive) return false;
  if (!evidence.hasVideoFrame) return false;
  if ((evidence.width ?? 0) <= 0) return false;
  if ((evidence.height ?? 0) <= 0) return false;
  if (evidence.duration <= Duration.zero) return false;
  if (!evidence.playing) return false;
  if (evidence.hasError) return false;
  return evidence.position - evidence.baseline > evidence.naturalProgress;
}

/// Tracks the natural progress baseline after open. Any backward jump (for
/// example the Android surface listener re-seeking to the current position)
/// resets the baseline so progress before the seek cannot count.
class LineProbePlaybackProgress {
  final Duration naturalProgress;
  Duration? _baseline;
  Duration? _latest;

  LineProbePlaybackProgress({
    this.naturalProgress = const Duration(milliseconds: 500),
  });

  Duration? get baseline => _baseline;
  Duration? get latest => _latest;

  void begin(Duration position) {
    _baseline = position;
    _latest = position;
  }

  void relocate(Duration position) {
    _baseline = position;
    _latest = position;
  }

  void observe(Duration position) {
    final latest = _latest;
    if (_baseline == null || latest == null) {
      begin(position);
      return;
    }
    if (position < latest) {
      _baseline = position;
    }
    _latest = position;
  }

  bool get progressed {
    final baseline = _baseline;
    final latest = _latest;
    if (baseline == null || latest == null) return false;
    return latest - baseline > naturalProgress;
  }
}

/// A captured frame is valid when it is non-empty image data. A valid
/// all-black encoded frame is still a frame; only empty or malformed data is
/// rejected here.
bool lineProbeFrameLooksValid(Uint8List? bytes) {
  if (bytes == null || bytes.length < 1024) return false;
  final jpeg = bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;
  final png = bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A;
  return jpeg || png;
}

/// Tracks the decoded `estimated-frame-number` fallback for Android
/// mediacodec_embed outputs. A single static sample, repeated zero, negative
/// or null value never counts; only a strict increase between samples taken
/// after open and natural progress are established confirms a real frame.
class LineProbeFrameCounterGate {
  int? _baseline;
  int _samples = 0;
  bool _incremented = false;

  int? get baseline => _baseline;
  int get samples => _samples;
  bool get hasBaseline => _baseline != null;
  bool get incremented => _incremented;

  /// Returns true only when [sample] is valid and strictly greater than the
  /// first accepted sample. The first valid sample only establishes baseline.
  bool observe(int? sample) {
    if (sample == null || sample < 0) return false;
    _samples++;
    final baseline = _baseline;
    if (baseline == null) {
      _baseline = sample;
      return false;
    }
    if (sample > baseline) {
      _baseline = sample;
      _incremented = true;
      return true;
    }
    return false;
  }

  void reset() {
    _baseline = null;
    _samples = 0;
    _incremented = false;
  }
}

/// Generic single-owner lease for a resource opened asynchronously with a
/// timeout. If open finishes late after [wait] timed out, or after [close],
/// the lease closes that late value exactly once; close errors are swallowed
/// so cleanup of the remaining resources can continue.
class LineProbeServerLease<T> {
  late final Future<void> Function(T value) _close;
  T? _value;
  late final Future<T?> _pending;
  bool _closed = false;
  bool _abandoned = false;

  LineProbeServerLease({
    required Future<T> Function() open,
    required Future<void> Function(T value) close,
  }) {
    _close = close;
    _pending = open().then<T?>(
      (value) {
        if (_closed || _abandoned) {
          unawaited(_closeQuietly(value));
        } else {
          _value = value;
        }
        return value;
      },
      onError: (Object _, StackTrace _) => null,
    );
  }

  bool get isClosed => _closed;
  T? get value => _value;

  Future<void> wait(Duration timeout) async {
    if (_closed) return;
    try {
      final value = await _pending.timeout(timeout);
      if (value == null || _closed) return;
      _value = value;
    } on TimeoutException {
      // The pending completion remains owned by this lease and will close the
      // late value as soon as it is created.
      _abandoned = true;
    } on Object {
      // Open failures fall back to the caller's original media URL.
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final value = _value;
    _value = null;
    if (value != null) await _closeQuietly(value);
  }

  Future<void> _closeQuietly(T value) async {
    try {
      await _close(value);
    } on Object {
      // Cleanup is best-effort so remaining resources are still released.
    }
  }
}

/// Short muted playback used to confirm that one candidate really plays.
///
/// It always creates its own player and never touches the page player, the
/// watch history, screenshots, ad statistics or the preferred line.
class LineProbePlayer {
  static const confirmWindow = Duration(seconds: 7);
  static const _setupTimeout = Duration(seconds: 5);
  static const _openTimeout = Duration(seconds: 8);
  static const _stopTimeout = Duration(seconds: 2);
  static const _poll = Duration(milliseconds: 200);
  static const _naturalProgress = Duration(milliseconds: 500);
  static const _screenshotTimeout = Duration(milliseconds: 1500);
  static const _maxScreenshotAttempts = 2;

  static void _ensureNextFrame() {
    try {
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {});
      binding.scheduleFrame();
    } on Object {
      // A host without a frame scheduler falls back to the setup timeout.
    }
  }

  static Future<int?> _readFrameCounter(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return null;
    try {
      final value = await platform
          .getProperty('estimated-frame-number')
          .timeout(const Duration(milliseconds: 500));
      return int.tryParse(value.trim());
    } on Object {
      return null;
    }
  }

  static Future<LineProbePlayback> confirm(
    Episode media, {
    required bool Function() alive,
    Duration window = confirmWindow,
  }) async {
    Player? player;
    VideoController? controller;
    LineProbeServerLease<PlaylistServer>? lease;
    StreamSubscription<String>? errors;
    final messages = <String>[];
    try {
      final clean = media is CheckedEpisode ? media.playlist : null;
      if (clean != null) {
        lease = LineProbeServerLease<PlaylistServer>(
          open: () => PlaylistServer.open(clean),
          close: (server) => server.close(),
        );
        await lease.wait(_setupTimeout);
        if (!alive()) return LineProbePlayback.unavailable;
      }

      // Setup: a device that cannot start a second decoder is not a broken
      // line, so every setup failure stays pending instead of failing.
      var configuredVo = '';
      try {
        final configuration = await VideoOutput.configuration().timeout(
          _setupTimeout,
        );
        if (!alive()) return LineProbePlayback.unavailable;
        configuredVo = configuration.vo ?? '';
        player = Player(
          configuration: const PlayerConfiguration(
            title: '清影',
            bufferSize: 16 * 1024 * 1024,
          ),
        );
        controller = VideoController(player, configuration: configuration);
        // VideoController waits for a post-frame callback before creating the
        // native output. Make sure this background player gets a next frame.
        _ensureNextFrame();
        await controller.platform.future.timeout(_setupTimeout);
        if (!alive()) return LineProbePlayback.unavailable;
        await player.setVolume(0).timeout(_setupTimeout);
        if (!alive()) return LineProbePlayback.unavailable;
      } on Object {
        return LineProbePlayback.unavailable;
      }
      final activePlayer = player;

      errors = activePlayer.stream.error.listen((value) {
        if (value.trim().isNotEmpty) messages.add(value);
      });
      try {
        await activePlayer
            .open(
              Media(
                lease?.value?.url ?? media.url,
                httpHeaders: media.headers,
              ),
              play: true,
            )
            .timeout(_openTimeout);
      } on Object {
        if (!alive()) return LineProbePlayback.unavailable;
        return LineProbePlayback.rejected;
      }
      if (!alive()) return LineProbePlayback.unavailable;
      if (messages.isNotEmpty) return LineProbePlayback.rejected;

      // Baseline is captured after open completed. A seek or a plugin-driven
      // surface re-attach that moves backward resets it in observe().
      final progress = LineProbePlaybackProgress(
        naturalProgress: _naturalProgress,
      )..begin(activePlayer.state.position);
      final androidEmbed = Platform.isAndroid && configuredVo == 'mediacodec_embed';
      final counterGate = LineProbeFrameCounterGate();
      final watch = Stopwatch()..start();
      var attempts = 0;
      var counterMode = false;
      var counterNulls = 0;
      while (alive() && watch.elapsed < window) {
        if (messages.isNotEmpty) return LineProbePlayback.rejected;
        var state = activePlayer.state;
        progress.observe(state.position);
        bool baseReady() => lineProbePlaybackConfirmed(
          LineProbePlaybackEvidence(
            alive: alive(),
            hasVideoFrame: true,
            width: state.width,
            height: state.height,
            duration: state.duration,
            playing: state.playing,
            position: state.position,
            baseline: progress.baseline ?? Duration.zero,
            hasError: messages.isNotEmpty,
          ),
        );
        if (baseReady()) {
          bool? frameOk;
          if (counterMode) {
            final sample = await _readFrameCounter(activePlayer);
            if (!alive()) return LineProbePlayback.unavailable;
            if (sample == null) {
              counterNulls++;
              if (counterNulls >= _maxScreenshotAttempts) {
                return LineProbePlayback.unavailable;
              }
            } else {
              counterNulls = 0;
              frameOk = counterGate.observe(sample);
              debugPrint(
                'LINE_PROBE_EMBED sample=$sample '
                'baseline=${counterGate.baseline} frame=$frameOk',
              );
            }
          } else if (attempts < _maxScreenshotAttempts) {
            attempts++;
            try {
              final bytes = await activePlayer
                  .screenshot(format: 'image/jpeg')
                  .timeout(_screenshotTimeout);
              if (!alive()) return LineProbePlayback.unavailable;
              frameOk = lineProbeFrameLooksValid(bytes);
            } on Object {
              if (!alive()) return LineProbePlayback.unavailable;
              frameOk = false;
            }
            if (!frameOk && androidEmbed) {
              // mediacodec_embed cannot read frames back through screenshot.
              // Observe decoded frame progress after open and natural progress
              // are established; the first sample only sets the baseline and a
              // later strictly larger sample is required.
              final sample = await _readFrameCounter(activePlayer);
              if (!alive()) return LineProbePlayback.unavailable;
              if (sample == null) {
                counterNulls++;
                if (attempts >= _maxScreenshotAttempts &&
                    counterNulls >= _maxScreenshotAttempts) {
                  return LineProbePlayback.unavailable;
                }
              } else {
                counterNulls = 0;
                counterMode = true;
                frameOk = counterGate.observe(sample);
                debugPrint(
                  'LINE_PROBE_EMBED screenshot_empty attempt=$attempts '
                  'sample=$sample baseline=${counterGate.baseline} '
                  'frame=$frameOk',
                );
              }
            }
          } else if (androidEmbed) {
            counterMode = true;
          }
          if (messages.isNotEmpty) return LineProbePlayback.rejected;
          if (!alive()) return LineProbePlayback.unavailable;
          state = activePlayer.state;
          progress.observe(state.position);
          final confirmed = lineProbePlaybackConfirmed(
            LineProbePlaybackEvidence(
              alive: alive(),
              hasVideoFrame: frameOk ?? false,
              width: state.width,
              height: state.height,
              duration: state.duration,
              playing: state.playing,
              position: state.position,
              baseline: progress.baseline ?? Duration.zero,
              hasError: messages.isNotEmpty,
            ),
          );
          if (confirmed) {
            debugPrint(
              'LINE_PROBE_EVIDENCE width=${state.width} '
              'height=${state.height} duration_ms=${state.duration.inMilliseconds} '
              'position_ms=${state.position.inMilliseconds} '
              'baseline_ms=${progress.baseline?.inMilliseconds} '
              'frame=$frameOk counter_baseline=${counterGate.baseline} '
              'errors=${messages.length}',
            );
            return LineProbePlayback.confirmed;
          }
          if (frameOk == false &&
              attempts >= _maxScreenshotAttempts &&
              !androidEmbed) {
            // The output can read frames, so an empty capture means the media
            // did not produce a usable picture.
            return LineProbePlayback.rejected;
          }
        }
        final left = window - watch.elapsed;
        if (left <= Duration.zero) break;
        await Future<void>.delayed(left < _poll ? left : _poll);
      }
      if (!alive()) return LineProbePlayback.unavailable;
      debugPrint(
        'LINE_PROBE_RESULT rejected width=${player.state.width} '
        'height=${player.state.height} '
        'position_ms=${player.state.position.inMilliseconds} '
        'errors=${messages.length}',
      );
      return LineProbePlayback.rejected;
    } finally {
      try {
        await errors?.cancel();
      } on Object {
        // The subscription is best-effort cleanup.
      }
      if (player != null) {
        final releaseWatch = Stopwatch()..start();
        try {
          await player.stop().timeout(_stopTimeout);
        } on Object {
          // Stopping is best-effort before disposal.
        }
        try {
          await VideoOutput.disposePlayer(player, controller: controller);
        } on Object {
          // Disposal is best-effort after a failed confirmation.
        }
        debugPrint(
          'LINE_PROBE_PLAYER_RELEASE ms=${releaseWatch.elapsedMilliseconds}',
        );
      }
      if (lease != null) {
        try {
          await lease.close();
        } on Object {
          // The temporary playlist server is best-effort cleanup.
        }
      }
    }
  }
}
