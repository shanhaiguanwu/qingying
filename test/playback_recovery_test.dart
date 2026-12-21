import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/platform/playback_recovery.dart';

void main() {
  test('初始为 idle，begin 生成递增任务并保存集数和续播位置', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);

    expect(controller.snapshot.phase, RecoveryPhase.idle);
    expect(controller.snapshot.attemptId, 0);
    expect(controller.isActive, isFalse);

    final first = controller.begin(
      resumePositionMs: 12_000,
      episodeName: '第02集',
    )!;
    expect(first.attemptId, 1);
    expect(controller.snapshot.phase, RecoveryPhase.detecting);
    expect(controller.snapshot.episodeName, '第02集');
    expect(controller.snapshot.resumePositionMs, 12_000);
    expect(controller.isActive, isTrue);

    first.fail(kind: RecoveryFailureKind.resolve, message: '解析失败');
    expect(controller.snapshot.phase, RecoveryPhase.failed);
    expect(controller.snapshot.failure, RecoveryFailureKind.resolve);
    expect(controller.isActive, isFalse);

    final second = controller.begin(resumePositionMs: 5_000)!;
    expect(second.attemptId, greaterThan(first.attemptId));
  });

  test('阶段迁移、候选计数与有效通知，取消后的迟到结果不通知', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    var notifications = 0;
    controller.addListener(() => notifications++);
    final run = controller.begin(
      resumePositionMs: 12_000,
      episodeName: '第02集',
    )!;
    expect(notifications, 1);
    final phases = [
      RecoveryPhase.checkingCurrent,
      RecoveryPhase.checkingAlternatives,
      RecoveryPhase.searchingSameFilm,
      RecoveryPhase.validatingMedia,
      RecoveryPhase.confirmingPlayback,
    ];
    for (final phase in phases) {
      run.phase(phase, message: recoveryPhaseLabel(phase));
      expect(controller.snapshot.phase, phase);
    }
    expect(notifications, 1 + phases.length);

    run.progress('正在验证同片资源（1/12）', total: 12);
    run.recordAttempt(
      const RecoveryAttempt(
        lineName: '备用线路',
        episode: 2,
        episodeName: '第02集',
        failure: RecoveryFailureKind.mediaCheck,
      ),
    );
    run.recordAttempt(
      const RecoveryAttempt(
        lineName: '缺集线路',
        episode: 2,
        episodeName: '第02集',
        failure: RecoveryFailureKind.noMatchingEpisode,
      ),
      countsProgress: false,
    );
    expect(controller.snapshot.completed, 1);
    expect(controller.snapshot.total, 12);
    expect(controller.snapshot.attempts, hasLength(2));
    expect(controller.snapshot.attempts.last.episodeName, '第02集');

    run.cancel();
    expect(controller.snapshot.phase, RecoveryPhase.cancelled);
    expect(controller.snapshot.failure, RecoveryFailureKind.cancelled);
    expect(controller.isActive, isFalse);
    final afterCancel = notifications;
    run.progress('不应覆盖');
    run.recordAttempt(
      const RecoveryAttempt(lineName: '迟到', episode: 0),
    );
    run.succeed(message: '不应显示', selectedLineName: '迟到线路');
    run.fail(kind: RecoveryFailureKind.timeout, message: '不应显示');
    expect(controller.snapshot.phase, RecoveryPhase.cancelled);
    expect(controller.snapshot.message, '已取消恢复');
    expect(controller.snapshot.attempts, hasLength(2));
    expect(notifications, afterCancel);
  });

  test('新任务与旧任务隔离，完成摘要可关闭且编号继续递增', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    final listeners = <int>[];
    controller.addListener(() => listeners.add(controller.snapshot.attemptId));
    final oldRun = controller.begin(resumePositionMs: 4_000)!;
    oldRun.cancel();
    final newRun = controller.begin(resumePositionMs: 8_000)!;
    final oldNotifications = listeners.length;
    oldRun.phase(RecoveryPhase.succeeded);
    oldRun.progress('旧任务不应覆盖');
    oldRun.succeed(message: '旧任务不应成功');
    expect(controller.snapshot.attemptId, newRun.attemptId);
    expect(controller.snapshot.phase, RecoveryPhase.detecting);
    expect(controller.snapshot.resumePositionMs, 8_000);
    expect(listeners.length, oldNotifications);

    newRun.succeed(message: '已恢复', selectedLineName: '备用线路');
    expect(controller.snapshot.phase, RecoveryPhase.succeeded);
    expect(controller.snapshot.selectedLineName, '备用线路');
    expect(controller.snapshot.failure, isNull);
    expect(controller.isActive, isFalse);
    final id = newRun.attemptId;
    controller.dismissTerminal();
    expect(controller.snapshot.phase, RecoveryPhase.idle);
    expect(controller.snapshot.attemptId, 0);
    expect(controller.begin(resumePositionMs: 0)!.attemptId, greaterThan(id));
  });

  test('释放控制器后旧任务回调安全无效，诊断不包含原始媒体地址', () {
    final controller = PlaybackRecoveryController();
    final run = controller.begin(resumePositionMs: 3_000)!;
    run.recordAttempt(
      const RecoveryAttempt(
        lineName: '备用线路',
        episode: 0,
        episodeName: '第01集',
        failure: RecoveryFailureKind.mediaCheck,
      ),
    );
    final text = recoveryDiagnostics(controller.snapshot);
    expect(text, contains('备用线路'));
    expect(text, contains('媒体检查失败'));
    expect(text, isNot(contains('http')));
    controller.dispose();
    expect(
      () => run.progress('迟到', phase: RecoveryPhase.confirmingPlayback),
      returnsNormally,
    );
    expect(controller.snapshot.phase, RecoveryPhase.detecting);
  });

  test('连续 20 次恢复与 10 次取消后编号递增且无活动任务', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    for (var i = 1; i <= 20; i++) {
      final run = controller.begin(resumePositionMs: i * 1_000)!;
      expect(run.attemptId, i);
      expect(controller.snapshot.phase, RecoveryPhase.detecting);
      run.fail(kind: RecoveryFailureKind.noCandidate, message: '失败');
      expect(controller.isActive, isFalse);
    }
    var lastId = controller.snapshot.attemptId;
    for (var i = 0; i < 10; i++) {
      final run = controller.begin(resumePositionMs: 0)!;
      expect(run.attemptId, greaterThan(lastId));
      lastId = run.attemptId;
      run.cancel();
      expect(controller.snapshot.phase, RecoveryPhase.cancelled);
      expect(controller.isActive, isFalse);
    }
    expect(controller.begin(resumePositionMs: 0)!.attemptId, lastId + 1);
  });

  test('恢复任务发布阶段和候选进度', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);

    final run = controller.begin(resumePositionMs: 12_000);
    expect(run, isNotNull);
    expect(controller.snapshot.phase, RecoveryPhase.detecting);
    expect(controller.snapshot.resumePositionMs, 12_000);

    run!.progress(
      '正在验证同片资源（1/12）',
      phase: RecoveryPhase.checkingAlternatives,
      completed: 1,
      total: 12,
    );
    run.recordAttempt(
      const RecoveryAttempt(
        lineName: '备用线路',
        episode: 2,
        failure: RecoveryFailureKind.mediaCheck,
      ),
    );

    expect(controller.snapshot.phase, RecoveryPhase.checkingAlternatives);
    expect(controller.snapshot.completed, 2);
    expect(controller.snapshot.total, 12);
    expect(controller.snapshot.attempts.single.lineName, '备用线路');
  });

  test('同一时间只允许一个恢复任务，完成后可以开始下一次', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);

    final first = controller.begin(resumePositionMs: 0)!;
    expect(controller.begin(resumePositionMs: 0), isNull);

    first.succeed(message: '已切换至备用线路', selectedLineName: '备用线路');
    expect(controller.isActive, isFalse);
    expect(controller.snapshot.phase, RecoveryPhase.succeeded);
    expect(controller.snapshot.selectedLineName, '备用线路');

    final second = controller.begin(resumePositionMs: 4_000);
    expect(second, isNotNull);
    expect(second!.attemptId, greaterThan(first.attemptId));
  });

  test('取消后迟到的状态更新不会覆盖取消结果', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);

    final run = controller.begin(resumePositionMs: 0)!;
    run.phase(RecoveryPhase.searchingSameFilm, message: '正在搜索同片资源…');
    run.cancel();
    final cancelledId = controller.snapshot.attemptId;
    run.succeed(message: '不应显示');
    run.progress('不应覆盖');

    expect(controller.snapshot.attemptId, cancelledId);
    expect(controller.snapshot.phase, RecoveryPhase.cancelled);
    expect(controller.snapshot.message, '已取消恢复');
    expect(controller.isActive, isFalse);
  });
}
