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

/// 全局阅读偏好（对所有书生效）。
class ReaderPrefs {
  const ReaderPrefs({
    this.layout = ReaderLayout.singlePage,
    this.themeMode = AppThemeMode.system,
    this.keepAwake = true,
    this.invertImages = false,
  });

  final ReaderLayout layout;
  final AppThemeMode themeMode;

  /// 阅读时保持屏幕常亮。
  final bool keepAwake;

  /// 夜间模式下把图片/扫描页一并反色。
  final bool invertImages;

  ReaderPrefs copyWith({
    ReaderLayout? layout,
    AppThemeMode? themeMode,
    bool? keepAwake,
    bool? invertImages,
  }) {
    return ReaderPrefs(
      layout: layout ?? this.layout,
      themeMode: themeMode ?? this.themeMode,
      keepAwake: keepAwake ?? this.keepAwake,
      invertImages: invertImages ?? this.invertImages,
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
    );
  }

  Map<String, dynamic> toJson() => {
    'layout': layout.name,
    'themeMode': themeMode.name,
    'keepAwake': keepAwake,
    'invertImages': invertImages,
  };
}
