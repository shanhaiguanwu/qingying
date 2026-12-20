import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 退出播放页时留下的最后一帧，按“片源 + 影片”落盘。
///
/// 文件名不依赖数据库，历史记录被移除时调用方要一并删除对应文件。
class WatchFrames {
  /// 测试可覆盖的根目录；为空时用应用文档目录。
  static Directory? root;

  /// 最多保留的帧数，超出后按修改时间删掉最旧的。
  static const keep = 40;

  /// 每次删除/清空都递增，供异步补帧在保存前确认结果未过期。
  static int _revision = 0;
  static int get revision => _revision;

  static Future<Directory> _directory() async {
    final base = root ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'watch-frames'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static String _name(String source, String filmId) =>
      '${sha1.convert(utf8.encode('$source::$filmId'))}.jpg';

  /// 黑帧检测：缩到很小再抽样，平均亮度低于阈值就判为黑帧。
  /// 解码失败时返回 false，交给显示层回退，不在这里拦下正常的帧。
  static Future<bool> isMostlyBlack(Uint8List bytes, {double threshold = 8}) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 32,
        targetHeight: 18,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      if (data == null) return false;
      final pixels = data.buffer.asUint8List();
      var sum = 0, count = 0;
      for (var i = 0; i + 2 < pixels.length; i += 4) {
        sum += pixels[i] + pixels[i + 1] + pixels[i + 2];
        count += 3;
      }
      return count > 0 && sum / count < threshold;
    } catch (_) {
      return false;
    }
  }

  static Future<File?> file(String source, String filmId) async {
    try {
      final dir = await _directory();
      final f = File(p.join(dir.path, _name(source, filmId)));
      return await f.exists() ? f : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(
    String source,
    String filmId,
    Uint8List bytes,
  ) async {
    final dir = await _directory();
    final target = File(p.join(dir.path, _name(source, filmId)));
    // 先写临时文件再改名，避免读到写了一半的图。
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (Platform.isWindows && await target.exists()) {
      // Windows 不允许 rename 用新文件直接替换已有目标。先把旧帧移到
      // 备份名，替换失败时恢复，避免第二次保存静默留下旧封面。
      final backup = File('${target.path}.bak');
      if (await backup.exists()) await backup.delete();
      await target.rename(backup.path);
      try {
        await tmp.rename(target.path);
        await backup.delete();
      } catch (_) {
        if (!await target.exists() && await backup.exists()) {
          await backup.rename(target.path);
        }
        rethrow;
      }
    } else {
      await tmp.rename(target.path);
    }
    await _prune(dir);
  }

  static Future<void> remove(String source, String filmId) async {
    _revision++;
    try {
      final dir = await _directory();
      final f = File(p.join(dir.path, _name(source, filmId)));
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<void> clear() async {
    _revision++;
    try {
      final dir = await _directory();
      await for (final e in dir.list()) {
        if (e is File) await e.delete();
      }
    } catch (_) {}
  }

  static Future<void> _prune(Directory dir) async {
    final files = <File>[];
    await for (final e in dir.list()) {
      if (e is File && e.path.endsWith('.jpg')) files.add(e);
    }
    if (files.length <= keep) return;
    final stamps = <(File, DateTime)>[];
    for (final f in files) {
      try {
        stamps.add((f, (await f.stat()).modified));
      } catch (_) {}
    }
    stamps.sort((a, b) => b.$2.compareTo(a.$2));
    for (final s in stamps.skip(keep)) {
      try {
        await s.$1.delete();
      } catch (_) {}
    }
  }
}
