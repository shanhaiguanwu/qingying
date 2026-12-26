import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_state.dart';
import '../domain/models.dart';
import '../domain/social.dart';
import '../data/social_api.dart';
import '../data/media_probe.dart';
import '../data/hybrid_catalog.dart';
import 'speed_test.dart';
import '../data/hls_ads.dart';
import '../data/source_recovery.dart';
import '../data/playback_recovery_memory.dart';
import '../data/watch_frames.dart';
import 'comments_page.dart';
import 'account_page.dart';
import 'danmaku_overlay.dart';
import '../platform/native_bridge.dart';
import '../platform/video_output.dart';
import '../platform/video_quality.dart';
import '../platform/video_shader_store.dart';
import '../platform/playback_health.dart';
import '../platform/playback_recovery.dart';
import 'player_controls.dart';
import 'playback_panels.dart';
import 'playback_recovery_panel.dart';
import '../platform/dlna.dart';
import 'common.dart';

typedef _RecoveryOrigin = ({Film film, int line, int episode, int resumeMs});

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
  late Film film;
  late final Player player;
  late final VideoController video;
  final subscriptions = <StreamSubscription>[];
  Timer? saveTimer, sleepTimer, healthTimer, recoveryNoticeTimer;
  final health = PlaybackHealth();
  final recoveryController = PlaybackRecoveryController();
  final presentation = PlaybackPresentation();
  final _shaderStore = VideoShaderStore();
  late final PlaybackRecoveryMemory _recoveryMemory;
  _RecoveryOrigin? _recoveryOrigin;
  int? _uiRecoveryAttemptId;
  Object? _recoveryProvider;
  bool _recoverySummaryCompact = false;
  int _playbackEpoch = 0;
  bool _isEmulator = false;
  bool _androidGpuReady = false;
  bool _testingShader = false;
  bool _shaderFailed = false;
  bool _hasNativePlayer = false;
  bool _switchingQuality = false;
  bool _applyingRenderProfile = false;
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
  List<DanmakuItem> danmaku = [];
  int danmakuRequest = 0;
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
    _recoveryMemory = PlaybackRecoveryMemory(widget.app.prefs);
    widget.app.addListener(_appChangedForRecovery);
    health.addListener(_healthChanged);
    NativeBridge.listenToPictureInPicture();
    NativeBridge.pictureInPicture.addListener(_pipChanged);
    film = widget.initial;
    player = Player(
      configuration: const PlayerConfiguration(
        title: '清影',
        bufferSize: 64 * 1024 * 1024,
      ),
    );
    subscriptions.add(
      player.stream.log.listen((log) {
        if ((log.level == 'error' || log.level == 'fatal') &&
            _looksLikeShaderError('${log.prefix} ${log.text}')) {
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
        if (_looksLikeShaderError(value) && _renderProfile.requiresShader) {
          unawaited(_rollbackRenderProfileAfterRuntimeError(value));
          return;
        }
        health.report(value);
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
    _initializeVideo();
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

  void _appChangedForRecovery() {
    if (_uiRecoveryAttemptId != null &&
        !identical(widget.app.provider, _recoveryProvider)) {
      unawaited(_cancelRecovery(restore: false));
    }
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
    setState(() => findingSource = true);
    RecoveryMedia? recovered;
    PlayLine? preferred = _rememberedLine(base);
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
            recovery.succeed(
              message: '已切换至 ${recovered.line.name}，已保留集数和进度',
              selectedLineName: recovered.line.name,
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
          playbackSources(film, line, episode).length > 1;
    }
    return _canSwitch;
  }

  bool get _hasMultipleQualities =>
      _qualityOptions.length > 1 && _masterPlaylistUri != null;

  String get _currentQualityLabel =>
      _qualityMode == HlsQualityMode.fixed && _selectedQuality != null
      ? _selectedQuality!.shortLabel
      : '自动';

  bool _looksLikeShaderError(String value) {
    final lower = value.toLowerCase();
    return lower.contains('glsl') ||
        lower.contains('shader') ||
        lower.contains('libplacebo');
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
      if (mounted) message(context, '当前设备不支持该实验画质，已恢复为${_renderProfile.label}');
    } finally {
      _applyingRenderProfile = false;
    }
  }

  Future<void> _confirmShader(VideoRenderProfile profile, int epoch) async {
    final native = player.platform as NativePlayer;
    final start = player.state.position;
    // The controller's first-frame future may already have completed on the
    // previous profile. Check a fresh video frame as well when FPS is known.
    final frame = int.tryParse(
      await native.getProperty('estimated-frame-number'),
    );
    await video.waitUntilFirstFrameRendered;
    while (mounted &&
        epoch == _playbackEpoch &&
        !_shaderFailed &&
        _testingShader) {
      if ((player.state.width ?? 0) > 0 &&
          player.state.position >= start + const Duration(milliseconds: 500) &&
          (frame == null ||
              (int.tryParse(
                        await native.getProperty('estimated-frame-number'),
                      ) ??
                      frame) >
                  frame) &&
          await native.getProperty('vo-configured') == 'yes' &&
          (await native.getProperty('glsl-shaders'))
              .contains(profile.shaders.single.fileName)) {
        if (!_shaderFailed && mounted && epoch == _playbackEpoch) return;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('实验画质未能确认视频输出');
  }

  Future<void> _applyRenderProfile(
    VideoRenderProfile profile, {
    required VideoRenderProfile fallback,
    required bool persist,
    required bool notify,
  }) async {
    final target = VideoOutput.commandTarget(player);
    if (target == null) {
      if (notify && mounted) message(context, '当前播放后端不支持画质参数调整');
      return;
    }
    final availability = _profileAvailability(profile);
    if (!availability.available) {
      if (notify && mounted) {
        message(context, availability.reason ?? '当前设备不支持该实验画质');
      }
      if (mounted) {
        setState(() => _renderProfile = fallback);
        presentation.refresh();
      }
      return;
    }
    if (_applyingRenderProfile) return;
    final epoch = _playbackEpoch;
    _testingShader = profile.requiresShader;
    _shaderFailed = false;
    _applyingRenderProfile = true;
    try {
      final result =
          await VideoRenderProfileApplier(
            target: target,
            resolveShaders: _shaderStore.resolvePaths,
          ).apply(
            profile,
            fallback: fallback,
            verifyShader: () => _confirmShader(
              profile,
              epoch,
            ).timeout(const Duration(seconds: 7)),
          );
      if (!mounted) return;
      setState(() {
        _renderProfile = result.appliedProfile;
        if (!result.appliedProfile.requiresShader) {
          _lastWorkingRenderProfile = result.appliedProfile;
        }
      });
      if ((persist || result.didFallback) && epoch == _playbackEpoch) {
        await widget.app.setRenderProfile(result.appliedProfile);
      }
      presentation.refresh();
      if ((notify || result.didFallback) &&
          mounted &&
          epoch == _playbackEpoch) {
        message(
          context,
          result.didFallback
              ? '当前设备不支持该实验画质，已恢复为${result.appliedProfile.label}'
              : '画质已切换为${result.appliedProfile.label}',
        );
      }
    } finally {
      _testingShader = false;
      _applyingRenderProfile = false;
    }
  }

  Future<void> _selectRenderProfile(VideoRenderProfile profile) async {
    if (presentation.locked || _switchingQuality) return;
    final availability = _profileAvailability(profile);
    if (!availability.available) {
      if (mounted) message(context, availability.reason ?? '当前设备不支持该实验画质');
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
    final wasPlaying = player.state.playing;
    final resumeMs = player.state.position > Duration.zero
        ? player.state.position.inMilliseconds
        : lastPlaybackPosition.inMilliseconds;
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
    var openedNewStream = false;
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

      final startMs = resumeMs > 0 ? resumeMs : 0;
      health.reset(Duration(milliseconds: startMs));
      openedNewStream = true;
      await player.open(
        Media(
          nextServer?.url ?? candidate.url,
          httpHeaders: candidate.headers,
          start: startMs > 0 ? Duration(milliseconds: startMs) : null,
        ),
        play: wasPlaying,
      );
      if (!stillCurrent()) {
        await nextServer?.close();
        nextServer = null;
        return;
      }
      await player.setRate(rate);

      final startPos = Duration(milliseconds: startMs);
      final deadline = DateTime.now().add(const Duration(seconds: 7));
      var confirmed = false;
      while (stillCurrent() && DateTime.now().isBefore(deadline)) {
        if (health.failure != null) break;
        final pos = player.state.position;
        final hasFrame =
            (player.state.width ?? 0) > 0 &&
            player.state.duration > Duration.zero;
        if (wasPlaying
            ? (hasFrame && pos >= startPos + const Duration(milliseconds: 500))
            : hasFrame) {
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
        message(context, option == null ? '已切换为自动清晰度' : '已切换为 ${option.label}');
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
          health.reset(Duration(milliseconds: resumeMs));
          health.pause(!wasPlaying);
        } else {
          health.openFailed(snapshotHealthFailure);
        }
        if (openedNewStream) {
          try {
            await player.open(
              Media(
                snapshotServer?.url ?? snapshotOpenedUrl,
                httpHeaders: snapshotMedia?.headers ?? baseEpisode.headers,
                start: resumeMs > 0 ? Duration(milliseconds: resumeMs) : null,
              ),
              play: wasPlaying,
            );
            await player.setRate(rate);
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
          message(
            context,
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
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sheetHeader(context, '清晰度'),
              if (!_hasMultipleQualities)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                  child: Text('当前片源只有一个清晰度'),
                )
              else ...[
                _sheetOption(
                  context,
                  title: const Text('自动'),
                  selected: _qualityMode == HlsQualityMode.automatic,
                  trailing: _qualityMode == HlsQualityMode.automatic
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(_switchQuality(null));
                  },
                ),
                for (final option in _qualityOptions)
                  _sheetOption(
                    context,
                    title: Text(option.label),
                    selected:
                        _qualityMode == HlsQualityMode.fixed &&
                        _selectedQuality?.key == option.key,
                    trailing:
                        _qualityMode == HlsQualityMode.fixed &&
                            _selectedQuality?.key == option.key
                        ? const Icon(Icons.check_rounded)
                        : null,
                    onTap: () {
                      Navigator.pop(context);
                      unawaited(_switchQuality(option));
                    },
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showRenderProfileSheet() async {
    if (presentation.locked || _switchingQuality || _applyingRenderProfile) {
      return;
    }
    await _probeGpu();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sheetHeader(context, '画质'),
              for (final profile in VideoRenderProfile.values)
                Builder(
                  builder: (context) {
                    final availability = _profileAvailability(profile);
                    final selected = _renderProfile == profile;
                    return _sheetOption(
                      context,
                      title: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(profile.label),
                          Text(
                            availability.available
                                ? profile.description
                                : (availability.reason ?? '当前设备不可用'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      selected: selected,
                      trailing: selected
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: availability.available
                          ? () {
                              Navigator.pop(context);
                              unawaited(_selectRenderProfile(profile));
                            }
                          : null,
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _initializeVideo() async {
    _isEmulator = await VideoOutput.isEmulator();
    final configuration = _isEmulator
        ? const VideoControllerConfiguration(
            vo: 'mediacodec_embed',
            hwdec: 'mediacodec',
          )
        : const VideoControllerConfiguration();
    if (!mounted) return;
    video = VideoController(player, configuration: configuration);
    _hasNativePlayer = VideoOutput.commandTarget(player) != null;
    final preferred = widget.app.renderProfile;
    _renderProfile = VideoRenderProfile.standard;
    _lastWorkingRenderProfile = VideoRenderProfile.standard;
    if (!preferred.requiresShader &&
        preferred != VideoRenderProfile.standard &&
        _profileAvailability(preferred).available) {
      await _applyRenderProfile(
        preferred,
        fallback: VideoRenderProfile.standard,
        persist: false,
        notify: false,
      );
    } else if (_hasNativePlayer) {
      await _applyRenderProfile(
        VideoRenderProfile.standard,
        fallback: VideoRenderProfile.standard,
        persist: false,
        notify: false,
      );
    }
    if (!mounted) return;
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
        message(context, '首帧超时，已保留标准画质');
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
          final initial = film;
          unawaited(
            extra.then((value) {
              if (identical(pendingSupplement, extra)) pendingSupplement = null;
              if (!mounted ||
                  !identical(film, initial) ||
                  findingSource ||
                  value == null) {
                return;
              }
              final merged = supplement(initial, value);
              if (!identical(merged, initial)) {
                setState(() => film = merged);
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
    if (mounted) message(context, '已标记广告 · ${clock(player.state.position)}');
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
    if (!mounted || (stillCurrent != null && !stillCurrent())) {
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
      danmaku = [];
      danmakuRequest++;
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
      if (!mounted ||
          openEpoch != _playbackEpoch ||
          (stillCurrent != null && !stillCurrent())) {
        return;
      }
      final media = await MediaProbe.prepare(
        source,
        filterAds: widget.app.filterAds,
      );
      if (!mounted || (stillCurrent != null && !stillCurrent())) return;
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
      if (!mounted || (stillCurrent != null && !stillCurrent())) {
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
      if (!mounted || (stillCurrent != null && !stillCurrent())) return;
      await player.setRate(rate);
      await player.play();
      if (!recoveryController.isActive) {
        recoveryController.dismissTerminal();
      }
      if (widget.app.danmakuEnabled) unawaited(_loadDanmaku());
    } catch (err) {
      if (mounted) {
        if (!handedToPlayer && previous.$4 != null && l != previous.$1) {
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
          message(
            context,
            err is MediaAccessException && err.regionRestricted
                ? '此线路限制当前地区，已保留原线路'
                : '切换失败，已保留原线路',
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
    if (allowFallback && mounted && (needsRecovery || health.failure != null)) {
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
    final selected = (line, episode);
    final provider = widget.app.provider;
    final routes = <String, PlaybackSelection>{};
    for (final item in playbackSources(before, line, episode)) {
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
        item.$1 == line ||
        selected != (line, episode) ||
        findingSource ||
        changing ||
        !identical(provider, widget.app.provider) ||
        item.$1 >= film.lines.length ||
        item.$2 >= film.lines[item.$1].episodes.length ||
        film.lines[item.$1].episodes[item.$2].url !=
            before.lines[item.$1].episodes[item.$2].url) {
      return;
    }
    await _open(
      item.$1,
      item.$2,
      resume: player.state.position > Duration.zero
          ? player.state.position.inMilliseconds
          : lastPlaybackPosition.inMilliseconds,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.app.removeListener(_appChangedForRecovery);
    _uiRecoveryAttemptId = null;
    _recoveryOrigin = null;
    _recoveryProvider = null;
    recoveryController.cancel();
    NativeBridge.pictureInPicture.removeListener(_pipChanged);
    saveTimer?.cancel();
    sleepTimer?.cancel();
    healthTimer?.cancel();
    recoveryNoticeTimer?.cancel();
    _save();
    for (final s in subscriptions) {
      s.cancel();
    }
    unawaited(_captureLastFrame().whenComplete(player.dispose));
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
    final before = (film, line, episode);
    final selected = await showPlaybackPicker(
      context: context,
      film: film,
      line: line,
      episode: episode,
      fullscreen: fullscreen,
      chooseSource: chooseSource,
    );
    if (selected != null && mounted && before == (film, line, episode)) {
      if (selected.$3) {
        if (selected.$1 == line) return;
        await _open(
          selected.$1,
          selected.$2,
          resume: player.state.position > Duration.zero
              ? player.state.position.inMilliseconds
              : lastPlaybackPosition.inMilliseconds,
        );
      } else {
        await _open(selected.$1, selected.$2);
      }
    }
  }

  bool get supportsSocial => !widget.local && widget.app.social != null;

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
    message(context, '已设为本片优先线路');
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
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const ValueKey('recovery-summary'),
          onPressed: () {
            if (!mounted) return;
            setState(() => _recoverySummaryCompact = false);
            presentation.refresh();
          },
          icon: const Icon(Icons.history_rounded, size: 18),
          label: Text('恢复详情 · ${snapshot.selectedLineName ?? '当前线路'}'),
        ),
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
        Video(
          controller: video,
          controls: NoVideoControls,
          fit: presentation.fit.fit,
          aspectRatio: presentation.fit.aspectRatio,
          pauseUponEnteringBackgroundMode: !NativeBridge.pictureInPicture.value,
        ),
        if (supportsSocial && widget.app.danmakuEnabled)
          DanmakuOverlay(
            items: danmaku,
            position: player.stream.position,
            initial: player.state.position,
          ),
        if (changing && openedUrl == null)
          const Center(
            child: IgnorePointer(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          ),
        if (!NativeBridge.pictureInPicture.value)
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
            switchingQuality: _switchingQuality,
            onPictureInPicture: _pictureInPicture,
            onSleep: _sleep,
            onCast: _cast,
            onSkipSegments: _skipSegments,
            onMarkAd: _markAd,
            danmakuEnabled: widget.app.danmakuEnabled,
            onToggleDanmaku: supportsSocial ? _toggleDanmaku : null,
            onDanmakuSettings: supportsSocial ? _danmakuSettings : null,
            onSendDanmaku: supportsSocial ? _sendDanmaku : null,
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
            child: Center(child: _recoveryPanel(fullscreen: true)),
          ),
      ],
    ),
  );
  Future<void> _loadDanmaku({bool notify = false}) async {
    if (!supportsSocial) return;
    final current = ++danmakuRequest;
    final e = episode;
    try {
      final rows = await widget.app.social!.danmaku(film.id, e);
      if (mounted && current == danmakuRequest && e == episode) {
        setState(() => danmaku = rows);
      }
    } catch (_) {
      if (mounted && notify) message(context, '弹幕暂不可用，视频可继续播放');
    }
  }

  Future<void> _toggleDanmaku() async {
    await widget.app.settings(danmaku: !widget.app.danmakuEnabled);
    if (!mounted) return;
    setState(() {});
    if (widget.app.danmakuEnabled) await _loadDanmaku(notify: true);
  }

  Future<void> _danmakuSettings() => showModalBottomSheet<void>(
    context: context,
    builder: (context) => SafeArea(
      child: AnimatedBuilder(
        animation: widget.app,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _sheetHeader(context, '弹幕设置'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: SwitchListTile(
                shape: const StadiumBorder(),
                tileColor: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: .06),
                title: const Text('显示弹幕'),
                value: widget.app.danmakuEnabled,
                onChanged: (_) => _toggleDanmaku(),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _skipSegments() async {
    final intro = TextEditingController(text: '${widget.app.skipIntro}');
    final outro = TextEditingController(text: '${widget.app.skipOutro}');
    final values = await showSettledDialog<(int, int)>(
      context: context,
      builder: (context) => AlertDialog(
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
              shape: const StadiumBorder(),
              backgroundColor: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: .06),
            ),
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(shape: const StadiumBorder()),
            onPressed: () {
              final start = int.tryParse(intro.text);
              final end = int.tryParse(outro.text);
              if (start != null &&
                  end != null &&
                  start >= 0 &&
                  start <= 300 &&
                  end >= 0 &&
                  end <= 300) {
                Navigator.pop(context, (start, end));
              }
            },
            child: const Text('保存'),
          ),
        ],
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
      if (mounted) message(context, readableError(error));
    }
  }

  Future<void> _sendDanmaku() async {
    if (!widget.app.hasAccount) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => AccountPage(app: widget.app)),
      );
      return;
    }
    final input = TextEditingController();
    final text = await showSettledDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('发送弹幕'),
        content: TextField(
          controller: input,
          autofocus: true,
          maxLength: 100,
          decoration: const InputDecoration(hintText: '此刻，想说些什么…'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final value = input.text.trim();
              if (value.isNotEmpty) Navigator.pop(context, value);
            },
            child: const Text('发送'),
          ),
        ],
      ),
    );
    input.dispose();
    if (text == null) return;
    final e = episode;
    final at = player.state.position.inMilliseconds / 1000;
    try {
      await widget.app.social!.sendDanmaku(film.id, e, at, text, 0xffffff);
      if (!mounted) return;
      message(context, '弹幕已发送');
      if (e == episode) {
        await widget.app.settings(danmaku: true);
        await _loadDanmaku();
      }
    } catch (err) {
      if (mounted) message(context, readableError(err));
    }
  }

  Future<void> _cast() async {
    if (openedUrl == null) return;
    if (!openedUrl!.startsWith('http')) {
      message(context, '当前为本地文件，请使用电视支持的共享方式播放');
      return;
    }
    final dlna = DlnaClient();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _CastSheet(
        client: dlna,
        url: openedUrl!,
        title: film.title,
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
      if (mounted) message(context, '已加入缓存，可在“片库 → 缓存”查看进度');
    } catch (e) {
      if (mounted) message(context, readableError(e));
    }
  }

  Future<void> _sleep() async {
    final minutes = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _sheetHeader(context, '定时停止播放'),
            ...[0, 15, 30, 45, 60, 90].map(
              (n) => _sheetOption(
                context,
                title: Text(n == 0 ? '关闭定时' : '$n 分钟后停止'),
                onTap: () => Navigator.pop(context, n),
              ),
            ),
          ],
        ),
      ),
    );
    if (minutes == null) return;
    sleepTimer?.cancel();
    if (minutes > 0) {
      sleepTimer = Timer(Duration(minutes: minutes), () {
        health.pause(true);
        player.pause();
      });
    }
    if (mounted) {
      message(context, minutes == 0 ? '已关闭定时' : '将在 $minutes 分钟后停止播放');
    }
  }

  Future<void> _brightness() async {
    try {
      final levels = await NativeBridge.invoke<Map>('mediaLevels');
      if (levels?['brightness'] is num) {
        brightness = (levels!['brightness'] as num).toDouble().clamp(.05, 1);
      }
    } catch (_) {}
    if (!mounted) return;
    await showModalBottomSheet<void>(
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
                  child: _sheetSliderTheme(
                    context,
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
    return Scaffold(
      appBar: AppBar(
        title: Text(film.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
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
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? EmptyView(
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
            )
          : _MovieLayout(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(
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
                  ),
                ),
                if (_clean case final clean?)
                  _Notice(
                    text:
                        '已过滤 ${clean.cuts.length} 段疑似广告，约 ${(clean.removedMs / 1000).round()} 秒',
                  ),
                if (_clean == null && _adVerdict == AdFilterVerdict.noAds)
                  const _Notice(text: '当前片源未发现可识别的插播广告'),
                if (_clean == null && _adVerdict == AdFilterVerdict.uncertain)
                  const _Notice(text: '当前片源无法确认广告，已保守保留原始播放'),
                if (!fullscreen)
                  ListenableBuilder(
                    listenable: recoveryController,
                    builder: (context, _) {
                      final panel = _recoveryPanel(fullscreen: false);
                      if (panel == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                        child: panel,
                      );
                    },
                  ),
                if (_qualityStatus != null)
                  _Notice(
                    key: const ValueKey('quality-switch-status'),
                    text: _qualityStatus!,
                  ),
                if (recoveryStatus != null)
                  _Notice(
                    key: const ValueKey('source-recovery-status'),
                    text: recoveryStatus!,
                  ),
                if (playError != null &&
                    !findingSource &&
                    recoveryController.snapshot.phase == RecoveryPhase.idle)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            playError!.startsWith('媒体') ||
                                    playError!.startsWith('当前版本')
                                ? playError!
                                : '视频暂时无法继续播放，请重试续播或切换线路。',
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onErrorContainer,
                            ),
                          ),
                          Wrap(
                            children: [
                              TextButton(
                                onPressed: _retry,
                                child: const Text('重新连接并续播'),
                              ),
                              if (!widget.local)
                                TextButton(
                                  onPressed: changing
                                      ? null
                                      : () => _recoverPlayback(manual: true),
                                  child: const Text('自动搜索同片资源'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        film.title,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        [
                          film.year,
                          film.area,
                          film.genre,
                          film.remarks,
                        ].where((s) => s.isNotEmpty).join(' · '),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (canPlay)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _Tool(
                                icon: Icons.fullscreen_rounded,
                                label: '全屏',
                                onTap: _full,
                              ),
                            ),
                            Expanded(
                              child: _Tool(
                                icon: Icons.picture_in_picture_alt_rounded,
                                label: '小窗',
                                onTap: _pictureInPicture,
                              ),
                            ),
                            Expanded(
                              child: _Tool(
                                icon: Icons.cast_rounded,
                                label: '投屏',
                                onTap: _cast,
                              ),
                            ),
                            Expanded(
                              child: _Tool(
                                icon: Icons.download_rounded,
                                label: '缓存',
                                onTap: _download,
                              ),
                            ),
                            Expanded(
                              child: PopupMenuButton<double>(
                                tooltip: '播放速度',
                                initialValue: rate,
                                onSelected: (v) {
                                  presentation.speed(v);
                                  player.setRate(v);
                                },
                                itemBuilder: (_) =>
                                    [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0]
                                        .map(
                                          (v) => PopupMenuItem(
                                            value: v,
                                            child: Text('$v×'),
                                          ),
                                        )
                                        .toList(),
                                child: _Tool(
                                  icon: Icons.speed_rounded,
                                  label: '$rate×',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (canPlay)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '选集',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _hasAlternatives
                                        ? TextButton(
                                            key: const ValueKey(
                                              'current-source',
                                            ),
                                            style: TextButton.styleFrom(
                                              shape: const StadiumBorder(),
                                              backgroundColor: Theme.of(context)
                                                  .colorScheme
                                                  .onSurface
                                                  .withValues(alpha: .06),
                                            ),
                                            onPressed:
                                                findingSource ||
                                                    changing ||
                                                    _switchingQuality
                                                ? null
                                                : () => _choosePlayback(
                                                    chooseSource: true,
                                                  ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    lineName,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const Icon(
                                                  Icons.expand_more,
                                                  size: 18,
                                                ),
                                              ],
                                            ),
                                          )
                                        : Text(
                                            lineName,
                                            key: const ValueKey(
                                              'current-source',
                                            ),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                  ),
                                ),
                                if (!widget.local)
                                  IconButton(
                                    tooltip: '线路测速',
                                    onPressed:
                                        changing ||
                                            findingSource ||
                                            _switchingQuality
                                        ? null
                                        : _speed,
                                    icon: const Icon(
                                      Icons.speed_rounded,
                                      size: 20,
                                    ),
                                    style: IconButton.styleFrom(
                                      backgroundColor: Theme.of(context)
                                          .colorScheme
                                          .onSurface
                                          .withValues(alpha: .08),
                                      shape: const CircleBorder(),
                                    ),
                                  ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    shape: const StadiumBorder(),
                                    backgroundColor: Theme.of(context)
                                        .colorScheme
                                        .onSurface
                                        .withValues(alpha: .06),
                                  ),
                                  onPressed: () =>
                                      setState(() => reversed = !reversed),
                                  icon: const Icon(
                                    Icons.sort_rounded,
                                    size: 18,
                                  ),
                                  label: Text(reversed ? '倒序' : '正序'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Theme(
                              data: panelTheme(Theme.of(context)),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: indices
                                    .map(
                                      (i) => ChoiceChip(
                                        label: Text(
                                          '${film.lines[eps[i].$1].episodes[eps[i].$2].name}${eps[i].$1 == line ? "" : " · 补"}',
                                        ),
                                        selected:
                                            eps[i].$1 == line &&
                                            eps[i].$2 == episode,
                                        onSelected: (_) =>
                                            _open(eps[i].$1, eps[i].$2),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (film.description.isNotEmpty ||
                    film.actors.isNotEmpty ||
                    film.director.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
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
                  ),
                if (supportsSocial)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _Tool(
                                icon: Icons.forum_rounded,
                                label: '影友讨论',
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) => CommentsPage(
                                      app: widget.app,
                                      filmId: film.id,
                                      title: film.title,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: _Tool(
                                icon: widget.app.danmakuEnabled
                                    ? Icons.subtitles_rounded
                                    : Icons.subtitles_off_rounded,
                                label: widget.app.danmakuEnabled
                                    ? '关闭弹幕'
                                    : '开启弹幕',
                                onTap: _toggleDanmaku,
                              ),
                            ),
                            Expanded(
                              child: _Tool(
                                icon: Icons.edit_note_rounded,
                                label: '发弹幕',
                                onTap: canPlay ? _sendDanmaku : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _MovieLayout extends StatelessWidget {
  final EdgeInsets padding;
  final List<Widget> children;
  const _MovieLayout({required this.padding, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      if (!Platform.isWindows || size.maxWidth < 1000) {
        return ListView(padding: padding, children: children);
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 7,
            child: Container(
              color: Colors.black,
              alignment: Alignment.center,
              child: children.first,
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            flex: 3,
            child: ListView(
              padding: padding,
              children: children.skip(1).toList(),
            ),
          ),
        ],
      );
    },
  );
}

class _Notice extends StatelessWidget {
  final String text;
  const _Notice({super.key, required this.text});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          text,
          style: TextStyle(color: scheme.primary, fontSize: 13),
        ),
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const _Tool({required this.icon, required this.label, this.onTap});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: .12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 20, color: scheme.primary),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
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
            shape: const StadiumBorder(),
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
  final Duration start;
  final Future<void> Function() onStarted;
  const _CastSheet({
    required this.client,
    required this.url,
    required this.title,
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
                        (d) => _sheetOption(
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
                child: _sheetSliderTheme(
                  context,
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
                shape: const StadiumBorder(),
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
        shape: const CircleBorder(),
      ),
    );
  }
}

/// 播放页弹出面板的统一外观：标题加粗，选项用胶囊底。
Widget _sheetHeader(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(24, 4, 24, 10),
  child: Text(
    title,
    style: Theme.of(context).textTheme.titleLarge
        ?.copyWith(fontWeight: FontWeight.w700),
  ),
);

Widget _sheetOption(
  BuildContext context, {
  required Widget title,
  VoidCallback? onTap,
  bool selected = false,
  Widget? leading,
  Widget? trailing,
}) {
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: ListTile(
      shape: const StadiumBorder(),
      tileColor: selected
          ? scheme.primary.withValues(alpha: .16)
          : scheme.onSurface.withValues(alpha: .06),
      leading: leading,
      title: title,
      trailing: trailing,
      selected: selected,
      onTap: onTap,
    ),
  );
}

/// 面板里的滑块与播放进度条同一套观感：加粗的圆角轨道。
Widget _sheetSliderTheme(BuildContext context, {required Widget child}) {
  final scheme = Theme.of(context).colorScheme;
  return SliderTheme(
    data: SliderThemeData(
      trackHeight: 6,
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.onSurface.withValues(alpha: .18),
      thumbColor: scheme.primary,
      overlayColor: scheme.primary.withValues(alpha: .16),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
    child: child,
  );
}
