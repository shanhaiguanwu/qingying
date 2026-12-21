import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/playback_recovery.dart';

/// Shared, non-modal recovery center used by the normal player and the
/// fullscreen route. It renders only the controller snapshot; playback and
/// recovery decisions stay in MoviePage.
class PlaybackRecoveryPanel extends StatefulWidget {
  final RecoverySnapshot snapshot;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onContinueSearch;
  final VoidCallback? onChooseLine;
  final VoidCallback? onChooseEpisode;
  final VoidCallback? onPreferLine;
  final VoidCallback? onDismiss;
  final bool preferredLine;
  final bool fullscreen;

  const PlaybackRecoveryPanel({
    super.key,
    required this.snapshot,
    this.onCancel,
    this.onRetry,
    this.onContinueSearch,
    this.onChooseLine,
    this.onChooseEpisode,
    this.onPreferLine,
    this.onDismiss,
    this.preferredLine = false,
    this.fullscreen = false,
  });

  @override
  State<PlaybackRecoveryPanel> createState() => _PlaybackRecoveryPanelState();
}

class _PlaybackRecoveryPanelState extends State<PlaybackRecoveryPanel> {
  bool expanded = false;

  @override
  void didUpdateWidget(covariant PlaybackRecoveryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshot.attemptId != widget.snapshot.attemptId ||
        oldWidget.snapshot.phase != widget.snapshot.phase) {
      expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final scheme = Theme.of(context).colorScheme;
    final dark = widget.fullscreen || Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? Colors.white : scheme.onSurface;
    final muted = foreground.withValues(alpha: .72);
    final active = snapshot.isActive;
    final succeeded = snapshot.phase == RecoveryPhase.succeeded;
    final cancelled = snapshot.phase == RecoveryPhase.cancelled;
    final failed = snapshot.phase == RecoveryPhase.failed || cancelled;
    final title = succeeded
        ? '已恢复播放'
        : cancelled
        ? '已取消恢复'
        : failed
        ? '恢复失败'
        : '正在恢复播放';
    final accent = succeeded
        ? Colors.greenAccent
        : failed
        ? Colors.orangeAccent
        : Colors.lightBlueAccent;
    final background = widget.fullscreen
        ? Colors.black.withValues(alpha: .86)
        : failed
        ? scheme.errorContainer
        : scheme.surfaceContainerHigh;
    final panelForeground = widget.fullscreen ? Colors.white : foreground;

    return Card(
      key: const ValueKey('playback-recovery-panel'),
      color: background,
      elevation: widget.fullscreen ? 8 : 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: EdgeInsets.all(widget.fullscreen ? 10 : 14),
        child: DefaultTextStyle(
          style: TextStyle(color: panelForeground, fontSize: 13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (active)
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: accent,
                      ),
                    )
                  else
                    Icon(
                      succeeded
                          ? Icons.check_circle_outline
                          : cancelled
                          ? Icons.cancel_outlined
                          : Icons.warning_amber_rounded,
                      size: 20,
                      color: accent,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: panelForeground,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  if (!active && snapshot.attemptId > 0)
                    Text(
                      '任务 #${snapshot.attemptId}',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                ],
              ),
              if (snapshot.message.isNotEmpty && snapshot.message != title) ...[
                const SizedBox(height: 6),
                Text(snapshot.message, style: TextStyle(color: muted)),
              ],
              if (active && snapshot.total > 0) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: snapshot.total == 0
                      ? null
                      : (snapshot.completed / snapshot.total).clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: muted.withValues(alpha: .22),
                  color: accent,
                ),
                const SizedBox(height: 5),
                Text(
                  '${recoveryPhaseLabel(snapshot.phase)} · 已检查 ${snapshot.completed}/${snapshot.total}',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
              if (succeeded) ...[
                const SizedBox(height: 8),
                Text(
                  '线路：${snapshot.selectedLineName ?? '当前线路'} · ${snapshot.episodeName ?? '当前集'} · 续播位置 ${recoveryDurationLabel(snapshot.resumePositionMs)}',
                  style: TextStyle(color: muted),
                ),
              ],
              if (failed) ...[
                const SizedBox(height: 6),
                Text(
                  '${recoveryFailureLabel(snapshot.failure)} · 已检查 ${snapshot.completed}/${snapshot.total}',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
              if (active) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    TextButton(
                      key: const ValueKey('recovery-cancel'),
                      onPressed: widget.onCancel,
                      child: const Text('取消恢复'),
                    ),
                  ],
                ),
              ],
              if (failed) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    if (widget.onRetry != null)
                      TextButton(
                        key: const ValueKey('recovery-retry'),
                        onPressed: widget.onRetry,
                        child: const Text('重新连接'),
                      ),
                    if (widget.onContinueSearch != null)
                      TextButton(
                        key: const ValueKey('recovery-search-more'),
                        onPressed: widget.onContinueSearch,
                        child: const Text('继续搜索'),
                      ),
                    if (widget.onChooseLine != null)
                      TextButton(
                        key: const ValueKey('recovery-choose-line'),
                        onPressed: widget.onChooseLine,
                        child: const Text('选择线路'),
                      ),
                    if (widget.onChooseEpisode != null)
                      TextButton(
                        key: const ValueKey('recovery-choose-episode'),
                        onPressed: widget.onChooseEpisode,
                        child: const Text('重新选集'),
                      ),
                    TextButton(
                      key: const ValueKey('recovery-copy-diagnostics'),
                      onPressed: () {
                        final text = recoveryDiagnostics(snapshot);
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('已复制恢复诊断')),
                        );
                      },
                      child: const Text('复制诊断'),
                    ),
                  ],
                ),
              ],
              if (succeeded) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    if (widget.onPreferLine != null)
                      TextButton(
                        key: const ValueKey('recovery-prefer-line'),
                        onPressed: widget.preferredLine
                            ? null
                            : widget.onPreferLine,
                        child: Text(
                          widget.preferredLine ? '已设为本片优先线路' : '设为本片优先线路',
                        ),
                      ),
                    if (widget.onDismiss != null)
                      TextButton(
                        key: const ValueKey('recovery-dismiss'),
                        onPressed: widget.onDismiss,
                        child: const Text('关闭'),
                      ),
                  ],
                ),
              ],
              if (snapshot.attempts.isNotEmpty) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const ValueKey('recovery-details-toggle'),
                    onPressed: () => setState(() => expanded = !expanded),
                    child: Text(expanded ? '收起详情' : '查看详情'),
                  ),
                ),
                if (expanded)
                  for (final attempt in snapshot.attempts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '${attempt.lineName} · ${attempt.episodeName.isEmpty ? '第${attempt.episode + 1}集' : attempt.episodeName} · ${attempt.failure == null ? '播放确认通过' : recoveryFailureLabel(attempt.failure)}',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
