import 'dart:ui' show Color;

/// 阅读方式。
enum ReaderLayout {
  /// 上下连续滚动。
  continuous,

  /// 一次一页，左右翻页。
  singlePage,

  /// 两页并排，像摊开的书。
  facing,
}

/// 应用外观。
enum AppThemeMode { system, light, dark }

/// 阅读器底色。
enum ReaderPaper { paper, warm, night, white }

/// 阅读字体。
enum ReaderTypeface { system, serif, sans }

/// 书架排序。
enum ShelfSort { recent, title, imported }

/// 书架视图。
enum ShelfView { grid, list }

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return fallback;
}

double _fontSize(Object? value) {
  if (value is num) {
    return value.toDouble().clamp(
      ReaderPrefs.minTextFontSize,
      ReaderPrefs.maxTextFontSize,
    );
  }
  return 17;
}

/// 全局阅读偏好（对所有书生效）。
class ReaderPrefs {
  const ReaderPrefs({
    this.layout = ReaderLayout.singlePage,
    this.themeMode = AppThemeMode.system,
    this.keepAwake = true,
    this.invertImages = false,
    this.textFontSize = 17,
    this.seedColor,
    this.readerPaper = ReaderPaper.paper,
    this.readerLineHeight = 1.75,
    this.readerTypeface = ReaderTypeface.system,
    this.shelfSort = ShelfSort.recent,
    this.shelfView = ShelfView.grid,
  });

  final ReaderLayout layout;
  final AppThemeMode themeMode;

  /// 阅读时保持屏幕常亮。
  final bool keepAwake;

  /// 夜间模式下把图片/扫描页一并反色。
  final bool invertImages;

  /// 文本/Markdown 阅读器的字号。
  final double textFontSize;

  /// 种子色；null 表示默认的橄榄绿。
  final Color? seedColor;

  /// 阅读器底色。
  final ReaderPaper readerPaper;

  /// 文本/Markdown 阅读器的行高。
  final double readerLineHeight;

  /// 阅读字体。
  final ReaderTypeface readerTypeface;

  /// 书架排序方式。
  final ShelfSort shelfSort;

  /// 书架视图。
  final ShelfView shelfView;

  static const double minTextFontSize = 13;
  static const double maxTextFontSize = 28;
  static const double minLineHeight = 1.3;
  static const double maxLineHeight = 2.4;

  /// 预设种子色：橄榄绿（默认）、黛青、湖蓝、琥珀、梅紫、石墨。
  static const List<int?> seedColors = [
    null,
    0xFF3E6B6B,
    0xFF3A5E8C,
    0xFF8A5A1F,
    0xFF6B3F6E,
    0xFF4A4A4A,
  ];

  ReaderPrefs copyWith({
    ReaderLayout? layout,
    AppThemeMode? themeMode,
    bool? keepAwake,
    bool? invertImages,
    double? textFontSize,
    Color? seedColor,
    bool clearSeedColor = false,
    ReaderPaper? readerPaper,
    double? readerLineHeight,
    ReaderTypeface? readerTypeface,
    ShelfSort? shelfSort,
    ShelfView? shelfView,
  }) {
    return ReaderPrefs(
      layout: layout ?? this.layout,
      themeMode: themeMode ?? this.themeMode,
      keepAwake: keepAwake ?? this.keepAwake,
      invertImages: invertImages ?? this.invertImages,
      textFontSize: textFontSize ?? this.textFontSize,
      seedColor: clearSeedColor ? null : (seedColor ?? this.seedColor),
      readerPaper: readerPaper ?? this.readerPaper,
      readerLineHeight: readerLineHeight ?? this.readerLineHeight,
      readerTypeface: readerTypeface ?? this.readerTypeface,
      shelfSort: shelfSort ?? this.shelfSort,
      shelfView: shelfView ?? this.shelfView,
    );
  }

  static double _lineHeight(Object? value) {
    if (value is num) {
      return value.toDouble().clamp(minLineHeight, maxLineHeight);
    }
    return 1.75;
  }

  static Color? _seed(Object? value) {
    if (value is int) return Color(value);
    if (value is String) {
      final text = value.replaceFirst('#', '');
      final parsed = int.tryParse(text, radix: 16);
      if (parsed != null) return Color(parsed | 0xFF000000);
    }
    return null;
  }

  factory ReaderPrefs.fromJson(Map<String, dynamic> json) {
    return ReaderPrefs(
      layout: _enumByName(
        ReaderLayout.values,
        json['layout'],
        ReaderLayout.singlePage,
      ),
      themeMode: _enumByName(
        AppThemeMode.values,
        json['themeMode'],
        AppThemeMode.system,
      ),
      keepAwake: json['keepAwake'] is bool ? json['keepAwake'] as bool : true,
      invertImages: json['invertImages'] is bool
          ? json['invertImages'] as bool
          : false,
      textFontSize: _fontSize(json['textFontSize']),
      seedColor: _seed(json['seedColor']),
      readerPaper: _enumByName(
        ReaderPaper.values,
        json['readerPaper'],
        ReaderPaper.paper,
      ),
      readerLineHeight: _lineHeight(json['readerLineHeight']),
      readerTypeface: _enumByName(
        ReaderTypeface.values,
        json['readerTypeface'],
        ReaderTypeface.system,
      ),
      shelfSort: _enumByName(
        ShelfSort.values,
        json['shelfSort'],
        ShelfSort.recent,
      ),
      shelfView: _enumByName(
        ShelfView.values,
        json['shelfView'],
        ShelfView.grid,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'layout': layout.name,
    'themeMode': themeMode.name,
    'keepAwake': keepAwake,
    'invertImages': invertImages,
    'textFontSize': textFontSize,
    if (seedColor != null) 'seedColor': seedColor!.toARGB32(),
    'readerPaper': readerPaper.name,
    'readerLineHeight': readerLineHeight,
    'readerTypeface': readerTypeface.name,
    'shelfSort': shelfSort.name,
    'shelfView': shelfView.name,
  };
}
