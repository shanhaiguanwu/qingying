import 'package:flutter/material.dart';

/// 清影的设计入口：配色、圆角和控件样式集中在这里，换风格只改这一个文件。
const brand = Color(0xFF356BD9);
const brandGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF4A82F0), Color(0xFF58B9E6)],
);

/// 封面未加载时的底色：从一组低饱和色调里按片名取一个，避免整屏同色。
const posterTints = <Color>[
  Color(0xFF6B7C93), // 岩灰蓝
  Color(0xFF8F7C63), // 沙褐
  Color(0xFF6B8A76), // 灰绿
  Color(0xFFA2707E), // 灰玫瑰
  Color(0xFF5B86A6), // 钢青
  Color(0xFFA0715E), // 陶土
  Color(0xFF5F8A8A), // 青瓷
  Color(0xFF7C74A0), // 雾紫
];

Color posterTint(String title) {
  // FNV-1a 加 murmur 终混，短片名也能把相邻卡片散开。
  var hash = 0x811c9dc5;
  for (final unit in title.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  hash ^= hash >> 16;
  hash = (hash * 0x85ebca6b) & 0xffffffff;
  hash ^= hash >> 13;
  hash = (hash * 0xc2b2ae35) & 0xffffffff;
  hash ^= hash >> 16;
  return posterTints[hash % posterTints.length];
}

/// 中性纸面叠加一点片名色调，浅色和深色各自保持足够对比度。
List<Color> posterTones(String title, Brightness brightness) {
  final tint = posterTint(title);
  if (brightness == Brightness.dark) {
    return [
      Color.lerp(const Color(0xFF21242C), tint, .30)!,
      Color.lerp(const Color(0xFF171920), tint, .14)!,
    ];
  }
  return [
    Color.lerp(const Color(0xFFECEEF1), tint, .24)!,
    Color.lerp(const Color(0xFFDDE1E7), tint, .14)!,
  ];
}

ThemeData buildTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final scheme = ColorScheme.fromSeed(seedColor: brand, brightness: brightness)
      .copyWith(
        primary: light ? brand : const Color(0xFF8FB2FF),
        surface: light ? Colors.white : const Color(0xFF16181D),
      );
  final outline = scheme.outlineVariant;
  final background = light ? const Color(0xFFF3F4F6) : const Color(0xFF0D0F13);
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: outline),
  );
  return ThemeData(
    useMaterial3: true,
    extensions: [light ? QyTokens.light : QyTokens.dark],
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      scrolledUnderElevation: 0,
      backgroundColor: background,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primary.withValues(alpha: .14),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primary.withValues(alpha: .14),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: light ? Colors.white : scheme.surfaceContainerHighest,
      border: field,
      enabledBorder: field,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: outline),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: BorderSide(color: outline),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      showDragHandle: true,
      backgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dividerTheme: DividerThemeData(color: outline, space: 1, thickness: 1),
  );
}

@immutable
class QyTokens extends ThemeExtension<QyTokens> {
  static const double radiusSm = 6,
      radiusMd = 8,
      radiusLg = 12,
      radiusSheet = 14;
  final Color background,
      card,
      muted,
      mutedForeground,
      foreground,
      border,
      accent,
      brand,
      brandSoft,
      brandBorder,
      okBg,
      okFg,
      okBorder,
      warnBg,
      warnFg,
      warnBorder,
      dangerBg,
      dangerFg,
      dangerBorder;
  const QyTokens({
    required this.background,
    required this.card,
    required this.muted,
    required this.mutedForeground,
    required this.foreground,
    required this.border,
    required this.accent,
    required this.brand,
    required this.brandSoft,
    required this.brandBorder,
    required this.okBg,
    required this.okFg,
    required this.okBorder,
    required this.warnBg,
    required this.warnFg,
    required this.warnBorder,
    required this.dangerBg,
    required this.dangerFg,
    required this.dangerBorder,
  });
  static const light = QyTokens(
    background: Color(0xfffafafa),
    card: Color(0xffffffff),
    muted: Color(0xfff4f4f5),
    mutedForeground: Color(0xff52525b),
    foreground: Color(0xff09090b),
    border: Color(0xffe4e4e7),
    accent: Color(0xffe4e4e7),
    brand: Color(0xff2558c4),
    brandSoft: Color(0xffeff6ff),
    brandBorder: Color(0xffbfdbfe),
    okBg: Color(0xffecfdf5),
    okFg: Color(0xff065f46),
    okBorder: Color(0xffa7f3d0),
    warnBg: Color(0xfffffbeb),
    warnFg: Color(0xff92400e),
    warnBorder: Color(0xfffde68a),
    dangerBg: Color(0xfffef2f2),
    dangerFg: Color(0xff991b1b),
    dangerBorder: Color(0xfffecaca),
  );
  static const dark = QyTokens(
    background: Color(0xff09090b),
    card: Color(0xff18181b),
    muted: Color(0xff27272a),
    mutedForeground: Color(0xffa1a1aa),
    foreground: Color(0xfffafafa),
    border: Color(0xff3f3f46),
    accent: Color(0xff3f3f46),
    brand: Color(0xff93b4ff),
    brandSoft: Color(0xff172554),
    brandBorder: Color(0xff1e40af),
    okBg: Color(0xff052e25),
    okFg: Color(0xff6ee7b7),
    okBorder: Color(0xff065f46),
    warnBg: Color(0xff392208),
    warnFg: Color(0xfffcd34d),
    warnBorder: Color(0xff854d0e),
    dangerBg: Color(0xff450a0a),
    dangerFg: Color(0xfffca5a5),
    dangerBorder: Color(0xff991b1b),
  );
  static QyTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<QyTokens>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  QyTokens copyWith({
    Color? background,
    Color? card,
    Color? muted,
    Color? mutedForeground,
    Color? foreground,
    Color? border,
    Color? accent,
    Color? brand,
    Color? brandSoft,
    Color? brandBorder,
    Color? okBg,
    Color? okFg,
    Color? okBorder,
    Color? warnBg,
    Color? warnFg,
    Color? warnBorder,
    Color? dangerBg,
    Color? dangerFg,
    Color? dangerBorder,
  }) => QyTokens(
    background: background ?? this.background,
    card: card ?? this.card,
    muted: muted ?? this.muted,
    mutedForeground: mutedForeground ?? this.mutedForeground,
    foreground: foreground ?? this.foreground,
    border: border ?? this.border,
    accent: accent ?? this.accent,
    brand: brand ?? this.brand,
    brandSoft: brandSoft ?? this.brandSoft,
    brandBorder: brandBorder ?? this.brandBorder,
    okBg: okBg ?? this.okBg,
    okFg: okFg ?? this.okFg,
    okBorder: okBorder ?? this.okBorder,
    warnBg: warnBg ?? this.warnBg,
    warnFg: warnFg ?? this.warnFg,
    warnBorder: warnBorder ?? this.warnBorder,
    dangerBg: dangerBg ?? this.dangerBg,
    dangerFg: dangerFg ?? this.dangerFg,
    dangerBorder: dangerBorder ?? this.dangerBorder,
  );
  @override
  QyTokens lerp(QyTokens? other, double t) {
    if (other == null) return this;
    return QyTokens(
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      mutedForeground: Color.lerp(mutedForeground, other.mutedForeground, t)!,
      foreground: Color.lerp(foreground, other.foreground, t)!,
      border: Color.lerp(border, other.border, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t)!,
      brandBorder: Color.lerp(brandBorder, other.brandBorder, t)!,
      okBg: Color.lerp(okBg, other.okBg, t)!,
      okFg: Color.lerp(okFg, other.okFg, t)!,
      okBorder: Color.lerp(okBorder, other.okBorder, t)!,
      warnBg: Color.lerp(warnBg, other.warnBg, t)!,
      warnFg: Color.lerp(warnFg, other.warnFg, t)!,
      warnBorder: Color.lerp(warnBorder, other.warnBorder, t)!,
      dangerBg: Color.lerp(dangerBg, other.dangerBg, t)!,
      dangerFg: Color.lerp(dangerFg, other.dangerFg, t)!,
      dangerBorder: Color.lerp(dangerBorder, other.dangerBorder, t)!,
    );
  }
}

/// 全屏层独立使用暗色，同时沿用应用配置的字体。
ThemeData playbackDarkTheme(BuildContext context) {
  final base = Theme.of(context);
  final dark = buildTheme(Brightness.dark);
  return dark.copyWith(
    textTheme: dark.textTheme.apply(
      fontFamily: base.textTheme.bodyMedium?.fontFamily,
    ),
    colorScheme: dark.colorScheme.copyWith(
      surface: QyTokens.dark.card,
      onSurface: QyTokens.dark.foreground,
      outlineVariant: QyTokens.dark.border,
    ),
  );
}
