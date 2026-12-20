import 'dart:convert';
import 'dart:io';

import 'package:qingying/data/hls_ads.dart';

void main(List<String> args) {
  final base = Uri.parse('https://local.invalid/show/index.m3u8');
  final files = <String>[];
  for (final dir in args) {
    for (final e in Directory(dir).listSync()) {
      if (e is File && e.path.endsWith('.m3u8')) files.add(e.path);
    }
  }
  files.sort();
  for (final f in files) {
    final text = File(f).readAsStringSync();
    if (!text.contains('#EXT-X-ENDLIST')) continue;
    final clean = CleanPlaylist.filter(base, text);
    print(jsonEncode({
      'name': f.replaceAll('\\', '/').split('/').last,
      'dir': f.replaceAll('\\', '/').split('/')[f.replaceAll('\\', '/').split('/').length - 2],
      'clean': clean == null ? null : {'removedMs': clean.removedMs, 'originalMs': clean.originalMs, 'cuts': clean.cuts.map((e) => [e.$1, e.$2]).toList()},
    }));
  }
}
