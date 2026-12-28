import 'dart:async';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_state.dart';
import '../domain/models.dart';
import '../platform/video_output.dart';
import 'hls_ads.dart';
import 'media_probe.dart';
import 'source_recovery.dart';
import 'watch_frames.dart';

typedef WatchFrameCapture = Future<bool> Function(
  AppState app,
  WatchEntry entry,
);

/// Backfills a Continue Watching thumbnail from the saved playback position.
///
/// Only entries passed by the Continue Watching list are eligible: callers
/// have already established that a watch record exists. The work is serialized
/// and best-effort; failures leave the existing poster/placeholder alone.
class WatchFrameBackfill {
  /// Test hook; production always uses [_capture].
  static WatchFrameCapture? captureOverride;

  static const _resolveTimeout = Duration(seconds: 8);
  static const _playerTimeout = Duration(seconds: 5);
  static const _screenshotTimeout = Duration(seconds: 2);
  static const _maxFrameBytes = 2 * 1024 * 1024;

  static final Set<String> _queued = <String>{};
  static final Set<String> _attempted = <String>{};
  static final List<_BackfillTask> _queue = <_BackfillTask>[];
  static final Map<String, _BackfillTask> _inflight = <String, _BackfillTask>{};
  static bool _pumping = false;

  static bool _eligible(WatchEntry entry) =>
      entry.positionMs > 0 &&
      entry.durationMs > 0 &&
      entry.line >= 0 &&
      entry.line < entry.film.lines.length &&
      entry.episode >= 0 &&
      entry.episode < entry.film.lines[entry.line].episodes.length;

  static String _key(AppState app, WatchEntry entry) =>
      '${app.sourceId}\u0000${entry.film.id}\u0000${entry.line}\u0000'
      '${entry.episode}\u0000${entry.positionMs ~/ 1000}';

  /// Starts (or joins) one background attempt for a watch record's card.
  ///
  /// Returns true only when a new frame was saved. Attempts are deduplicated
  /// for the same source, film, line, episode and second of progress.
  static Future<bool> request(AppState app, WatchEntry entry) {
    if (!_eligible(entry)) return Future<bool>.value(false);
    final key = _key(app, entry);
    if (_attempted.contains(key)) return Future<bool>.value(false);
    final pending = _inflight[key];
    if (pending != null) return pending.result.future;
    _queued.add(key);
    final task = _BackfillTask(app, entry, key);
    _inflight[key] = task;
    _queue.add(task);
    unawaited(_pump());
    return task.result.future;
  }

  static Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        final task = _queue.removeAt(0);
        bool saved = false;
        try {
          saved = await (captureOverride ?? _capture)(task.app, task.entry);
        } on Object {
          saved = false;
        }
        _queued.remove(task.key);
        _inflight.remove(task.key);
        _attempted.add(task.key);
        if (!task.result.isCompleted) task.result.complete(saved);
      }
    } finally {
      _pumping = false;
    }
  }

  /// Drops dedupe history for a deleted watch record so a later re-add may
  /// request a fresh frame. In-flight work is invalidated by WatchFrames'
  /// revision check before it can save.
  static void forget(String source, String filmId) {
    _attempted.removeWhere(
      (key) => key.startsWith('$source\u0000$filmId\u0000'),
    );
  }

  static void forgetAll() {
    _attempted.clear();
  }

  /// Only for tests: clears queued state and removes the capture override.
  static void resetForTest() {
    _queued.clear();
    _attempted.clear();
    _queue.clear();
    _inflight.clear();
    _pumping = false;
    captureOverride = null;
  }

  static Future<bool> _capture(AppState app, WatchEntry entry) async {
    final film = entry.film;
    final line = film.lines[entry.line];
    final episode = line.episodes[entry.episode];
    final revision = WatchFrames.revision;
    Player? player;
    VideoController? controller;
    PlaylistServer? server;
    try {
      final source = await app.provider
          .resolveEpisode(recoveryFilmForLine(film, line), line, episode)
          .timeout(_resolveTimeout);
      final media = await MediaProbe.prepare(
        source,
        filterAds: app.filterAds,
      ).timeout(_resolveTimeout);
      final clean = media is CheckedEpisode ? media.playlist : null;
      if (clean != null) {
        try {
          server = await PlaylistServer.open(clean).timeout(_playerTimeout);
        } on Exception {
          server = null;
        }
      }
      var start = entry.positionMs;
      if (clean != null &&
          server != null &&
          entry.durationMs > 0 &&
          (entry.durationMs - clean.originalMs).abs() <
              (clean.removedMs ~/ 2).clamp(0, 2000)) {
        start = clean.fromOriginal(start);
      }
      if (entry.durationMs > 1000 && start >= entry.durationMs) {
        start = entry.durationMs - 1000;
      }
      if (start <= 0) start = 1;

      player = Player(
        configuration: const PlayerConfiguration(
          title: '清影',
          bufferSize: 16 * 1024 * 1024,
        ),
      );
      controller = VideoController(
        player,
        configuration: await VideoOutput.configuration(),
      );
      await controller.platform.future.timeout(_playerTimeout);
      await player.setVolume(0).timeout(_playerTimeout);
      await player
          .open(
            Media(
              server?.url ?? media.url,
              httpHeaders: media.headers,
              start: Duration(milliseconds: start),
            ),
            play: true,
          )
          .timeout(_resolveTimeout);
      await controller.waitUntilFirstFrameRendered.timeout(_playerTimeout);
      await player.pause().timeout(_playerTimeout);
      final bytes = await player
          .screenshot(format: 'image/jpeg')
          .timeout(_screenshotTimeout);
      if (bytes == null ||
          bytes.length < 1024 ||
          bytes.length > _maxFrameBytes) {
        return false;
      }
      if (await WatchFrames.isMostlyBlack(bytes)) return false;
      // The history may have been removed while the frame was being decoded.
      if (revision != WatchFrames.revision) return false;
      if (await app.library.lastWatch(app.sourceId, film) == null) return false;
      await WatchFrames.save(app.sourceId, film.id, bytes);
      if (await app.library.lastWatch(app.sourceId, film) == null) {
        await WatchFrames.remove(app.sourceId, film.id);
        return false;
      }
      return true;
    } on Object {
      return false;
    } finally {
      try {
        if (player != null) {
          await VideoOutput.disposePlayer(player, controller: controller);
        }
      } on Object {
        // Disposal is best-effort after a failed capture.
      }
      try {
        await server?.close();
      } on Object {
        // The local playlist server is also best-effort cleanup.
      }
    }
  }
}

class _BackfillTask {
  _BackfillTask(this.app, this.entry, this.key);
  final AppState app;
  final WatchEntry entry;
  final String key;
  final Completer<bool> result = Completer<bool>();
}
