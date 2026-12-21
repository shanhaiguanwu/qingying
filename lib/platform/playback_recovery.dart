import 'package:flutter/foundation.dart';

/// The phase of one automatic playback recovery task.
enum RecoveryPhase {
  idle,
  detecting,
  checkingCurrent,
  checkingAlternatives,
  searchingSameFilm,
  validatingMedia,
  confirmingPlayback,
  succeeded,
  failed,
  cancelled,
}

/// A stable category for a recovery failure shown to users and diagnostics.
enum RecoveryFailureKind {
  network,
  resolve,
  mediaCheck,
  playbackConfirm,
  noMatchingEpisode,
  noCandidate,
  timeout,
  cancelled,
  unknown,
}

class RecoveryAttempt {
  final String lineName;
  final int episode;
  final String episodeName;
  final RecoveryFailureKind? failure;
  final Duration elapsed;

  const RecoveryAttempt({
    required this.lineName,
    required this.episode,
    this.episodeName = '',
    this.failure,
    this.elapsed = Duration.zero,
  });
}

class RecoverySnapshot {
  final int attemptId;
  final RecoveryPhase phase;
  final String message;
  final int completed;
  final int total;
  final List<RecoveryAttempt> attempts;
  final int resumePositionMs;
  final String? episodeName;
  final String? selectedLineName;
  final RecoveryFailureKind? failure;

  const RecoverySnapshot({
    required this.attemptId,
    required this.phase,
    this.message = '',
    this.completed = 0,
    this.total = 0,
    this.attempts = const [],
    this.resumePositionMs = 0,
    this.episodeName,
    this.selectedLineName,
    this.failure,
  });

  const RecoverySnapshot.idle()
    : attemptId = 0,
      phase = RecoveryPhase.idle,
      message = '',
      completed = 0,
      total = 0,
      attempts = const [],
      resumePositionMs = 0,
      episodeName = null,
      selectedLineName = null,
      failure = null;

  bool get isActive =>
      phase != RecoveryPhase.idle &&
      phase != RecoveryPhase.succeeded &&
      phase != RecoveryPhase.failed &&
      phase != RecoveryPhase.cancelled;

  RecoverySnapshot copyWith({
    RecoveryPhase? phase,
    String? message,
    int? completed,
    int? total,
    List<RecoveryAttempt>? attempts,
    int? resumePositionMs,
    String? episodeName,
    String? selectedLineName,
    RecoveryFailureKind? failure,
    bool clearSelectedLine = false,
    bool clearFailure = false,
  }) => RecoverySnapshot(
    attemptId: attemptId,
    phase: phase ?? this.phase,
    message: message ?? this.message,
    completed: completed ?? this.completed,
    total: total ?? this.total,
    attempts: attempts ?? this.attempts,
    resumePositionMs: resumePositionMs ?? this.resumePositionMs,
    episodeName: episodeName ?? this.episodeName,
    selectedLineName: clearSelectedLine
        ? null
        : selectedLineName ?? this.selectedLineName,
    failure: clearFailure ? null : failure ?? this.failure,
  );
}

/// Owns the lifecycle of one playback recovery task.
///
/// The controller deliberately does not know how a source is resolved. The
/// page keeps using [SourceRecovery], while this class provides a single
/// generation check for all asynchronous callbacks and a stable state stream
/// for the normal and fullscreen player views.
class PlaybackRecoveryController extends ChangeNotifier {
  RecoverySnapshot _snapshot = const RecoverySnapshot.idle();
  int _nextAttemptId = 0;
  int? _activeAttemptId;

  RecoverySnapshot get snapshot => _snapshot;
  bool get isActive => _activeAttemptId != null;

  PlaybackRecoveryRun? begin({
    required int resumePositionMs,
    String? episodeName,
  }) {
    if (isActive) return null;
    final id = ++_nextAttemptId;
    _activeAttemptId = id;
    _snapshot = RecoverySnapshot(
      attemptId: id,
      phase: RecoveryPhase.detecting,
      message: '正在检查播放状态…',
      resumePositionMs: resumePositionMs,
      episodeName: episodeName,
    );
    notifyListeners();
    return PlaybackRecoveryRun._(this, id);
  }

  bool isCurrent(int attemptId) => _activeAttemptId == attemptId;

  /// Hides a finished summary without starting a new attempt. Attempt numbers
  /// continue increasing because [_nextAttemptId] is retained.
  void dismissTerminal() {
    if (isActive || _snapshot.phase == RecoveryPhase.idle) return;
    _snapshot = const RecoverySnapshot.idle();
    notifyListeners();
  }

  void cancel() {
    final id = _activeAttemptId;
    if (id != null) _cancel(id);
  }

  void _update(
    int id, {
    RecoveryPhase? phase,
    String? message,
    int? completed,
    int? total,
    List<RecoveryAttempt>? attempts,
    String? selectedLineName,
    RecoveryFailureKind? failure,
    bool clearSelectedLine = false,
    bool clearFailure = false,
  }) {
    if (!isCurrent(id)) return;
    _snapshot = _snapshot.copyWith(
      phase: phase,
      message: message,
      completed: completed,
      total: total,
      attempts: attempts,
      selectedLineName: selectedLineName,
      failure: failure,
      clearSelectedLine: clearSelectedLine,
      clearFailure: clearFailure,
    );
    notifyListeners();
  }

  void _finish(
    int id, {
    required RecoveryPhase phase,
    required String message,
    String? selectedLineName,
    RecoveryFailureKind? failure,
  }) {
    if (!isCurrent(id)) return;
    _snapshot = _snapshot.copyWith(
      phase: phase,
      message: message,
      selectedLineName: selectedLineName,
      clearSelectedLine: selectedLineName == null,
      failure: failure,
      clearFailure: failure == null,
    );
    _activeAttemptId = null;
    notifyListeners();
  }

  void _cancel(int id) {
    if (!isCurrent(id)) return;
    _snapshot = _snapshot.copyWith(
      phase: RecoveryPhase.cancelled,
      message: '已取消恢复',
      failure: RecoveryFailureKind.cancelled,
    );
    _activeAttemptId = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _activeAttemptId = null;
    super.dispose();
  }
}

class PlaybackRecoveryRun {
  final PlaybackRecoveryController _controller;
  final int attemptId;

  PlaybackRecoveryRun._(this._controller, this.attemptId);

  bool get isActive => _controller.isCurrent(attemptId);

  void phase(RecoveryPhase phase, {String? message}) => _controller._update(
    attemptId,
    phase: phase,
    message: message,
  );

  void progress(
    String message, {
    RecoveryPhase? phase,
    int? completed,
    int? total,
  }) => _controller._update(
    attemptId,
    phase: phase,
    message: message,
    completed: completed,
    total: total,
  );

  void recordAttempt(RecoveryAttempt attempt, {bool countsProgress = true}) {
    if (!isActive) return;
    final current = _controller.snapshot;
    _controller._update(
      attemptId,
      attempts: [...current.attempts, attempt],
      completed: countsProgress ? current.completed + 1 : current.completed,
    );
  }

  void succeed({required String message, String? selectedLineName}) =>
      _controller._finish(
        attemptId,
        phase: RecoveryPhase.succeeded,
        message: message,
        selectedLineName: selectedLineName,
      );

  void fail({
    required RecoveryFailureKind kind,
    required String message,
  }) => _controller._finish(
    attemptId,
    phase: RecoveryPhase.failed,
    message: message,
    failure: kind,
  );

  void cancel() => _controller._cancel(attemptId);
}

String recoveryPhaseLabel(RecoveryPhase phase) => switch (phase) {
  RecoveryPhase.idle => '空闲',
  RecoveryPhase.detecting => '检测播放状态',
  RecoveryPhase.checkingCurrent => '重新解析当前线路',
  RecoveryPhase.checkingAlternatives => '检查备用线路',
  RecoveryPhase.searchingSameFilm => '搜索同片资源',
  RecoveryPhase.validatingMedia => '验证媒体',
  RecoveryPhase.confirmingPlayback => '确认播放',
  RecoveryPhase.succeeded => '已恢复播放',
  RecoveryPhase.failed => '恢复失败',
  RecoveryPhase.cancelled => '已取消恢复',
};

String recoveryFailureLabel(RecoveryFailureKind? failure) => switch (failure) {
  RecoveryFailureKind.network => '网络不可用',
  RecoveryFailureKind.resolve => '解析失败',
  RecoveryFailureKind.mediaCheck => '媒体检查失败',
  RecoveryFailureKind.playbackConfirm => '播放确认失败',
  RecoveryFailureKind.noMatchingEpisode => '没有匹配的集数',
  RecoveryFailureKind.noCandidate => '没有可用候选',
  RecoveryFailureKind.timeout => '检查超时',
  RecoveryFailureKind.cancelled => '已取消',
  RecoveryFailureKind.unknown => '未知原因',
  null => '未分类',
};

String recoveryDurationLabel(int milliseconds) {
  final total = milliseconds < 0 ? 0 : milliseconds ~/ 1000;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${two(minutes)}:${two(seconds)}'
      : '${two(minutes)}:${two(seconds)}';
}

String recoveryPhaseProgressLabel(RecoverySnapshot snapshot) {
  if (!snapshot.isActive) return recoveryPhaseLabel(snapshot.phase);
  if (snapshot.total <= 0) return recoveryPhaseLabel(snapshot.phase);
  return '${recoveryPhaseLabel(snapshot.phase)} ${snapshot.completed}/${snapshot.total}';
}

/// Copyable summary intentionally contains no raw exception text or media URL.
String recoveryDiagnostics(RecoverySnapshot snapshot) {
  final buffer = StringBuffer()
    ..writeln('恢复任务：${snapshot.attemptId}')
    ..writeln('阶段：${recoveryPhaseLabel(snapshot.phase)}')
    ..writeln('结果：${recoveryFailureLabel(snapshot.failure)}')
    ..writeln('进度：${snapshot.completed}/${snapshot.total}')
    ..writeln('续播位置：${snapshot.resumePositionMs}ms');
  if (snapshot.episodeName != null) {
    buffer.writeln('原集数：${snapshot.episodeName}');
  }
  if (snapshot.selectedLineName != null) {
    buffer.writeln('成功线路：${snapshot.selectedLineName}');
  }
  for (final attempt in snapshot.attempts) {
    buffer.writeln(
      '候选：${attempt.lineName} · ${attempt.episodeName.isEmpty ? '第${attempt.episode + 1}集' : attempt.episodeName} · ${attempt.failure == null ? '播放确认通过' : recoveryFailureLabel(attempt.failure)}',
    );
  }
  return buffer.toString().trimRight();
}
