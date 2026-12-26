import 'package:qingying/ui/qy_primitives.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/platform/playback_recovery.dart';
import 'package:qingying/ui/playback_recovery_panel.dart';

Future<void> _pump(
  WidgetTester tester,
  PlaybackRecoveryController controller, {
  bool fullscreen = false,
  bool preferredLine = false,
  VoidCallback? onRetry,
  VoidCallback? onContinueSearch,
  VoidCallback? onChooseLine,
  VoidCallback? onChooseEpisode,
  VoidCallback? onPreferLine,
  VoidCallback? onDismiss,
}) => tester.pumpWidget(
  MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(
      body: SingleChildScrollView(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => PlaybackRecoveryPanel(
            snapshot: controller.snapshot,
            fullscreen: fullscreen,
            preferredLine: preferredLine,
            onRetry: onRetry,
            onContinueSearch: onContinueSearch,
            onChooseLine: onChooseLine,
            onChooseEpisode: onChooseEpisode,
            onPreferLine: onPreferLine,
            onDismiss: onDismiss,
            onCancel: controller.cancel,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('W01/W04 恢复中显示阶段进度，点击取消后迟到的成功无效', (tester) async {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    final run = controller.begin(
      resumePositionMs: 12_000,
      episodeName: '第02集',
    )!;
    run.progress(
      '正在检查备用线路…',
      phase: RecoveryPhase.checkingAlternatives,
      completed: 1,
      total: 12,
    );
    await _pump(tester, controller);
    expect(tester.widget<QyAlert>(find.byType(QyAlert)).tone, QyTone.brand);
    expect(find.text('正在恢复播放'), findsOneWidget);
    expect(find.textContaining('检查备用线路 · 已检查 1/12'), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-retry')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('recovery-cancel')));
    await tester.pump();
    expect(find.text('已取消恢复'), findsOneWidget);
    run.succeed(message: '不应显示', selectedLineName: '不应采用');
    await tester.pump();
    expect(find.text('已取消恢复'), findsOneWidget);
    expect(find.textContaining('不应采用'), findsNothing);
    expect(controller.snapshot.phase, RecoveryPhase.cancelled);
  });

  testWidgets('W02 恢复成功显示线路、集数、续播位置和可展开详情', (tester) async {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    final run = controller.begin(
      resumePositionMs: 12_000,
      episodeName: '第02集',
    )!;
    run.progress('正在验证同片资源（1/12）', total: 12);
    run.recordAttempt(
      const RecoveryAttempt(lineName: '备用线路', episode: 1, episodeName: '第02集'),
    );
    run.succeed(message: '已切换至备用线路', selectedLineName: '备用线路');
    await _pump(tester, controller, onPreferLine: () {}, onDismiss: () {});

    expect(find.text('已恢复播放'), findsOneWidget);
    expect(find.textContaining('线路：备用线路 · 第02集 · 续播位置 00:12'), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-prefer-line')), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-dismiss')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('recovery-details-toggle')));
    await tester.pump();
    expect(find.textContaining('备用线路 · 第02集 · 播放确认通过'), findsOneWidget);
  });

  testWidgets('W03/W07 恢复失败显示类别、候选数和手动操作入口', (tester) async {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    final run = controller.begin(resumePositionMs: 12_000)!;
    run.progress('正在验证同片资源（1/12）', total: 12);
    run.recordAttempt(
      const RecoveryAttempt(
        lineName: '媒体故障线路',
        episode: 0,
        episodeName: '第01集',
        failure: RecoveryFailureKind.mediaCheck,
      ),
    );
    run.fail(kind: RecoveryFailureKind.mediaCheck, message: '候选媒体未通过可用性检查');
    var retry = 0, search = 0, chooseLine = 0, chooseEpisode = 0;
    await _pump(
      tester,
      controller,
      onRetry: () => retry++,
      onContinueSearch: () => search++,
      onChooseLine: () => chooseLine++,
      onChooseEpisode: () => chooseEpisode++,
    );
    expect(find.text('恢复失败'), findsOneWidget);
    expect(find.textContaining('媒体检查失败 · 已检查 1/12'), findsOneWidget);
    expect(find.text('重新连接'), findsOneWidget);
    expect(find.text('继续搜索'), findsOneWidget);
    expect(find.text('选择线路'), findsOneWidget);
    expect(find.text('重新选集'), findsOneWidget);
    expect(find.text('复制诊断'), findsOneWidget);
    await tester.tap(find.text('重新连接'));
    await tester.tap(find.text('继续搜索'));
    await tester.tap(find.text('选择线路'));
    await tester.tap(find.text('重新选集'));
    expect([retry, search, chooseLine, chooseEpisode], [1, 1, 1, 1]);
  });

  testWidgets('W05 普通页与全屏读取同一控制器状态并在变更时同步', (tester) async {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    final run = controller.begin(resumePositionMs: 8_000)!;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            for (final fullscreen in [false, true])
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) => PlaybackRecoveryPanel(
                  snapshot: controller.snapshot,
                  fullscreen: fullscreen,
                ),
              ),
          ],
        ),
      ),
    );
    run.progress(
      '正在检查备用线路…',
      phase: RecoveryPhase.checkingAlternatives,
      completed: 1,
      total: 12,
    );
    await tester.pump();
    expect(find.text('正在恢复播放'), findsNWidgets(2));
    expect(find.textContaining('检查备用线路 · 已检查 1/12'), findsNWidgets(2));
    run.progress(
      '正在确认播放画面…',
      phase: RecoveryPhase.confirmingPlayback,
      completed: 2,
      total: 12,
    );
    await tester.pump();
    expect(find.textContaining('确认播放 · 已检查 2/12'), findsNWidgets(2));
  });

  testWidgets('W06 重复点击不会创建第二个恢复任务', (tester) async {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    var starts = 0;
    void retry() {
      if (controller.begin(resumePositionMs: 100) != null) starts++;
    }

    final first = controller.begin(resumePositionMs: 100)!;
    first.fail(kind: RecoveryFailureKind.noCandidate, message: '没有可用线路');
    await _pump(tester, controller, onRetry: retry);
    await tester.tap(find.byKey(const ValueKey('recovery-retry')));
    await tester.tap(find.byKey(const ValueKey('recovery-retry')));
    expect(starts, 1);
    expect(controller.isActive, isTrue);
  });

  testWidgets('W07 无可用线路时显示明确原因和手动选线入口', (tester) async {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    final run = controller.begin(resumePositionMs: 1_000)!;
    run.fail(
      kind: RecoveryFailureKind.noCandidate,
      message: '所有线路均未找到当前集数的可用资源',
    );
    var chooseLine = 0;
    await _pump(tester, controller, onChooseLine: () => chooseLine++);
    expect(find.text('恢复失败'), findsOneWidget);
    expect(find.textContaining('没有可用候选'), findsOneWidget);
    expect(find.text('所有线路均未找到当前集数的可用资源'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('recovery-choose-line')));
    expect(chooseLine, 1);
  });

  test('恢复诊断只包含稳定分类与候选摘要', () {
    final controller = PlaybackRecoveryController();
    addTearDown(controller.dispose);
    final run = controller.begin(
      resumePositionMs: 90_000,
      episodeName: '第02集',
    )!;
    run.recordAttempt(
      const RecoveryAttempt(
        lineName: '备用线路',
        episode: 1,
        episodeName: '第02集',
        failure: RecoveryFailureKind.playbackConfirm,
      ),
    );
    run.fail(
      kind: RecoveryFailureKind.playbackConfirm,
      message: '候选媒体未能确认实际播放',
    );
    final text = recoveryDiagnostics(controller.snapshot);
    expect(text, contains('播放确认失败'));
    expect(text, contains('备用线路'));
    expect(text, contains('第02集'));
    expect(text, isNot(contains('http')));
    expect(text, isNot(contains('token')));
  });
}
