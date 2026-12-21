import 'dart:async';

import 'package:flutter/material.dart';

import '../app_updater.dart';
import '../data/release_update.dart';

String updateStatusSubtitle(AppUpdater updater) {
  switch (updater.status) {
    case AppUpdateStatus.idle:
      return '当前版本 ${ReleaseVersion.current.label} · 点击检查 GitHub Release 更新';
    case AppUpdateStatus.checking:
      return '正在检查更新… · 当前版本 ${ReleaseVersion.current.label}';
    case AppUpdateStatus.upToDate:
      return '已是最新版本 ${ReleaseVersion.current.label}';
    case AppUpdateStatus.available:
      return '发现新版本 ${updater.release!.version.label}，点击查看';
    case AppUpdateStatus.downloading:
      final progress = updater.downloadProgress;
      return progress == null
          ? '正在下载更新…'
          : '正在下载更新 ${(progress * 100).round()}%';
    case AppUpdateStatus.ready:
      return updater.platform == ReleasePlatform.windows
          ? '新版本 ${updater.release!.version.label} 已下载，点击运行安装程序'
          : '新版本 ${updater.release!.version.label} 已下载，点击安装';
    case AppUpdateStatus.failed:
      return updater.hasUpdate ? '更新下载未完成，点击重试' : '检查更新失败，点击重试';
  }
}

String updateInstallActionLabel(AppUpdater updater) =>
    updater.platform == ReleasePlatform.windows ? '运行安装程序' : '安装更新';

String updateDownloadActionLabel(AppUpdater updater) =>
    updater.platform == ReleasePlatform.windows ? '下载更新' : '下载并安装';

String updateCheckActionLabel(AppUpdater updater) {
  if (updater.isDownloading) return '查看下载进度';
  if (updater.isReady) return '查看已下载的更新';
  return '检查更新';
}

String updateInstallNote(AppUpdater updater) =>
    updater.platform == ReleasePlatform.windows
    ? '安装包已下载，SHA-256 校验通过，可以运行安装程序。'
    : '安装包已下载，SHA-256 与签名证书校验通过，可以安装。';

String updateIntegrityNote(AppUpdater updater) =>
    updater.platform == ReleasePlatform.windows
    ? '更新会保留现有设置；Windows 安装程序将关闭并重新打开应用以完成更新，请先结束正在进行的播放或操作。'
          '即使使用镜像，也需直连 GitHub 官方仓库获取 SHA-256 校验清单。'
          '使用 HTTP 或不可信镜像可能被篡改、泄露更新请求或无法连接。'
          '本安装包未进行代码签名，请确认来源可信。'
    : '更新会保留现有设置，由系统确认覆盖安装；请勿先卸载。'
          '检查更新前会核对官方正式签名证书；下载后会核对新安装包的'
          '签名证书、包名、构建号和 SHA-256。最终签名校验仍由 '
          'Android 系统安装器完成；使用 HTTP 或不可信镜像可能被篡改、'
          '泄露更新请求或无法连接。';

String updateSourceName(UpdateChannel channel) {
  switch (channel.id) {
    case 'official':
      return 'GitHub 官方直连';
    case 'custom':
      return '自定义镜像（${channel.prefix}）';
    default:
      return '国内镜像（gh-proxy.com）';
  }
}

String formatUpdateBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

final Expando<bool> _updateDialogOpen = Expando<bool>();

/// Shows the update dialog. Dismissing an available (not downloaded) update
/// remembers this build so only a newer release prompts again at launch.
Future<void> showUpdateDialog(BuildContext context, AppUpdater updater) async {
  if (!context.mounted || _updateDialogOpen[updater] == true) return;
  _updateDialogOpen[updater] = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _UpdateDialog(updater: updater),
    );
    if (updater.status == AppUpdateStatus.available && updater.hasUpdate) {
      await updater.postponeCurrent();
    }
  } finally {
    _updateDialogOpen[updater] = false;
  }
}

class _UpdateDialog extends StatelessWidget {
  const _UpdateDialog({required this.updater});

  final AppUpdater updater;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final release = updater.release;
        final status = updater.status;
        final colors = Theme.of(context).colorScheme;
        if (release == null) {
          return AlertDialog(
            title: const Text('应用更新'),
            content: Text(updater.error ?? '暂时没有可用的更新信息。'),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('关闭'),
              ),
            ],
          );
        }
        final downloading = status == AppUpdateStatus.downloading;
        final ready = status == AppUpdateStatus.ready;
        final failed = status == AppUpdateStatus.failed;
        final source = updater.sourceChannel;
        final fellBack = updater.sourceFallbackUsed;
        final title = ready
            ? '更新已下载'
            : failed
            ? '更新未完成'
            : '发现新版本 ${release.version.label}';
        return AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '当前版本 ${ReleaseVersion.current.label}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (ready || failed) ...[
                    const SizedBox(height: 4),
                    Text(
                      '新版本 ${release.version.label}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ],
                  if (release.title.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      release.title,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    '来源：${updateSourceName(source)}${fellBack ? '（自动回退）' : ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (downloading) ...[
                    const SizedBox(height: 16),
                    LinearProgressIndicator(value: updater.downloadProgress),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (updater.totalBytes > 0)
                          '${formatUpdateBytes(updater.receivedBytes)} / '
                              '${formatUpdateBytes(updater.totalBytes)}',
                        if (updater.totalBytes == 0)
                          '已下载 ${formatUpdateBytes(updater.receivedBytes)}',
                        if (updater.downloadProgress != null)
                          '${(updater.downloadProgress! * 100).round()}%',
                      ].join(' · '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '关闭弹窗不会中断应用内的下载，进度可在设置中查看。'
                      '退出或系统回收应用会中断下载；之后再次点“${updateDownloadActionLabel(updater)}”会重试，'
                      '更新源支持时从断点续传。',
                    ),
                  ],
                  if (failed) ...[
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        updater.error ?? '下载更新失败，请重试。',
                        style: TextStyle(color: colors.onErrorContainer),
                      ),
                    ),
                  ],
                  if (ready) ...[
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(updateInstallNote(updater)),
                    ),
                  ],
                  if (ready && updater.installHint != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      updater.installHint!,
                      style: TextStyle(color: colors.primary),
                    ),
                  ],
                  if (release.notes.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text('更新内容', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(release.notes, style: const TextStyle(height: 1.45)),
                  ],
                  const SizedBox(height: 14),
                  Text(
                    updateIntegrityNote(updater),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          actions: _actions(context, status, failed, ready, downloading),
        );
      },
    );
  }

  List<Widget> _actions(
    BuildContext context,
    AppUpdateStatus status,
    bool failed,
    bool ready,
    bool downloading,
  ) {
    if (downloading) {
      return [
        TextButton(
          onPressed: updater.cancelDownload,
          child: const Text('取消下载'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭弹窗'),
        ),
      ];
    }
    if (ready) {
      return [
        TextButton(
          onPressed: () => unawaited(_postponeAndClose(context)),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: () => unawaited(updater.installUpdate()),
          child: Text(updateInstallActionLabel(updater)),
        ),
      ];
    }
    if (failed && updater.hasUpdate) {
      return [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => unawaited(updater.download()),
          child: const Text('重试下载'),
        ),
      ];
    }
    if (status == AppUpdateStatus.available) {
      return [
        TextButton(
          onPressed: () => unawaited(_postponeAndClose(context)),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: () => unawaited(updater.download()),
          child: Text(updateDownloadActionLabel(updater)),
        ),
      ];
    }
    return [
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('关闭'),
      ),
    ];
  }

  Future<void> _postponeAndClose(BuildContext context) async {
    await updater.postponeCurrent();
    if (context.mounted) Navigator.of(context).pop();
  }
}

Future<UpdateChannel?> showUpdateChannelDialog(
  BuildContext context,
  AppUpdater updater,
) {
  return showDialog<UpdateChannel>(
    context: context,
    builder: (_) => _UpdateChannelDialog(updater: updater),
  );
}

class _UpdateChannelDialog extends StatefulWidget {
  const _UpdateChannelDialog({required this.updater});

  final AppUpdater updater;

  @override
  State<_UpdateChannelDialog> createState() => _UpdateChannelDialogState();
}

class _UpdateChannelDialogState extends State<_UpdateChannelDialog> {
  late String _selected;
  late final TextEditingController _custom;
  String? _customError;

  @override
  void initState() {
    super.initState();
    final channel = widget.updater.channel;
    _selected = channel.id;
    _custom = TextEditingController(
      text: widget.updater.customMirror.isEmpty
          ? UpdateChannel.domestic.prefix
          : widget.updater.customMirror,
    );
  }

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  void _save() {
    UpdateChannel chosen;
    if (_selected == 'official') {
      chosen = UpdateChannel.official;
    } else if (_selected == 'custom') {
      final normalized = UpdateChannel.normalizeCustomPrefix(_custom.text);
      if (normalized == null) {
        setState(() => _customError = '请填写有效的 http(s) 镜像前缀地址');
        return;
      }
      chosen = UpdateChannel.custom(normalized);
    } else {
      chosen = UpdateChannel.domestic;
    }
    Navigator.of(context).pop(chosen);
  }

  Widget _option(String id, String title, String subtitle) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        _selected == id
            ? Icons.radio_button_checked
            : Icons.radio_button_unchecked,
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      onTap: () => setState(() {
        _selected = id;
        _customError = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('更新通道'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _option(
                'domestic',
                '国内镜像（默认）',
                '优先通过 gh-proxy.com 连接；不可用时回退 GitHub 官方直连。',
              ),
              _option('official', 'GitHub 官方直连', '直接访问 github.com，不使用第三方镜像。'),
              _option('custom', '自定义镜像', '填写 GitHub 加速镜像前缀，适合使用其他可用镜像。'),
              const SizedBox(height: 8),
              TextField(
                controller: _custom,
                enabled: _selected == 'custom',
                keyboardType: TextInputType.url,
                onChanged: (_) {
                  if (_customError != null) setState(() => _customError = null);
                },
                decoration: InputDecoration(
                  labelText: '镜像前缀',
                  hintText: 'https://gh-proxy.com/',
                  helperText: '将完整 GitHub 链接接在该前缀之后；例如 https://gh-proxy.com/',
                  helperMaxLines: 3,
                  errorText: _customError,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.updater.platform == ReleasePlatform.windows
                    ? '即使使用镜像，也需直连 GitHub 官方仓库获取 SHA-256 校验清单。'
                          '本 Windows 安装包未进行代码签名。请仅使用可信镜像。'
                    : 'SHA-256 来自所选更新通道，只用于完整性校验，不能证明发布者身份；'
                          '安装前 Android 还会验证应用签名。使用 HTTP 或不可信镜像可能被篡改、泄露更新请求或无法连接。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
