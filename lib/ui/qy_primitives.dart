import 'package:flutter/material.dart';

import 'theme.dart';

enum QyTone {
  neutral,
  brand,
  ok,
  warn,
  destructive;

  (Color, Color, Color) colors(QyTokens t) => switch (this) {
    neutral => (t.muted, t.foreground, t.border),
    brand => (t.brandSoft, t.brand, t.brandBorder),
    ok => (t.okBg, t.okFg, t.okBorder),
    warn => (t.warnBg, t.warnFg, t.warnBorder),
    destructive => (t.dangerBg, t.dangerFg, t.dangerBorder),
  };
}

class QyCard extends StatelessWidget {
  const QyCard({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = QyTokens.of(context);
    return Material(
      color: t.card,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: t.border),
        borderRadius: BorderRadius.circular(QyTokens.radiusLg),
      ),
      child: child,
    );
  }
}

class QyBadge extends StatelessWidget {
  const QyBadge(
    this.label, {
    super.key,
    this.tone = QyTone.neutral,
    this.onTap,
  });
  final String label;
  final QyTone tone;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = tone.colors(QyTokens.of(context));
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(QyTokens.radiusSm),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return onTap == null
        ? chip
        : QyButton(variant: QyVariant.ghost, onPressed: onTap, child: chip);
  }
}

enum QyVariant { primary, outline, ghost, icon }

class QyButton extends StatelessWidget {
  const QyButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.variant = QyVariant.outline,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final QyVariant variant;
  @override
  Widget build(BuildContext context) {
    final t = QyTokens.of(context);
    final primary = variant == QyVariant.primary;
    final outline = variant == QyVariant.outline;
    return TextButton(
      onPressed: onPressed,
      style:
          TextButton.styleFrom(
            visualDensity: VisualDensity.standard,
            minimumSize: const Size(44, 44),
            padding: EdgeInsets.symmetric(
              horizontal: variant == QyVariant.icon ? 0 : 6,
            ),
            foregroundColor: primary ? t.background : t.foreground,
            backgroundColor: primary
                ? t.foreground
                : outline
                ? t.card
                : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(QyTokens.radiusMd),
            ),
          ).copyWith(
            side: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? BorderSide(color: t.brand, width: 2)
                  : BorderSide(color: outline ? t.border : Colors.transparent),
            ),
            overlayColor: WidgetStateProperty.resolveWith(
              (states) =>
                  states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.pressed)
                  ? (primary ? t.background : t.foreground).withValues(
                      alpha: .10,
                    )
                  : null,
            ),
          ),
      child: child,
    );
  }
}

class QyTabs extends StatelessWidget {
  const QyTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
  });
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) {
    final t = QyTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: t.muted,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(QyTokens.radiusLg),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                selected: i == index,
                child: QyButton(
                  variant: i == index ? QyVariant.outline : QyVariant.ghost,
                  onPressed: () => onChanged(i),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      color: i == index ? t.foreground : t.mutedForeground,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class QyAlert extends StatelessWidget {
  const QyAlert({
    super.key,
    required this.child,
    this.tone = QyTone.brand,
    this.icon,
    this.actions = const [],
  });
  final Widget child;
  final QyTone tone;
  final IconData? icon;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = tone.colors(QyTokens.of(context));
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: border),
        borderRadius: BorderRadius.circular(QyTokens.radiusMd),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: fg, fontSize: 13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon == null)
                child
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, size: 18, color: fg),
                    const SizedBox(width: 8),
                    Expanded(child: child),
                  ],
                ),
              if (actions.isNotEmpty) Wrap(children: actions),
            ],
          ),
        ),
      ),
    );
  }
}

class QySheetContainer extends StatelessWidget {
  static Widget option(
    BuildContext context, {
    required Widget title,
    VoidCallback? onTap,
    bool selected = false,
    Widget? leading,
    Widget? trailing,
  }) {
    final t = QyTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: selected ? t.brandBorder : t.border),
        ),
        tileColor: selected ? t.brandSoft : t.card,
        selectedColor: t.brand,
        leading: leading,
        title: title,
        trailing: trailing,
        selected: selected,
        onTap: onTap,
      ),
    );
  }

  const QySheetContainer({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = QyTokens.of(context);
    return Material(
      color: t.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: t.border),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(QyTokens.radiusSheet),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: t.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Flexible(child: child),
        ],
      ),
    );
  }
}

Future<T?> showQySheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool fullscreen = false,
  bool scroll = true,
}) {
  final theme = fullscreen ? playbackDarkTheme(context) : Theme.of(context);
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    showDragHandle: false,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => Theme(
      data: theme,
      child: QySheetContainer(
        child: Builder(
          builder: (context) => scroll
              ? SingleChildScrollView(child: builder(context))
              : builder(context),
        ),
      ),
    ),
  );
}

class QySliderTheme extends StatelessWidget {
  const QySliderTheme({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = QyTokens.of(context);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        activeTrackColor: t.brand,
        inactiveTrackColor: t.border,
        thumbColor: t.card,
        thumbShape: const _Thumb(),
      ),
      child: child,
    );
  }
}

class _Thumb extends RoundSliderThumbShape {
  const _Thumb() : super(enabledThumbRadius: 8);
  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    context.canvas.drawCircle(
      center,
      8,
      Paint()..color = sliderTheme.activeTrackColor!,
    );
    context.canvas.drawCircle(
      center,
      6,
      Paint()..color = sliderTheme.thumbColor!,
    );
  }
}
