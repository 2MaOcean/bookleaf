import 'dart:math';

/// 书的格式。未知扩展名按纯文本处理。
enum BookFormat {
  pdf,
  markdown,
  text;

  /// 根据文件名判断格式。
  static BookFormat fromFileName(String fileName) {
    var name = fileName.replaceAll('\\', '/');
    final slash = name.lastIndexOf('/');
    if (slash >= 0) name = name.substring(slash + 1);
    final dot = name.lastIndexOf('.');
    final extension = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
    switch (extension) {
      case 'pdf':
        return pdf;
      case 'md':
      case 'markdown':
        return markdown;
      default:
        return text;
    }
  }

  String get label {
    switch (this) {
      case pdf:
        return 'PDF';
      case markdown:
        return 'Markdown';
      case text:
        return '文本';
    }
  }
}

/// 生成在书内唯一的 ID（书签、章节用）。
String newId() {
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final random = Random.secure().nextInt(0x7fffffff).toRadixString(36);
  return '$time-$random';
}

/// 取文件名（去掉路径和扩展名）。未知扩展名也会去掉最后一段。
String bookBaseName(String fileName) {
  var name = fileName.replaceAll('\\', '/');
  final slash = name.lastIndexOf('/');
  if (slash >= 0) name = name.substring(slash + 1);
  final lower = name.toLowerCase();
  const known = ['.markdown', '.pdf', '.html', '.htm', '.text', '.txt', '.md'];
  var stripped = false;
  for (final extension in known) {
    if (lower.endsWith(extension)) {
      name = name.substring(0, name.length - extension.length);
      stripped = true;
      break;
    }
  }
  if (!stripped) {
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
  }
  return name;
}

/// 用文件名作为书名。
String bookTitleFromFileName(String fileName) {
  final name = bookBaseName(fileName).trim();
  return name.isEmpty ? '未命名' : name;
}

int _asInt(Object? value, int fallback) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

String _asString(Object? value, String fallback) =>
    value is String ? value : fallback;

DateTime? _asNullableDate(Object? value) {
  if (value is String) return DateTime.tryParse(value);
  return null;
}

DateTime _asDate(Object? value) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed;
  }
  return DateTime.now();
}

/// 书签固定在某一物理页上。
class Bookmark {
  const Bookmark({
    required this.id,
    required this.page,
    required this.title,
    required this.createdAt,
  });

  final String id;

  /// 物理页码，从 1 开始。
  final int page;

  final String title;
  final DateTime createdAt;

  factory Bookmark.fromJson(Map<String, dynamic> json) => Bookmark(
    id: _asString(json['id'], newId()),
    page: _asInt(json['page'], 1),
    title: _asString(json['title'], '书签'),
    createdAt: _asDate(json['createdAt']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'page': page,
    'title': title,
    'createdAt': createdAt.toIso8601String(),
  };

  Bookmark copyWith({String? title}) => Bookmark(
    id: id,
    page: page,
    title: title ?? this.title,
    createdAt: createdAt,
  );
}

/// 手动或从 PDF 目录导入的章节/小节。
class Chapter {
  const Chapter({
    required this.id,
    required this.title,
    required this.page,
    this.level = 0,
  });

  final String id;
  final String title;

  /// 物理页码，从 1 开始。
  final int page;

  /// 0 为章，1 为小节。
  final int level;

  bool get isSection => level > 0;

  factory Chapter.fromJson(Map<String, dynamic> json) => Chapter(
    id: _asString(json['id'], newId()),
    title: _asString(json['title'], '未命名'),
    page: _asInt(json['page'], 1),
    level: _asInt(json['level'], 0),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'page': page,
    'level': level,
  };

  Chapter copyWith({String? title, int? page, int? level}) => Chapter(
    id: id,
    title: title ?? this.title,
    page: page ?? this.page,
    level: level ?? this.level,
  );
}

BookFormat _formatFromJson(Object? value, String fileName) {
  if (value is String) {
    for (final format in BookFormat.values) {
      if (format.name == value) return format;
    }
  }
  // 旧记录没有 format 字段，当时只支持 PDF。
  return BookFormat.pdf;
}

class Book {
  const Book({
    required this.id,
    required this.title,
    required this.fileName,
    required this.pageCount,
    required this.fileSize,
    required this.importedAt,
    required this.lastOpenedAt,
    this.lastPage = 1,
    this.pageOffset = 0,
    this.bookmarks = const [],
    this.chapters = const [],
    this.coverUpdatedAt,
    this.format = BookFormat.pdf,
  });

  /// 即文件内容的 SHA-1，用来去重。
  final String id;

  final String title;
  final String fileName;

  /// 阅读方式：PDF 排版、Markdown 或纯文本。
  final BookFormat format;

  /// 给界面显示用的格式名称，写在书名副标题里。
  String get formatLabel => format.label;

  /// 0 表示还没识别出来（导入后首次打开会补上）。
  final int pageCount;
  final int fileSize;
  final DateTime importedAt;
  final DateTime lastOpenedAt;

  /// 上次读到的物理页（1 起）。
  final int lastPage;

  /// 显示的页码 = 物理页 + pageOffset。
  final int pageOffset;
  final List<Bookmark> bookmarks;
  final List<Chapter> chapters;

  /// 封面最近一次更新的时间；null 表示没有封面（显示生成的纯色封面）。
  final DateTime? coverUpdatedAt;

  /// 给某物理页显示的页码。可能是 0 或负数（前置页）。
  int labelOf(int physicalPage) => physicalPage + pageOffset;

  Bookmark? bookmarkAt(int page) {
    for (final bookmark in bookmarks) {
      if (bookmark.page == page) return bookmark;
    }
    return null;
  }

  /// 当前页所属的最近一个章节/小节（要求 chapters 已按页排序）。
  Chapter? chapterAt(int page) {
    Chapter? result;
    for (final chapter in chapters) {
      if (chapter.page <= page) result = chapter;
    }
    return result;
  }

  Book copyWith({
    String? title,
    int? pageCount,
    DateTime? lastOpenedAt,
    int? lastPage,
    int? pageOffset,
    List<Bookmark>? bookmarks,
    List<Chapter>? chapters,
    DateTime? coverUpdatedAt,
    bool clearCover = false,
    BookFormat? format,
  }) {
    return Book(
      id: id,
      title: title ?? this.title,
      fileName: fileName,
      format: format ?? this.format,
      pageCount: pageCount ?? this.pageCount,
      fileSize: fileSize,
      importedAt: importedAt,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
      lastPage: lastPage ?? this.lastPage,
      pageOffset: pageOffset ?? this.pageOffset,
      bookmarks: bookmarks ?? this.bookmarks,
      chapters: chapters ?? this.chapters,
      coverUpdatedAt: clearCover
          ? null
          : (coverUpdatedAt ?? this.coverUpdatedAt),
    );
  }

  factory Book.fromJson(Map<String, dynamic> json) {
    final bookmarks = <Bookmark>[];
    final rawBookmarks = json['bookmarks'];
    if (rawBookmarks is List) {
      for (final item in rawBookmarks) {
        if (item is Map) {
          bookmarks.add(Bookmark.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final chapters = <Chapter>[];
    final rawChapters = json['chapters'];
    if (rawChapters is List) {
      for (final item in rawChapters) {
        if (item is Map) {
          chapters.add(Chapter.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final fileName = _asString(json['fileName'], '未命名.pdf');
    return Book(
      id: _asString(json['id'], ''),
      title: _asString(json['title'], '未命名'),
      fileName: fileName,
      format: _formatFromJson(json['format'], fileName),
      pageCount: _asInt(json['pageCount'], 0),
      fileSize: _asInt(json['fileSize'], 0),
      importedAt: _asDate(json['importedAt']),
      lastOpenedAt: _asDate(json['lastOpenedAt']),
      lastPage: _asInt(json['lastPage'], 1),
      pageOffset: _asInt(json['pageOffset'], 0),
      bookmarks: bookmarks,
      chapters: chapters,
      coverUpdatedAt: _asNullableDate(json['coverUpdatedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'fileName': fileName,
    'format': format.name,
    'pageCount': pageCount,
    'fileSize': fileSize,
    'importedAt': importedAt.toIso8601String(),
    'lastOpenedAt': lastOpenedAt.toIso8601String(),
    'lastPage': lastPage,
    'pageOffset': pageOffset,
    'bookmarks': bookmarks.map((bookmark) => bookmark.toJson()).toList(),
    'chapters': chapters.map((chapter) => chapter.toJson()).toList(),
    'coverUpdatedAt': coverUpdatedAt?.toIso8601String(),
  };
}

class ImportResult {
  const ImportResult({required this.book, required this.existed});

  final Book book;

  /// 书架上已经有了这本书（相同内容），没有重复导入。
  final bool existed;
}
