import 'dart:convert';
import 'dart:io';

import 'package:qingying/data/media_probe.dart';
import 'package:qingying/domain/models.dart';

Future<void> main(List<String> args) async {
  final input = jsonDecode(File(args[0]).readAsStringSync()) as Map<String, dynamic>;
  final samples = (input['samples'] as List).cast<Map<String, dynamic>>();
  final out = <String, dynamic>{'started': DateTime.now().toString(), 'results': <Map<String, dynamic>>[]};
  const concurrency = 4;
  var next = 0;
  Future<void> worker() async {
    while (true) {
      final i = next++;
      if (i >= samples.length) return;
      final s = samples[i];
      if (s['failed'] == true) continue;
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
      out['results'].add(result);
      print('${result['code']} ${result['vid']} ${result['epName']} filtered=${result['filtered']} rm=${result['removedMs']} ${result['error'] ?? ''}');
    }
  }
  await Future.wait(List.generate(concurrency, (_) => worker()));
  out['finished'] = DateTime.now().toString();
  File(args[1]).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  print('WROTE ${args[1]}');
  exit(0);
}
