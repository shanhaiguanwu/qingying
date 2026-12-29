import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/line_probe.dart';
import '../data/playback_recovery_memory.dart';
import '../domain/models.dart';
import 'playback_panels.dart';

/// Automatic scanning stays opt-in until background decoding has been
/// verified on every target device.
const enableLineProbe = bool.fromEnvironment('LINE_PROBE');

class _SessionEntry {
  final String key;
  final LineProbeResult result;
  const _SessionEntry(this.key, this.result);
}

class _ProbeRound {
  final int id;
  final int generation;
  Film film;
  final int line;
  final int episode;
  List<PlaybackSelection> alternatives;
  int finished = 0;
  int inFlight = 0;
  final Set<int> activeLines = {};

  _ProbeRound({
    required this.id,
    required this.generation,
    required this.film,
    required this.line,
    required this.episode,
    required this.alternatives,
  });
}

/// One round of background verification for the episode that is playing.
///
/// The session only decides which lines may be offered. It never writes
/// history, screenshots, ad statistics or the preferred line, and the line
/// that is playing is always confirmed by the main player instead.
class LineProbeSession extends ChangeNotifier {
  LineProbeSession({
    required LineProbeResolve resolve,
    LineProbeResolve? freshResolve,
    required LineProbeMediaCheck mediaCheck,
    required LineProbeConfirmPlayback confirmPlayback,
    required this.sourceId,
    required this.filterAds,
    this.enabled = enableLineProbe,
    this.successTtl = const Duration(seconds: 45),
    this.failureCooldown = const Duration(seconds: 5),
    LineProbeClock? clock,
    LineProbeTimerScheduler? scheduleTimer,
    this.canStartBackground,
  }) : service = LineProbeService(
         resolve: resolve,
         freshResolve: freshResolve,
         mediaCheck: mediaCheck,
         confirmPlayback: confirmPlayback,
         successTtl: successTtl,
         failureCooldown: failureCooldown,
         clock: clock,
         scheduleTimer: scheduleTimer,
       ) {
    service.addExpiryListener(_handleExpired);
  }

  final String Function() sourceId;
  final bool Function() filterAds;
  final bool enabled;
  final Duration successTtl;
  final Duration failureCooldown;
  final bool Function()? canStartBackground;
  final LineProbeService service;

  int _generation = 0;
  _ProbeRound? _round;
  final _entries = <int, _SessionEntry>{};
  Film? _film;
  int _line = -1;
  int _episode = -1;

  int get generation => _generation;
  int get currentLine => _line;
  int get currentEpisode => _episode;
  bool get checking => enabled && _round != null && _round!.inFlight > 0;
  int get checkedCount => _round?.finished ?? 0;
  int get totalCount => _round?.alternatives.length ?? 0;
  List<PlaybackSelection> get alternatives =>
      _round?.alternatives ?? const [];

  bool _canStartBackground() => canStartBackground?.call() ?? true;

  _SessionEntry? _validEntry(int lineIndex) {
    final entry = _entries[lineIndex];
    if (entry == null) return null;
    // Pending/unavailable is a live session verdict without a service cache
    // entry; keep its explicit semantics until the round changes or is
    // retried. Passed/failed verdicts share the service deadline.
    if (entry.result.status == LineProbeStatus.pending) return entry;
    if (!service.isCurrentVerdict(entry.key, entry.result)) return null;
    return entry;
  }

  /// Only verified lines may be offered; the playing line is confirmed by the
  /// main player and never disappears because a cached verdict expired.
  bool allowLine(int lineIndex) {
    if (!enabled) return true;
    if (lineIndex == _line) return true;
    final entry = _validEntry(lineIndex);
    if (entry == null) return false;
    return entry.result.passed;
  }

  /// Latest still-valid verdict for diagnostics and tests.
  LineProbeResult? resultFor(int lineIndex) => _validEntry(lineIndex)?.result;

  String? get statusText {
    final round = _round;
    if (!enabled || round == null || round.alternatives.isEmpty) return null;
    if (checking) {
      return '正在检查播放线路…（$checkedCount/$totalCount）';
    }
    final valid = <_SessionEntry>[];
    for (final item in round.alternatives) {
      final entry = _validEntry(item.$1);
      if (entry != null) valid.add(entry);
    }
    if (valid.any((e) => e.result.passed)) return null;
    if (valid.length < round.alternatives.length) return '备用线路待重新检查';
    if (valid.any((e) => e.result.status == LineProbeStatus.pending)) {
      return '部分备用线路暂不可验证，可稍后重新检测';
    }
    if (valid.every((e) => e.result.status == LineProbeStatus.failed)) {
      return '当前集暂无可播放备用线路';
    }
    return null;
  }

  /// The first verified alternative of the current round for [episode].
  PlaybackSelection? verifiedAlternative(int episode) {
    final round = _round;
    if (!enabled || round == null || episode != _episode) return null;
    for (final item in round.alternatives) {
      final entry = _validEntry(item.$1);
      if (entry != null && entry.result.passed) return item;
    }
    return null;
  }

  /// Live (`dsxzb`) lines are never verified or offered, including the
  /// hybrid `dsx:` prefixed code.
  static bool _isLive(PlayLine line) {
    final codes = [
      line.metadata['code'],
      line.metadata['originalCode'],
      line.name,
    ].whereType<String>().map((v) => v.toLowerCase());
    return codes.any((c) => c == 'dsxzb' || c.endsWith(':dsxzb'));
  }

  /// Starts a round for one episode. A new round invalidates the previous one
  /// without dropping verdicts that are still valid.
  void start(Film film, int line, int episode, {bool retry = false}) {
    if (!enabled || !film.playable) return;
    // Live films and live lines are excluded before any check starts.
    if (film.typeId == '58' || film.genre == '直播') return;
    _generation++;
    final generation = _generation;
    _film = film;
    _line = line;
    _episode = episode;
    _entries.clear();
    final alternatives = playbackSources(film, line, episode)
        .skip(1)
        .where((item) => !_isLive(film.lines[item.$1]))
        .toList();
    final round = _ProbeRound(
      id: generation,
      generation: generation,
      film: film,
      line: line,
      episode: episode,
      alternatives: alternatives,
    );
    _round = round;
    if (retry) {
      service.invalidate();
    } else {
      service.cancelInFlight();
    }
    notifyListeners();
    for (final item in alternatives) {
      _launch(round, item, retry: retry, fresh: retry, initial: true);
    }
  }

  void _launch(
    _ProbeRound round,
    PlaybackSelection item, {
    bool retry = false,
    bool fresh = false,
    bool initial = false,
  }) {
    if (!identical(round, _round)) return;
    if (round.activeLines.contains(item.$1)) return;
    if (item.$1 < 0 || item.$1 >= round.film.lines.length) return;
    final line = round.film.lines[item.$1];
    if (item.$2 < 0 || item.$2 >= line.episodes.length) return;
    round.activeLines.add(item.$1);
    round.inFlight++;
    final source = sourceId();
    final ads = filterAds();
    final candidate = LineProbeCandidate(round.film, line, item.$2);
    final key = lineProbeKey(candidate, source: source, filterAds: ads);
    unawaited(
      _probe(
        round,
        candidate,
        key,
        item,
        source,
        ads,
        retry: retry,
        fresh: fresh,
        initial: initial,
      ),
    );
  }

  Future<void> _probe(
    _ProbeRound round,
    LineProbeCandidate candidate,
    String key,
    PlaybackSelection item,
    String source,
    bool ads, {
    required bool retry,
    required bool fresh,
    required bool initial,
  }) async {
    final result = await service.probe(
      candidate,
      source: source,
      filterAds: ads,
      alive: () =>
          identical(round, _round) &&
          round.generation == _generation &&
          _film?.id == candidate.film.id,
      retry: retry,
      fresh: fresh,
    );
    // A late result from an older round must not update anything.
    if (!identical(round, _round) || round.generation != _generation) return;
    if (round.activeLines.remove(item.$1)) {
      if (round.inFlight > 0) round.inFlight--;
    }
    if (initial) round.finished++;
    _entries[item.$1] = _SessionEntry(key, result);
    notifyListeners();
  }

  /// U08: an append-only supplement replaces the film object while keeping
  /// the current round. New unique alternatives are appended to the round;
  /// existing verdicts, in-flight work and completion counts are preserved.
  void appendFilm(Film updated) {
    final previous = _film;
    if (previous != null) {
      if (updated.id != previous.id) return;
      if (updated.lines.length < previous.lines.length) return;
      for (var i = 0; i < previous.lines.length; i++) {
        final a = previous.lines[i];
        final b = updated.lines[i];
        if (playbackLineKey(a) != playbackLineKey(b) ||
            a.name != b.name ||
            a.episodes.length != b.episodes.length) {
          return;
        }
        for (var j = 0; j < a.episodes.length; j++) {
          final old = a.episodes[j];
          final now = b.episodes[j];
          if (old.name != now.name ||
              old.url != now.url ||
              !mapEquals(old.headers, now.headers)) {
            return;
          }
        }
      }
    }
    _film = updated;
    final round = _round;
    if (!enabled || round == null) {
      notifyListeners();
      return;
    }
    if (updated.id != round.film.id) return;
    if (round.line < 0 || round.line >= updated.lines.length) return;
    final currentLine = updated.lines[round.line];
    if (round.episode < 0 || round.episode >= currentLine.episodes.length) {
      return;
    }
    final next = playbackSources(updated, round.line, round.episode)
        .skip(1)
        .where((item) => !_isLive(updated.lines[item.$1]))
        .toList();
    final existing = {for (final item in round.alternatives) item.$1: item};
    final aligned = <PlaybackSelection>[];
    final added = <PlaybackSelection>[];
    for (final item in next) {
      if (existing.containsKey(item.$1)) {
        aligned.add(item);
      } else if (item.$1 >= round.film.lines.length) {
        aligned.add(item);
        added.add(item);
      }
    }
    round.film = updated;
    round.alternatives = aligned;
    for (final item in added) {
      if (round.activeLines.contains(item.$1)) continue;
      if (_entries.containsKey(item.$1)) continue;
      _launch(round, item, initial: true);
    }
    notifyListeners();
  }

  void _handleExpired(String key, LineProbeResult result) {
    if (!enabled) return;
    final round = _round;
    int? lineIndex;
    for (final entry in _entries.entries) {
      if (entry.value.key == key && identical(entry.value.result, result)) {
        lineIndex = entry.key;
        break;
      }
    }
    if (lineIndex == null) return;
    _entries.remove(lineIndex);
    notifyListeners();
    if (!result.passed || round == null || !identical(round, _round)) return;
    if (!_canStartBackground()) return;
    if (round.activeLines.contains(lineIndex)) return;
    PlaybackSelection? item;
    for (final candidate in round.alternatives) {
      if (candidate.$1 == lineIndex) {
        item = candidate;
        break;
      }
    }
    if (item == null) return;
    _launch(round, item, fresh: true, initial: false);
    notifyListeners();
  }

  /// Manual retry: forget cached verdicts and verify with fresh addresses.
  void retry() {
    final film = _film;
    if (!enabled || film == null || _line < 0 || _episode < 0) return;
    if (!_canStartBackground()) return;
    start(film, _line, _episode, retry: true);
  }

  /// Drops the current round; late results from it are discarded. Cached
  /// verdicts in the service stay valid for a later round until they expire.
  void cancel() {
    _generation++;
    _round = null;
    _entries.clear();
    _film = null;
    _line = -1;
    _episode = -1;
    service.cancelInFlight();
    notifyListeners();
  }

  /// Drops the round and every cached verdict, e.g. after a provider or login
  /// identity change.
  void invalidate() {
    _generation++;
    _round = null;
    _entries.clear();
    _film = null;
    _line = -1;
    _episode = -1;
    service.invalidate();
    notifyListeners();
  }

  @override
  void dispose() {
    service.removeExpiryListener(_handleExpired);
    service.dispose();
    super.dispose();
  }
}
