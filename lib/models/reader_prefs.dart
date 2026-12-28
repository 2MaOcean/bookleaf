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
  });

  final ReaderLayout layout;
  final AppThemeMode themeMode;

  /// 阅读时保持屏幕常亮。
  final bool keepAwake;

  /// 夜间模式下把图片/扫描页一并反色。
  final bool invertImages;

  /// 文本/Markdown 阅读器的字号。
  final double textFontSize;

  static const double minTextFontSize = 13;
  static const double maxTextFontSize = 28;

  ReaderPrefs copyWith({
    ReaderLayout? layout,
    AppThemeMode? themeMode,
    bool? keepAwake,
    bool? invertImages,
    double? textFontSize,
  }) {
    return ReaderPrefs(
      layout: layout ?? this.layout,
      themeMode: themeMode ?? this.themeMode,
      keepAwake: keepAwake ?? this.keepAwake,
      invertImages: invertImages ?? this.invertImages,
      textFontSize: textFontSize ?? this.textFontSize,
    );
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
    );
  }

  Map<String, dynamic> toJson() => {
    'layout': layout.name,
    'themeMode': themeMode.name,
    'keepAwake': keepAwake,
    'invertImages': invertImages,
    'textFontSize': textFontSize,
  };
}
