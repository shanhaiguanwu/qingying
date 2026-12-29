import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
// media_kit_video 2.0.1 exposes the surface listener and its lock only here.
// ignore: implementation_imports
import 'package:media_kit_video/src/video_controller/android_video_controller/real.dart';

import 'native_bridge.dart';
import 'video_quality.dart';

class MediaKitVideoCommandTarget implements VideoCommandTarget {
  const MediaKitVideoCommandTarget(this.player);

  final NativePlayer player;

  @override
  Future<void> setProperty(String name, String value) =>
      player.setProperty(name, value);

  @override
  Future<void> command(List<String> command) => player.command(command);
}

class VideoOutput {
  static Future<void> disposePlayer(
    Player player, {
    required VideoController? controller,
  }) async {
    try {
      if (Platform.isAndroid && controller != null) {
        // A half-initialized controller may never complete its platform
        // future; bound that wait so player.dispose still runs and the
        // detached player is not leaked behind a plugin stall.
        Object? output;
        try {
          output = await controller.platform.future.timeout(
            const Duration(seconds: 2),
          );
        } on TimeoutException {
          output = null;
        }
        if (output is AndroidVideoController) {
          // A surface update can seek after several asynchronous property writes.
          // Detach both producers, then wait for already queued updates to finish.
          output.wid.removeListener(output.widListener);
          await output.videoParamsSubscription?.cancel();
          await output.lock.synchronized(() {});
        }
      }
    } finally {
      await player.dispose();
    }
  }

  static Future<bool> supportsAndroidShaders(Player player) async {
    final native = player.platform;
    if (native is! NativePlayer) return false;
    try {
      final output = await native.getProperty('current-vo');
      return (output == 'gpu' || output == 'gpu-next') &&
          await native.getProperty('vo-configured') == 'yes';
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isEmulator() async {
    try {
      return await NativeBridge.invoke<bool>('isEmulator') ?? false;
    } catch (_) {
      // Other platforms keep the player's default output.
      return false;
    }
  }

  static Future<VideoControllerConfiguration> configuration() async {
    final emulator = await isEmulator();
    // Recent Android emulator images reject mpv's EGL context attributes.
    // MediaCodec can render to the same Surface without that GL context.
    return emulator
        ? const VideoControllerConfiguration(
            vo: 'mediacodec_embed',
            hwdec: 'mediacodec',
          )
        : const VideoControllerConfiguration();
  }

  static VideoCommandTarget? commandTarget(Player player) {
    final platform = player.platform;
    if (platform is NativePlayer) {
      return MediaKitVideoCommandTarget(platform);
    }
    return null;
  }
}
