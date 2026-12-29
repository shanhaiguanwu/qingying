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

/// Immutable snapshot of the source configuration that a probe resolution
/// was started with. The provider is compared by identity; [identity] is an
/// opaque, private account/session key and is never logged.
class LineProbeContextSnapshot {
  final Object provider;
  final bool filterAds;
  final String source;
  final Object? identity;

  const LineProbeContextSnapshot({
    required this.provider,
    required this.filterAds,
    required this.source,
    required this.identity,
  });

  bool matches(LineProbeContextSnapshot other) =>
      identical(provider, other.provider) &&
      filterAds == other.filterAds &&
      source == other.source &&
      identity == other.identity;
}

/// The source configuration changed while a probe resolve was in flight. The
/// service maps this to pending and never writes it into any cache.
class LineProbeContextChanged implements Exception {
  const LineProbeContextChanged();
  @override
  String toString() => 'LineProbeContextChanged';
}

/// Runs [action] only while the configuration read by [read] still matches
/// [snapshot] before and after the async work. A stale result is discarded by
/// throwing [LineProbeContextChanged].
Future<T> runGuardedLineProbeResolve<T>({
  required LineProbeContextSnapshot snapshot,
  required LineProbeContextSnapshot Function() read,
  required Future<T> Function() action,
}) async {
  if (!snapshot.matches(read())) throw const LineProbeContextChanged();
  final result = await action();
  if (!snapshot.matches(read())) throw const LineProbeContextChanged();
  return result;
}

/// Pure guard for starting or restarting a background probe round. A round
/// may only begin from a mounted, non-local, healthy playing main player that
/// is not already recovering and whose provider, playback epoch, film/line/
/// episode context and candidate identity all still match the snapshot.
bool lineProbeShouldStartRound({
  required bool mounted,
  required bool localPlayback,
  required bool findingSource,
  required bool recoveryActive,
  required bool healthyOpened,
  required bool hasFailure,
  required bool playing,
  required bool providerMatches,
  required bool epochMatches,
  required bool contextMatches,
  required bool filmPlayable,
  required bool candidateMatches,
}) =>
    mounted &&
    !localPlayback &&
    !findingSource &&
    !recoveryActive &&
    healthyOpened &&
    !hasFailure &&
    playing &&
    providerMatches &&
    epochMatches &&
    contextMatches &&
    filmPlayable &&
    candidateMatches;

typedef LineProbeResolve =
    Future<Episode> Function(Film film, PlayLine line, Episode episode);
typedef LineProbeMediaCheck = Future<Episode> Function(Episode episode);
typedef LineProbeConfirmPlayback =
    Future<LineProbePlayback> Function(
      Episode media,
      bool Function() alive,
    );

/// Monotonic clock used for verdict lifetimes. Tests inject controlled time.
typedef LineProbeClock = Duration Function();

/// Schedules one timer and returns its cancel callback.
typedef LineProbeTimerCancel = void Function();
typedef LineProbeTimerScheduler =
    LineProbeTimerCancel Function(Duration delay, void Function() callback);

/// Called after a cached verdict expires. The result identity lets the
/// session reject notifications for a newer verdict of the same key.
typedef LineProbeExpiryListener =
    void Function(String key, LineProbeResult result);

class _ProbeVerdict {
  final LineProbeResult result;
  final Duration expiresAt;
  const _ProbeVerdict(this.result, this.expiresAt);
}

class _ProbeWaiter {
  final int generation;
  final completer = Completer<bool>();
  _ProbeWaiter(this.generation);
}

void Function() _defaultTimerScheduler(
  Duration delay,
  void Function() callback,
) {
  final timer = Timer(delay, callback);
  return timer.cancel;
}

/// Two-step line verification with a per-round generation, shared in-flight
/// work and short result caching.
///
/// The service never writes history, screenshots, ad statistics or the
/// preferred line: it only answers whether a candidate can play right now.
class LineProbeService {
  final LineProbeResolve resolve;
  final LineProbeResolve? freshResolve;
  final LineProbeMediaCheck mediaCheck;
  final LineProbeConfirmPlayback confirmPlayback;

  final Duration successTtl;
  final Duration failureCooldown;
  final int maxMediaChecks;
  final int maxPlaybackConfirmations;

  final Stopwatch _stopwatch = Stopwatch()..start();
  late final LineProbeClock _now;
  final LineProbeTimerScheduler _scheduleTimer;

  LineProbeService({
    required this.resolve,
    this.freshResolve,
    required this.mediaCheck,
    required this.confirmPlayback,
    this.successTtl = const Duration(seconds: 45),
    this.failureCooldown = const Duration(seconds: 5),
    this.maxMediaChecks = 2,
    this.maxPlaybackConfirmations = 1,
    LineProbeClock? clock,
    LineProbeTimerScheduler? scheduleTimer,
  }) : _scheduleTimer = scheduleTimer ?? _defaultTimerScheduler {
    _now = clock ?? () => _stopwatch.elapsed;
  }

  int _generation = 0;

  /// Every new round of checks takes a new generation. Late results from an
  /// older generation are discarded before they can update anything.
  int get generation => _generation;

  final _passed = <String, _ProbeVerdict>{};
  final _failed = <String, _ProbeVerdict>{};
  final _inflight = <String, (int, Future<LineProbeResult>)>{};
  // A newer probe for the same key supersedes any earlier task for that key
  // even inside the same round.
  final _keyToken = <String, int>{};
  final _expiryListeners = <LineProbeExpiryListener>[];

  final _mediaWaiters = <_ProbeWaiter>[];
  final _playbackWaiters = <_ProbeWaiter>[];
  int _activeMedia = 0;
  int _activePlayback = 0;

  LineProbeTimerCancel? _cancelTimer;

  /// Current monotonic time in this service's clock.
  Duration get elapsed => _now();

  void addExpiryListener(LineProbeExpiryListener listener) {
    if (!_expiryListeners.contains(listener)) _expiryListeners.add(listener);
  }

  void removeExpiryListener(LineProbeExpiryListener listener) {
    _expiryListeners.remove(listener);
  }

  /// Drops every cached verdict and invalidates all in-flight work.
  void invalidate() {
    _generation++;
    _passed.clear();
    _failed.clear();
    _cancelExpiryTimer();
    _dropStaleWaiters();
  }

  /// Invalidates in-flight work for a new round while keeping cached verdicts
  /// that are still inside their validity window.
  void cancelInFlight() {
    _generation++;
    _dropStaleWaiters();
  }

  /// Manual retry: forget this candidate so the next probe uses fresh media.
  void forget(String key) {
    _passed.remove(key);
    _failed.remove(key);
    _scheduleExpiry();
  }

  void _cancelExpiryTimer() {
    final cancel = _cancelTimer;
    _cancelTimer = null;
    cancel?.call();
  }

  void _scheduleExpiry() {
    _cancelExpiryTimer();
    Duration? earliest;
    for (final entry in _passed.values) {
      if (earliest == null || entry.expiresAt < earliest) {
        earliest = entry.expiresAt;
      }
    }
    for (final entry in _failed.values) {
      if (earliest == null || entry.expiresAt < earliest) {
        earliest = entry.expiresAt;
      }
    }
    if (earliest == null) return;
    var delay = earliest - _now();
    if (delay.isNegative) delay = Duration.zero;
    _cancelTimer = _scheduleTimer(delay, () {
      _cancelTimer = null;
      _expire();
    });
  }

  void _expire() {
    final now = _now();
    final expired = <(String, LineProbeResult)>[];
    final passedKeys = [
      for (final entry in _passed.entries)
        if (now >= entry.value.expiresAt) entry.key,
    ];
    for (final key in passedKeys) {
      final verdict = _passed.remove(key);
      if (verdict != null) expired.add((key, verdict.result));
    }
    final failedKeys = [
      for (final entry in _failed.entries)
        if (now >= entry.value.expiresAt) entry.key,
    ];
    for (final key in failedKeys) {
      final verdict = _failed.remove(key);
      if (verdict != null) expired.add((key, verdict.result));
    }
    _scheduleExpiry();
    for (final (key, result) in expired) {
      for (final listener in List.of(_expiryListeners)) {
        listener(key, result);
      }
    }
  }

  /// Cached verdict for a candidate, or null when it must still be checked.
  LineProbeResult? cached(String key) {
    _expire();
    return _passed[key]?.result ?? _failed[key]?.result;
  }

  /// Read-only validity check: true while the cached verdict is still the
  /// same result object and its deadline has not been reached.
  bool isCurrentVerdict(String key, LineProbeResult result) {
    final verdict = _passed[key] ?? _failed[key];
    if (verdict == null || !identical(verdict.result, result)) return false;
    return _now() < verdict.expiresAt;
  }

  /// Remaining lifetime of a cached verdict for tests and diagnostics.
  Duration? remainingTtl(String key) {
    final verdict = _passed[key] ?? _failed[key];
    if (verdict == null) return null;
    final remaining = verdict.expiresAt - _now();
    return remaining > Duration.zero ? remaining : null;
  }

  void _dropStaleWaiters() {
    for (final list in [_mediaWaiters, _playbackWaiters]) {
      final stale = [
        for (final waiter in list)
          if (waiter.generation != _generation) waiter,
      ];
      for (final waiter in stale) {
        list.remove(waiter);
        if (!waiter.completer.isCompleted) waiter.completer.complete(false);
      }
    }
  }

  Future<bool> _acquire(
    List<_ProbeWaiter> waiters,
    int limit,
    bool playback,
    bool Function() current,
  ) async {
    if (!current()) return false;
    final active = playback ? _activePlayback : _activeMedia;
    if (active < limit) {
      if (playback) {
        _activePlayback = active + 1;
      } else {
        _activeMedia = active + 1;
      }
      return true;
    }
    final waiter = _ProbeWaiter(_generation);
    waiters.add(waiter);
    return waiter.completer.future;
  }

  void _release(List<_ProbeWaiter> waiters, bool playback) {
    if (waiters.isNotEmpty) {
      final waiter = waiters.removeAt(0);
      if (!waiter.completer.isCompleted) waiter.completer.complete(true);
      return;
    }
    if (playback) {
      if (_activePlayback > 0) _activePlayback--;
    } else {
      if (_activeMedia > 0) _activeMedia--;
    }
  }

  void _rememberPassed(String key, LineProbeResult result) {
    _passed[key] = _ProbeVerdict(result, _now() + successTtl);
    _scheduleExpiry();
  }

  void _rememberFailed(String key, LineProbeResult result) {
    _failed[key] = _ProbeVerdict(result, _now() + failureCooldown);
    _scheduleExpiry();
  }

  Future<LineProbeResult> probe(
    LineProbeCandidate candidate, {
    required String source,
    required bool filterAds,
    required bool Function() alive,
    bool retry = false,
    bool fresh = false,
  }) {
    final key = lineProbeKey(candidate, source: source, filterAds: filterAds);
    final generation = _generation;

    final pending = _inflight[key];
    // Work started in an older round must not be shared with a new round, and
    // must not keep occupying a slot for it.
    if (pending != null && pending.$1 == generation && !retry && !fresh) {
      return pending.$2;
    }

    if (retry || fresh) {
      forget(key);
    } else {
      final cachedResult = cached(key);
      if (cachedResult != null) return Future.value(cachedResult);
    }

    final token = (_keyToken[key] ?? 0) + 1;
    _keyToken[key] = token;
    bool current() =>
        alive() && generation == _generation && _keyToken[key] == token;
    final useFresh = (retry || fresh) && freshResolve != null;
    final future = _run(candidate, key, current, useFresh);
    _inflight[key] = (generation, future);
    void clear() {
      final entry = _inflight[key];
      if (entry != null &&
          entry.$1 == generation &&
          identical(entry.$2, future)) {
        _inflight.remove(key);
      }
    }

    // Both branches return void so no derived future keeps an error alive.
    future.then<void>(
      (_) => clear(),
      onError: (Object _, StackTrace _) => clear(),
    );
    return future;
  }

  Future<LineProbeResult> _run(
    LineProbeCandidate candidate,
    String key,
    bool Function() current,
    bool useFresh,
  ) async {
    final mediaSlot = await _acquire(
      _mediaWaiters,
      maxMediaChecks,
      false,
      current,
    );
    if (!mediaSlot) return const LineProbeResult.pending();
    Episode checked;
    try {
      if (!current()) return const LineProbeResult.pending();
      final resolver = useFresh ? freshResolve! : resolve;
      try {
        final resolved = await resolver(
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
        if (error is LineProbeContextChanged) {
          return const LineProbeResult.pending();
        }
        if (!current()) return const LineProbeResult.pending();
        final failure = LineProbeFailure(
          LineProbeStage.checkingMedia,
          error,
          regionRestricted:
              error is MediaAccessException && error.regionRestricted,
        );
        final result = LineProbeResult.failed(failure);
        _rememberFailed(key, result);
        return result;
      }
    } finally {
      _release(_mediaWaiters, false);
    }

    final playbackSlot = await _acquire(
      _playbackWaiters,
      maxPlaybackConfirmations,
      true,
      current,
    );
    if (!playbackSlot) return const LineProbeResult.pending();
    try {
      if (!current()) return const LineProbeResult.pending();
      final outcome = await confirmPlayback(checked, current);
      if (!current()) return const LineProbeResult.pending();
      switch (outcome) {
        case LineProbePlayback.confirmed:
          final result = LineProbeResult.passed(checked);
          _rememberPassed(key, result);
          return result;
        case LineProbePlayback.rejected:
          final result = LineProbeResult.failed(
            LineProbeFailure(
              LineProbeStage.confirmingPlayback,
              const FormatException('播放确认未通过'),
            ),
          );
          _rememberFailed(key, result);
          return result;
        case LineProbePlayback.unavailable:
          // Keep the candidate pending: a busy device is not a broken line.
          return const LineProbeResult.pending();
      }
    } catch (error) {
      if (error is LineProbeContextChanged) {
        return const LineProbeResult.pending();
      }
      if (!current()) return const LineProbeResult.pending();
      final result = LineProbeResult.failed(
        LineProbeFailure(LineProbeStage.confirmingPlayback, error),
      );
      _rememberFailed(key, result);
      return result;
    } finally {
      _release(_playbackWaiters, true);
    }
  }

  /// Cancels the expiry timer and drops listeners. Cached verdicts belong to
  /// this service instance only and are discarded with it.
  void dispose() {
    invalidate();
    _expiryListeners.clear();
  }
}
