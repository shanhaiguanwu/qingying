import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../data/playback_recovery_memory.dart';
import '../data/source_recovery.dart';
import '../domain/models.dart';
import '../platform/video_quality.dart';
import 'theme.dart';
import 'qy_primitives.dart';

typedef PlaybackSelection = (int line, int episode, bool resume);

/// Latest lightweight state read by the always-open picker route. Static
/// constructor arguments remain the default snapshot for direct callers.
class PlaybackPickerSnapshot {
  final Film film;
  final int line;
  final int episode;
  final String? statusText;
  final VoidCallback? onRetry;

  const PlaybackPickerSnapshot({
    required this.film,
    required this.line,
    required this.episode,
    this.statusText,
    this.onRetry,
  });
}

const playbackRates = [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0];

/// Keep the actual provider and index for every episode. Only numbered
/// episodes can be inserted into another line's sequence.
List<PlaybackSelection> episodeChoices(Film film, int line) {
  final current = film.lines[line];
  final normal = [
    for (var i = 0; i < current.episodes.length; i++) (line, i, false),
  ];
  if (!film.lines.any((l) => l.metadata['primaryId'] != null) ||
      normal.isEmpty) {
    return normal;
  }
  final byNumber = <int, PlaybackSelection>{};
  for (final item in normal) {
    final number = episodeNumber(current.episodes[item.$2].name);
    if (number == null || byNumber.containsKey(number)) return normal;
    byNumber[number] = item;
  }
  for (var l = 0; l < film.lines.length; l++) {
    if (l == line) continue;
    final list = film.lines[l].episodes;
    final unique = <int, int?>{};
    for (var i = 0; i < list.length; i++) {
      final n = episodeNumber(list[i].name);
      if (n != null && list[i].url.isNotEmpty) {
        unique[n] = unique.containsKey(n) ? null : i;
      }
    }
    for (final e in unique.entries) {
      if (e.value != null) {
        byNumber.putIfAbsent(e.key, () => (l, e.value!, false));
      }
    }
  }
  final numbers = byNumber.keys.toList()..sort();
  return [for (final n in numbers) byNumber[n]!];
}

/// Keep the original indices for the player and history. The active route wins
/// when multiple providers return the same media for the current episode.
List<PlaybackSelection> playbackSources(
  Film film,
  int line,
  int episode, {
  bool Function(int lineIndex)? allowLine,
}) {
  if (line < 0 || line >= film.lines.length) return const [];
  final current = film.lines[line];
  if (episode < 0 || episode >= current.episodes.length) return const [];
  final result = <PlaybackSelection>[
    if (allowLine == null || allowLine(line)) (line, episode, true),
  ];
  for (var i = 0; i < film.lines.length; i++) {
    if (i == line) continue;
    if (allowLine != null && !allowLine(i)) continue;
    final candidate = film.lines[i];
    final match = recoveryEpisode(current, episode, candidate);
    if (match < 0) continue;
    final media = candidate.episodes[match];
    if (media.url.trim().isEmpty) continue;
    final duplicate = result.any((entry) {
      final other = film.lines[entry.$1];
      final old = other.episodes[entry.$2];
      if (media.url != old.url || !mapEquals(media.headers, old.headers)) {
        return false;
      }
      // Different parsers can turn the same opaque ID into different URLs.
      return (candidate.metadata['siteId'] != null &&
              other.metadata['siteId'] != null) ||
          mapEquals(candidate.metadata, other.metadata);
    });
    if (!duplicate) result.add((i, match, true));
  }
  return result;
}

typedef PlaybackSelectionValidator =
    bool Function(PlaybackSelection selection, PlaybackPickerSnapshot snapshot);

bool _sameLineIdentity(PlayLine a, PlayLine b) =>
    a.name == b.name &&
    playbackLineKey(a) == playbackLineKey(b) &&
    mapEquals(a.metadata, b.metadata);

bool _sameMediaIdentity(Episode a, Episode b) =>
    a.name == b.name && a.url == b.url && mapEquals(a.headers, b.headers);

/// Maps a selection taken from an older [fromFilm] snapshot onto [latest] by
/// stable line, metadata and episode-media identity instead of display index.
/// Returns null when the candidate was removed, is no longer offered for the
/// current episode, or expired from [allowLine].
PlaybackSelection? resolvePlaybackSelection({
  required PlaybackPickerSnapshot latest,
  required Film fromFilm,
  required PlaybackSelection selection,
  bool Function(int lineIndex)? allowLine,
}) {
  if (selection.$1 < 0 || selection.$1 >= fromFilm.lines.length) return null;
  final fromLine = fromFilm.lines[selection.$1];
  if (selection.$2 < 0 || selection.$2 >= fromLine.episodes.length) return null;
  final fromMedia = fromLine.episodes[selection.$2];
  final latestFilm = latest.film;
  if (latest.line < 0 || latest.line >= latestFilm.lines.length) return null;
  final currentLine = latestFilm.lines[latest.line];
  if (latest.episode < 0 || latest.episode >= currentLine.episodes.length) {
    return null;
  }
  if (selection.$3) {
    for (final item in playbackSources(
      latestFilm,
      latest.line,
      latest.episode,
      allowLine: allowLine,
    )) {
      final line = latestFilm.lines[item.$1];
      if (!_sameLineIdentity(fromLine, line)) continue;
      if (!_sameMediaIdentity(fromMedia, line.episodes[item.$2])) continue;
      return item;
    }
    return null;
  }
  for (final choice in episodeChoices(latestFilm, latest.line)) {
    if (choice.$3) continue;
    final line = latestFilm.lines[choice.$1];
    if (!_sameLineIdentity(fromLine, line)) continue;
    if (!_sameMediaIdentity(fromMedia, line.episodes[choice.$2])) continue;
    return (choice.$1, choice.$2, false);
  }
  return null;
}

/// 面板之间互相切换时用它占位，区别于真实的选集结果。
class _SwitchPanel {
  const _SwitchPanel(this.toSources);
  final bool toSources;
}

Future<PlaybackSelection?> showPlaybackPicker({
  required BuildContext context,
  required Film film,
  required int line,
  required int episode,
  required bool fullscreen,
  bool chooseSource = false,
  bool Function(int lineIndex)? allowLine,
  Listenable? updates,
  String? statusText,
  VoidCallback? onRetry,
  PlaybackPickerSnapshot Function()? readSnapshot,
  PlaybackSelectionValidator? validateSelection,
}) async {
  var mode = chooseSource;
  while (true) {
    final result = await _openPicker(
      context: context,
      film: film,
      line: line,
      episode: episode,
      fullscreen: fullscreen,
      chooseSource: mode,
      allowLine: allowLine,
      updates: updates,
      statusText: statusText,
      onRetry: onRetry,
      readSnapshot: readSnapshot,
      validateSelection: validateSelection,
    );
    if (result is! _SwitchPanel) return result as PlaybackSelection?;
    if (!context.mounted) return null;
    mode = result.toSources;
  }
}

Future<Object?> _openPicker({
  required BuildContext context,
  required Film film,
  required int line,
  required int episode,
  required bool fullscreen,
  required bool chooseSource,
  bool Function(int lineIndex)? allowLine,
  Listenable? updates,
  String? statusText,
  VoidCallback? onRetry,
  PlaybackPickerSnapshot Function()? readSnapshot,
  PlaybackSelectionValidator? validateSelection,
}) {
  Widget picker(BuildContext context, {bool showTitle = true}) => Builder(
    builder: (context) => Theme(
      data: panelTheme(Theme.of(context)),
      child: PlaybackPicker(
        film: film,
        line: line,
        episode: episode,
        chooseSource: chooseSource,
        showTitle: showTitle,
        allowLine: allowLine,
        updates: updates,
        statusText: statusText,
        onRetry: onRetry,
        readSnapshot: readSnapshot,
        validateSelection: validateSelection,
        onSwitchToSource: () =>
            Navigator.of(context).pop(const _SwitchPanel(true)),
        onSwitchToEpisodes: () =>
            Navigator.of(context).pop(const _SwitchPanel(false)),
        onSelected: (selection) => Navigator.of(context).pop(selection),
      ),
    ),
  );

  if (!fullscreen) {
    // 路由类型放宽到 Object?，否则切换面板时弹出的标记会被运行时拒绝。
    return showQySheet<Object?>(
      context: context,
      scroll: false,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: chooseSource ? null : MediaQuery.sizeOf(context).height * .78,
          child: picker(context),
        ),
      ),
    );
  }
  return showFullscreenSideDrawer<Object?>(
    context: context,
    title: chooseSource ? '播放源' : '选集',
    panelKey: ValueKey(
      chooseSource ? 'fullscreen_source_drawer' : 'fullscreen_episode_drawer',
    ),
    builder: (context) => picker(context, showTitle: false),
  );
}

/// 全屏右侧渐变透明抽屉：统一供选集、播放源、清晰度、画质与倍速复用。
Future<T?> showFullscreenSideDrawer<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  Key? panelKey,
}) {
  final darkPanel = playbackDarkTheme(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor:
        Theme.of(context).bottomSheetTheme.modalBarrierColor ?? Colors.black54,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, animation, secondaryAnimation) => Align(
      alignment: Alignment.centerRight,
      child: KeyedSubtree(
        key: const ValueKey('fullscreen_side_drawer'),
        child: SizedBox(
          key: const ValueKey('player-right-panel'),
          width: math.min(360, MediaQuery.sizeOf(context).width),
          height: double.infinity,
          child: Theme(
            data: darkPanel,
            child: Material(
              type: MaterialType.transparency,
              child: DecoratedBox(
                key: const ValueKey('player-panel-gradient'),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Color(0x0809090b),
                      Color(0x9909090b),
                      Color(0xcc09090b),
                      Color(0xed09090b),
                    ],
                    stops: [0, .18, .52, 1],
                  ),
                ),
                child: SafeArea(
                  child: Column(
                    key: panelKey,
                    children: [
                      Builder(
                        builder: (context) => _panelHeader(
                          context,
                          title: title,
                          onClose: () => Navigator.of(context).pop(),
                        ),
                      ),
                      Expanded(child: Builder(builder: builder)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) =>
        SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
  );
}

Future<void> showQualityPicker({
  required BuildContext context,
  required List<HlsQualityOption> options,
  required HlsQualityMode mode,
  required HlsQualityOption? selected,
  required bool fullscreen,
  required ValueChanged<HlsQualityOption?> onSelected,
}) {
  final hasMultiple = options.length > 1;
  List<Widget> buildItems(BuildContext context) {
    if (!hasMultiple) {
      return [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: fullscreen ? 4 : 8,
            vertical: 8,
          ),
          child: Text(
            '当前片源只有一个清晰度',
            style: TextStyle(color: QyTokens.of(context).mutedForeground),
          ),
        ),
      ];
    }
    final autoSelected = mode == HlsQualityMode.automatic;
    return [
      _PanelOptionCard(
        key: const ValueKey('quality-option-auto'),
        title: const Text('自动'),
        subtitle: const Text('根据网络自适应切换'),
        selected: autoSelected,
        trailing: autoSelected ? const Icon(Icons.check_rounded) : null,
        onTap: () {
          Navigator.of(context).pop();
          onSelected(null);
        },
      ),
      for (final option in options)
        Builder(
          builder: (context) {
            final isSelected =
                mode == HlsQualityMode.fixed && selected?.key == option.key;
            return _PanelOptionCard(
              key: ValueKey('quality-option-${option.shortLabel}'),
              title: Text(option.label),
              selected: isSelected,
              trailing: isSelected ? const Icon(Icons.check_rounded) : null,
              onTap: () {
                Navigator.of(context).pop();
                onSelected(option);
              },
            );
          },
        ),
    ];
  }

  if (fullscreen) {
    return showFullscreenSideDrawer<void>(
      context: context,
      title: '清晰度',
      panelKey: const ValueKey('fullscreen_quality_drawer'),
      builder: (context) {
        final items = buildItems(context);
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, index) => items[index],
        );
      },
    );
  }
  return showQySheet<void>(
    fullscreen: false,
    context: context,
    builder: (context) {
      final items = buildItems(context);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sheetTitle(context, '清晰度'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      items[i],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> showRenderProfilePicker({
  required BuildContext context,
  required VideoRenderProfile current,
  required VideoProfileAvailability Function(VideoRenderProfile) availabilityOf,
  required bool fullscreen,
  required ValueChanged<VideoRenderProfile> onSelected,
}) {
  List<Widget> buildItems(BuildContext context) {
    final t = QyTokens.of(context);
    return [
      for (final profile in VideoRenderProfile.values)
        Builder(
          builder: (context) {
            final availability = availabilityOf(profile);
            final selected = current == profile;
            return _PanelOptionCard(
              key: ValueKey('render-profile-option-${profile.key}'),
              title: Text(profile.label),
              subtitle: Text(
                availability.available
                    ? profile.description
                    : (availability.reason ?? '当前设备不可用'),
              ),
              selected: selected,
              enabled: availability.available,
              trailing: selected
                  ? const Icon(Icons.check_rounded)
                  : !availability.available
                  ? Icon(
                      Icons.block_rounded,
                      size: 16,
                      color: t.mutedForeground,
                    )
                  : null,
              onTap: availability.available
                  ? () {
                      Navigator.of(context).pop();
                      onSelected(profile);
                    }
                  : null,
            );
          },
        ),
    ];
  }

  if (fullscreen) {
    return showFullscreenSideDrawer<void>(
      context: context,
      title: '画质',
      panelKey: const ValueKey('fullscreen_render_profile_drawer'),
      builder: (context) {
        final items = buildItems(context);
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, index) => items[index],
        );
      },
    );
  }
  return showQySheet<void>(
    fullscreen: false,
    context: context,
    builder: (context) {
      final items = buildItems(context);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sheetTitle(context, '画质'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      items[i],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<double?> showPlaybackSpeedPicker({
  required BuildContext context,
  required double currentRate,
  required bool fullscreen,
  List<double> rates = playbackRates,
}) {
  Widget buildGrid(BuildContext context) {
    final t = QyTokens.of(context);
    final rows = <Widget>[];
    for (var i = 0; i < rates.length; i += 2) {
      Widget item(double rate) {
        final selected = (currentRate - rate).abs() < 0.001;
        return _PanelOptionCard(
          key: ValueKey('playback-speed-$rate'),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  '$rate×',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (rate == 1.0) ...[
                const SizedBox(width: 6),
                Text(
                  '正常',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: selected
                        ? t.brand.withValues(alpha: .82)
                        : t.mutedForeground,
                  ),
                ),
              ],
            ],
          ),
          selected: selected,
          trailing: selected ? const Icon(Icons.check_rounded) : null,
          onTap: () => Navigator.of(context).pop(rate),
        );
      }

      if (i > 0) rows.add(const SizedBox(height: 8));
      rows.add(
        Row(
          children: [
            Expanded(child: item(rates[i])),
            const SizedBox(width: 8),
            Expanded(
              child: i + 1 < rates.length
                  ? item(rates[i + 1])
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  if (fullscreen) {
    return showFullscreenSideDrawer<double>(
      context: context,
      title: '倍速',
      panelKey: const ValueKey('fullscreen_speed_drawer'),
      builder: (context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: buildGrid(context),
      ),
    );
  }
  return showQySheet<double>(
    fullscreen: false,
    context: context,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sheetTitle(context, '倍速'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: buildGrid(context),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _sheetTitle(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(24, 4, 24, 10),
  child: Text(
    title,
    style: Theme.of(context).textTheme.titleLarge
        ?.copyWith(fontWeight: FontWeight.w700),
  ),
);

class _PanelOptionCard extends StatelessWidget {
  const _PanelOptionCard({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.selected = false,
    this.enabled = true,
    this.onTap,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = QyTokens.of(context);
    final background = selected
        ? t.brandSoft
        : enabled
        ? t.muted
        : t.muted.withValues(alpha: .55);
    final foreground = selected
        ? t.brand
        : enabled
        ? t.foreground
        : t.mutedForeground;
    final subtitleColor = selected
        ? t.brand.withValues(alpha: .82)
        : enabled
        ? t.mutedForeground
        : t.mutedForeground.withValues(alpha: .82);
    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DefaultTextStyle.merge(
                        style: TextStyle(
                          color: foreground,
                          fontSize: 14,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                        child: title,
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 3),
                        DefaultTextStyle.merge(
                          style: TextStyle(
                            color: subtitleColor,
                            fontSize: 12,
                            height: 1.35,
                          ),
                          child: subtitle!,
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 10),
                  IconTheme(
                    data: IconThemeData(color: foreground, size: 18),
                    child: trailing!,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

ThemeData panelTheme(ThemeData base) {
  final t =
      base.extension<QyTokens>() ??
      (base.brightness == Brightness.dark ? QyTokens.dark : QyTokens.light);
  return base.copyWith(
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide.none,
      backgroundColor: t.muted,
      selectedColor: t.brandSoft,
      labelStyle: base.textTheme.labelLarge?.copyWith(color: t.foreground),
      secondaryLabelStyle: base.textTheme.labelLarge?.copyWith(
        color: t.brand,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      showCheckmark: false,
    ),
  );
}

/// 右侧面板的固定标题栏：标题不随列表滚动，右上角可直接关闭。
Widget _panelHeader(
  BuildContext context, {
  required String title,
  required VoidCallback onClose,
}) {
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          tooltip: '关闭面板',
          onPressed: onClose,
          icon: const Icon(Icons.close_rounded, size: 20),
          style: IconButton.styleFrom(
            backgroundColor: scheme.onSurface.withValues(alpha: .08),
            side: BorderSide.none,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ],
    ),
  );
}

class PlaybackPicker extends StatefulWidget {
  final Film film;
  final int line, episode;
  final bool chooseSource;
  final bool showTitle;
  final bool Function(int lineIndex)? allowLine;
  final Listenable? updates;
  final String? statusText;
  final VoidCallback? onRetry;
  final PlaybackPickerSnapshot Function()? readSnapshot;
  final PlaybackSelectionValidator? validateSelection;
  final VoidCallback? onSwitchToSource, onSwitchToEpisodes;
  final ValueChanged<PlaybackSelection> onSelected;

  const PlaybackPicker({
    super.key,
    required this.film,
    required this.line,
    required this.episode,
    required this.chooseSource,
    required this.onSelected,
    this.showTitle = true,
    this.allowLine,
    this.updates,
    this.statusText,
    this.onRetry,
    this.readSnapshot,
    this.validateSelection,
    this.onSwitchToSource,
    this.onSwitchToEpisodes,
  });

  @override
  State<PlaybackPicker> createState() => _PlaybackPickerState();
}

class _PlaybackPickerState extends State<PlaybackPicker> {
  bool reversed = false;

  PlaybackPickerSnapshot get _staticSnapshot => PlaybackPickerSnapshot(
    film: widget.film,
    line: widget.line,
    episode: widget.episode,
    statusText: widget.statusText,
    onRetry: widget.onRetry,
  );

  @override
  Widget build(BuildContext context) {
    final updates = widget.updates;
    if (updates == null) return _build(context, _staticSnapshot);
    // Results and append-only supplements arrive while the panel stays open:
    // rebuild the actual subtree from the latest snapshot on every change.
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) =>
          _build(context, widget.readSnapshot?.call() ?? _staticSnapshot),
    );
  }

  void _activate(PlaybackSelection selection, Film sourceFilm) {
    // Re-read the latest snapshot at activation time; map the row by stable
    // candidate identity so stale indices, removed rows and expired TTLs can
    // never submit a different line or episode.
    final latest = widget.readSnapshot?.call() ?? _staticSnapshot;
    final canonical = resolvePlaybackSelection(
      latest: latest,
      fromFilm: sourceFilm,
      selection: selection,
      allowLine: widget.allowLine,
    );
    if (canonical == null) {
      setState(() {});
      return;
    }
    final allowed = widget.validateSelection?.call(canonical, latest) ?? true;
    if (!allowed) {
      setState(() {});
      return;
    }
    widget.onSelected(canonical);
  }

  Widget _build(BuildContext context, PlaybackPickerSnapshot snapshot) {
    if (!widget.chooseSource) return _episodes(context, snapshot);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onSwitchToEpisodes != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _panelButton(
                tooltip: '切换选集',
                icon: Icons.grid_view_rounded,
                label: '选集',
                onPressed: widget.onSwitchToEpisodes!,
              ),
            ),
          ),
        Flexible(child: _sources(context, snapshot)),
      ],
    );
  }

  Widget _panelButton({
    required String tooltip,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: scheme.onSurface,
          backgroundColor: scheme.onSurface.withValues(alpha: .08),
          side: BorderSide.none,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(48, 44),
          textStyle: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _sources(BuildContext context, PlaybackPickerSnapshot snapshot) {
    final film = snapshot.film;
    final sources = playbackSources(
      film,
      snapshot.line,
      snapshot.episode,
      allowLine: widget.allowLine,
    );
    final status = snapshot.statusText;
    final onRetry = snapshot.onRetry;
    final hasFooter = status != null || onRetry != null;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            MediaQuery.sizeOf(context).height *
            (MediaQuery.orientationOf(context) == Orientation.landscape
                ? 1
                : .78),
      ),
      child: ListView.separated(
        key: const ValueKey('player-source-list'),
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        itemCount: sources.length + 1 + (hasFooter ? 1 : 0),
        separatorBuilder: (context, index) => index == 1 && sources.length > 1
            ? Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 8),
                child: Text(
                  '备用线路',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            : const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '当前线路',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            );
          }
          if (index == sources.length + 1) {
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (status != null)
                    Text(
                      status,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (onRetry != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _panelButton(
                        tooltip: '重新检测',
                        icon: Icons.refresh_rounded,
                        label: '重新检测',
                        onPressed: onRetry,
                      ),
                    ),
                ],
              ),
            );
          }
          final selection = sources[index - 1];
          final line = selection.$1;
          final source = film.lines[line];
          return ChoiceChip(
            key: ValueKey('player-source-$line'),
            selected: line == snapshot.line,
            visualDensity: VisualDensity.standard,
            label: SizedBox(
              width: double.infinity,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${source.episodes.length}集'),
                ],
              ),
            ),
            onSelected: (_) => _activate(selection, film),
          );
        },
      ),
    );
  }

  Widget _episodes(BuildContext context, PlaybackPickerSnapshot snapshot) {
    final film = snapshot.film;
    final episodes = episodeChoices(film, snapshot.line);
    final active = episodes.indexWhere(
      (v) => v.$1 == snapshot.line && v.$2 == snapshot.episode,
    );
    return Column(
      key: const ValueKey('player-episode-panel'),
      children: [
        if (widget.showTitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '选集',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        // 操作按钮与标题左对齐，放不下时换行，不再右对齐留白。
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (active > 0)
                  _panelButton(
                    tooltip: '上一集',
                    icon: Icons.skip_previous_rounded,
                    label: '上一集',
                    onPressed: () => _activate(episodes[active - 1], film),
                  ),
                _panelButton(
                  tooltip: reversed ? '倒序' : '正序',
                  icon: reversed
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  label: reversed ? '倒序' : '正序',
                  onPressed: () => setState(() => reversed = !reversed),
                ),
                if (widget.onSwitchToSource != null)
                  _panelButton(
                    tooltip: '切换播放源',
                    icon: Icons.swap_horiz_rounded,
                    label: '播放源',
                    onPressed: widget.onSwitchToSource!,
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView.separated(
            key: const ValueKey('player-episode-list'),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: episodes.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final episode = reversed ? episodes.length - index - 1 : index;
              final selected = episode == active;
              final choice = episodes[episode];
              final label = film.lines[choice.$1].episodes[choice.$2].name;
              return SizedBox(
                height: 52,
                child: ChoiceChip(
                  key: ValueKey('player-episode-$episode'),
                  selected: selected,
                  visualDensity: VisualDensity.standard,
                  showCheckmark: false,
                  label: SizedBox(
                    width: double.infinity,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            choice.$1 == snapshot.line ? label : '$label · 补',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (selected) ...[
                          const SizedBox(width: 8),
                          const Icon(Icons.graphic_eq, size: 16),
                        ],
                      ],
                    ),
                  ),
                  onSelected: (_) => _activate(choice, film),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
