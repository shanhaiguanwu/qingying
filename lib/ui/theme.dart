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
  final scheme = ColorScheme.fromSeed(
    seedColor: brand,
    brightness: brightness,
  ).copyWith(
    primary: light ? brand : const Color(0xFF8FB2FF),
    surface: light ? Colors.white : const Color(0xFF16181D),
  );
  final outline = scheme.outlineVariant;
  final background = light
      ? const Color(0xFFF3F4F6)
      : const Color(0xFF0D0F13);
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: outline),
  );
  return ThemeData(
    useMaterial3: true,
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
