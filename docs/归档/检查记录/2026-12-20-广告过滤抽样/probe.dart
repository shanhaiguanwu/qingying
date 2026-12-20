import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:qingying/data/direct_catalog.dart';
import 'package:qingying/data/hls_ads.dart';
import 'package:qingying/data/media_probe.dart';
import 'package:qingying/domain/models.dart';

const testCodes = ['lzm3u8', 'bfzym3u8', 'jinyingm3u8', 'sdm3u8', 'zuidam3u8'];

class Seg {
  final Uri uri;
  final int ms;
  const Seg(this.uri, this.ms);
  String get folder {
    final i = uri.path.lastIndexOf('/');
    return '${uri.authority}${uri.path.substring(0, i + 1)}';
  }

  String get file => uri.path.substring(uri.path.lastIndexOf('/') + 1);
  String get family => file
      .replaceFirst(RegExp(r'\.[A-Za-z0-9]+$'), '')
      .replaceFirst(RegExp(r'\d+$'), '');
}

Future<Map<String, dynamic>> getText(HttpClient client, Uri uri) async {
  final sw = Stopwatch()..start();
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${2 * 1024 * 1024 - 1}');
    final resp = await req.close().timeout(const Duration(seconds: 8));
    var finalUri = uri;
    for (final r in resp.redirects) {
      finalUri = finalUri.resolveUri(r.location);
    }
    final bytes = <int>[];
    await for (final chunk in resp.timeout(const Duration(seconds: 8))) {
      bytes.addAll(chunk.take(2 * 1024 * 1024 - bytes.length));
      if (bytes.length >= 2 * 1024 * 1024) break;
    }
    final text = utf8.decode(bytes, allowMalformed: true).trimLeft();
    return {
      'ok': resp.statusCode == 200 || resp.statusCode == 206,
      'status': resp.statusCode,
      'ms': sw.elapsedMilliseconds,
      'bytes': bytes.length,
      'uri': finalUri.toString(),
      'text': text,
    };
  } catch (e) {
    return {
      'ok': false,
      'status': 0,
      'ms': sw.elapsedMilliseconds,
      'error': e.toString(),
      'uri': uri.toString(),
      'text': '',
    };
  }
}

Future<Map<String, dynamic>> sampleSegment(
  HttpClient client,
  Uri uri,
) async {
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-2047');
    final resp = await req.close().timeout(const Duration(seconds: 8));
    var count = 0;
    await for (final chunk in resp.timeout(const Duration(seconds: 8))) {
      count += chunk.length;
      if (count >= 2048) break;
    }
    return {'status': resp.statusCode, 'bytes': count};
  } catch (e) {
    return {'status': 0, 'bytes': 0, 'error': e.toString()};
  }
}

Map<String, dynamic> parseMedia(Uri base, String text, bool allowed) {
  final rows = text
      .split(RegExp(r'[\r\n]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  final segs = <Seg>[];
  final bounds = <int>[];
  final times = <int>[0];
  final cues = <List<dynamic>>[];
  var hasEnd = false;
  int? dur;
  for (final row in rows) {
    if (row.startsWith('#EXTINF:')) {
      final v = double.tryParse(row.substring(8).split(',').first);
      if (v != null && v.isFinite && v > 0) dur = (v * 1000).round();
    } else if (row == '#EXT-X-DISCONTINUITY') {
      bounds.add(segs.length);
    } else if (row.startsWith('#EXT-X-CUE-OUT')) {
      cues.add(['out', segs.length]);
    } else if (row.startsWith('#EXT-X-CUE-IN')) {
      cues.add(['in', segs.length]);
    } else if (row == '#EXT-X-ENDLIST') {
      hasEnd = true;
    } else if (row.startsWith('#')) {
      continue;
    } else if (dur != null) {
      try {
        final u = base.resolve(row);
        segs.add(Seg(u, dur));
        times.add(times.last + dur);
      } catch (_) {}
      dur = null;
    }
  }
  final n = segs.length;
  final clean = (allowed && hasEnd && text.startsWith('#EXTM3U'))
      ? CleanPlaylist.filter(base, text)
      : null;
  final removedRanges = <List<int>>[];
  if (clean != null) {
    for (final c in clean.cuts) {
      final a = times.indexOf(c.$1);
      final b = times.indexOf(c.$2);
      if (a >= 0 && b >= 0) removedRanges.add([a, b]);
    }
  }
  bool removed(int i) =>
      removedRanges.any((r) => i >= r[0] && i < r[1]);

  final ub = (<int>[0, ...bounds, n]..sort());
  final uniqueBounds = <int>[];
  for (final b in ub) {
    if (b < 0 || b > n) continue;
    if (uniqueBounds.isEmpty || uniqueBounds.last != b) uniqueBounds.add(b);
  }
  final regions = <Map<String, dynamic>>[];
  for (var i = 0; i + 1 < uniqueBounds.length; i++) {
    final a = uniqueBounds[i], b = uniqueBounds[i + 1];
    if (b <= a) continue;
    final ms = times[b] - times[a];
    final regFolder = segs[a].folder;
    final uniformFolder = segs.sublist(a, b).every((s) => s.folder == regFolder);
    final regFamily = segs[a].family;
    final uniformFamily = segs.sublist(a, b).every((s) => s.family == regFamily);
    final prevFolder = a > 0 ? segs[a - 1].folder : null;
    final nextFolder = b < n ? segs[b].folder : null;
    final prevFamily = a > 0 ? segs[a - 1].family : null;
    final nextFamily = b < n ? segs[b].family : null;
    final folderDiff = uniformFolder &&
        ((prevFolder != null && prevFolder != regFolder) ||
            (nextFolder != null && nextFolder != regFolder));
    final familyDiff = uniformFamily &&
        ((prevFamily != null && prevFamily != regFamily) ||
            (nextFamily != null && nextFamily != regFamily));
    final short = ms <= 180000;
    final suspicious = short && (b - a) >= 2 && (folderDiff || familyDiff);
    final isRemoved = List.generate(b - a, (j) => a + j).every(removed);
    regions.add({
      'a': a,
      'b': b,
      'n': b - a,
      'ms': ms,
      'folder': regFolder,
      'uniformFolder': uniformFolder,
      'family': regFamily,
      'uniformFamily': uniformFamily,
      'folderDiff': folderDiff,
      'familyDiff': familyDiff,
      'suspicious': suspicious,
      'removed': isRemoved,
    });
  }
  final folderCounts = <String, int>{};
  for (final s in segs) {
    folderCounts[s.folder] = (folderCounts[s.folder] ?? 0) + 1;
  }
  final sortedFolders = folderCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final keyLine = rows.firstWhere(
    (r) => r.startsWith('#EXT-X-KEY'),
    orElse: () => '',
  );
  final suspiciousRegions = regions.where((r) => r['suspicious'] == true).toList();
  return {
    'n': n,
    'totalMs': times.last,
    'hasEnd': hasEnd,
    'boundsCount': bounds.length,
    'cueCount': cues.length,
    'cues': cues,
    'key': keyLine.length > 100 ? keyLine.substring(0, 100) : keyLine,
    'hasKey': rows.any((r) => r.startsWith('#EXT-X-KEY')),
    'hasMap': rows.any((r) => r.startsWith('#EXT-X-MAP')),
    'hasByteRange': rows.any((r) => r.startsWith('#EXT-X-BYTERANGE')),
    'folders': sortedFolders.take(5).map((e) => [e.key, e.value]).toList(),
    'cleanAllowed': allowed,
    'cleanApplied': clean != null,
    'cleanRemovedMs': clean?.removedMs,
    'cleanOriginalMs': clean?.originalMs,
    'cleanCuts': clean == null ? null : clean.cuts.map((c) => [c.$1, c.$2]).toList(),
    'removedSegRanges': removedRanges,
    'suspiciousCount': suspiciousRegions.length,
    'suspicious': suspiciousRegions,
    'regions': regions.length <= 30 ? regions : regions.where((r) => r['suspicious'] == true || (r['ms'] as int) > 180000).toList(),
    'headSegs': segs.take(3).map((s) => [s.file, s.ms]).toList(),
  };
}

Future<Map<String, dynamic>> probeEpisode(
  HttpClient client,
  String code,
  Film film,
  int epIndex,
  String rawDir,
) async {
  final line = film.lines.first;
  final ep = line.episodes[epIndex];
  final start = Stopwatch()..start();
  final out = <String, dynamic>{
    'code': code,
    'vid': film.lines.first.metadata['siteId'] ?? film.id,
    'title': film.title,
    'genre': film.genre,
    'year': film.year,
    'epIndex': epIndex,
    'epName': ep.name,
    'epCount': line.episodes.length,
    'episodeUrl': ep.url,
  };
  final chain = <Map<String, dynamic>>[];
  var allowed = true;
  var current = await getText(client, Uri.parse(ep.url));
  var depth = 0;
  String mediaText = '';
  Uri? mediaUri;
  var failure = '';
  while (true) {
    final text = current['text'] as String;
    final rows = text
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final media = rows.where((e) => !e.startsWith('#')).toList();
    final node = <String, dynamic>{
      'depth': depth,
      'uri': current['uri'],
      'status': current['status'],
      'ms': current['ms'],
      'bytes': current['bytes'],
      'master': text.contains('#EXT-X-STREAM-INF'),
      'mediaRows': media.length,
      'error': current['error'],
    };
    chain.add(node);
    if (current['ok'] != true || !text.startsWith('#EXTM3U')) {
      failure = 'fetch/format: ${current['error'] ?? current['status']}';
      break;
    }
    if (text.contains('#EXT-X-STREAM-INF')) {
      if (media.isEmpty) {
        failure = 'master without variant';
        break;
      }
      allowed = allowed &&
          media.length == 1 &&
          !text.contains('#EXT-X-MEDIA:') &&
          !text.contains('#EXT-X-SESSION-KEY:');
      if (depth >= 3) {
        failure = 'depth>3';
        break;
      }
      depth++;
      current = await getText(client, Uri.parse(current['uri']).resolve(media.first));
      continue;
    }
    mediaText = text;
    mediaUri = Uri.parse(current['uri']);
    break;
  }
  out['chain'] = chain;
  out['allowed'] = allowed;
  out['failure'] = failure;
  if (failure.isNotEmpty || mediaUri == null) {
    out['ok'] = false;
    out['elapsedMs'] = start.elapsedMilliseconds;
    return out;
  }
  final rawBase = '$rawDir/${code}_${out['vid']}_${epIndex}';
  for (var i = 0; i < chain.length; i++) {
    final text = i == chain.length - 1
        ? mediaText
        : await _reFetchText(client, Uri.parse(chain[i]['uri'] as String));
    if (text != null) {
      File('${rawBase}_$i.m3u8').writeAsStringSync(text);
    }
  }
  final parsed = parseMedia(mediaUri, mediaText, allowed);
  out['parsed'] = parsed;
  out['mediaUri'] = mediaUri.toString();
  // Like MediaProbe._playlist: first and middle remaining sample must return media.
  final n = parsed['n'] as int;
  var firstIdx = 0;
  var midIdx = n ~/ 2;
  if (n > 0) {
    final removed = (parsed['removedSegRanges'] as List).cast<List>();
    bool gone(int i) => removed.any((r) => i >= r[0] && i < r[1]);
    if (gone(firstIdx)) {
      while (firstIdx < n && gone(firstIdx)) firstIdx++;
    }
    final remaining = [for (var i = 0; i < n; i++) if (!gone(i)) i];
    if (remaining.isNotEmpty) {
      midIdx = remaining[remaining.length ~/ 2];
    }
    final base = mediaUri;
    // Need segment URLs; reparse from raw rows using same logic as parseMedia.
    final rows = mediaText.split(RegExp(r'[\r\n]+')).map((e) => e.trim()).toList();
    final urls = <String>[];
    for (final r in rows) {
      if (r.isNotEmpty && !r.startsWith('#')) urls.add(base.resolve(r).toString());
    }
    final probes = <Map<String, dynamic>>[];
    for (final idx in {firstIdx, midIdx}) {
      if (idx >= 0 && idx < urls.length) {
        probes.add({'idx': idx, ...await sampleSegment(client, Uri.parse(urls[idx]))});
      }
    }
    out['segmentProbes'] = probes;
    out['segmentsOk'] = probes.length == 2 && probes.every((p) => p['status'] == 200 || p['status'] == 206);
  } else {
    out['segmentsOk'] = false;
  }
  out['ok'] = (n > 0) && (parsed['hasEnd'] == true);
  out['elapsedMs'] = start.elapsedMilliseconds;
  return out;
}

Future<String?> _reFetchText(HttpClient client, Uri uri) async {
  final r = await getText(client, uri);
  return r['ok'] == true ? r['text'] as String : null;
}

Future<List<Map<String, dynamic>>> fetchItems(HttpClient client, String code, String api, int pages) async {
  final out = <Map<String, dynamic>>[];
  for (var pg = 1; pg <= pages; pg++) {
    final uri = Uri.parse(api).replace(queryParameters: {'ac': 'detail', 'pg': '$pg'});
    final r = await getText(client, uri);
    if (r['ok'] != true) throw StateError('list p$pg: ${r['error'] ?? r['status']}');
    final d = jsonDecode(r['text']) as Map<String, dynamic>;
    final list = d['list'];
    if (list is! List) break;
    for (final raw in list) {
      if (raw is! Map) continue;
      final it = Map<String, dynamic>.from(raw);
      final froms = (it['vod_play_from'] ?? '').toString().split(r'$$$');
      final groups = (it['vod_play_url'] ?? '').toString().split(r'$$$');
      final index = froms.indexWhere((f) => f.toLowerCase() == code);
      if (index < 0 || index >= groups.length) continue;
      final eps = <List<String>>[];
      for (final row in groups[index].split('#')) {
        final sep = row.indexOf(r'$');
        if (sep < 0) continue;
        final n = row.substring(0, sep), u = row.substring(sep + 1);
        if (u.startsWith('http') && RegExp(r'\.(m3u8|mp4)$', caseSensitive: false).hasMatch(Uri.tryParse(u)?.path ?? '')) {
          eps.add([n, u]);
        }
      }
      if (eps.isEmpty) continue;
      out.add({'id': '${it['vod_id'] ?? it['id']}', 'title': (it['vod_name'] ?? '').toString(), 'genre': (it['type_name'] ?? '').toString(), 'year': (it['vod_year'] ?? '').toString(), 'eps': eps});
    }
    final count = int.tryParse(d['pagecount'].toString()) ?? 1;
    if (pg >= count) break;
  }
  return out;
}

Future<void> main(List<String> args) async {
  final seed = args.isNotEmpty ? int.parse(args[0]) : 20261221;
  final perSource = args.length > 1 ? int.parse(args[1]) : 6;
  final pages = args.length > 2 ? int.parse(args[2]) : 2;
  final base = '${Platform.environment['TEMP']}/qy-ad-probe';
  final rawDir = '$base/raw_$seed';
  Directory(rawDir).createSync(recursive: true);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  final rng = Random(seed);
  final out = <String, dynamic>{
    'seed': seed,
    'perSource': perSource,
    'pages': pages,
    'started': DateTime.now().toString(),
    'sources': <String, dynamic>{},
    'samples': <Map<String, dynamic>>[],
  };
  const sources = [
    ['lzm3u8', '量子', 'https://lzzyapi.com/api.php/provide/vod/'],
    ['bfzym3u8', '暴风', 'https://apibfzy.com/api.php/provide/vod/'],
    ['jinyingm3u8', '金鹰', 'http://jyzyapi.com/provide/vod/from/jinyingm3u8/'],
    ['sdm3u8', '闪电', 'http://sdzyapi.com/api.php/provide/vod/'],
    ['zuidam3u8', '最大', 'http://zuidazy.me/api.php/provide/vod/'],
  ];
  final only = args.length > 3 ? args[3] : '';
  for (final item in sources) {
    final code = item[0], api = item[2];
    if (only.isNotEmpty && only != code) continue;
    List<Map<String, dynamic>> pool;
    try {
      final poolFile = File('$base/pool_$code.json');
      if (poolFile.existsSync()) {
        final decoded = jsonDecode(poolFile.readAsStringSync()) as List;
        pool = [for (final e in decoded) Map<String, dynamic>.from(e as Map)];
        print('=== $code using cached pool (${pool.length})');
      } else {
        pool = await fetchItems(client, code, api, pages);
      }
    } catch (e) {
      out['sources'][code] = {'error': '$e'};
      print('=== $code LIST FAILED $e');
      continue;
    }
    final candidates = pool.where((f) => !RegExp(r'伦理|理论|三级|情色|成人|真人秀|写真').hasMatch(f['genre'] as String)).toList();
    final shuffled = [...candidates]..shuffle(rng);
    final chosen = shuffled.take(perSource).toList();
    out['sources'][code] = {
      'pool': pool.length,
      'candidates': candidates.length,
      'chosen': chosen.map((f) => {'title': f['title'], 'genre': f['genre'], 'nEp': (f['eps'] as List).length}).toList(),
    };
    print('=== $code pool=${pool.length} candidates=${candidates.length} chosen=${chosen.length}');
    for (final film in chosen) {
      final eps = (film['eps'] as List).cast<List>();
      final initial = rng.nextInt(eps.length);
      final indices = <int>[initial, 0, eps.length - 1];
      final uniq = <int>[];
      for (final i in indices) {
        if (!uniq.contains(i)) uniq.add(i);
      }
      Map<String, dynamic>? accepted;
      final failures = <String>[];
      for (final idx in uniq) {
        final ep = eps[idx];
        final filmObj = Film(id: film['id'] as String, title: film['title'] as String, year: film['year'] as String, genre: film['genre'] as String, lines: [
          PlayLine(code, [Episode(ep[0] as String, ep[1] as String)], {'code': code, 'siteId': film['id']}),
        ]);
        final r = await probeEpisode(client, code, filmObj, 0, rawDir);
        final parsed = r['parsed'] as Map<String, dynamic>?;
        r['sampleEpIndex'] = idx;
        r['sampleEpName'] = ep[0];
        r['sampleEpCount'] = eps.length;
        r['sampleEpUrl'] = ep[1];
        if (r['ok'] == true && parsed != null && r['segmentsOk'] == true) {
          // Cross-check the outcome produced by the app's MediaProbe.check().
          try {
            final checked = await MediaProbe.check(Episode(ep[0] as String, ep[1] as String), filterAds: true);
            if (checked is CheckedEpisode) {
              r['appCheck'] = {'ok': true, 'filtered': checked.playlist != null, 'removedMs': checked.playlist?.removedMs, 'originalMs': checked.playlist?.originalMs};
            } else {
              r['appCheck'] = {'ok': false, 'why': 'not CheckedEpisode'};
            }
          } catch (e) {
            r['appCheck'] = {'ok': false, 'error': '${e.runtimeType}: $e'};
          }
          accepted = r;
          if (idx != initial) accepted['fallbackFrom'] = initial;
          break;
        }
        failures.add('ep$idx: ${r['failure']} n=${parsed?['n']} end=${parsed?['hasEnd']} seg=${r['segmentsOk']}');
      }
      if (accepted == null) {
        out['samples'].add({'code': code, 'vid': film['id'], 'title': film['title'], 'genre': film['genre'], 'epCount': (film['eps'] as List).length, 'failed': true, 'failures': failures});
        print('  FAIL $code ${film['title']} ep=$initial $failures');
        continue;
      }
      accepted['failed'] = false;
      accepted['title'] = film['title'];
      accepted['genre'] = film['genre'];
      accepted['year'] = film['year'];
      out['samples'].add(accepted);
      final p = accepted['parsed'] as Map<String, dynamic>;
      print('  ${code} ${film['title']} ep${accepted['sampleEpIndex']}/${(film['eps'] as List).length} n=${p['n']} total=${(p['totalMs'] as int) / 1000}s '
          'clean=${p['cleanApplied']} rm=${p['cleanRemovedMs']} cuts=${p['cleanCuts']} '
          'disc=${p['boundsCount']} cue=${p['cueCount']} key=${p['hasKey']} sus=${p['suspiciousCount']} app=${accepted['appCheck']}');
    }
  }
  client.close(force: true);
  out['finished'] = DateTime.now().toString();
  File('$base/results_$seed.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  print('WROTE $base/results_$seed.json');
  exit(0);
}


