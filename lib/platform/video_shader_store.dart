import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'video_quality.dart';

typedef ShaderAssetLoader = Future<Uint8List> Function(String assetPath);
typedef ShaderDirectoryProvider = Future<Directory> Function();

/// Copies bundled GLSL shader assets to an app-readable directory and verifies
/// their SHA-256 digests so mpv can load them by absolute filesystem path.
class VideoShaderStore {
  VideoShaderStore({
    ShaderAssetLoader? loadAssetBytes,
    ShaderDirectoryProvider? directoryProvider,
  }) : _loadAssetBytes = loadAssetBytes ?? _defaultLoadAssetBytes,
       _directoryProvider = directoryProvider ?? _defaultDirectoryProvider;

  final ShaderAssetLoader _loadAssetBytes;
  final ShaderDirectoryProvider _directoryProvider;

  static Future<Uint8List> _defaultLoadAssetBytes(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static Future<Directory> _defaultDirectoryProvider() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'shaders'));
  }

  /// Resolves absolute filesystem paths for [specs], copying missing or
  /// modified files atomically.
  Future<List<String>> resolvePaths(List<VideoShaderSpec> specs) async {
    if (specs.isEmpty) return const [];
    final dir = await _directoryProvider();
    await dir.create(recursive: true);
    final paths = <String>[];
    for (final spec in specs) {
      paths.add(await _ensureFile(dir, spec));
    }
    return paths;
  }

  /// Returns true if all [specs] can be loaded from the asset bundle.
  Future<bool> hasAssets(List<VideoShaderSpec> specs) async {
    for (final spec in specs) {
      try {
        final bytes = await _loadAssetBytes(spec.assetPath);
        if (bytes.isEmpty) return false;
        if (spec.sha256 != null && _sha256Hex(bytes) != spec.sha256) {
          return false;
        }
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  Future<String> _ensureFile(Directory dir, VideoShaderSpec spec) async {
    final safeName = p.basename(spec.fileName);
    final target = File(p.join(dir.path, safeName));
    final expectedSha = spec.sha256?.toLowerCase();

    if (expectedSha != null && await target.exists()) {
      final existingBytes = await target.readAsBytes();
      if (_sha256Hex(existingBytes) == expectedSha) {
        return target.absolute.path;
      }
    }

    final assetBytes = await _loadAssetBytes(spec.assetPath);
    if (assetBytes.isEmpty) {
      throw StateError('Shader 资源为空：${spec.fileName}');
    }
    final actualSha = _sha256Hex(assetBytes);
    if (expectedSha != null && actualSha != expectedSha) {
      throw StateError('Shader 资源校验失败：${spec.fileName}');
    }

    if (await target.exists()) {
      final existingBytes = await target.readAsBytes();
      if (_sha256Hex(existingBytes) == actualSha) {
        return target.absolute.path;
      }
    }

    final temp = File('${target.path}.tmp');
    await temp.writeAsBytes(assetBytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await temp.rename(target.path);
    return target.absolute.path;
  }

  static String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();
}
