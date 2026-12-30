import 'package:material_ui/material_ui.dart';

import 'models/reader_prefs.dart';

/// 阅读区的实际配色：底色、正文颜色和次要文字颜色。
class ReaderPalette {
  const ReaderPalette({
    required this.background,
    required this.foreground,
    required this.muted,
  });

  final Color background;
  final Color foreground;
  final Color muted;

  /// 底色偏暗（夜间模式或暗夜底色）时，PDF 也用深色渲染。
  bool get isDark => background.computeLuminance() < 0.35;

  /// 按外观的明暗和用户选的阅读底色计算。
  factory ReaderPalette.of(ThemeData theme, ReaderPrefs prefs) {
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final onSurfaceVariant = theme.colorScheme.onSurfaceVariant;
    switch (prefs.readerPaper) {
      case ReaderPaper.paper:
        return ReaderPalette(
          background: dark
              ? BookleafTheme.readerDark
              : BookleafTheme.readerLight,
          foreground: onSurface,
          muted: onSurfaceVariant,
        );
      case ReaderPaper.warm:
        return ReaderPalette(
          background: dark ? const Color(0xFF1E1A13) : const Color(0xFFF3E7CC),
          foreground: dark ? const Color(0xFFE8E1D2) : const Color(0xFF2A2519),
          muted: dark ? const Color(0xFFB2A993) : const Color(0xFF6B6350),
        );
      case ReaderPaper.white:
        return ReaderPalette(
          background: dark ? const Color(0xFF101210) : const Color(0xFFFFFFFF),
          foreground: dark ? const Color(0xFFE2E3D9) : const Color(0xFF1A1D16),
          muted: dark ? const Color(0xFFB8BCAE) : const Color(0xFF5A5F52),
        );
      case ReaderPaper.night:
        return const ReaderPalette(
          background: Color(0xFF0A0B09),
          foreground: Color(0xFFD6D8CD),
          muted: Color(0xFF8E9285),
        );
    }
  }
}

/// 书页的配色。以橄榄绿为种子色，配米白纸感背景。
class BookleafTheme {
  const BookleafTheme._();

  static const seedColor = Color(0xFF5B6B4A);

  /// 阅读器页面之外的底色。
  static const readerLight = Color(0xFFE7E2D7);
  static const readerDark = Color(0xFF0E1012);

  static ThemeData light({Color? seed}) => _build(Brightness.light, seed);

  static ThemeData dark({Color? seed}) => _build(Brightness.dark, seed);

  /// 阅读字体对应的字体族。
  static String? readerFontFamily(ReaderTypeface typeface) {
    switch (typeface) {
      case ReaderTypeface.system:
        return null;
      case ReaderTypeface.serif:
        return 'serif';
      case ReaderTypeface.sans:
        return 'sans-serif';
    }
  }

  static ThemeData _build(Brightness brightness, Color? seed) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seed ?? seedColor,
      brightness: brightness,
    );
    final isDark = brightness == Brightness.dark;
    final surface = isDark ? const Color(0xFF191B18) : const Color(0xFFF6F2E8);

    return ThemeData(
      colorScheme: colorScheme,
      useMaterial3: true,
      scaffoldBackgroundColor: surface,
      appBarTheme: AppBarThemeData(
        backgroundColor: Colors.transparent,
        foregroundColor: colorScheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: colorScheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );
  }
}
