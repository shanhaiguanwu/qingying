import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../data/source_recovery.dart';
import '../domain/models.dart';
import 'theme.dart';
import 'qy_primitives.dart';

typedef PlaybackSelection = (int line, int episode, bool resume);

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
List<PlaybackSelection> playbackSources(Film film, int line, int episode) {
  if (line < 0 || line >= film.lines.length) return const [];
  final current = film.lines[line];
  if (episode < 0 || episode >= current.episodes.length) return const [];
  final result = <PlaybackSelection>[(line, episode, true)];
  for (var i = 0; i < film.lines.length; i++) {
    if (i == line) continue;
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
  final darkPanel = playbackDarkTheme(context);
  return showGeneralDialog<Object?>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor:
        Theme.of(context).bottomSheetTheme.modalBarrierColor ?? Colors.black54,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, animation, secondaryAnimation) => Align(
      alignment: Alignment.centerRight,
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
                  children: [
                    Builder(
                      builder: (context) => _panelHeader(
                        context,
                        title: chooseSource ? '播放源' : '选集',
                        onClose: () => Navigator.of(context).pop(),
                      ),
                    ),
                    Expanded(child: picker(context, showTitle: false)),
                  ],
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

ThemeData panelTheme(ThemeData base) {
  final t =
      base.extension<QyTokens>() ??
      (base.brightness == Brightness.dark ? QyTokens.dark : QyTokens.light);
  return base.copyWith(
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: WidgetStateBorderSide.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.selected) ? t.brand : t.border,
        ),
      ),
      backgroundColor: t.card,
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
    this.onSwitchToSource,
    this.onSwitchToEpisodes,
  });

  @override
  State<PlaybackPicker> createState() => _PlaybackPickerState();
}

class _PlaybackPickerState extends State<PlaybackPicker> {
  bool reversed = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.chooseSource) return _episodes(context);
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
        Flexible(child: _sources(context)),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(48, 44),
          textStyle: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _sources(BuildContext context) {
    final sources = playbackSources(widget.film, widget.line, widget.episode);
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
        itemCount: sources.length + 1,
        separatorBuilder: (context, index) => index == 1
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
          final selection = sources[index - 1];
          final line = selection.$1;
          final source = widget.film.lines[line];
          return ChoiceChip(
            key: ValueKey('player-source-$line'),
            selected: line == widget.line,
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
            onSelected: (_) => widget.onSelected(selection),
          );
        },
      ),
    );
  }

  Widget _episodes(BuildContext context) {
    final episodes = episodeChoices(widget.film, widget.line);
    final active = episodes.indexWhere(
      (v) => v.$1 == widget.line && v.$2 == widget.episode,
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
                    onPressed: () => widget.onSelected(episodes[active - 1]),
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
              final label =
                  widget.film.lines[choice.$1].episodes[choice.$2].name;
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
                            choice.$1 == widget.line ? label : '$label · 补',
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
                  onSelected: (_) => widget.onSelected(choice),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
