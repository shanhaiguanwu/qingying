import 'dart:async';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../domain/models.dart';
import '../platform/video_output.dart';
import 'hls_ads.dart';
import 'line_probe.dart';
import 'media_probe.dart';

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

  static Future<LineProbePlayback> confirm(
    Episode media, {
    required bool Function() alive,
    Duration window = confirmWindow,
  }) async {
    Player? player;
    VideoController? controller;
    PlaylistServer? server;
    StreamSubscription<String>? errors;
    var playerReleased = false;
    var serverClosed = false;
    try {
      final clean = media is CheckedEpisode ? media.playlist : null;
      if (clean != null) {
        try {
          server = await PlaylistServer.open(clean).timeout(_setupTimeout);
        } on Object {
          server = null;
        }
      }

      // Setup: a device that cannot start a second decoder is not a broken
      // line, so every setup failure stays pending instead of failing.
      try {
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
        await controller.platform.future.timeout(_setupTimeout);
        await player.setVolume(0).timeout(_setupTimeout);
      } on Object {
        return LineProbePlayback.unavailable;
      }

      final messages = <String>[];
      errors = player.stream.error.listen(messages.add);
      try {
        await player
            .open(
              Media(server?.url ?? media.url, httpHeaders: media.headers),
              play: true,
            )
            .timeout(_openTimeout);
      } on Object {
        return LineProbePlayback.rejected;
      }

      final start = player.state.position;
      final end = DateTime.now().add(window);
      while (alive() && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(_poll);
        if (!alive()) return LineProbePlayback.unavailable;
        if (messages.isNotEmpty) return LineProbePlayback.rejected;
        final state = player.state;
        // Real picture, valid size and duration, natural progress, no error.
        if (state.playing &&
            (state.width ?? 0) > 0 &&
            state.duration > Duration.zero &&
            state.position > start + _naturalProgress) {
          return LineProbePlayback.confirmed;
        }
      }
      return alive()
          ? LineProbePlayback.rejected
          : LineProbePlayback.unavailable;
    } finally {
      try {
        await errors?.cancel();
      } on Object {
        // The subscription is best-effort cleanup.
      }
      if (player != null && !playerReleased) {
        playerReleased = true;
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
      }
      if (server != null && !serverClosed) {
        serverClosed = true;
        try {
          await server.close();
        } on Object {
          // The temporary playlist server is best-effort cleanup.
        }
      }
    }
  }
}
