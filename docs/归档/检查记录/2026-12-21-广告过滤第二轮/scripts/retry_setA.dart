import 'dart:convert';
import 'dart:io';

import 'package:qingying/data/media_probe.dart';
import 'package:qingying/domain/models.dart';

Future<void> main(List<String> args) async {
  final prior = jsonDecode(File(args[0]).readAsStringSync()) as Map<String, dynamic>;
  final resultMap = <String, dynamic>{for (final r in (prior['results'] as List)) '${r['code']}/${r['vid']}/${r['epName']}': Map<String, dynamic>.from(r as Map)};
  final input = jsonDecode(File(args[1]).readAsStringSync()) as Map<String, dynamic>;
  final samples = (input['samples'] as List).cast<Map<String, dynamic>>();
  for (final s in samples) {
    if (s['failed'] == true) continue;
    final key = '${s['code']}/${s['vid']}/${s['sampleEpName']}';
    final old = resultMap[key];
    if (old == null || old['ok'] == true) continue;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 3));
      final result = <String, dynamic>{'code': s['code'], 'vid': s['vid'], 'title': s['title'], 'epName': s['sampleEpName']};
      try {
        final checked = await MediaProbe.check(Episode(s['sampleEpName'] as String, s['sampleEpUrl'] as String), filterAds: true).timeout(const Duration(seconds: 90));
        if (checked is CheckedEpisode) {
          result['ok'] = true;
          result['filtered'] = checked.playlist != null;
          result['removedMs'] = checked.playlist?.removedMs;
          result['originalMs'] = checked.playlist?.originalMs;
          result['url'] = checked.url;
        } else {
          result['ok'] = false;
          result['why'] = 'not CheckedEpisode';
        }
      } catch (e) {
        result['ok'] = false;
        result['error'] = '${e.runtimeType}: $e';
      }
      if (result['ok'] == true || attempt == 2) {
        result['attempt'] = attempt + 1;
        resultMap[key] = result;
        print('$key attempt=${attempt + 1} filtered=${result['filtered']} rm=${result['removedMs']} ${result['error'] ?? ''}');
        break;
      }
    }
  }
  final out = <String, dynamic>{'started': prior['started'], 'retriedAt': DateTime.now().toString(), 'finished': DateTime.now().toString(), 'results': resultMap.values.toList()};
  File(args[2]).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  print('WROTE ${args[2]}');
  exit(0);
}
