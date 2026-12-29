import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_state.dart';
import '../domain/models.dart';
import '../data/social_api.dart';
import 'qy_primitives.dart';
import 'theme.dart';
import '../data/catalog.dart';
import '../data/line_probe.dart';
import '../data/media_probe.dart';
import '../data/line_probe_player.dart';
import '../data/hybrid_catalog.dart';
import 'speed_test.dart';
import '../data/hls_ads.dart';
import '../data/source_recovery.dart';
import '../data/playback_recovery_memory.dart';
import '../data/watch_frames.dart';
import '../platform/native_bridge.dart';
import '../platform/video_output.dart';
import '../platform/video_quality.dart';
import '../platform/video_shader_store.dart';
import '../platform/playback_health.dart';
import '../platform/playback_recovery.dart';
import 'player_controls.dart';
import 'playback_panels.dart';
import 'line_probe_session.dart';
import 'playback_recovery_panel.dart';
import '../platform/dlna.dart';
import 'common.dart';

typedef _RecoveryOrigin = ({Film film, int line, int episode, int resumeMs});

class _PickerContext {
  final Film film;
  final int line, episode, epoch;
  final Object provider;
  const _PickerContext({
    required this.film,
    required this.line,
    required this.episode,
    required this.epoch,
    required this.provider,
  });
}

class MoviePage extends StatefulWidget {
  final AppState app;
  final Film initial;
  final bool local;
  const MoviePage({
    super.key,
    required this.app,
    required this.initial,
    this.local = false,
  });
  @override
  State<MoviePage> createState() => _MoviePageState();
}

class _MoviePageState extends State<MoviePage> with WidgetsBindingObserver {
  final _notices = PlaybackNotices();
  void _notify(String text) =>
      _notices.show(context, text, fullscreen: fullscreen);
  late Film film;
  late final Player player;
  late final VideoController video;
  late final Future<void> _videoInitialization;
  final subscriptions = <StreamSubscription>[];
  Timer? saveTimer, sleepTimer, healthTimer, recoveryNoticeTimer;
  final health = PlaybackHealth();
  final recoveryController = PlaybackRecoveryController();
  final presentation = PlaybackPresentation();
  late final LineProbeSession lineProbe;
  Object? _probeProvider;
  String? _probeSourceKey;
  bool? _probeFilterAds;
  (String, String, String)? _probeAccount;
  final _shaderStore = VideoShaderStore();
  late final PlaybackRecoveryMemory _recoveryMemory;
  _RecoveryOrigin? _recoveryOrigin;
  int? _uiRecoveryAttemptId;
  Object? _recoveryProvider;
  bool _recoverySummaryCompact = false;
  int _playbackEpoch = 0;
  bool _isEmulator = false;
  bool _androidGpuReady = false;
  int? _shaderEpoch;
  bool get _testingShader => _shaderEpoch == _playbackEpoch;
  bool _shaderFailed = false;
  bool _hasNativePlayer = false;
  bool _videoReady = false;
  bool _switchingQuality = false;
  bool _applyingRenderProfile = false;
  int? _videoDisplayWidth;
  int? _videoDisplayHeight;
  Size? _lastViewportLogicalSize;
  double? _lastViewportDpr;
  String? _lastVideoParamsKey;
  late final VideoViewportSizeSyncer _windowsSizeSyncer;
  VideoRenderSize? _lastAppliedWindowsSize;
  Future<void>? _windowsSizeInFlight;
  List<HlsQualityOption> _qualityOptions = const [];
  HlsQualityMode _qualityMode = HlsQualityMode.automatic;
  HlsQualityOption? _selectedQuality;
  Uri? _masterPlaylistUri;
  VideoRenderProfile _renderProfile = VideoRenderProfile.standard;
  VideoRenderProfile _lastWorkingRenderProfile = VideoRenderProfile.standard;
  String? _qualityStatus;
  bool suspended = false;
  Episode? currentMedia;
  PlaylistServer? _playlistServer;
  CleanPlaylist? get _clean =>
      currentMedia is CheckedEpisode && _playlistServer != null
      ? (currentMedia as CheckedEpisode).playlist
      : null;
  AdFilterVerdict? get _adVerdict => currentMedia is CheckedEpisode
      ? (currentMedia as CheckedEpisode).adVerdict
      : null;
  int tab = 0;
  double brightness = 0.5;
  bool loading = true,
      favorite = false,
      reversed = false,
      changing = false,
      fullscreen = false;
  String? error, playError;
  int line = 0, episode = 0;
  String? openedUrl;
  bool findingSource = false;
  Future<Film?>? pendingSupplement;
  String? recoveryStatus;
  final recoveryAttempts = <String>{};
  Duration lastPlaybackPosition = Duration.zero;
  double get rate => presentation.rate;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _probeProvider = widget.app.provider;
    _probeSourceKey = widget.app.sourceId;
    _probeFilterAds = widget.app.filterAds;
    _probeAccount = _probeAccountIdentity();
    lineProbe = LineProbeSession(
      resolve: _resolveLineProbeCandidate(fresh: false),
      freshResolve: _resolveLineProbeCandidate(fresh: true),
      mediaCheck: (episode) {
        final snapshot = _lineProbeContextSnapshot();
        return runGuardedLineProbeResolve(
          snapshot: snapshot,
          read: _lineProbeContextSnapshot,
          action: () => MediaProbe.check(
            episode,
            filterAds: snapshot.filterAds,
          ),
        );
      },
      confirmPlayback: (media, alive) {
        final snapshot = _lineProbeContextSnapshot();
        return runGuardedLineProbeResolve(
          snapshot: snapshot,
          read: _lineProbeContextSnapshot,
          action: () => LineProbePlayer.confirm(media, alive: alive),
        );
      },
      sourceId: () => widget.app.sourceId,
      filterAds: () => widget.app.filterAds,
      canStartBackground: _lineProbeCanRunBackground,
    )..addListener(_lineProbeChanged);
    _recoveryMemory = PlaybackRecoveryMemory(widget.app.prefs);
    _windowsSizeSyncer = VideoViewportSizeSyncer(
      onSync: _applyWindowsRenderSize,
    );
    widget.app.addListener(_appChangedForRecovery);
    health.addListener(_healthChanged);
    NativeBridge.listenToPictureInPicture();
    NativeBridge.pictureInPicture.addListener(_pipChanged);
    film = widget.initial;
    player = Player(
      configuration: const PlayerConfiguration(
        title: '清影',
        bufferSize: 64 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
      ),
    );
    subscriptions.add(
      player.stream.log.listen((log) {
        if (isRenderShaderErrorLog(
          level: log.level,
          prefix: log.prefix,
          text: log.text,
        )) {
          if (_testingShader) {
            _shaderFailed = true;
          } else if (_renderProfile.requiresShader) {
            unawaited(_rollbackRenderProfileAfterRuntimeError(log.text));
          }
        }
      }),
    );
    subscriptions.add(
      player.stream.error.listen((value) {
        if (_testingShader) {
          _shaderFailed = true;
          return;
        }
        if (looksLikeShaderErrorText(value) && _renderProfile.requiresShader) {
          unawaited(_rollbackRenderProfileAfterRuntimeError(value));
          return;
        }
        health.report(value);
      }),
    );
    subscriptions.add(
      player.stream.videoParams.listen((params) {
        final dw = params.dw;
        final dh = params.dh;
        if (dw == null || dh == null || dw <= 0 || dh <= 0) return;
        final rotate = params.rotate ?? 0;
        final swapped = rotate == 90 || rotate == 270;
        final width = swapped ? dh : dw;
        final height = swapped ? dw : dh;
        final key = '${width}x$height@$rotate';
        if (_lastVideoParamsKey == key) return;
        _lastVideoParamsKey = key;
        _videoDisplayWidth = width;
        _videoDisplayHeight = height;
        if (Platform.isWindows && _videoReady && _hasNativePlayer) {
          // NativeVideoController resets native FBO size on every videoParams
          // event, so force re-applying our target viewport size.
          final viewport = _lastViewportLogicalSize;
          final dpr = _lastViewportDpr;
          final recomputed = viewport != null && dpr != null
              ? computeWindowsRenderTargetSize(
                  logicalWidth: viewport.width,
                  logicalHeight: viewport.height,
                  devicePixelRatio: dpr,
                  videoWidth: width,
                  videoHeight: height,
                  cover: presentation.fit.fit == BoxFit.cover,
                )
              : (_lastAppliedWindowsSize ?? _windowsSizeSyncer.lastApplied);
          _windowsSizeSyncer.schedule(recomputed, force: true);
        }
      }),
    );
    subscriptions.add(
      player.stream.completed.listen((completed) {
        final duration = player.state.duration;
        final atEnd =
            duration > Duration.zero &&
            (player.state.position > Duration.zero
                    ? player.state.position
                    : lastPlaybackPosition) >=
                duration - const Duration(seconds: 2);
        if (completed &&
            (!(health.hasPendingError || health.hasRecentError) || atEnd)) {
          health.observe(player.state.position, completed: true);
          if (widget.app.autoNext && !changing && !findingSource) _next();
        }
      }),
    );
    subscriptions.add(
      player.stream.position.listen((position) {
        if (!changing && position > Duration.zero) {
          lastPlaybackPosition = position;
        }
        _observePlayback(position);
        final duration = player.state.duration;
        final skip = widget.app.skipOutro;
        if (skip > 0 &&
            duration.inSeconds > skip + 30 &&
            position.inSeconds >= duration.inSeconds - skip &&
            widget.app.autoNext &&
            !changing &&
            !findingSource) {
          _next();
        }
      }),
    );
    saveTimer = Timer.periodic(const Duration(seconds: 10), (_) => _save());
    healthTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _observePlayback(player.state.position),
    );
    _startPlayback();
  }

  void _observePlayback(Duration position) {
    health.observe(
      position,
      suspended: suspended,
      buffering:
          !widget.local &&
          !changing &&
          !findingSource &&
          openedUrl != null &&
          player.state.playing &&
          player.state.buffering &&
          _hasAlternatives,
    );
  }

  void _healthChanged() {
    if (!mounted) return;
    setState(() => playError = health.failure);
    if (health.failure != null &&
        !_switchingQuality &&
        !_testingShader &&
        !changing &&
        !findingSource) {
      unawaited(_recoverPlayback());
    }
  }

  PlayLine? _rememberedLine(Film film) {
    final source = widget.app.sourceId;
    final key =
        _recoveryMemory.preferredLineKey(source, film.id) ??
        _recoveryMemory.recentLineKey(source, film.id);
    if (key == null) return null;
    for (final line in film.lines) {
      if (playbackLineKey(line) == key) return line;
    }
    return null;
  }

  PlayLine? _preferredLine(Film film) {
    final key = _recoveryMemory.preferredLineKey(widget.app.sourceId, film.id);
    if (key == null) return null;
    for (final line in film.lines) {
      if (playbackLineKey(line) == key) return line;
    }
    return null;
  }

  bool _isPreferredLine(Film film, int index) {
    if (index < 0 || index >= film.lines.length) return false;
    return _recoveryMemory.preferredLineKey(widget.app.sourceId, film.id) ==
        playbackLineKey(film.lines[index]);
  }

  RecoveryFailureKind _failureKindFor(RecoveryCheckEvent event) {
    final error = event.error;
    final detail = error?.toString() ?? '';
    if (error is TimeoutException || detail.contains('超时')) {
      return RecoveryFailureKind.timeout;
    }
    if (error is SocketException ||
        error is HttpException ||
        detail.contains('无法连接')) {
      return RecoveryFailureKind.network;
    }
    return switch (event.stage) {
      RecoveryCheckStage.missingEpisode =>
        RecoveryFailureKind.noMatchingEpisode,
      RecoveryCheckStage.resolve => RecoveryFailureKind.resolve,
      RecoveryCheckStage.mediaCheck => RecoveryFailureKind.mediaCheck,
      RecoveryCheckStage.playback => RecoveryFailureKind.playbackConfirm,
    };
  }

  RecoveryFailureKind _recoveryFailureFromAttempts() {
    final kinds = {
      for (final attempt in recoveryController.snapshot.attempts)
        if (attempt.failure != null) attempt.failure!,
    };
    for (final kind in [
      RecoveryFailureKind.playbackConfirm,
      RecoveryFailureKind.timeout,
      RecoveryFailureKind.mediaCheck,
      RecoveryFailureKind.resolve,
      RecoveryFailureKind.network,
      RecoveryFailureKind.noMatchingEpisode,
    ]) {
      if (kinds.contains(kind)) return kind;
    }
    return RecoveryFailureKind.noCandidate;
  }

  (String, String, String)? _probeAccountIdentity() {
    final session = widget.app.session;
    if (session == null) return null;
    // Compare identity only; never log or persist these values.
    return (session.sourceId, session.token, session.userId);
  }

  LineProbeContextSnapshot _lineProbeContextSnapshot() =>
      LineProbeContextSnapshot(
        provider: widget.app.provider,
        filterAds: widget.app.filterAds,
        source: widget.app.sourceId,
        identity: _probeAccountIdentity(),
      );

  LineProbeResolve _resolveLineProbeCandidate({required bool fresh}) =>
      (film, line, episode) {
        // Bind provider, ad option, source and private session identity at
        // launch; a result returning after any change is discarded instead of
        // being written back to caches or the session.
        final snapshot = _lineProbeContextSnapshot();
        final targetFilm = recoveryFilmForLine(film, line);
        return runGuardedLineProbeResolve(
          snapshot: snapshot,
          read: _lineProbeContextSnapshot,
          action: () {
            final provider = snapshot.provider;
            if (provider is! CatalogProvider) {
              return Future<Episode>.error(const LineProbeContextChanged());
            }
            if (fresh && provider is HybridCatalog) {
              // Atomically invalidate this exact candidate key and resolve a
              // fresh address with the same captured ad-filter snapshot.
              return provider.resolveEpisodeFresh(
                targetFilm,
                line,
                episode,
              );
            }
            return provider.resolveEpisode(targetFilm, line, episode);
          },
        );
      };

  bool _lineProbeCanRunBackground() {
    if (!mounted || widget.local) return false;
    if (findingSource || recoveryController.isActive) return false;
    if (openedUrl == null || health.failure != null) return false;
    if (!player.state.playing) return false;
    if (!film.playable) return false;
    if (line < 0 || line >= film.lines.length) return false;
    return episode >= 0 && episode < film.lines[line].episodes.length;
  }

  /// Starts a background round only when the main player is healthy and
  /// playing for exactly this provider, epoch and film/line/episode identity.
  /// Append-only supplemental films are allowed because the candidate
  /// identity (line metadata + matched episode media) still matches.
  bool _startLineProbeIfHealthy({
    required Film targetFilm,
    required int targetLine,
    required int targetEpisode,
    required int expectedEpoch,
    required Object expectedProvider,
  }) {
    final currentFilm = film;
    var candidateMatches = false;
    if (targetLine >= 0 &&
        targetLine < currentFilm.lines.length &&
        targetLine < targetFilm.lines.length) {
      final currentLine = currentFilm.lines[targetLine];
      final targetLineObj = targetFilm.lines[targetLine];
      if (playbackLineKey(currentLine) == playbackLineKey(targetLineObj) &&
          currentLine.name == targetLineObj.name &&
          mapEquals(currentLine.metadata, targetLineObj.metadata) &&
          targetEpisode >= 0 &&
          targetEpisode < currentLine.episodes.length &&
          targetEpisode < targetLineObj.episodes.length) {
        final currentMedia = currentLine.episodes[targetEpisode];
        final targetMedia = targetLineObj.episodes[targetEpisode];
        candidateMatches =
            currentMedia.name == targetMedia.name &&
            currentMedia.url == targetMedia.url &&
            mapEquals(currentMedia.headers, targetMedia.headers);
      }
    }
    final allowed = lineProbeShouldStartRound(
      mounted: mounted,
      localPlayback: widget.local,
      findingSource: findingSource,
      recoveryActive: recoveryController.isActive,
      healthyOpened: openedUrl != null,
      hasFailure: health.failure != null,
      playing: player.state.playing,
      providerMatches: identical(widget.app.provider, expectedProvider),
      epochMatches: _playbackEpoch == expectedEpoch,
      contextMatches:
          mounted &&
          currentFilm.id == targetFilm.id &&
          line == targetLine &&
          episode == targetEpisode,
      filmPlayable: currentFilm.playable,
      candidateMatches: candidateMatches,
    );
    if (!allowed) return false;
    lineProbe.start(currentFilm, targetLine, targetEpisode);
    return true;
  }

  bool get _canRetryLineProbe =>
      lineProbe.enabled && !findingSource && !recoveryController.isActive;

  void _appChangedForRecovery() {
    final provider = widget.app.provider;
    final sourceKey = widget.app.sourceId;
    final filter = widget.app.filterAds;
    final account = _probeAccountIdentity();
    final sourceChanged =
        !identical(provider, _probeProvider) ||
        sourceKey != _probeSourceKey ||
        account != _probeAccount;
    final filterChanged = filter != _probeFilterAds;
    _probeProvider = provider;
    _probeSourceKey = sourceKey;
    _probeFilterAds = filter;
    _probeAccount = account;
    if (sourceChanged) {
      // Provider, source configuration or parsing identity changed: discard
      // old verdicts and in-flight work so they cannot resolve the old film
      // with the new provider.
      lineProbe.invalidate();
    } else if (filterChanged) {
      lineProbe.invalidate();
      _startLineProbeIfHealthy(
        targetFilm: film,
        targetLine: line,
        targetEpisode: episode,
        expectedEpoch: _playbackEpoch,
        expectedProvider: provider,
      );
    }
    if (_uiRecoveryAttemptId != null &&
        !identical(widget.app.provider, _recoveryProvider)) {
      unawaited(_cancelRecovery(restore: false));
    }
  }

  void _lineProbeChanged() {
    if (!mounted) return;
    _checkedSelection = null;
    setState(() {});
    presentation.refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    suspended =
        !NativeBridge.pictureInPicture.value &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached ||
            state == AppLifecycleState.hidden);
  }

  void _seek(Duration position) {
    if (recoveryController.isActive) {
      unawaited(_cancelRecovery(restore: false));
    }
    health.seeking(position);
    player.seek(position);
  }

  Future<void> _retry() async {
    if (findingSource) return;
    if (recoveryController.isActive) {
      await _cancelRecovery(restore: false);
    }
    recoveryAttempts.remove(_recoveryKey);
    setState(() => recoveryStatus = null);
    if (!film.playable) return _recoverPlayback(manual: true);
    await _open(
      line,
      episode,
      resume: player.state.position > Duration.zero
          ? player.state.position.inMilliseconds
          : lastPlaybackPosition.inMilliseconds,
    );
  }

  String get _recoveryKey => film.playable
      ? '${film.id}:${film.lines[line].episodes[episode].name}'
      : '${film.id}:no-lines';

  Future<void> _recoverPlayback({bool manual = false, int? resumeFrom}) async {
    if (widget.local ||
        changing ||
        findingSource ||
        _switchingQuality ||
        _testingShader ||
        !mounted) {
      return;
    }
    final key = _recoveryKey;
    if (!manual && !recoveryAttempts.add(key)) return;
    recoveryAttempts.add(key);
    recoveryNoticeTimer?.cancel();
    var base = film;
    final originalLine = line, originalEpisode = episode;
    final originalFilm = film;
    final originalEpisodeName = film.playable
        ? film.lines[originalLine].episodes[originalEpisode].name
        : '';
    final source = widget.app.sourceId;
    final originalFilmId = film.id;
    final originalLineKey = film.playable
        ? playbackLineKey(film.lines[originalLine])
        : '';
    final resume =
        resumeFrom ??
        (player.state.position > Duration.zero
            ? player.state.position.inMilliseconds
            : lastPlaybackPosition.inMilliseconds);
    final provider = widget.app.provider;
    final recovery = recoveryController.begin(
      resumePositionMs: resume,
      episodeName: originalEpisodeName.isEmpty ? null : originalEpisodeName,
    );
    if (recovery == null) return;
    _uiRecoveryAttemptId = recovery.attemptId;
    _recoveryOrigin = (
      film: originalFilm,
      line: originalLine,
      episode: originalEpisode,
      resumeMs: resume,
    );
    _recoveryProvider = provider;
    _recoverySummaryCompact = false;
    bool active() =>
        recovery.isActive &&
        mounted &&
        _uiRecoveryAttemptId == recovery.attemptId &&
        identical(widget.app.provider, provider);
    // Take the same-episode, non-expired verified hint first, then cancel the
    // old background round so its verification player can be released while
    // recovery uses the existing main player.
    final verified = lineProbe.verifiedAlternative(originalEpisode);
    lineProbe.cancel();
    setState(() => findingSource = true);
    RecoveryMedia? recovered;
    PlayLine? preferred = _rememberedLine(base);
    // A line already verified for this episode is tried before other
    // candidates, so recovery does not repeat work the round already did.
    if (preferred == null &&
        verified != null &&
        verified.$1 < base.lines.length &&
        base.playable &&
        recoveryEpisode(
              base.lines[originalLine],
              originalEpisode,
              base.lines[verified.$1],
            ) >=
            0) {
      preferred = base.lines[verified.$1];
    }
    try {
      recovery.progress(
        '正在重新解析当前线路…',
        phase: RecoveryPhase.checkingCurrent,
        total: 12,
      );
      if (provider is HybridCatalog && base.playable) {
        final old = base.lines[line];
        provider.invalidate(
          recoveryFilmForLine(base, old),
          old,
          old.episodes[episode],
        );
      }
      if (pendingSupplement != null) {
        base = supplement(base, await pendingSupplement);
        if (!active()) return;
        preferred = _rememberedLine(base) ?? preferred;
      }
      if (provider is HybridCatalog && base.playable) {
        recovery.phase(
          RecoveryPhase.checkingAlternatives,
          message: '正在检查备用线路…',
        );
        if (preferred == null) {
          final alternatives = playbackSources(
            base,
            originalLine,
            originalEpisode,
          ).skip(1).toList();
          final direct = alternatives.where(
            (v) => base.lines[v.$1].metadata['siteId'] != null,
          );
          final other = alternatives.where(
            (v) => base.lines[v.$1].metadata['siteId'] == null,
          );
          final best = await provider.fastest(base, [
            ...direct.take(1),
            ...other,
            ...direct.skip(1),
          ]);
          if (!active()) return;
          if (best != null) preferred = base.lines[best.$1];
        }
      }
      recovered =
          await SourceRecovery(
            provider,
            requestTimeout: provider.config.kind == 'direct'
                ? const Duration(seconds: 16)
                : const Duration(seconds: 10),
            mediaCheck: (ep) =>
                MediaProbe.check(ep, filterAds: widget.app.filterAds),
          ).run(
            film: base,
            line: originalLine,
            preferred: preferred,
            episode: originalEpisode,
            active: active,
            progress: (status) {
              if (!active()) return;
              final phase = status.contains('搜索同片')
                  ? RecoveryPhase.searchingSameFilm
                  : RecoveryPhase.checkingAlternatives;
              recovery.progress(status, phase: phase);
            },
            onCheck: (event) {
              if (!active()) return;
              final kind = event.succeeded ? null : _failureKindFor(event);
              recovery.recordAttempt(
                RecoveryAttempt(
                  lineName: event.line.name,
                  episode: originalEpisode,
                  episodeName: originalEpisodeName,
                  failure: kind,
                ),
                countsProgress:
                    event.stage != RecoveryCheckStage.missingEpisode,
              );
              if (kind == null) return;
              if (event.stage != RecoveryCheckStage.missingEpisode) {
                unawaited(
                  _recoveryMemory.recordLineFailure(
                    source,
                    originalFilmId,
                    playbackLineKey(event.line),
                  ),
                );
              }
            },
            lineAllowed: (candidate, candidateLine) {
              final candidateKey = playbackLineKey(candidateLine);
              if (candidateKey == originalLineKey) return true;
              return !_recoveryMemory.isCoolingDown(
                source,
                originalFilmId,
                candidateKey,
              );
            },
            tryPlay: (candidate) async {
              if (!active()) return false;
              recovery.phase(
                RecoveryPhase.validatingMedia,
                message: '正在验证 ${candidate.line.name}…',
              );
              final added = PlayLine(
                '自动找源 · ${candidate.line.name}',
                candidate.line.episodes,
                {
                  ...candidate.line.metadata,
                  'search_film_id':
                      candidate.line.metadata['search_film_id'] ??
                      candidate.film.id,
                },
              );
              final lines = [...base.lines];
              final existing = provider.config.kind == 'direct'
                  ? lines.indexWhere(
                      (l) =>
                          l.metadata['code'] == candidate.line.metadata['code'],
                    )
                  : lines.indexOf(candidate.line);
              if (existing >= 0) {
                lines[existing] = candidate.line;
              } else {
                lines.add(
                  provider.config.kind == 'direct' ? candidate.line : added,
                );
              }
              final nextLine = existing >= 0 ? existing : lines.length - 1;
              setState(() {
                film = base.withLines(lines);
                line = nextLine;
                episode = candidate.episode;
              });
              await _open(
                nextLine,
                candidate.episode,
                resume: resume,
                allowFallback: false,
                resolved: candidate.media,
                stillCurrent: active,
                saveCurrent: false,
              );
              if (!active() || openedUrl != candidate.media.url) return false;
              recovery.phase(
                RecoveryPhase.confirmingPlayback,
                message: '正在确认播放画面…',
              );
              final start = player.state.position;
              final end = DateTime.now().add(const Duration(seconds: 7));
              while (active() && DateTime.now().isBefore(end)) {
                if (health.failure != null) return false;
                if (player.state.playing &&
                    (player.state.width ?? 0) > 0 &&
                    player.state.duration > Duration.zero &&
                    player.state.position >
                        start + const Duration(milliseconds: 500)) {
                  return true;
                }
                await Future<void>.delayed(const Duration(milliseconds: 200));
              }
              return false;
            },
          );
    } catch (_) {
      // Leave an explicit failure state if a provider unexpectedly aborts recovery.
    } finally {
      final ownsUi = mounted && _uiRecoveryAttemptId == recovery.attemptId;
      if (ownsUi) {
        var canFinalize = true;
        if (!recovery.isActive || !identical(widget.app.provider, provider)) {
          if (recovery.isActive) recovery.cancel();
          _uiRecoveryAttemptId = null;
          _recoveryOrigin = null;
          _recoveryProvider = null;
          setState(() => findingSource = false);
          presentation.refresh();
          canFinalize = false;
        }
        if (canFinalize && recovered == null) {
          await player.stop();
          unawaited(_playlistServer?.close());
          _playlistServer = null;
          if (!mounted || _uiRecoveryAttemptId != recovery.attemptId) {
            canFinalize = false;
          } else {
            setState(() {
              film = base;
              line = originalLine;
              episode = originalEpisode;
              currentMedia = null;
              openedUrl = null;
              lastPlaybackPosition = Duration(milliseconds: resume);
            });
            health.openFailed('同片资源暂时均无法播放');
          }
        }
        if (canFinalize && mounted) {
          _uiRecoveryAttemptId = null;
          _recoveryProvider = null;
          _recoveryOrigin = null;
          setState(() => findingSource = false);
          if (recovered != null) {
            final scanFilm = film;
            final scanLine = line;
            final scanEpisode = episode;
            final scanEpoch = _playbackEpoch;
            recovery.succeed(
              message: '已切换至 ${recovered.line.name}，已保留集数和进度',
              selectedLineName: recovered.line.name,
            );
            // Restart exactly one background round for the recovered
            // selection, after UI ownership, provider and confirmation have
            // succeeded. Any cancel, episode switch, provider change or exit
            // invalidates the captured attempt and epoch.
            _restartLineProbeAfterRecovery(
              attemptId: recovery.attemptId,
              provider: provider,
              epoch: scanEpoch,
              targetFilm: scanFilm,
              targetLine: scanLine,
              targetEpisode: scanEpisode,
            );
            unawaited(
              _recoveryMemory.recordSuccess(
                source,
                originalFilmId,
                playbackLineKey(recovered.line),
              ),
            );
            recoveryNoticeTimer?.cancel();
            recoveryNoticeTimer = Timer(const Duration(seconds: 4), () {
              if (!mounted ||
                  recoveryController.snapshot.attemptId != recovery.attemptId ||
                  recoveryController.snapshot.phase !=
                      RecoveryPhase.succeeded) {
                return;
              }
              setState(() => _recoverySummaryCompact = true);
              presentation.refresh();
            });
            await _save();
          } else {
            final kind = _recoveryFailureFromAttempts();
            recovery.fail(
              kind: kind,
              message: switch (kind) {
                RecoveryFailureKind.timeout => '候选线路检查超时，请稍后重试或手动选择线路',
                RecoveryFailureKind.noMatchingEpisode => '候选线路中没有匹配当前集数的资源',
                RecoveryFailureKind.playbackConfirm => '候选媒体未能确认实际播放',
                RecoveryFailureKind.mediaCheck => '候选媒体未通过可用性检查',
                RecoveryFailureKind.resolve => '候选线路暂时无法解析',
                RecoveryFailureKind.network => '候选线路暂时无法连接',
                _ => '未找到可播放的同片同集资源，可稍后重试或手动搜索',
              },
            );
          }
        }
      } else if (mounted && _uiRecoveryAttemptId == null && findingSource) {
        // A task cancelled before its callback unwound should leave any newer
        // recovery state untouched.
        setState(() => findingSource = false);
      }
    }
  }

  void _restartLineProbeAfterRecovery({
    required int attemptId,
    required Object provider,
    required int epoch,
    required Film targetFilm,
    required int targetLine,
    required int targetEpisode,
  }) {
    if (widget.local || !mounted) return;
    if (!identical(widget.app.provider, provider)) return;
    if (_playbackEpoch != epoch) return;
    final snapshot = recoveryController.snapshot;
    if (snapshot.attemptId != attemptId ||
        snapshot.phase != RecoveryPhase.succeeded) {
      return;
    }
    if (findingSource || recoveryController.isActive) return;
    _startLineProbeIfHealthy(
      targetFilm: targetFilm,
      targetLine: targetLine,
      targetEpisode: targetEpisode,
      expectedEpoch: epoch,
      expectedProvider: provider,
    );
  }

  Future<void> _cancelRecovery({bool restore = true}) async {
    final origin = _recoveryOrigin;
    if (!recoveryController.isActive && _uiRecoveryAttemptId == null) return;
    _uiRecoveryAttemptId = null;
    _recoveryOrigin = null;
    _recoveryProvider = null;
    final token = ++_playbackEpoch;
    recoveryNoticeTimer?.cancel();
    recoveryController.cancel();
    if (!mounted) return;
    if (findingSource) setState(() => findingSource = false);
    presentation.refresh();
    if (!restore || origin == null) return;
    final oldKey = origin.film.playable
        ? playbackLineKey(origin.film.lines[origin.line])
        : '';
    final currentKey = film.playable ? playbackLineKey(film.lines[line]) : '';
    final moved =
        film.id != origin.film.id ||
        line != origin.line ||
        episode != origin.episode ||
        currentKey != oldKey;
    if (!moved) return;
    await player.stop();
    unawaited(_playlistServer?.close());
    _playlistServer = null;
    if (!mounted || token != _playbackEpoch) return;
    setState(() {
      film = origin.film;
      line = origin.line;
      episode = origin.episode;
      currentMedia = null;
      openedUrl = null;
      lastPlaybackPosition = Duration(milliseconds: origin.resumeMs);
    });
    health.openFailed('已取消自动恢复，请重试或手动选择线路');
    presentation.refresh();
  }

  // Player controls rebuild often. Match long episode lists once per selection.
  (Film, int, int)? _checkedSelection;
  bool _canSwitch = false;
  bool get _hasAlternatives {
    final selection = (film, line, episode);
    if (_checkedSelection != selection) {
      _checkedSelection = selection;
      _canSwitch =
          film.lines.length > 1 &&
          playbackSources(
            film,
            line,
            episode,
            allowLine: lineProbe.allowLine,
          ).length >
          1;
    }
    return _canSwitch;
  }

  bool get _hasMultipleQualities =>
      _qualityOptions.length > 1 && _masterPlaylistUri != null;

  String get _currentQualityLabel =>
      _qualityMode == HlsQualityMode.fixed && _selectedQuality != null
      ? _selectedQuality!.shortLabel
      : '自动';

  Future<void> _applyWindowsRenderSize(
    VideoRenderSize size, {
    required bool force,
  }) async {
    if (!mounted || !Platform.isWindows || !_videoReady || !_hasNativePlayer) {
      return;
    }
    final previous = _windowsSizeInFlight;
    if (previous != null) {
      await previous;
      if (!mounted) return;
    }
    final task = () async {
      try {
        if (force && _lastAppliedWindowsSize == size) {
          await video.setSize(width: null, height: null);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (!mounted) return;
        }
        await video.setSize(width: size.width, height: size.height);
        _lastAppliedWindowsSize = size;
      } catch (_) {
        // Ignore transient controller disposal or unsupported backend races.
      }
    }();
    _windowsSizeInFlight = task;
    try {
      await task;
    } finally {
      if (identical(_windowsSizeInFlight, task)) {
        _windowsSizeInFlight = null;
      }
    }
  }

  VideoProfileAvailability _profileAvailability(VideoRenderProfile profile) =>
      profile.availability(
        isWindows: Platform.isWindows,
        isAndroid: Platform.isAndroid,
        isEmulator: _isEmulator,
        hasNativePlayer: _hasNativePlayer,
        androidShaderVerified: _androidGpuReady,
      );

  Future<void> _rollbackRenderProfileAfterRuntimeError(String reason) async {
    if (_applyingRenderProfile || !_renderProfile.requiresShader) return;
    final target = VideoOutput.commandTarget(player);
    if (target == null) return;
    final fallback = _lastWorkingRenderProfile.requiresShader
        ? VideoRenderProfile.standard
        : _lastWorkingRenderProfile;
    _applyingRenderProfile = true;
    try {
      final result = await VideoRenderProfileApplier(
        target: target,
        resolveShaders: _shaderStore.resolvePaths,
      ).apply(fallback, fallback: VideoRenderProfile.standard);
      if (!mounted) return;
      setState(() {
        _renderProfile = result.appliedProfile;
        _lastWorkingRenderProfile = result.appliedProfile;
      });
      await widget.app.setRenderProfile(result.appliedProfile);
      presentation.refresh();
      if (mounted) _notify('当前设备不支持该实验画质，已恢复为${_renderProfile.label}');
    } finally {
      _applyingRenderProfile = false;
    }
  }

  Future<void> _applyRenderProfile(
    VideoRenderProfile profile, {
    required VideoRenderProfile fallback,
    required bool persist,
    required bool notify,
    bool initializing = false,
  }) async {
    final target = VideoOutput.commandTarget(player);
    if (target == null) {
      if (notify && mounted) _notify('当前播放后端不支持画质参数调整');
      return;
    }
    final availability = _profileAvailability(profile);
    if (!availability.available) {
      if (notify && mounted) {
        _notify(availability.reason ?? '当前设备不支持该实验画质');
      }
      if (mounted) {
        setState(() => _renderProfile = fallback);
        presentation.refresh();
      }
      return;
    }
    if (_applyingRenderProfile) return;
    final epoch = _playbackEpoch;
    // The initial profile belongs to the player, even if resolving the first
    // episode has already advanced the playback epoch.
    bool isCurrent() => mounted && (initializing || epoch == _playbackEpoch);
    final wasPlaying = player.state.playing;
    _shaderEpoch = profile.requiresShader ? epoch : null;
    _shaderFailed = false;
    _applyingRenderProfile = true;
    if (_testingShader) {
      setState(() {});
      presentation.refresh();
    }
    try {
      final result =
          await VideoRenderProfileApplier(
            target: target,
            resolveShaders: _shaderStore.resolvePaths,
          ).apply(
            profile,
            fallback: fallback,
            isCurrent: isCurrent,
            verifyShader: () => confirmShaderOutput(
              fileName: profile.shaders.single.fileName,
              wasPlaying: wasPlaying,
              position: () => player.state.position,
              firstFrame: wasPlaying
                  ? video.waitUntilFirstFrameRendered
                  : Future<void>.value(),
              hasVideo: () => (player.state.width ?? 0) > 0,
              getProperty: (player.platform as NativePlayer).getProperty,
              isCurrent: isCurrent,
              failed: () => _shaderFailed,
            ),
          );
      if (!isCurrent()) return;
      setState(() {
        _renderProfile = result.appliedProfile;
        if (!result.appliedProfile.requiresShader) {
          _lastWorkingRenderProfile = result.appliedProfile;
        }
      });
      if (persist || result.didFallback) {
        await widget.app.setRenderProfile(result.appliedProfile);
        if (!isCurrent()) return;
      }
      presentation.refresh();
      if (notify || result.didFallback) {
        _notify(
          result.didFallback
              ? '当前设备不支持该实验画质，已恢复为${result.appliedProfile.label}'
              : '画质已切换为${result.appliedProfile.label}',
        );
      }
    } on VideoProfileCancelled {
      // A newer playback request owns the player and presentation.
      return;
    } finally {
      _shaderEpoch = null;
      _applyingRenderProfile = false;
      if (mounted && profile.requiresShader) {
        setState(() {});
        presentation.refresh();
      }
    }
  }

  Future<void> _selectRenderProfile(VideoRenderProfile profile) async {
    if (presentation.locked || _switchingQuality) return;
    final availability = _profileAvailability(profile);
    if (!availability.available) {
      if (mounted) _notify(availability.reason ?? '当前设备不支持该实验画质');
      return;
    }
    if (_renderProfile == profile) return;
    await _applyRenderProfile(
      profile,
      fallback: _lastWorkingRenderProfile,
      persist: true,
      notify: true,
    );
  }

  void _discoverVariants(Episode source, int epoch) {
    final uri = Uri.tryParse(source.url);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        !uri.path.toLowerCase().endsWith('.m3u8')) {
      return;
    }
    unawaited(
      MediaProbe.check(source, filterAds: false)
          .timeout(const Duration(seconds: 6))
          .then((checked) {
            if (!mounted || epoch != _playbackEpoch) return;
            if (checked is! CheckedEpisode ||
                checked.masterPlaylistUri == null) {
              return;
            }
            setState(() {
              _masterPlaylistUri = checked.masterPlaylistUri;
              _qualityOptions = checked.qualityOptions;
            });
            presentation.refresh();
          })
          .catchError((Object _) {
            // Variant discovery is optional when ad filtering is disabled.
          }),
    );
  }

  Future<void> _switchQuality(HlsQualityOption? option) async {
    if (presentation.locked ||
        changing ||
        _testingShader ||
        _switchingQuality ||
        !_hasMultipleQualities ||
        openedUrl == null ||
        !film.playable) {
      return;
    }
    final isSame = option == null
        ? _qualityMode == HlsQualityMode.automatic
        : _qualityMode == HlsQualityMode.fixed &&
              _selectedQuality?.key == option.key;
    if (isSame) return;

    if (findingSource || recoveryController.isActive) {
      await _cancelRecovery(restore: false);
      if (!mounted || findingSource || changing || openedUrl == null) return;
    }

    final snapshotEpoch = ++_playbackEpoch;
    final snapshotFilm = film;
    final snapshotLine = line;
    final snapshotEpisode = episode;
    final snapshotMedia = currentMedia;
    final snapshotOpenedUrl = openedUrl!;
    final snapshotServer = _playlistServer;
    final snapshotMode = _qualityMode;
    final snapshotSelected = _selectedQuality;
    final snapshotMaster = _masterPlaylistUri!;
    final snapshotHealthFailure = health.failure;
    QualitySwitchProgress? progress;
    final baseEpisode = film.lines[line].episodes[episode];
    final targetUri = option?.uri ?? snapshotMaster;

    bool stillCurrent() =>
        mounted &&
        snapshotEpoch == _playbackEpoch &&
        film.id == snapshotFilm.id &&
        line == snapshotLine &&
        episode == snapshotEpisode;

    setState(() {
      _switchingQuality = true;
      _qualityStatus = '正在切换清晰度…';
    });
    presentation.refresh();

    PlaylistServer? nextServer;
    var committed = false;
    Object? switchError;

    try {
      final candidate = await MediaProbe.check(
        Episode(baseEpisode.name, targetUri.toString(), baseEpisode.headers),
        filterAds: widget.app.filterAds,
      ).timeout(const Duration(seconds: 7));
      if (!stillCurrent()) return;

      final clean = candidate is CheckedEpisode && widget.app.filterAds
          ? candidate.playlist
          : null;
      if (clean != null) {
        try {
          nextServer = await PlaylistServer.open(clean);
        } on IOException {
          // Keep the direct variant URL if loopback server is unavailable.
        }
      }
      if (!stillCurrent()) {
        await nextServer?.close();
        nextServer = null;
        return;
      }

      progress = QualitySwitchProgress(
        targetUri: nextServer?.url ?? candidate.url,
        wasPlaying: player.state.playing,
        position: player.state.position,
        lastPosition: lastPlaybackPosition,
      );
      health.reset(progress.start);
      await player.open(
        Media(
          progress.targetUri,
          httpHeaders: candidate.headers,
          start: progress.start > Duration.zero ? progress.start : null,
        ),
        play: progress.wasPlaying,
      );
      if (!stillCurrent()) {
        await nextServer?.close();
        nextServer = null;
        return;
      }
      await player.setRate(rate);

      final deadline = DateTime.now().add(const Duration(seconds: 7));
      var confirmed = false;
      while (stillCurrent() && DateTime.now().isBefore(deadline)) {
        if (health.failure != null) break;
        final state = player.state;
        final playlist = state.playlist;
        final index = playlist.index;
        if (progress.confirmed(
          uri: index >= 0 && index < playlist.medias.length
              ? playlist.medias[index].uri
              : null,
          hasFrame: (state.width ?? 0) > 0 && state.duration > Duration.zero,
          position: state.position,
        )) {
          confirmed = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (!stillCurrent()) {
        await nextServer?.close();
        nextServer = null;
        return;
      }
      if (!confirmed) {
        throw FormatException(health.failure ?? '目标清晰度未能正常播放');
      }

      committed = true;
      setState(() {
        currentMedia = candidate;
        openedUrl = candidate.url;
        _playlistServer = nextServer;
        _qualityMode = option == null
            ? HlsQualityMode.automatic
            : HlsQualityMode.fixed;
        _selectedQuality = option;
        _qualityStatus = null;
      });
      nextServer = null;
      unawaited(snapshotServer?.close());
      if (mounted) {
        _notify(option == null ? '已切换为自动清晰度' : '已切换为 ${option.label}');
      }
    } catch (err) {
      switchError = err;
      await nextServer?.close();
      nextServer = null;
      if (stillCurrent()) {
        setState(() {
          currentMedia = snapshotMedia;
          openedUrl = snapshotOpenedUrl;
          _playlistServer = snapshotServer;
          _qualityMode = snapshotMode;
          _selectedQuality = snapshotSelected;
          _qualityStatus = null;
        });
        if (snapshotHealthFailure == null) {
          health.reset(progress?.start ?? player.state.position);
          health.pause(!(progress?.wasPlaying ?? player.state.playing));
        } else {
          health.openFailed(snapshotHealthFailure);
        }
        if (progress != null) {
          try {
            await player.open(
              Media(
                snapshotServer?.url ?? snapshotOpenedUrl,
                httpHeaders: snapshotMedia?.headers ?? baseEpisode.headers,
                start: progress.start > Duration.zero ? progress.start : null,
              ),
              play: progress.wasPlaying,
            );
            if (stillCurrent()) await player.setRate(rate);
          } catch (_) {
            // Preserve previous state even if reopen could not confirm immediately.
          }
        }
      }
    } finally {
      if (stillCurrent()) {
        setState(() {
          _switchingQuality = false;
          if (!committed && _qualityStatus != null) _qualityStatus = null;
        });
        presentation.refresh();
        if (switchError != null && mounted) {
          _notify(
            switchError is MediaAccessException
                ? '切换清晰度失败（HTTP ${switchError.statusCode}），已保留当前清晰度'
                : '切换清晰度失败，已保留当前清晰度',
          );
        }
      }
    }
  }

  Future<void> _showQualitySheet() async {
    if (presentation.locked || _switchingQuality) return;
    await showQualityPicker(
      context: context,
      options: _hasMultipleQualities ? _qualityOptions : const [],
      mode: _qualityMode,
      selected: _selectedQuality,
      fullscreen: fullscreen,
      onSelected: (option) => unawaited(_switchQuality(option)),
    );
  }

  Future<void> _showRenderProfileSheet() async {
    if (presentation.locked || _switchingQuality || _applyingRenderProfile) {
      return;
    }
    await _probeGpu();
    if (!mounted) return;
    await showRenderProfilePicker(
      context: context,
      current: _renderProfile,
      availabilityOf: _profileAvailability,
      fullscreen: fullscreen,
      onSelected: (profile) => unawaited(_selectRenderProfile(profile)),
    );
  }

  Future<void> _initializeVideo(VideoRenderProfile preferred) async {
    final configuration = await VideoOutput.configuration();
    _isEmulator = configuration.vo == 'mediacodec_embed';
    if (!mounted) return;
    video = VideoController(player, configuration: configuration);
    setState(() => _videoReady = true);
    _hasNativePlayer = VideoOutput.commandTarget(player) != null;
    if (_hasNativePlayer) {
      final initial = !preferred.requiresShader &&
              _profileAvailability(preferred).available
          ? preferred
          : VideoRenderProfile.standard;
      await _applyRenderProfile(
        initial,
        fallback: VideoRenderProfile.standard,
        persist: false,
        notify: false,
        initializing: true,
      );
    }
  }

  Future<void> _startPlayback() async {
    final preferred = widget.app.renderProfile;
    // Resolve the source while the native renderer starts. Only opening media
    // needs to wait for the renderer and its initial profile.
    _videoInitialization = _initializeVideo(preferred);
    await _load();
    if (!mounted || openedUrl == null || !_hasNativePlayer) return;
    if (!preferred.requiresShader || _isEmulator) return;
    final epoch = _playbackEpoch;
    try {
      await video.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 7),
      );
    } on TimeoutException {
      if (mounted && epoch == _playbackEpoch) {
        _notify('首帧超时，已保留标准画质');
      }
      return;
    }
    if (!mounted || epoch != _playbackEpoch) return;
    await _probeGpu();
    if (mounted &&
        epoch == _playbackEpoch &&
        _renderProfile == VideoRenderProfile.standard &&
        _profileAvailability(preferred).available) {
      await _applyRenderProfile(
        preferred,
        fallback: VideoRenderProfile.standard,
        persist: false,
        notify: false,
      );
    }
  }

  Future<void> _probeGpu() async {
    if (!Platform.isAndroid || _isEmulator) return;
    _androidGpuReady = await VideoOutput.supportsAndroidShaders(player);
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (!widget.app.allowsFilm(film)) {
        throw const FormatException('直播已移除，请选择点播影片');
      }
      final provider = widget.app.provider;
      final combined = !widget.local && provider is HybridCatalog
          ? await provider.open(film)
          : null;
      var detailed = widget.local
          ? film
          : combined?.$1 ?? await provider.detail(film);
      var watch = await widget.app.library.lastWatch(
        widget.app.sourceId,
        detailed,
      );
      final cloud = film.metadata['cloud_history'];
      if (cloud is Map) {
        final remote = SocialApi.cloudWatch(
          detailed,
          Map<String, dynamic>.from(cloud),
        );
        if (remote != null &&
            (watch == null || remote.updatedAt >= watch.updatedAt)) {
          watch = remote;
        }
      }
      final extra = combined?.$2;
      pendingSupplement = extra;
      if (extra != null &&
          watch != null &&
          watch.line >= 0 &&
          watch.line < watch.film.lines.length) {
        final old = watch.film.lines[watch.line];
        if (!detailed.lines.any(
          (l) =>
              l.metadata['code'] == old.metadata['code'] &&
              recoveryEpisode(old, watch!.episode, l) >= 0,
        )) {
          detailed = supplement(detailed, await extra);
        }
      }
      final fav = await widget.app.library.isFavorite(
        widget.app.sourceId,
        detailed,
      );
      if (!mounted) return;
      setState(() {
        film = detailed;
        favorite = fav;
        loading = false;
      });
      if (film.playable) {
        if (extra != null) {
          final initialFilmId = film.id;
          final loadProvider = widget.app.provider;
          unawaited(
            extra.then((value) {
              if (identical(pendingSupplement, extra)) pendingSupplement = null;
              if (!mounted || value == null) return;
              // Validate provider, film and playback context before writing
              // the append-only supplement back into this page or the round.
              if (!identical(widget.app.provider, loadProvider)) return;
              if (film.id != initialFilmId) return;
              if (findingSource || recoveryController.isActive) return;
              final currentFilm = film;
              final merged = supplement(currentFilm, value);
              if (!identical(merged, currentFilm)) {
                setState(() => film = merged);
                lineProbe.appendFilm(merged);
                presentation.refresh();
              }
            }),
          );
        }
        var l = resumeLineIndex(film, watch);
        var e = watch?.episode ?? 0;
        if (l < 0 || l >= film.lines.length || film.lines[l].episodes.isEmpty) {
          l = film.lines.indexWhere((v) => v.episodes.isNotEmpty);
        }
        if (watch != null &&
            watch.line >= 0 &&
            watch.line < watch.film.lines.length) {
          final previous = watch.film.lines[watch.line];
          e = recoveryEpisode(previous, watch.episode, film.lines[l]);
          if (e < 0) {
            for (var i = 0; i < film.lines.length; i++) {
              e = recoveryEpisode(previous, watch.episode, film.lines[i]);
              if (e >= 0) {
                l = i;
                break;
              }
            }
          }
          if (e < 0) {
            setState(() => recoveryStatus = '未找到上次观看的集数，请手动选集');
            return;
          }
        }
        if (e < 0 || e >= film.lines[l].episodes.length) e = 0;
        final rememberedPreferred = _preferredLine(film);
        if (rememberedPreferred != null) {
          final index = film.lines.indexWhere(
            (candidate) => identical(candidate, rememberedPreferred),
          );
          if (index >= 0 && film.lines[index].episodes.isNotEmpty) {
            final mapped = watch == null
                ? 0
                : recoveryEpisode(film.lines[l], e, rememberedPreferred);
            if (mapped >= 0) {
              l = index;
              e = mapped;
            }
          }
        }
        if (provider is HybridCatalog &&
            !widget.local &&
            watch == null &&
            rememberedPreferred == null &&
            film.lines.length > 1) {
          setState(() => changing = true);
          try {
            final best = await provider.fastest(
              film,
              playbackSources(film, l, e),
            );
            if (!mounted) return;
            if (best != null) {
              l = best.$1;
              e = best.$2;
            } else {
              changing = false;
              line = l;
              episode = e;
              await _recoverPlayback(resumeFrom: 0);
              return;
            }
          } finally {
            changing = false;
          }
        }
        await _open(
          l,
          e,
          resume: watch?.positionMs ?? 0,
          savedDuration: watch?.durationMs,
        );
      } else if (!widget.local) {
        await _recoverPlayback(resumeFrom: watch?.positionMs ?? 0);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = readableError(e);
        });
      }
    }
  }

  void _pipChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (openedUrl == null || findingSource) return;
    try {
      await widget.app.library.remember(
        widget.app.sourceId,
        film,
        line,
        episode,
        player.state.position.inMilliseconds,
        player.state.duration.inMilliseconds,
      );
    } catch (_) {}
  }

  Future<void> _markAd() async {
    if (openedUrl == null || findingSource || changing) return;
    final position = player.state.position.inMilliseconds;
    if (position <= 0) return;
    await widget.app.library.markAd(
      widget.app.sourceId,
      film,
      line,
      episode,
      position,
      player.state.duration.inMilliseconds,
    );
    if (mounted) _notify('已标记广告 · ${clock(player.state.position)}');
  }

  /// 退出播放页时留一张最后一帧，继续观看卡片用它当封面。
  /// 播放器要等抓帧返回才释放，所以只能在 dispose 里发起，不能同步关闭。
  Future<void> _captureLastFrame() async {
    if (openedUrl == null || error != null || playError != null) return;
    // 还没开始播放时屏幕上没有画面，截到的是黑屏。
    if (player.state.position <= Duration.zero) return;
    try {
      // 没有画面时截图可能一直不返回，超时后照常释放播放器。
      final bytes = await player
          .screenshot(format: 'image/jpeg')
          .timeout(const Duration(seconds: 2));
      if (bytes == null || bytes.length < 1024) return;
      // 黑帧不覆盖已有的好封面。
      if (await WatchFrames.isMostlyBlack(bytes)) return;
      await WatchFrames.save(widget.app.sourceId, film.id, bytes);
    } catch (_) {}
  }

  Future<void> _open(
    int l,
    int e, {
    int resume = 0,
    int? savedDuration,
    bool allowFallback = true,
    Episode? resolved,
    bool Function()? stillCurrent,
    bool saveCurrent = true,
  }) async {
    if ((findingSource && allowFallback) ||
        changing ||
        l < 0 ||
        l >= film.lines.length ||
        e < 0 ||
        e >= film.lines[l].episodes.length) {
      return;
    }
    final openEpoch = ++_playbackEpoch;
    final openFilm = film;
    final openProvider = widget.app.provider;
    // A new line or episode retires the previous verification round. When
    // _open is the recovery's own tryPlay path, recovery already cancelled the
    // background round and owns the session; do not disturb it.
    if (!recoveryController.isActive) {
      lineProbe.cancel();
    }
    bool active() =>
        mounted &&
        openEpoch == _playbackEpoch &&
        identical(widget.app.provider, openProvider) &&
        (stillCurrent?.call() ?? true);
    _switchingQuality = false;
    _qualityStatus = null;
    final previous = (
      line,
      episode,
      currentMedia,
      openedUrl,
      health.failure,
      _qualityOptions,
      _qualityMode,
      _selectedQuality,
      _masterPlaylistUri,
    );
    var handedToPlayer = false;
    var needsRecovery = false;
    changing = true;
    if (saveCurrent) await _save();
    if (!active()) {
      changing = false;
      return;
    }
    setState(() {
      line = l;
      episode = e;
      playError = null;
      if (allowFallback) recoveryStatus = null;
      currentMedia = null;
      _qualityOptions = const [];
      _qualityMode = HlsQualityMode.automatic;
      _selectedQuality = null;
      _masterPlaylistUri = null;
      _qualityStatus = null;
      openedUrl = null;
    });
    health.reset(Duration(milliseconds: resume));
    presentation.refresh();
    final ep = film.lines[l].episodes[e];
    try {
      final source =
          resolved ??
          (widget.local
              ? ep
              : await widget.app.provider.resolveEpisode(
                  recoveryFilmForLine(film, film.lines[l]),
                  film.lines[l],
                  ep,
                ));
      if (!active()) {
        return;
      }
      final media = await MediaProbe.prepare(
        source,
        filterAds: widget.app.filterAds,
      );
      if (!active()) return;
      final clean = media is CheckedEpisode && widget.app.filterAds
          ? media.playlist
          : null;
      PlaylistServer? nextServer;
      if (clean != null) {
        try {
          nextServer = await PlaylistServer.open(clean);
        } on IOException {
          // If loopback is unavailable, keep the original remote playback path.
        }
      }
      await _videoInitialization;
      if (!active()) {
        await nextServer?.close();
        return;
      }
      final previousServer = _playlistServer;
      _playlistServer = nextServer;
      currentMedia = media;
      openedUrl = media.url;
      if (media is CheckedEpisode && media.masterPlaylistUri != null) {
        _masterPlaylistUri = media.masterPlaylistUri;
        _qualityOptions = media.qualityOptions;
        _qualityMode = HlsQualityMode.automatic;
        _selectedQuality = null;
      } else if (!widget.app.filterAds && media is! CheckedEpisode) {
        _discoverVariants(media, openEpoch);
      }
      if (media is CheckedEpisode) {
        final sourceKey = l >= 0 && l < film.lines.length
            ? (film.lines[l].metadata['code'] ?? widget.app.sourceId).toString()
            : widget.app.sourceId;
        unawaited(widget.app.recordAdSourceVerdict(sourceKey, media.adVerdict));
      }
      var start = resume > 0 ? resume : widget.app.skipIntro * 1000;
      if (clean != null &&
          nextServer != null &&
          resume > 0 &&
          savedDuration != null &&
          (savedDuration - clean.originalMs).abs() <
              (clean.removedMs ~/ 2).clamp(0, 2000)) {
        start = clean.fromOriginal(resume);
      }
      lastPlaybackPosition = Duration(milliseconds: start);
      handedToPlayer = true;
      try {
        await player.open(
          Media(
            nextServer?.url ?? media.url,
            httpHeaders: media.headers,
            start: start > 0 ? Duration(milliseconds: start) : null,
          ),
          play: resolved == null,
        );
      } finally {
        unawaited(previousServer?.close());
      }
      if (!active()) return;
      await player.setRate(rate);
      if (!active()) return;
      await player.play();
      if (!active()) return;
      if (!recoveryController.isActive) {
        recoveryController.dismissTerminal();
      }
      _startLineProbeIfHealthy(
        targetFilm: openFilm,
        targetLine: l,
        targetEpisode: e,
        expectedEpoch: openEpoch,
        expectedProvider: openProvider,
      );
    } catch (err) {
      if (mounted && active()) {
        if (!handedToPlayer &&
            previous.$4 != null &&
            l != previous.$1 &&
            !recoveryController.isActive &&
            !findingSource) {
          setState(() {
            line = previous.$1;
            episode = previous.$2;
            currentMedia = previous.$3;
            openedUrl = previous.$4;
            _qualityOptions = previous.$6;
            _qualityMode = previous.$7;
            _selectedQuality = previous.$8;
            _masterPlaylistUri = previous.$9;
          });
          if (previous.$5 == null) {
            health.reset(player.state.position);
            health.pause(!player.state.playing);
          } else {
            health.openFailed(previous.$5!);
          }
          _notify(
            err is MediaAccessException && err.regionRestricted
                ? '此线路限制当前地区，已保留原线路'
                : '切换失败，已保留原线路',
          );
          // Only resume the verification round when the restored original
          // player is still healthy and actually playing; the guard also
          // checks provider, playback epoch and the restored candidate
          // identity. Failed switches without a healthy player stay stopped
          // (recovery takes over when allowed).
          _startLineProbeIfHealthy(
            targetFilm: openFilm,
            targetLine: previous.$1,
            targetEpisode: previous.$2,
            expectedEpoch: openEpoch,
            expectedProvider: openProvider,
          );
        } else {
          health.openFailed(readableError(err));
          needsRecovery = allowFallback;
        }
      }
    } finally {
      changing = false;
      if (mounted) {
        setState(() {});
        presentation.refresh();
      }
    }
    if (allowFallback &&
        active() &&
        (needsRecovery || health.failure != null)) {
      await _recoverPlayback(resumeFrom: resume);
    }
  }

  (Film, int)? _choiceKey;
  List<PlaybackSelection> _choices = [];
  List<PlaybackSelection> get choices {
    if (_choiceKey != (film, line)) {
      _choiceKey = (film, line);
      _choices = episodeChoices(film, line);
    }
    return _choices;
  }

  PlaybackSelection? get nextChoice {
    if (!film.playable) return null;
    final current = choices.indexWhere((v) => v.$1 == line && v.$2 == episode);
    return current >= 0 && current + 1 < choices.length
        ? choices[current + 1]
        : null;
  }

  Future<void> _next() async {
    if (recoveryController.isActive) {
      await _cancelRecovery();
      if (!mounted) return;
    }
    if (findingSource) return;
    final next = nextChoice;
    if (next != null) await _open(next.$1, next.$2);
  }

  Future<void> _speed() async {
    if (changing ||
        findingSource ||
        _switchingQuality ||
        widget.local ||
        !film.playable) {
      return;
    }
    final before = film;
    final provider = widget.app.provider;
    final ctx = _PickerContext(
      film: before,
      line: line,
      episode: episode,
      epoch: _playbackEpoch,
      provider: provider,
    );
    final routes = <String, PlaybackSelection>{};
    for (final item in playbackSources(
      before,
      line,
      episode,
      allowLine: lineProbe.allowLine,
    )) {
      final name = before.lines[item.$1].name;
      routes['${item.$1 + 1} · $name'] = item;
    }
    final name = await showSpeedTest(
      context,
      title: '线路测速',
      media: true,
      tasks: {
        for (final entry in routes.entries)
          entry.key: () async {
            final item = entry.value;
            final source = before.lines[item.$1];
            final media = await provider.resolveEpisode(
              recoveryFilmForLine(before, source),
              source,
              source.episodes[item.$2],
            );
            return MediaProbe.megabits(media, filterAds: widget.app.filterAds);
          },
      },
    );
    final item = routes[name];
    if (!mounted ||
        item == null ||
        findingSource ||
        changing ||
        !identical(provider, widget.app.provider) ||
        !_samePlaybackContext(ctx)) {
      return;
    }
    final latest = _playbackPickerSnapshot();
    // Map the selected speed-test route by stable line/media identity onto the
    // latest snapshot, then re-check TTL/allowLine, context and matched episode.
    final canonical = resolvePlaybackSelection(
      latest: latest,
      fromFilm: before,
      selection: item,
      allowLine: lineProbe.allowLine,
    );
    if (canonical == null ||
        !canonical.$3 ||
        canonical.$1 == line ||
        !_selectionAllowed(ctx, canonical, latest, latest.film)) {
      return;
    }
    await _open(
      canonical.$1,
      canonical.$2,
      resume: player.state.position > Duration.zero
          ? player.state.position.inMilliseconds
          : lastPlaybackPosition.inMilliseconds,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.app.removeListener(_appChangedForRecovery);
    lineProbe.removeListener(_lineProbeChanged);
    lineProbe.cancel();
    lineProbe.dispose();
    _uiRecoveryAttemptId = null;
    _recoveryOrigin = null;
    _recoveryProvider = null;
    recoveryController.cancel();
    NativeBridge.pictureInPicture.removeListener(_pipChanged);
    saveTimer?.cancel();
    sleepTimer?.cancel();
    healthTimer?.cancel();
    recoveryNoticeTimer?.cancel();
    _windowsSizeSyncer.dispose();
    _save();
    for (final s in subscriptions) {
      s.cancel();
    }
    unawaited(
      _captureLastFrame().whenComplete(
        () => VideoOutput.disposePlayer(
          player,
          controller: _videoReady ? video : null,
        ),
      ),
    );
    unawaited(_playlistServer?.close());
    health.dispose();
    recoveryController.dispose();
    presentation.dispose();
    NativeBridge.invoke<void>('brightnessReset').catchError((Object _) {});
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _full() async {
    if (presentation.locked || fullscreen) return;
    final closed = Completer<void>();
    _fullscreenClosed = closed;
    setState(() => fullscreen = true);
    try {
      if (Platform.isWindows) {
        await NativeBridge.invoke<void>('fullscreen', {'value': true});
      }
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => AnimatedBuilder(
            animation: presentation,
            builder: (_, _) => PopScope(
              canPop: !presentation.locked,
              child: Scaffold(
                backgroundColor: Colors.black,
                body: SafeArea(child: _videoView()),
              ),
            ),
          ),
        ),
      );
    } finally {
      try {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        if (Platform.isWindows) {
          await NativeBridge.invoke<void>('fullscreen', {'value': false});
        }
      } finally {
        if (mounted) setState(() => fullscreen = false);
        closed.complete();
      }
    }
  }

  Completer<void>? _fullscreenClosed;

  Future<void> _choosePlayback({bool chooseSource = false}) async {
    if (presentation.locked || changing || !film.playable) {
      return;
    }
    if (recoveryController.isActive) {
      await _cancelRecovery();
      if (!mounted) return;
    }
    final ctx = _PickerContext(
      film: film,
      line: line,
      episode: episode,
      epoch: _playbackEpoch,
      provider: widget.app.provider,
    );
    Film? lastSnapshotFilm;
    final selected = await showPlaybackPicker(
      context: context,
      film: film,
      line: line,
      episode: episode,
      fullscreen: fullscreen,
      chooseSource: chooseSource,
      allowLine: lineProbe.allowLine,
      updates: lineProbe,
      statusText: lineProbe.statusText,
      onRetry: _canRetryLineProbe ? lineProbe.retry : null,
      readSnapshot: () {
        final snapshot = _playbackPickerSnapshot();
        lastSnapshotFilm = snapshot.film;
        return snapshot;
      },
      validateSelection: (selection, snapshot) =>
          _selectionAllowed(ctx, selection, snapshot, snapshot.film),
    );
    if (selected == null || !mounted) return;
    // Re-map by stable candidate identity through the latest snapshot and
    // re-check context, TTL eligibility and matched episode after the route
    // returns. Any supplemental film replacement must remain append-only.
    final latest = _playbackPickerSnapshot();
    final canonical = resolvePlaybackSelection(
      latest: latest,
      fromFilm: lastSnapshotFilm ?? ctx.film,
      selection: selected,
      allowLine: lineProbe.allowLine,
    );
    if (canonical == null) return;
    if (!_selectionAllowed(ctx, canonical, latest, latest.film)) return;
    if (canonical.$3) {
      if (canonical.$1 == line) return;
      await _open(
        canonical.$1,
        canonical.$2,
        resume: player.state.position > Duration.zero
            ? player.state.position.inMilliseconds
            : lastPlaybackPosition.inMilliseconds,
      );
    } else {
      await _open(canonical.$1, canonical.$2);
    }
  }

  PlaybackPickerSnapshot _playbackPickerSnapshot() => PlaybackPickerSnapshot(
    film: film,
    line: line,
    episode: episode,
    statusText: lineProbe.statusText,
    onRetry: _canRetryLineProbe ? lineProbe.retry : null,
  );

  bool _samePlaybackContext(_PickerContext ctx) {
    if (!mounted) return false;
    if (ctx.epoch != _playbackEpoch) return false;
    if (!identical(widget.app.provider, ctx.provider)) return false;
    if (film.id != ctx.film.id || line != ctx.line || episode != ctx.episode) {
      return false;
    }
    if (film.lines.length < ctx.film.lines.length) return false;
    for (var i = 0; i < ctx.film.lines.length; i++) {
      final a = ctx.film.lines[i];
      final b = film.lines[i];
      if (playbackLineKey(a) != playbackLineKey(b) ||
          a.name != b.name ||
          a.episodes.length != b.episodes.length) {
        return false;
      }
      for (var j = 0; j < a.episodes.length; j++) {
        final oldMedia = a.episodes[j];
        final newMedia = b.episodes[j];
        if (oldMedia.name != newMedia.name ||
            oldMedia.url != newMedia.url ||
            !mapEquals(oldMedia.headers, newMedia.headers)) {
          return false;
        }
      }
    }
    return true;
  }

  bool _selectionAllowed(
    _PickerContext ctx,
    PlaybackSelection selection,
    PlaybackPickerSnapshot snapshot,
    Film fromFilm,
  ) {
    if (!mounted) return false;
    if (ctx.epoch != _playbackEpoch) return false;
    if (!identical(widget.app.provider, ctx.provider)) return false;
    if (findingSource ||
        recoveryController.isActive ||
        _uiRecoveryAttemptId != null) {
      return false;
    }
    if (!_samePlaybackContext(ctx)) return false;
    if (!identical(snapshot.film, film) ||
        snapshot.line != line ||
        snapshot.episode != episode ||
        snapshot.film.id != ctx.film.id) {
      return false;
    }
    final latest = _playbackPickerSnapshot();
    // The selection must still resolve to the exact same canonical row in the
    // latest snapshot by stable line metadata and episode media identity.
    final canonical = resolvePlaybackSelection(
      latest: latest,
      fromFilm: fromFilm,
      selection: selection,
      allowLine: lineProbe.allowLine,
    );
    if (canonical != selection) return false;
    final lineIndex = selection.$1;
    final episodeIndex = selection.$2;
    if (lineIndex < 0 || lineIndex >= film.lines.length) return false;
    final candidateLine = film.lines[lineIndex];
    if (episodeIndex < 0 || episodeIndex >= candidateLine.episodes.length) {
      return false;
    }
    if (!selection.$3) {
      return episodeChoices(film, line).any(
        (choice) =>
            choice.$1 == lineIndex &&
            choice.$2 == episodeIndex &&
            !choice.$3,
      );
    }
    if (lineIndex < ctx.film.lines.length) {
      final originLine = ctx.film.lines[lineIndex];
      if (playbackLineKey(originLine) != playbackLineKey(candidateLine) ||
          originLine.name != candidateLine.name ||
          !mapEquals(originLine.metadata, candidateLine.metadata)) {
        return false;
      }
      if (lineIndex != line) {
        final originMatched = recoveryEpisode(
          ctx.film.lines[ctx.line],
          ctx.episode,
          originLine,
        );
        if (originMatched != episodeIndex ||
            episodeIndex >= originLine.episodes.length) {
          return false;
        }
        final oldMedia = originLine.episodes[episodeIndex];
        final newMedia = candidateLine.episodes[episodeIndex];
        if (oldMedia.name != newMedia.name ||
            oldMedia.url != newMedia.url ||
            !mapEquals(oldMedia.headers, newMedia.headers)) {
          return false;
        }
      } else if (episodeIndex != episode) {
        return false;
      }
    }
    // resolvePlaybackSelection already enforced allowLine/TTL, current-episode
    // matching and deduplicated playbackSources alignment.
    return playbackSources(
      film,
      line,
      episode,
      allowLine: lineProbe.allowLine,
    ).any((item) => item.$1 == lineIndex && item.$2 == episodeIndex);
  }

  Future<void> _preferCurrentLine() async {
    if (!film.playable) return;
    await _recoveryMemory.preferLine(
      widget.app.sourceId,
      film.id,
      playbackLineKey(film.lines[line]),
    );
    if (!mounted) return;
    setState(() {});
    presentation.refresh();
    _notify('已设为本片优先线路');
  }

  void _collapseRecoverySummary() {
    if (!mounted) return;
    setState(() => _recoverySummaryCompact = true);
    presentation.refresh();
  }

  Widget? _recoveryPanel({required bool fullscreen}) {
    final snapshot = recoveryController.snapshot;
    if (snapshot.phase == RecoveryPhase.idle) return null;
    if (snapshot.phase == RecoveryPhase.succeeded && _recoverySummaryCompact) {
      return PlaybackRecoverySummary(
        fullscreen: fullscreen,
        lineName: snapshot.selectedLineName ?? '当前线路',
        onPressed: () {
          if (!mounted) return;
          setState(() => _recoverySummaryCompact = false);
          presentation.refresh();
        },
      );
    }
    return PlaybackRecoveryPanel(
      snapshot: snapshot,
      fullscreen: fullscreen,
      preferredLine: _isPreferredLine(film, line),
      onCancel: () => unawaited(_cancelRecovery()),
      onRetry: () => unawaited(_retry()),
      onContinueSearch: widget.local
          ? null
          : () => unawaited(_recoverPlayback(manual: true)),
      // A failed recovery still needs a manual way back to any existing line,
      // even if the automatic alternative list is empty.
      onChooseLine: film.lines.isNotEmpty
          ? () => unawaited(_choosePlayback(chooseSource: true))
          : null,
      onChooseEpisode: () => unawaited(_choosePlayback()),
      onPreferLine: snapshot.selectedLineName == null
          ? null
          : () => unawaited(_preferCurrentLine()),
      onDismiss: _collapseRecoverySummary,
    );
  }

  Widget _videoView() => AnimatedBuilder(
    animation: Listenable.merge([
      presentation,
      health,
      widget.app,
      recoveryController,
    ]),
    builder: (context, _) => Stack(
      fit: StackFit.expand,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (!_videoReady) return const SizedBox.shrink();
            if (Platform.isWindows && _hasNativePlayer) {
              final dpr = MediaQuery.devicePixelRatioOf(context);
              _lastViewportLogicalSize = Size(
                constraints.maxWidth,
                constraints.maxHeight,
              );
              _lastViewportDpr = dpr;
              final videoW = _videoDisplayWidth ?? player.state.width;
              final videoH = _videoDisplayHeight ?? player.state.height;
              if (videoW != null && videoH != null && videoW > 0 && videoH > 0) {
                final target = computeWindowsRenderTargetSize(
                  logicalWidth: constraints.maxWidth,
                  logicalHeight: constraints.maxHeight,
                  devicePixelRatio: dpr,
                  videoWidth: videoW,
                  videoHeight: videoH,
                  cover: presentation.fit.fit == BoxFit.cover,
                );
                _windowsSizeSyncer.schedule(target);
              }
            }
            return RepaintBoundary(
              key: const ValueKey('video-render-boundary'),
              child: Video(
                controller: video,
                controls: NoVideoControls,
                fit: presentation.fit.fit,
                aspectRatio: presentation.fit.aspectRatio,
                filterQuality: switch (_renderProfile) {
                  VideoRenderProfile.standard => FilterQuality.low,
                  VideoRenderProfile.highQuality => FilterQuality.high,
                  VideoRenderProfile.sharpenEnhanced ||
                  VideoRenderProfile.fsrUpscale => FilterQuality.medium,
                },
                pauseUponEnteringBackgroundMode:
                    !NativeBridge.pictureInPicture.value,
              ),
            );
          },
        ),
        if (changing && openedUrl == null)
          const Center(
            child: IgnorePointer(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          ),
        if (_videoReady && !NativeBridge.pictureInPicture.value)
          PlayerControls(
            player: player,
            presentation: presentation,
            title: film.playable
                ? '${film.title} · ${film.lines[line].episodes[episode].name}'
                : film.title,
            fullscreen: fullscreen,
            onFullscreen: () {
              if (fullscreen) {
                Navigator.of(this.context).pop();
              } else {
                _full();
              }
            },
            onChoose: _choosePlayback,
            onChooseSource: _hasAlternatives
                ? () => _choosePlayback(chooseSource: true)
                : null,
            onChooseQuality: _hasMultipleQualities ? _showQualitySheet : null,
            qualityLabel: _currentQualityLabel,
            onChooseRenderProfile: _showRenderProfileSheet,
            renderProfileLabel: _renderProfile.shortLabel,
            switchingQuality: _switchingQuality || _testingShader,
            onPictureInPicture: _pictureInPicture,
            onSleep: _sleep,
            sleepActive: sleepTimer?.isActive ?? false,
            onCast: _cast,
            onSkipSegments: _skipSegments,
            onMarkAd: _markAd,
            onNext: nextChoice != null ? _next : null,
            onSeek: _seek,
            onPlaying: (value) {
              health.pause(!value);
              if (!value && recoveryController.isActive) {
                unawaited(_cancelRecovery(restore: false));
              }
            },
          ),
        if (fullscreen &&
            !presentation.locked &&
            recoveryController.snapshot.phase != RecoveryPhase.idle)
          Positioned(
            left: 16,
            right: 16,
            top: 64,
            bottom: 96,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SingleChildScrollView(
                  child: _recoveryPanel(fullscreen: true),
                ),
              ),
            ),
          ),
      ],
    ),
  );
  Future<void> _skipSegments() async {
    final intro = TextEditingController(text: '${widget.app.skipIntro}');
    final outro = TextEditingController(text: '${widget.app.skipOutro}');
    final values = await showSettledDialog<(int, int)>(
      context: context,
      builder: (_) => SkipSegmentsDialog(
        fullscreen: fullscreen,
        intro: intro,
        outro: outro,
      ),
    );
    intro.dispose();
    outro.dispose();
    if (values != null) {
      await widget.app.settings(intro: values.$1, outro: values.$2);
    }
  }

  Future<void> _pictureInPicture() async {
    try {
      if (Platform.isWindows && fullscreen) {
        final closed = _fullscreenClosed?.future;
        Navigator.of(context).pop();
        if (closed != null) await closed;
        if (!mounted) return;
      }
      await NativeBridge.pip();
    } catch (error) {
      if (mounted) _notify(readableError(error));
    }
  }

  Future<void> _cast() async {
    if (openedUrl == null) return;
    if (!openedUrl!.startsWith('http')) {
      _notify('当前为本地文件，请使用电视支持的共享方式播放');
      return;
    }
    final dlna = DlnaClient();
    if (!mounted) return;
    await showQySheet<void>(
      fullscreen: fullscreen,
      context: context,
      builder: (context) => _CastSheet(
        client: dlna,
        url: openedUrl!,
        title: film.title,
        headers: currentMedia?.headers ?? const {},
        start: player.state.position,
        onStarted: () async {
          health.pause(true);
          await player.pause();
        },
      ),
    );
    dlna.dispose();
  }

  Future<void> _download() async {
    if (!film.playable) return;
    try {
      final original = film.lines[line].episodes[episode];
      final ep = widget.local
          ? original
          : await widget.app.provider.resolveEpisode(
              recoveryFilmForLine(film, film.lines[line]),
              film.lines[line],
              original,
            );
      final prepared =
          !widget.app.filterAds &&
              Uri.tryParse(ep.url)?.path.toLowerCase().endsWith('.m3u8') == true
          ? await MediaProbe.check(ep, filterAds: false)
          : await MediaProbe.prepare(ep, filterAds: widget.app.filterAds);
      await NativeBridge.download(
        '${film.title} · ${ep.name}',
        ep.url,
        ep.headers,
        playlist: widget.app.filterAds && prepared is CheckedEpisode
            ? prepared.playlist?.text
            : null,
        hlsPlan: prepared is CheckedEpisode && prepared.downloadPlan != null
            ? jsonEncode(prepared.downloadPlan!.toJson())
            : null,
      );
      if (mounted) _notify('已加入缓存，可在“片库 → 缓存”查看进度');
    } catch (e) {
      if (mounted) _notify(readableError(e));
    }
  }

  Future<void> _sleep() async {
    final minutes = await showQySheet<int>(
      fullscreen: fullscreen,
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _sheetHeader(context, '定时停止播放'),
            ...[0, 15, 30, 45, 60, 90].map(
              (n) => QySheetContainer.option(
                context,
                title: Text(n == 0 ? '关闭定时' : '$n 分钟后停止'),
                onTap: () => Navigator.pop(context, n),
              ),
            ),
          ],
        ),
      ),
    );
    if (minutes == null || !mounted) return;
    sleepTimer?.cancel();
    if (minutes > 0) {
      sleepTimer = Timer(Duration(minutes: minutes), () {
        presentation.refresh();
        health.pause(true);
        player.pause();
      });
    }
    presentation.refresh();
    _notify(minutes == 0 ? '已关闭定时' : '将在 $minutes 分钟后停止播放');
  }

  Future<void> _brightness() async {
    try {
      final levels = await NativeBridge.invoke<Map>('mediaLevels');
      if (levels?['brightness'] is num) {
        brightness = (levels!['brightness'] as num).toDouble().clamp(.05, 1);
      }
    } catch (_) {}
    if (!mounted) return;
    await showQySheet<void>(
      fullscreen: fullscreen,
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sheetHeader(context, '屏幕亮度'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: QySliderTheme(
                    child: Slider(
                      value: brightness,
                      min: 0.05,
                      max: 1,
                      onChanged: (v) {
                        setLocal(() => brightness = v);
                        NativeBridge.invoke<void>('brightness', {'value': v});
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: presentation,
    builder: (context, _) =>
        PopScope(canPop: !presentation.locked, child: _buildPage(context)),
  );

  Widget _buildPage(BuildContext context) {
    if (NativeBridge.pictureInPicture.value) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _videoView(),
            if (Platform.isWindows)
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filledTonal(
                  tooltip: '退出小窗',
                  onPressed: () async {
                    await NativeBridge.invoke<void>('pipExit');
                    NativeBridge.pictureInPicture.value = false;
                  },
                  icon: const Icon(Icons.open_in_full),
                ),
              ),
          ],
        ),
      );
    }
    final canPlay = film.playable;
    final lineName = canPlay
        ? film.lines[line].name.replaceFirst(RegExp(r'^大师兄 · '), '')
        : '';
    final eps = canPlay ? choices : <PlaybackSelection>[];
    final indices = List.generate(eps.length, (i) => i);
    if (reversed) indices.setAll(0, indices.reversed.toList());

    final t = QyTokens.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 1000;
        final badge = ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: wide ? 230 : bounds.maxWidth * .46,
          ),
          child: QyBadge(
            _hasMultipleQualities
                ? '$_currentQualityLabel · ${_renderProfile.shortLabel} ›'
                : '画质 · ${_renderProfile.shortLabel} ›',
            tone: QyTone.brand,
            onTap: _switchingQuality || _testingShader
                ? null
                : _hasMultipleQualities
                ? _showQualitySheet
                : _showRenderProfileSheet,
          ),
        );
        final header = AppBar(
          backgroundColor: t.card,
          toolbarHeight: 48,
          titleSpacing: 0,
          title: wide
              ? Text(
                  canPlay
                      ? '${film.title} · ${film.lines[line].episodes[episode].name}'
                      : film.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: t.foreground,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                )
              : null,
          actions: [
            if (wide && canPlay) badge,
            IconButton(
              tooltip: '收藏',
              onPressed: () async {
                await widget.app.library.toggleFavorite(
                  widget.app.sourceId,
                  film,
                );
                if (mounted) setState(() => favorite = !favorite);
              },
              icon: Icon(
                favorite ? Icons.favorite : Icons.favorite_border,
                color: favorite ? Theme.of(context).colorScheme.primary : null,
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '播放设置',
              onSelected: (v) {
                if (v == 'quality') {
                  _showQualitySheet();
                } else if (v == 'renderProfile') {
                  _showRenderProfileSheet();
                } else if (v == 'sleep') {
                  _sleep();
                } else {
                  _brightness();
                }
              },
              itemBuilder: (_) => [
                ...qualityMenuItems(
                  multiple: _hasMultipleQualities,
                  switching: _switchingQuality || _testingShader,
                  qualityLabel: _currentQualityLabel,
                  profileLabel: _renderProfile.label,
                ),
                const PopupMenuItem(value: 'sleep', child: Text('定时停止')),
                if (!Platform.isWindows)
                  const PopupMenuItem(value: 'brightness', child: Text('屏幕亮度')),
              ],
            ),
          ],
        );
        final video = ColoredBox(
          color: Colors.black,
          child: !canPlay
              ? const Center(
                  child: Text(
                    '该影片暂无播放线路',
                    style: TextStyle(color: Colors.white70),
                  ),
                )
              : fullscreen
              ? const SizedBox.shrink()
              : _videoView(),
        );
        final metadata = Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final value in {
              film.year,
              film.area,
              film.genre,
              film.remarks,
              if (eps.length > 1) '${eps.length}集',
            })
              if (value.trim().isNotEmpty) QyBadge(value),
          ],
        );
        final content = ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
          children: [
            if (!wide) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      film.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: t.foreground,
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (canPlay) badge,
                ],
              ),
              const SizedBox(height: 6),
              metadata,
            ],
            if (_clean case final clean?)
              _Notice(
                text:
                    '已过滤 ${clean.cuts.length} 段疑似广告，约 ${(clean.removedMs / 1000).round()} 秒',
              ),
            if (_clean == null && _adVerdict == AdFilterVerdict.noAds)
              const _Notice(text: '当前片源未发现可识别的插播广告'),
            if (_clean == null && _adVerdict == AdFilterVerdict.uncertain)
              const _Notice(tone: QyTone.warn, text: '当前片源无法确认广告，已保守保留原始播放'),
            if (!fullscreen)
              ListenableBuilder(
                listenable: recoveryController,
                builder: (context, _) {
                  final panel = _recoveryPanel(fullscreen: false);
                  if (panel == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: panel,
                  );
                },
              ),
            if (_qualityStatus != null)
              _Notice(
                tone: QyTone.brand,
                key: const ValueKey('quality-switch-status'),
                text: _qualityStatus!,
              ),
            if (recoveryStatus != null)
              _Notice(
                tone: QyTone.brand,
                key: const ValueKey('source-recovery-status'),
                text: recoveryStatus!,
              ),
            if (playError != null &&
                !findingSource &&
                recoveryController.snapshot.phase == RecoveryPhase.idle)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: QyAlert(
                  tone: QyTone.destructive,
                  icon: Icons.error_outline,
                  actions: [
                    TextButton(onPressed: _retry, child: const Text('重新连接并续播')),
                    if (!widget.local)
                      TextButton(
                        onPressed: changing
                            ? null
                            : () => _recoverPlayback(manual: true),
                        child: const Text('自动搜索同片资源'),
                      ),
                  ],
                  child: Text(
                    playError!.startsWith('媒体') || playError!.startsWith('当前版本')
                        ? playError!
                        : '视频暂时无法继续播放，请重试续播或切换线路。',
                  ),
                ),
              ),
            if (wide)
              Padding(padding: const EdgeInsets.only(top: 10), child: metadata),
            if (canPlay) ...[
              const SizedBox(height: 14),
              GridView.count(
                shrinkWrap: true,
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                crossAxisCount: wide ? 3 : 5,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                mainAxisExtent: 62,
                children: [
                  if (!wide)
                    _Tool(
                      icon: Icons.fullscreen_rounded,
                      label: '全屏',
                      onTap: _full,
                    ),
                  _Tool(
                    icon: Icons.picture_in_picture_alt_rounded,
                    label: '小窗',
                    onTap: _pictureInPicture,
                  ),
                  _Tool(icon: Icons.cast_rounded, label: '投屏', onTap: _cast),
                  _Tool(
                    icon: Icons.download_rounded,
                    label: '缓存',
                    onTap: _download,
                  ),
                  if (wide) ...[
                    _Tool(
                      icon: sleepTimer?.isActive == true
                          ? Icons.bedtime
                          : Icons.bedtime_outlined,
                      label: '定时',
                      onTap: _sleep,
                    ),
                    _Tool(
                      icon: Icons.skip_next_outlined,
                      label: '片头尾',
                      onTap: _skipSegments,
                    ),
                    Tooltip(
                      message: '线路测速',
                      child: _Tool(
                        icon: Icons.speed_rounded,
                        label: '测速',
                        onTap:
                            widget.local ||
                                changing ||
                                findingSource ||
                                _switchingQuality
                            ? null
                            : _speed,
                      ),
                    ),
                  ] else
                    PopupMenuButton<double>(
                      tooltip: '播放速度',
                      initialValue: rate,
                      onSelected: (v) {
                        presentation.speed(v);
                        player.setRate(v);
                      },
                      itemBuilder: (_) => playbackRates
                          .map(
                            (v) => PopupMenuItem(value: v, child: Text('$v×')),
                          )
                          .toList(),

                      child: Container(
                        decoration: BoxDecoration(
                          color: rate == 1 ? t.muted : t.brandSoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.speed_rounded, size: 20),
                            const SizedBox(height: 3),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '$rate×',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              QyTabs(
                labels: ['选集', wide ? '剧情与演职员' : '简介与演职员'],
                index: tab,
                onChanged: (i) => setState(() => tab = i),
              ),
              const SizedBox(height: 10),
            ],
            if (canPlay && tab == 0) ...[
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _hasAlternatives
                          ? QyButton(
                              variant: QyVariant.secondary,
                              key: const ValueKey('current-source'),
                              onPressed:
                                  findingSource || changing || _switchingQuality
                                  ? null
                                  : () => _choosePlayback(chooseSource: true),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      lineName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const Icon(Icons.expand_more, size: 18),
                                ],
                              ),
                            )
                          : Text(
                              lineName,
                              key: const ValueKey('current-source'),
                              style: Theme.of(context).textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                    ),
                  ),
                  if (!wide && !widget.local)
                    IconButton(
                      tooltip: '线路测速',
                      onPressed: changing || findingSource || _switchingQuality
                          ? null
                          : _speed,
                      icon: const Icon(Icons.speed_rounded, size: 20),
                    ),
                  TextButton.icon(
                    onPressed: () => setState(() => reversed = !reversed),
                    icon: const Icon(Icons.sort_rounded, size: 18),
                    label: Text(reversed ? '倒序' : '正序'),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              Theme(
                data: panelTheme(Theme.of(context)),
                child: GridView.builder(
                  shrinkWrap: true,
                  primary: false,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: wide ? 4 : 5,
                    mainAxisExtent: 46,
                    crossAxisSpacing: 6,
                    mainAxisSpacing: 6,
                  ),
                  itemCount: indices.length,
                  itemBuilder: (context, index) {
                    final i = indices[index];
                    return ChoiceChip(
                      padding: EdgeInsets.zero,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                      label: SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '${film.lines[eps[i].$1].episodes[eps[i].$2].name}${eps[i].$1 == line ? "" : " · 补"}',
                          ),
                        ),
                      ),
                      selected: eps[i].$1 == line && eps[i].$2 == episode,
                      onSelected: (_) => _open(eps[i].$1, eps[i].$2),
                    );
                  },
                ),
              ),
            ] else ...[
              QyCard(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (film.description.isEmpty &&
                          film.actors.isEmpty &&
                          film.director.isEmpty)
                        Text(
                          '暂无简介与演职员信息',
                          style: TextStyle(color: t.mutedForeground),
                        ),
                      if (film.description.isNotEmpty) ...[
                        Text(
                          '剧情简介',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        _Synopsis(film.description),
                      ],
                      if (film.actors.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _Fact('主演', film.actors),
                      ],
                      if (film.director.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        _Fact('导演', film.director),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
        return Scaffold(
          backgroundColor: t.background,
          appBar: wide ? null : header,
          body: loading || !_videoReady || error != null
              ? SafeArea(
                  top: wide,
                  bottom: wide,
                  left: wide,
                  right: wide,
                  child: Column(
                    children: [
                      if (wide) SizedBox(height: 48, child: header),
                      Expanded(
                        child: loading || !_videoReady
                            ? const Center(child: CircularProgressIndicator())
                            : EmptyView(
                                title: '暂时无法加载',
                                description: error!,
                                action: FilledButton(
                                  onPressed: () {
                                    setState(() {
                                      loading = true;
                                      error = null;
                                    });
                                    _load();
                                  },
                                  child: const Text('重试'),
                                ),
                              ),
                      ),
                    ],
                  ),
                )
              : wide
              ? SafeArea(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(height: 48, child: header),
                            Expanded(child: video),
                            if (Platform.isWindows)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'Space 播放 / 暂停     ← → 快进退     ↑ ↓ 音量     M 静音     F 全屏',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: t.mutedForeground,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      _notices.sidebar(content),
                    ],
                  ),
                )
              : SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        height: (bounds.maxWidth * 9 / 16).clamp(
                          0.0,
                          bounds.maxHeight * .52,
                        ),
                        child: video,
                      ),
                      Expanded(child: content),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.text, this.tone = QyTone.ok});
  final String text;
  final QyTone tone;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: QyAlert(
      icon: tone == QyTone.ok ? Icons.verified_outlined : Icons.info_outline,
      tone: tone,
      child: Text(text),
    ),
  );
}

class _Tool extends StatelessWidget {
  const _Tool({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => QyButton(
    variant: QyVariant.secondary,
    onPressed: onTap,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 20),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
      ],
    ),
  );
}

class _Synopsis extends StatefulWidget {
  final String text;
  const _Synopsis(this.text);
  @override
  State<_Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<_Synopsis> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        widget.text,
        maxLines: expanded ? null : 3,
        overflow: expanded ? null : TextOverflow.ellipsis,
        style: const TextStyle(height: 1.7),
      ),
      if (widget.text.length > 60)
        TextButton(
          style: TextButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            backgroundColor: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: .06),
          ),
          onPressed: () => setState(() => expanded = !expanded),
          child: Text(expanded ? '收起' : '展开'),
        ),
    ],
  );
}

class _Fact extends StatelessWidget {
  final String label, value;
  const _Fact(this.label, this.value);
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '$label：',
        style: TextStyle(
          fontSize: 13,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      Expanded(
        child: Text(
          value,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13),
        ),
      ),
    ],
  );
}

class _CastSheet extends StatefulWidget {
  final DlnaClient client;
  final String url, title;
  final Map<String, String> headers;
  final Duration start;
  final Future<void> Function() onStarted;
  const _CastSheet({
    required this.client,
    required this.url,
    required this.title,
    this.headers = const {},
    required this.start,
    required this.onStarted,
  });
  @override
  State<_CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends State<_CastSheet> {
  late Future<List<CastDevice>> future;
  CastDevice? selected;
  String status = '';
  bool busy = false;
  bool polling = false;
  Timer? pollTimer;
  Duration position = Duration.zero, duration = Duration.zero;
  @override
  void initState() {
    super.initState();
    future = widget.client.discover();
    pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => refresh());
  }

  @override
  void dispose() {
    pollTimer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final device = selected;
    if (device == null || polling || busy) return;
    polling = true;
    try {
      final info = await widget.client.position(device);
      final transport = await widget.client.transport(device);
      if (!mounted || selected != device) return;
      setState(() {
        position = DlnaClient.parseTime(info['RelTime']);
        duration = DlnaClient.parseTime(info['TrackDuration']);
        status = switch (transport['CurrentTransportState']) {
          'PLAYING' => '电视正在播放',
          'PAUSED_PLAYBACK' => '电视已暂停',
          'STOPPED' => '电视已停止',
          'TRANSITIONING' => '电视正在加载',
          _ => '已连接电视',
        };
      });
    } catch (e) {
      if (mounted) setState(() => status = '无法读取电视状态：${readableError(e)}');
    } finally {
      polling = false;
    }
  }

  Future<bool> run(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      if (mounted) setState(() => status = '操作已发送');
      return true;
    } catch (e) {
      if (mounted) setState(() => status = readableError(e));
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sheetHeader(context, '投屏到电视'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Text('手机与电视需要连接同一 Wi-Fi，电视端开启 DLNA。'),
          ),
          const SizedBox(height: 16),
          FutureBuilder<List<CastDevice>>(
            future: future,
            builder: (context, s) {
              if (s.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (s.hasError) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(readableError(s.error!)),
                );
              }
              final devices = s.data ?? [];
              if (devices.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24),
                  child: Text('未发现设备。请确认网络和电视设置后重试。'),
                );
              }
              return ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView(
                  shrinkWrap: true,
                  children: devices
                      .map(
                        (d) => QySheetContainer.option(
                          context,
                          leading: const Icon(Icons.tv_rounded),
                          title: Text(d.name),
                          selected: selected == d,
                          onTap: busy
                              ? null
                              : () {
                                  setState(() => selected = d);
                                  run(
                                    () => widget.client.play(
                                      d,
                                      widget.url,
                                      widget.title,
                                      start: widget.start,
                                      headers: widget.headers,
                                    ),
                                  ).then((success) async {
                                    if (!success) return;
                                    await refresh();
                                    if (mounted && status == '电视正在播放') {
                                      await widget.onStarted();
                                    }
                                  });
                                },
                        ),
                      )
                      .toList(),
                ),
              );
            },
          ),
          if (selected != null)
            if (duration > Duration.zero) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text('${clock(position)} / ${clock(duration)}'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: QySliderTheme(
                  child: Slider(
                    key: const ValueKey('cast-progress'),
                    value: position.inMilliseconds
                        .clamp(0, duration.inMilliseconds)
                        .toDouble(),
                    max: duration.inMilliseconds.toDouble(),
                    onChanged: busy
                        ? null
                        : (v) => setState(
                            () => position = Duration(milliseconds: v.round()),
                          ),
                    onChangeEnd: busy
                        ? null
                        : (v) => run(
                            () => widget.client.seek(
                              selected!,
                              Duration(milliseconds: v.round()),
                            ),
                          ),
                  ),
                ),
              ),
            ],
          if (selected != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Wrap(
                spacing: 8,
                children: [
                  _castAction(
                    tooltip: '电视播放',
                    icon: Icons.play_arrow_rounded,
                    onPressed: busy
                        ? null
                        : () => run(
                            () => widget.client.action(selected!, 'Play', {
                              'Speed': '1',
                            }),
                          ),
                  ),
                  _castAction(
                    tooltip: '电视暂停',
                    icon: Icons.pause_rounded,
                    onPressed: busy
                        ? null
                        : () => run(
                            () => widget.client.action(selected!, 'Pause', {}),
                          ),
                  ),
                  _castAction(
                    tooltip: '电视停止',
                    icon: Icons.stop_rounded,
                    onPressed: busy
                        ? null
                        : () => run(
                            () => widget.client.action(selected!, 'Stop', {}),
                          ),
                  ),
                ],
              ),
            ),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              child: Text(status),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                backgroundColor: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: .06),
              ),
              onPressed: busy
                  ? null
                  : () => setState(() => future = widget.client.discover()),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新搜索'),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _castAction({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: scheme.onSurface.withValues(alpha: .08),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}

Widget _sheetHeader(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(24, 4, 24, 10),
  child: Text(
    title,
    style: Theme.of(context).textTheme.titleLarge
        ?.copyWith(fontWeight: FontWeight.w700),
  ),
);

/// 宽屏播放时由侧栏接收提示，避免遮挡视频下沿的进度条和全屏入口。
class PlaybackNotices {
  final _sidebar = GlobalKey<ScaffoldState>();
  void show(BuildContext context, String text, {required bool fullscreen}) {
    message(fullscreen ? context : (_sidebar.currentContext ?? context), text);
  }

  Widget sidebar(Widget content) => SizedBox(
    width: 360,
    child: ScaffoldMessenger(
      child: Builder(
        builder: (context) {
          final t = QyTokens.of(context);
          return Scaffold(
            key: _sidebar,
            backgroundColor: t.card,
            body: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: t.border)),
              ),
              child: content,
            ),
          );
        },
      ),
    ),
  );
}

class PlaybackRecoverySummary extends StatelessWidget {
  const PlaybackRecoverySummary({
    super.key,
    required this.fullscreen,
    required this.lineName,
    required this.onPressed,
  });
  final bool fullscreen;
  final String lineName;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final button = Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        key: const ValueKey('recovery-summary'),
        onPressed: onPressed,
        style: fullscreen
            ? TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: const Color(0xc209090b),
                side: BorderSide.none,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              )
            : null,
        icon: const Icon(Icons.history_rounded, size: 18),
        label: Text(
          '恢复详情 · $lineName',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
    return fullscreen
        ? Theme(data: playbackDarkTheme(context), child: button)
        : button;
  }
}

class SkipSegmentsDialog extends StatelessWidget {
  const SkipSegmentsDialog({
    super.key,
    required this.fullscreen,
    required this.intro,
    required this.outro,
  });
  final bool fullscreen;
  final TextEditingController intro, outro;
  @override
  Widget build(BuildContext context) => Theme(
    data: fullscreen ? playbackDarkTheme(context) : Theme.of(context),
    child: Builder(
      builder: (innerContext) => AlertDialog(
        title: const Text('跳过片头片尾'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('秒数设为 0 可关闭对应跳过'),
              TextField(
                controller: intro,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '片头时长（0–300 秒）'),
              ),
              TextField(
                controller: outro,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '片尾时长（0–300 秒）'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              backgroundColor: Theme.of(innerContext).colorScheme.onSurface
                  .withValues(alpha: .06),
            ),
            onPressed: () => Navigator.pop(innerContext),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () {
              final start = int.tryParse(intro.text);
              final end = int.tryParse(outro.text);
              if (start != null &&
                  end != null &&
                  start >= 0 &&
                  start <= 300 &&
                  end >= 0 &&
                  end <= 300) {
                Navigator.pop(innerContext, (start, end));
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}
