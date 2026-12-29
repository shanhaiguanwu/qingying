import 'dart:async';
import 'dart:convert';

import '../domain/models.dart';
import 'media_probe.dart';

/// One candidate goes through: pending → checkingMedia → confirmingPlayback
/// → passed, or fails at one of the two checks.
enum LineProbeStage { pending, checkingMedia, confirmingPlayback, passed, failed }

enum LineProbeStatus {
  /// Both checks succeeded; only these candidates may be selected.
  passed,

  /// A check rejected the candidate. The line stays hidden for this episode.
  failed,

  /// Cancelled, expired or the device could not start verification. The
  /// candidate returns to pending and must not be treated as broken.
  pending,
}

class LineProbeFailure {
  final LineProbeStage stage;
  final Object error;

  /// True only for an explicit media-service region denial, never for a
  /// plain HTTP 403.
  final bool regionRestricted;

  const LineProbeFailure(
    this.stage,
    this.error, {
    this.regionRestricted = false,
  });
}

class LineProbeResult {
  final LineProbeStatus status;
  final Episode? media;
  final LineProbeFailure? failure;

  const LineProbeResult.passed(Episode this.media)
    : status = LineProbeStatus.passed,
      failure = null;

  const LineProbeResult.failed(LineProbeFailure this.failure)
    : status = LineProbeStatus.failed,
      media = null;

  const LineProbeResult.pending()
    : status = LineProbeStatus.pending,
      media = null,
      failure = null;

  bool get passed => status == LineProbeStatus.passed;
}

/// One line of one episode of one film, ready to be verified.
class LineProbeCandidate {
  final Film film;
  final PlayLine line;
  final int episode;

  const LineProbeCandidate(this.film, this.line, this.episode);

  Episode get media => line.episodes[episode];
}

/// Result identity: film, source, line code, parser, matched episode, media
/// address with its request headers, and the ad-filter setting.
String lineProbeKey(
  LineProbeCandidate candidate, {
  required String source,
  required bool filterAds,
}) {
  final line = candidate.line;
  final media = candidate.media;
  return jsonEncode([
    source,
    candidate.film.id,
    line.metadata['code'] ?? line.name,
    line.metadata['originalCode'] ?? '',
    line.metadata['parse_api'] ?? '',
    candidate.episode,
    media.url,
    media.headers,
    filterAds,
  ]);
}

/// Verification outcome for a single playback attempt of the muted player.
enum LineProbePlayback {
  /// Real picture, valid size and duration, natural progress, no error.
  confirmed,

  /// The media itself failed to play.
  rejected,

  /// The device could not start a verification player. Not a line failure.
  unavailable,
}

typedef LineProbeResolve =
    Future<Episode> Function(Film film, PlayLine line, Episode episode);
typedef LineProbeMediaCheck = Future<Episode> Function(Episode episode);
typedef LineProbeConfirmPlayback =
    Future<LineProbePlayback> Function(
      Episode media,
      bool Function() alive,
    );

/// Two-step line verification with a per-round generation, shared in-flight
/// work and short result caching.
///
/// The service never writes history, screenshots, ad statistics or the
/// preferred line: it only answers whether a candidate can play right now.
class LineProbeService {
  final LineProbeResolve resolve;
  final LineProbeMediaCheck mediaCheck;
  final LineProbeConfirmPlayback confirmPlayback;

  final Duration successTtl;
  final Duration failureCooldown;
  final int maxMediaChecks;
  final int maxPlaybackConfirmations;

  LineProbeService({
    required this.resolve,
    required this.mediaCheck,
    required this.confirmPlayback,
    this.successTtl = const Duration(seconds: 45),
    this.failureCooldown = const Duration(seconds: 5),
    this.maxMediaChecks = 2,
    this.maxPlaybackConfirmations = 1,
  });

  int _generation = 0;

  /// Every new round of checks takes a new generation. Late results from an
  /// older generation are discarded before they can update anything.
  int get generation => _generation;

  final _passed = <String, (Stopwatch, LineProbeResult)>{};
  final _failed = <String, (Stopwatch, LineProbeResult)>{};
  final _inflight = <String, (int, Future<LineProbeResult>)>{};

  final _mediaWaiters = <Completer<void>>[];
  final _playbackWaiters = <Completer<void>>[];
  int _activeMedia = 0;
  int _activePlayback = 0;

  /// Drops every cached verdict and invalidates all in-flight work.
  void invalidate() {
    _generation++;
    _passed.clear();
    _failed.clear();
  }

  /// Invalidates in-flight work for a new round while keeping cached verdicts
  /// that are still inside their validity window.
  void cancelInFlight() => _generation++;

  /// Manual retry: forget this candidate so the next probe uses fresh media.
  void forget(String key) {
    _passed.remove(key);
    _failed.remove(key);
  }

  /// Cached verdict for a candidate, or null when it must still be checked.
  LineProbeResult? cached(String key) {
    _expire();
    return _passed[key]?.$2 ?? _failed[key]?.$2;
  }

  void _expire() {
    _passed.removeWhere((_, v) => v.$1.elapsed >= successTtl);
    _failed.removeWhere((_, v) => v.$1.elapsed >= failureCooldown);
  }

  Future<void> _acquire(
    List<Completer<void>> waiters,
    int active,
    int limit,
    void Function(int) setActive,
  ) async {
    if (active < limit) {
      setActive(active + 1);
      return;
    }
    final waiter = Completer<void>();
    waiters.add(waiter);
    // The releasing side hands its slot over directly, so the counter stays
    // correct while this candidate waits.
    await waiter.future;
  }

  void _release(
    List<Completer<void>> waiters,
    int active,
    void Function(int) setActive,
  ) {
    if (waiters.isNotEmpty) {
      waiters.removeAt(0).complete();
    } else {
      setActive(active - 1);
    }
  }

  Future<LineProbeResult> probe(
    LineProbeCandidate candidate, {
    required String source,
    required bool filterAds,
    required bool Function() alive,
    bool retry = false,
  }) {
    final key = lineProbeKey(candidate, source: source, filterAds: filterAds);
    if (retry) forget(key);
    final generation = _generation;
    bool current() => alive() && generation == _generation;

    final pending = _inflight[key];
    // Work started in an older round must not be shared with a new round, and
    // must not keep occupying a slot for it.
    if (pending != null && pending.$1 == generation) return pending.$2;

    _expire();
    final cachedResult = _passed[key]?.$2 ?? _failed[key]?.$2;
    if (cachedResult != null) return Future.value(cachedResult);

    final future = _run(candidate, key, filterAds, current);
    _inflight[key] = (generation, future);
    void clear() {
      final entry = _inflight[key];
      if (entry != null && entry.$1 == generation) _inflight.remove(key);
    }

    // Both branches return void so no derived future keeps an error alive.
    future.then<void>((_) => clear(), onError: (Object _, StackTrace _) => clear());
    return future;
  }

  Future<LineProbeResult> _run(
    LineProbeCandidate candidate,
    String key,
    bool filterAds,
    bool Function() current,
  ) async {
    await _acquire(_mediaWaiters, _activeMedia, maxMediaChecks, (v) {
      _activeMedia = v;
    });
    Episode checked;
    try {
      if (!current()) return const LineProbeResult.pending();
      final resolved = await resolve(
        candidate.film,
        candidate.line,
        candidate.media,
      );
      if (!current()) return const LineProbeResult.pending();
      // resolveEpisode may already return a CheckedEpisode; the media check
      // reuses that result instead of requesting the media again.
      checked = await mediaCheck(resolved);
      if (!current()) return const LineProbeResult.pending();
    } catch (error) {
      final failure = LineProbeFailure(
        LineProbeStage.checkingMedia,
        error,
        regionRestricted:
            error is MediaAccessException && error.regionRestricted,
      );
      final result = LineProbeResult.failed(failure);
      if (current()) _failed[key] = (Stopwatch()..start(), result);
      return result;
    } finally {
      _release(_mediaWaiters, _activeMedia, (v) {
        _activeMedia = v;
      });
    }

    await _acquire(_playbackWaiters, _activePlayback, maxPlaybackConfirmations, (
      v,
    ) {
      _activePlayback = v;
    });
    try {
      if (!current()) return const LineProbeResult.pending();
      final outcome = await confirmPlayback(checked, current);
      if (!current()) return const LineProbeResult.pending();
      switch (outcome) {
        case LineProbePlayback.confirmed:
          final result = LineProbeResult.passed(checked);
          _passed[key] = (Stopwatch()..start(), result);
          return result;
        case LineProbePlayback.rejected:
          final result = LineProbeResult.failed(
            LineProbeFailure(
              LineProbeStage.confirmingPlayback,
              const FormatException('播放确认未通过'),
            ),
          );
          _failed[key] = (Stopwatch()..start(), result);
          return result;
        case LineProbePlayback.unavailable:
          // Keep the candidate pending: a busy device is not a broken line.
          return const LineProbeResult.pending();
      }
    } catch (error) {
      final result = LineProbeResult.failed(
        LineProbeFailure(LineProbeStage.confirmingPlayback, error),
      );
      if (current()) _failed[key] = (Stopwatch()..start(), result);
      return result;
    } finally {
      _release(_playbackWaiters, _activePlayback, (v) {
        _activePlayback = v;
      });
    }
  }
}
