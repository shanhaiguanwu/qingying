import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

  static Future<Directory> _directory() async {
    final base = root ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'watch-frames'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static String _name(String source, String filmId) =>
      '${sha1.convert(utf8.encode('$source::$filmId'))}.jpg';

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
    await tmp.rename(target.path);
    await _prune(dir);
  }

  static Future<void> remove(String source, String filmId) async {
    try {
      final dir = await _directory();
      final f = File(p.join(dir.path, _name(source, filmId)));
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<void> clear() async {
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
