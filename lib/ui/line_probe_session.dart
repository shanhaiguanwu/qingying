import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/line_probe.dart';
import '../domain/models.dart';
import 'playback_panels.dart';

/// Automatic scanning stays opt-in until background decoding has been
/// verified on every target device.
const enableLineProbe = bool.fromEnvironment('LINE_PROBE');

/// One round of background verification for the episode that is playing.
///
/// The session only decides which lines may be offered. It never writes
/// history, screenshots, ad statistics or the preferred line, and the line
/// that is playing is always confirmed by the main player instead.
class LineProbeSession extends ChangeNotifier {
  LineProbeSession({
    required LineProbeResolve resolve,
    required LineProbeMediaCheck mediaCheck,
    required LineProbeConfirmPlayback confirmPlayback,
    required this.sourceId,
    required this.filterAds,
    this.enabled = enableLineProbe,
  }) : service = LineProbeService(
         resolve: resolve,
         mediaCheck: mediaCheck,
         confirmPlayback: confirmPlayback,
       );

  final String Function() sourceId;
  final bool Function() filterAds;
  final bool enabled;
  final LineProbeService service;

  int _generation = 0;
  Film? _film;
  int _line = -1;
  int _episode = -1;
  List<PlaybackSelection> _alternatives = const [];
  final _results = <int, LineProbeResult>{};
  int _finished = 0;
  bool _running = false;

  int get generation => _generation;
  bool get checking => _running && _finished < _alternatives.length;
  int get checkedCount => _finished;
  int get totalCount => _alternatives.length;

  /// Only verified lines may be offered; the playing line is confirmed by the
  /// main player and never disappears because a cached verdict expired.
  bool allowLine(int lineIndex) {
    if (!enabled) return true;
    if (lineIndex == _line) return true;
    return _results[lineIndex]?.passed ?? false;
  }

  String? get statusText {
    if (!enabled || _alternatives.isEmpty) return null;
    if (checking) return '正在检查播放线路…（$_finished/${_alternatives.length}）';
    if (_results.values.every((r) => !r.passed)) {
      return '当前集暂无可播放备用线路';
    }
    return null;
  }

  /// The first verified alternative of the current round for [episode].
  PlaybackSelection? verifiedAlternative(int episode) {
    if (!enabled || episode != _episode) return null;
    for (final item in _alternatives) {
      if (_results[item.$1]?.passed ?? false) return item;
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
    _results.clear();
    _finished = 0;
    _alternatives = playbackSources(film, line, episode)
        .skip(1)
        .where((item) => !_isLive(film.lines[item.$1]))
        .toList();
    _running = _alternatives.isNotEmpty;
    if (retry) {
      service.invalidate();
    } else {
      service.cancelInFlight();
    }
    notifyListeners();
    for (final item in _alternatives) {
      unawaited(_probe(film, item, generation, retry));
    }
  }

  Future<void> _probe(
    Film film,
    PlaybackSelection item,
    int generation,
    bool retry,
  ) async {
    final candidate = LineProbeCandidate(film, film.lines[item.$1], item.$2);
    final result = await service.probe(
      candidate,
      source: sourceId(),
      filterAds: filterAds(),
      alive: () => generation == _generation,
      retry: retry,
    );
    // A late result from an older round must not update anything.
    if (generation != _generation) return;
    _results[item.$1] = result;
    _finished++;
    if (_finished >= _alternatives.length) _running = false;
    notifyListeners();
  }

  /// Manual retry: forget cached verdicts and verify with fresh addresses.
  void retry() {
    final film = _film;
    if (!enabled || film == null || _line < 0 || _episode < 0) return;
    start(film, _line, _episode, retry: true);
  }

  /// Drops the current round; late results from it are discarded.
  void cancel() {
    _generation++;
    _results.clear();
    _alternatives = const [];
    _finished = 0;
    _running = false;
    _film = null;
    _line = -1;
    _episode = -1;
    service.cancelInFlight();
    notifyListeners();
  }
}
