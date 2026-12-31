import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/catalog_diagnostics.dart';

Future<double> catalogLatency(Future<void> Function() request) async {
  final timer = Stopwatch()..start();
  await request();
  return timer.elapsedMicroseconds / 1000;
}

typedef SpeedTestDiagnosticsBuilder =
    String Function(
      Map<String, double?> results,
      Map<String, ClassifiedError> errors,
    );

Future<String?> showSpeedTest(
  BuildContext context, {
  required String title,
  required Map<String, Future<double> Function()> tasks,
  required bool media,
  SpeedTestDiagnosticsBuilder? diagnosticsBuilder,
}) => showDialog<String>(
  context: context,
  builder: (_) => _SpeedTest(
    title: title,
    tasks: tasks,
    media: media,
    diagnosticsBuilder: diagnosticsBuilder,
  ),
);

class _SpeedTest extends StatefulWidget {
  final String title;
  final Map<String, Future<double> Function()> tasks;
  final bool media;
  final SpeedTestDiagnosticsBuilder? diagnosticsBuilder;
  const _SpeedTest({
    required this.title,
    required this.tasks,
    required this.media,
    this.diagnosticsBuilder,
  });

  @override
  State<_SpeedTest> createState() => _SpeedTestState();
}

class _SpeedTestState extends State<_SpeedTest> {
  final results = <String, double?>{};
  final errors = <String, ClassifiedError>{};
  String? running;
  bool busy = false;
  bool closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !closed) unawaited(_run());
    });
  }

  @override
  void dispose() {
    closed = true;
    super.dispose();
  }

  Future<void> _run() async {
    if (busy) return;
    setState(() {
      busy = true;
      results.clear();
      errors.clear();
    });
    Future<void> probe(String name) async {
      if (closed || !mounted) return;
      if (widget.media) setState(() => running = name);
      double? value;
      ClassifiedError? failure;
      try {
        value = await widget.tasks[name]!().timeout(
          Duration(seconds: widget.media ? 14 : 10),
        );
      } on Object catch (error) {
        // A single unavailable site must not block the remaining samples.
        failure = classifyNetworkError(error);
      }
      if (mounted && !closed) {
        setState(() {
          results[name] = value;
          if (failure != null) errors[name] = failure;
        });
      }
    }

    if (widget.media) {
      // Avoid making multiple media streams compete with each other.
      for (final name in widget.tasks.keys) {
        if (closed || !mounted || ModalRoute.of(context)?.isCurrent == false) {
          break;
        }
        await probe(name);
      }
    } else {
      await Future.wait(widget.tasks.keys.map(probe));
    }
    if (mounted && !closed) {
      setState(() {
        busy = false;
        running = null;
      });
    }
  }

  void finish([String? name]) {
    closed = true;
    Navigator.of(context).pop(name);
  }

  Future<void> _copyDiagnostics() async {
    final builder = widget.diagnosticsBuilder;
    if (builder == null) return;
    final text = builder(Map.unmodifiable(results), Map.unmodifiable(errors));
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制脱敏诊断'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ok = results.keys.where((key) => results[key] != null).toList()
      ..sort(
        (a, b) => widget.media
            ? results[b]!.compareTo(results[a]!)
            : results[a]!.compareTo(results[b]!),
      );
    String label(String key) {
      if (!results.containsKey(key)) {
        return !widget.media || running == key ? '测速中…' : '等待中';
      }
      final v = results[key];
      if (v == null) {
        if (widget.media) return '未连通';
        final err = errors[key];
        return err == null ? '未连通' : '未连通 · ${err.shortText}\n${err.hint}';
      }
      return widget.media ? '${v.toStringAsFixed(2)} Mbps' : '${v.round()} ms';
    }

    final diagnosticsText = !widget.media && widget.diagnosticsBuilder != null
        ? widget.diagnosticsBuilder!(
            Map.unmodifiable(results),
            Map.unmodifiable(errors),
          )
        : null;

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.media
                    ? '逐条读取当前集的媒体样本，每条最多 512 KiB，另有解析和检查流量。点已测线路可续播。'
                    : '测量请求目录到返回有效结果的耗时，并记录脱敏后的失败分类。视频速度请在选集旁测量。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: widget.tasks.isEmpty
                    ? 1
                    : results.length / widget.tasks.length,
              ),
              for (final key in widget.tasks.keys)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(key),
                  subtitle: Text(label(key)),
                  trailing: !busy && ok.firstOrNull == key
                      ? const Text('最快')
                      : null,
                  onTap: widget.media && results[key] != null
                      ? () => finish(key)
                      : null,
                ),
              if (diagnosticsText != null) ...[
                const Divider(height: 20),
                Text(
                  '目录与封面脱敏诊断',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Container(
                  key: const ValueKey('catalog-diagnostics-summary'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest.withValues(alpha: .5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    diagnosticsText,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (diagnosticsText != null)
          TextButton(
            key: const ValueKey('catalog-diagnostics-copy'),
            onPressed: _copyDiagnostics,
            child: const Text('复制诊断'),
          ),
        TextButton(onPressed: () => finish(), child: const Text('关闭')),
        FilledButton(onPressed: busy ? null : _run, child: const Text('重新测速')),
      ],
    );
  }
}
