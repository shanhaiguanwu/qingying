import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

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
