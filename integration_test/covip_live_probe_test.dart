import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:qingying/data/line_probe.dart';
import 'package:qingying/data/line_probe_player.dart';
import 'package:qingying/data/media_probe.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/domain/models.dart';

/// Opt-in sanitized live spot-check for real public 独家5 (`covip`) samples.
///
/// NEVER logs media URLs, hosts, query strings, headers, parser endpoints,
/// tokens, credentials, or raw HTTP response bodies.
Future<T> _pumpUntil<T>(
  WidgetTester tester,
  Future<T> future, {
  Duration timeout = const Duration(seconds: 35),
}) async {
  T? value;
  Object? error;
  var done = false;
  future.then(
    (v) {
      value = v;
      done = true;
    },
    onError: (Object e) {
      error = e;
      done = true;
    },
  );
  final deadline = DateTime.now().add(timeout);
  while (!done && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  if (!done) throw TimeoutException('等待异步操作超时', timeout);
  if (error != null) throw error!;
  return value as T;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('LIVE_COVIP_TEST');
  const maxSamples = int.fromEnvironment('COVIP_MAX_SAMPLES', defaultValue: 4);

  String sanitizeError(Object error) {
    if (error is MediaAccessException) {
      return 'MediaAccessException(http=${error.statusCode},regionRestricted=${error.regionRestricted})';
    }
    if (error is TimeoutException) return 'TimeoutException';
    if (error is FormatException) {
      final cleaned = error.message.replaceAll(RegExp(r'https?://\S+'), '[url]');
      return 'FormatException($cleaned)';
    }
    return error.runtimeType.toString();
  }

  testWidgets('真实公网独家5（covip）脱敏抽查（C05/C06）', (tester) async {
    MediaKit.ensureInitialized();
    final provider = OriginalProvider();
    final candidateFilms = <Film>[
      const Film(id: '1147932', title: 'sample-1'),
      const Film(id: '1182802', title: 'sample-2'),
      const Film(id: '1136337', title: 'sample-3'),
      const Film(id: '1123571', title: 'sample-4'),
      const Film(id: '1126836', title: 'sample-5'),
    ];

    var inspectedFilms = 0;
    var foundCovipSamples = 0;
    var passedCount = 0;
    var failedMediaCount = 0;
    var failedRegionCount = 0;
    var failedPlaybackCount = 0;
    var unavailableCount = 0;
    var controlPassedCount = 0;

    Future<void> inspectFilm(Film seed) async {
      inspectedFilms++;
      Film detail;
      try {
        detail = await provider
            .detail(seed)
            .timeout(const Duration(seconds: 20));
      } on Object catch (e) {
        debugPrint(
          'COVIP_LIVE_DETAIL_SKIP filmId=${seed.id} error=${sanitizeError(e)}',
        );
        return;
      }

      final lineCodes = detail.lines
          .map((l) => (l.metadata['code'] ?? '').toString())
          .where((c) => c.isNotEmpty)
          .toList();
      final covipLines = detail.lines.where((line) {
        final code = (line.metadata['code'] ?? '').toString().toLowerCase();
        return code == 'covip';
      }).toList();
      debugPrint(
        'COVIP_LIVE_DETAIL filmId=${detail.id} lineCount=${detail.lines.length} '
        'hasCovip=${covipLines.isNotEmpty} codes=${lineCodes.join(",")}',
      );
      if (covipLines.isEmpty) return;

      final line = covipLines.first;
      if (line.episodes.isEmpty) return;
      foundCovipSamples++;
      final ep = line.episodes.first;
      final watch = Stopwatch()..start();
      var stage = 'resolve';
      var status = 'unknown';
      var regionRestricted = false;
      int? httpStatus;
      String? errorTag;
      LineProbePlayback? playbackOutcome;

      try {
        final resolved = await provider
            .resolveEpisode(detail, line, ep)
            .timeout(const Duration(seconds: 25));
        stage = 'mediaCheck';
        final checked = await MediaProbe.check(
          resolved,
          filterAds: true,
        ).timeout(const Duration(seconds: 25));
        stage = 'confirmPlayback';
        playbackOutcome = await _pumpUntil(
          tester,
          LineProbePlayer.confirm(checked, alive: () => true),
          timeout: const Duration(seconds: 30),
        );
        if (playbackOutcome == LineProbePlayback.confirmed) {
          status = 'passed';
          passedCount++;
        } else if (playbackOutcome == LineProbePlayback.unavailable) {
          status = 'unavailable';
          unavailableCount++;
        } else {
          status = 'failed_playback';
          failedPlaybackCount++;
        }
      } on MediaAccessException catch (e) {
        status = 'failed_media';
        httpStatus = e.statusCode;
        regionRestricted = e.regionRestricted;
        errorTag = sanitizeError(e);
        failedMediaCount++;
        if (regionRestricted) failedRegionCount++;
      } on Object catch (e) {
        status = stage == 'resolve' ? 'failed_resolve' : 'failed_media';
        errorTag = sanitizeError(e);
        failedMediaCount++;
      }

      debugPrint(
        'COVIP_LIVE_SAMPLE index=$foundCovipSamples filmId=${detail.id} '
        'lineCode=${line.metadata['code']} epCount=${line.episodes.length} '
        'stage=$stage status=$status httpStatus=${httpStatus ?? 'none'} '
        'regionRestricted=$regionRestricted '
        'playback=${playbackOutcome?.name ?? 'skipped'} '
        'elapsedMs=${watch.elapsedMilliseconds} error=${errorTag ?? 'none'}',
      );

      // Control check: test one non-covip line on the first covip film to confirm
      // playback pipeline health on the same network/session.
      if (foundCovipSamples == 1) {
        final control = detail.lines.where((l) {
          final code = (l.metadata['code'] ?? '').toString().toLowerCase();
          return code != 'covip' && code != 'dsxzb' && l.episodes.isNotEmpty;
        });
        if (control.isNotEmpty) {
          final ctrlLine = control.first;
          final ctrlWatch = Stopwatch()..start();
          var ctrlStatus = 'unknown';
          String? ctrlErr;
          try {
            final res = await provider
                .resolveEpisode(detail, ctrlLine, ctrlLine.episodes.first)
                .timeout(const Duration(seconds: 25));
            final chk = await MediaProbe.check(
              res,
              filterAds: true,
            ).timeout(const Duration(seconds: 25));
            final out = await _pumpUntil(
              tester,
              LineProbePlayer.confirm(chk, alive: () => true),
              timeout: const Duration(seconds: 30),
            );
            ctrlStatus = out.name;
            if (out == LineProbePlayback.confirmed) controlPassedCount++;
          } on Object catch (e) {
            ctrlStatus = 'failed';
            ctrlErr = sanitizeError(e);
          }
          debugPrint(
            'COVIP_LIVE_CONTROL filmId=${detail.id} '
            'lineCode=${ctrlLine.metadata['code']} status=$ctrlStatus '
            'elapsedMs=${ctrlWatch.elapsedMilliseconds} error=${ctrlErr ?? 'none'}',
          );
        }
      }
    }

    for (final seed in candidateFilms) {
      if (foundCovipSamples >= maxSamples) break;
      await inspectFilm(seed);
    }

    if (foundCovipSamples < maxSamples) {
      try {
        final cats = await provider
            .categories()
            .timeout(const Duration(seconds: 20));
        for (final cat in cats.take(3)) {
          if (foundCovipSamples >= maxSamples) break;
          try {
            final page = await provider
                .browse(category: cat.id, page: 1)
                .timeout(const Duration(seconds: 20));
            for (final item in page.items.take(8)) {
              if (foundCovipSamples >= maxSamples) break;
              if (candidateFilms.any((f) => f.id == item.id)) continue;
              candidateFilms.add(Film(id: item.id, title: 'cat-${cat.id}'));
              await inspectFilm(Film(id: item.id, title: 'cat-${cat.id}'));
            }
          } on Object catch (e) {
            debugPrint(
              'COVIP_LIVE_BROWSE_SKIP cat=${cat.id} error=${sanitizeError(e)}',
            );
          }
        }
      } on Object catch (e) {
        debugPrint('COVIP_LIVE_DISCOVERY_WARN error=${sanitizeError(e)}');
      }
    }

    debugPrint(
      'COVIP_LIVE_SUMMARY inspectedFilms=$inspectedFilms '
      'covipSamples=$foundCovipSamples passed=$passedCount '
      'failedMedia=$failedMediaCount failedRegion=$failedRegionCount '
      'failedPlayback=$failedPlaybackCount unavailable=$unavailableCount '
      'controlPassed=$controlPassedCount',
    );
    expect(inspectedFilms, greaterThan(0), reason: '未能查询任何影片详情');
  }, skip: !enabled, timeout: const Timeout(Duration(minutes: 4)));
}
