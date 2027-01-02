import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/book.dart';
import '../models/reader_prefs.dart';
import 'blob_store_io.dart'
    if (dart.library.js_interop) 'blob_store_web.dart'
    as platform;
import 'pdf_inspector.dart';
import 'text_decoder.dart';
import 'text_pager.dart';
import 'pdf_source.dart';

/// 导入进行到哪一步。
enum ImportStage {
  /// 正在读取文件。
  reading,

  /// 正在检查 PDF、读取页数和封面。
  checking,

  /// 正在保存到书架。
  saving,
}

/// 收集分块哈希算出的摘要。
class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest digest) {
    value = digest;
  }

  @override
  void close() {}
}

/// 导入进度。
class ImportProgress {
  const ImportProgress(this.stage, {this.bytesRead = 0, this.totalBytes});

  final ImportStage stage;
  final int bytesRead;

  /// 文件总字节数；平台没有提供时为 null。
  final int? totalBytes;

  /// 0–1 的完成比例；总大小未知时返回 null（界面显示不确定进度）。
  double? get fraction {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return (bytesRead / total).clamp(0.0, 1.0);
  }
}

/// 导入失败时给用户看的错误。
class ImportException implements Exception {
  ImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 书架的全部状态：书籍记录、阅读偏好，以及 PDF 文件本身。
class LibraryStore extends ChangeNotifier {
  LibraryStore({BlobStore? blobs, PdfInspector? inspector})
    : _blobs = blobs ?? platform.createBlobStore(),
      _inspector = inspector ?? createPdfInspector();

  static const _booksKey = 'bookleaf.books.v1';
  static const _prefsKey = 'bookleaf.settings.v1';

  final BlobStore _blobs;
  final PdfInspector _inspector;
  final List<Book> _books = [];
  ReaderPrefs _prefs = const ReaderPrefs();
  SharedPreferences? _prefsStore;
  bool _loaded = false;
  Future<void> _writeQueue = Future<void>.value();

  bool get isLoaded => _loaded;

  /// 最近打开的书排在最前面。
  List<Book> get books => List.unmodifiable(_books);

  ReaderPrefs get prefs => _prefs;

  Book? bookById(String id) {
    for (final book in _books) {
      if (book.id == id) return book;
    }
    return null;
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final store = await SharedPreferences.getInstance();
      _prefsStore = store;
      final rawBooks = store.getString(_booksKey);
      if (rawBooks != null) {
        final decoded = jsonDecode(rawBooks);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              _books.add(Book.fromJson(Map<String, dynamic>.from(item)));
            }
          }
        }
      }
      final rawPrefs = store.getString(_prefsKey);
      if (rawPrefs != null) {
        final decoded = jsonDecode(rawPrefs);
        if (decoded is Map) {
          _prefs = ReaderPrefs.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {
      // 存储损坏时按空书架启动，避免应用起不来。
    }
    _sortBooks();
    _loaded = true;
    notifyListeners();
    unawaited(_removeOrphanFiles());
  }

  Future<void> _removeOrphanFiles() async {
    if (!_loaded) return;
    try {
      await _blobs.retainOnly(_books.map((book) => book.id));
    } catch (_) {
      // 清理失败不影响使用，下次启动再试。
    }
  }

  void _sortBooks() {
    switch (_prefs.shelfSort) {
      case ShelfSort.recent:
        _books.sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
      case ShelfSort.title:
        _books.sort((a, b) => a.title.compareTo(b.title));
      case ShelfSort.imported:
        _books.sort((a, b) => b.importedAt.compareTo(a.importedAt));
    }
  }

  void _persistBooks() {
    final payload = jsonEncode(_books.map((book) => book.toJson()).toList());
    _enqueueWrite(() => _prefsStore?.setString(_booksKey, payload));
  }

  void _persistPrefs() {
    final payload = jsonEncode(_prefs.toJson());
    _enqueueWrite(() => _prefsStore?.setString(_prefsKey, payload));
  }

  void _enqueueWrite(Future<void>? Function() write) {
    _writeQueue = _writeQueue.then((_) async {
      try {
        await write();
      } catch (_) {
        // 写盘失败不打断阅读，下次状态变化还会继续写。
      }
    });
  }

  /// 把 PDF 字节导入书架；相同内容的文件不会重复导入。
  Future<ImportResult> importPdf(
    Uint8List bytes,
    String fileName, {
    String? title,
    Uint8List? cover,
    bool autoCover = true,
    void Function(ImportProgress progress)? onProgress,
  }) {
    return importFile(
      bytes,
      fileName,
      format: BookFormat.pdf,
      title: title,
      cover: cover,
      autoCover: autoCover,
      onProgress: onProgress,
    );
  }

  /// 把完整的文件字节导入书架。相同内容（SHA-1 相同）不会重复导入。
  Future<ImportResult> importFile(
    Uint8List bytes,
    String fileName, {
    BookFormat? format,
    String? title,
    Uint8List? cover,
    bool autoCover = true,
    void Function(ImportProgress progress)? onProgress,
  }) {
    return importFileStream(
      Stream.value(bytes),
      fileName,
      format: format,
      title: title,
      cover: cover,
      autoCover: autoCover,
      totalBytes: bytes.length,
      onProgress: onProgress,
    );
  }

  /// 兼容旧的 PDF 导入入口。
  Future<ImportResult> importPdfStream(
    Stream<List<int>> chunks,
    String fileName, {
    String? title,
    Uint8List? cover,
    bool autoCover = true,
    int? totalBytes,
    void Function(ImportProgress progress)? onProgress,
  }) {
    return importFileStream(
      chunks,
      fileName,
      format: BookFormat.pdf,
      title: title,
      cover: cover,
      autoCover: autoCover,
      totalBytes: totalBytes,
      onProgress: onProgress,
    );
  }

  /// 边读边导入，不要求整份文件先读进内存。
  ///
  /// [format] 省略时按 [fileName] 的扩展名判断，不认识的格式按纯文本处理。
  /// [title] 是自定义书名，省略时用文件名。[cover] 是用户选的封面（已压缩）；
  /// 省略且 [autoCover] 为 true 时，PDF 会渲染第一页作为封面。
  Future<ImportResult> importFileStream(
    Stream<List<int>> chunks,
    String fileName, {
    BookFormat? format,
    String? title,
    Uint8List? cover,
    bool autoCover = true,
    int? totalBytes,
    void Function(ImportProgress progress)? onProgress,
  }) async {
    final bookFormat = format ?? BookFormat.fromFileName(fileName);
    final digestSink = _DigestSink();
    final hashSink = sha1.startChunkedConversion(digestSink);
    var read = 0;
    var hashed = false;
    StagedPdf? staged;
    try {
      final hashing = chunks.map((chunk) {
        hashSink.add(chunk);
        return chunk;
      });
      staged = await _blobs.stage(
        hashing,
        onProgress: (bytesRead) {
          read = bytesRead;
          onProgress?.call(
            ImportProgress(
              ImportStage.reading,
              bytesRead: bytesRead,
              totalBytes: totalBytes,
            ),
          );
        },
      );
      hashSink.close();
      hashed = true;
    } catch (_) {
      if (!hashed) {
        try {
          hashSink.close();
        } catch (_) {
          // 流已经出错，忽略哈希收尾的错误。
        }
      }
      rethrow;
    }
    if (staged.length == 0) {
      await staged.discard();
      throw ImportException('文件是空的，无法导入。');
    }
    final id = digestSink.value!.toString();
    final existing = bookById(id);
    if (existing != null) {
      await staged.discard();
      final touched = existing.copyWith(lastOpenedAt: DateTime.now());
      final updated = _replaceBook(touched);
      _sortBooks();
      _persistBooks();
      notifyListeners();
      await flush();
      return ImportResult(book: updated, existed: true);
    }

    onProgress?.call(
      ImportProgress(
        ImportStage.checking,
        bytesRead: read,
        totalBytes: totalBytes,
      ),
    );
    var inspection = const PdfInspection(pageCount: 0);
    if (bookFormat == BookFormat.pdf) {
      try {
        inspection = await _inspector.inspect(
          staged.source,
          withCover: cover == null && autoCover,
        );
      } on PdfInspectionException catch (problem) {
        await staged.discard();
        if (problem.problem == PdfImportProblem.encrypted) {
          // 加密文件先入库，打开时再向用户要密码。
          inspection = const PdfInspection(pageCount: 0);
        } else {
          throw ImportException('这不是有效的 PDF 文件，或文件已损坏。');
        }
      } catch (_) {
        await staged.discard();
        throw ImportException('这不是有效的 PDF 文件，或文件已损坏。');
      }
    }

    onProgress?.call(
      ImportProgress(
        ImportStage.saving,
        bytesRead: read,
        totalBytes: totalBytes,
      ),
    );
    await staged.commit(id);
    var pageCount = inspection.pageCount;
    if (bookFormat != BookFormat.pdf && pageCount <= 0) {
      try {
        final bytes = await _blobs.readBytes(id);
        if (bytes != null) pageCount = countTextPages(decodeText(bytes));
      } catch (_) {
        // 页数只是展示信息，识别失败时打开后再补。
      }
    }
    final chosenCover = cover ?? inspection.cover;
    final now = DateTime.now();
    if (chosenCover != null && chosenCover.isNotEmpty) {
      try {
        await _blobs.putCover(id, chosenCover);
      } catch (_) {
        // 封面保存失败不影响阅读，仍显示生成的封面。
      }
    }
    final trimmedTitle = title?.trim();
    final book = Book(
      id: id,
      title: trimmedTitle == null || trimmedTitle.isEmpty
          ? bookTitleFromFileName(fileName)
          : trimmedTitle,
      fileName: fileName,
      format: bookFormat,
      pageCount: pageCount,
      fileSize: staged.length,
      importedAt: now,
      lastOpenedAt: now,
      coverUpdatedAt: chosenCover == null ? null : now,
    );
    _books.insert(0, book);
    _sortBooks();
    _persistBooks();
    notifyListeners();
    await flush();
    return ImportResult(book: book, existed: false);
  }

  /// 设置自定义封面。[bytes] 应已经缩小成适合书架的图片。
  Future<Book?> setCover(String id, Uint8List bytes) async {
    final book = bookById(id);
    if (book == null || bytes.isEmpty) return book;
    try {
      await _blobs.putCover(id, bytes);
    } catch (_) {
      return null;
    }
    final updated = _replaceBook(book.copyWith(coverUpdatedAt: DateTime.now()));
    _persistBooks();
    notifyListeners();
    return updated;
  }

  /// 移除自定义封面，回到生成的纯色封面。
  Future<Book?> removeCover(String id) async {
    final book = bookById(id);
    if (book == null) return null;
    try {
      await _blobs.removeCover(id);
    } catch (_) {
      // 记录清掉后，残留的封面文件由下次启动的清理处理。
    }
    final updated = _replaceBook(book.copyWith(clearCover: true));
    _persistBooks();
    notifyListeners();
    return updated;
  }

  /// 读取自定义封面；没有时返回 null。
  Future<Uint8List?> coverOf(String id) => _blobs.getCover(id);

  /// 等待尚未落盘的写入完成。
  Future<void> flush() => _writeQueue;

  Future<PdfSource?> sourceOf(String id) => _blobs.get(id);

  /// 读取书的原始内容；缺失时返回 null。
  Future<Uint8List?> readBytes(String id) => _blobs.readBytes(id);

  /// 以流的方式读取原始内容，供分享使用。
  Future<Stream<List<int>>?> openContent(String id) => _blobs.openRead(id);

  /// 把文本/Markdown 的内容解码成字符串；缺失时返回 null。
  Future<String?> readText(String id) async {
    final bytes = await _blobs.readBytes(id);
    if (bytes == null) return null;
    return decodeText(bytes);
  }

  Future<bool> removeBook(String id) async {
    final index = _books.indexWhere((book) => book.id == id);
    if (index < 0) return false;
    _books.removeAt(index);
    _persistBooks();
    notifyListeners();
    try {
      await _blobs.remove(id);
    } catch (_) {
      // 记录删除后，文件由下次启动的孤儿清理处理。
    }
    return true;
  }

  /// 记录一次打开，并把它排到书架最前。
  Book? touch(String id) {
    final book = bookById(id);
    if (book == null) return null;
    final touched = book.copyWith(lastOpenedAt: DateTime.now());
    final updated = _replaceBook(touched);
    _sortBooks();
    _persistBooks();
    notifyListeners();
    return updated;
  }

  /// 保存阅读进度（物理页）。不触发整体刷新。
  void saveProgress(String id, int page) {
    final book = bookById(id);
    if (book == null) return;
    if (book.lastPage == page) return;
    _replaceBook(book.copyWith(lastPage: page, lastOpenedAt: DateTime.now()));
    _persistBooks();
  }

  Book? updatePageCount(String id, int pageCount) {
    final book = bookById(id);
    if (book == null || pageCount <= 0 || book.pageCount == pageCount) {
      return book;
    }
    final updated = _replaceBook(book.copyWith(pageCount: pageCount));
    _persistBooks();
    notifyListeners();
    return updated;
  }

  Book? rename(String id, String title) {
    final trimmed = title.trim();
    final book = bookById(id);
    if (book == null) return null;
    if (trimmed.isEmpty || trimmed == book.title) return book;
    final updated = _replaceBook(book.copyWith(title: trimmed));
    _persistBooks();
    notifyListeners();
    return updated;
  }

  /// 设置页码起点：物理页 [physicalPage] 显示为 [startLabel]。
  Book? setPageOffset(String id, int offset) {
    final book = bookById(id);
    if (book == null) return null;
    final updated = _replaceBook(book.copyWith(pageOffset: offset));
    _persistBooks();
    notifyListeners();
    return updated;
  }

  // ----- 书签 -----

  Book? addBookmark(String id, int page, String title) {
    final book = bookById(id);
    if (book == null) return null;
    if (book.bookmarks.any((bookmark) => bookmark.page == page)) return book;
    final bookmark = Bookmark(
      id: newId(),
      page: page,
      title: title.trim().isEmpty ? '第 $page 页' : title.trim(),
      createdAt: DateTime.now(),
    );
    final updated = _replaceBook(
      book.copyWith(bookmarks: [...book.bookmarks, bookmark]),
    );
    _persistBooks();
    notifyListeners();
    return updated;
  }

  Book? removeBookmark(String id, String bookmarkId) {
    final book = bookById(id);
    if (book == null) return null;
    final remaining = book.bookmarks
        .where((bookmark) => bookmark.id != bookmarkId)
        .toList();
    if (remaining.length == book.bookmarks.length) return book;
    final updated = _replaceBook(book.copyWith(bookmarks: remaining));
    _persistBooks();
    notifyListeners();
    return updated;
  }

  Book? renameBookmark(String id, String bookmarkId, String title) {
    final book = bookById(id);
    if (book == null) return null;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return book;
    final updated = _replaceBook(
      book.copyWith(
        bookmarks: [
          for (final bookmark in book.bookmarks)
            bookmark.id == bookmarkId
                ? bookmark.copyWith(title: trimmed)
                : bookmark,
        ],
      ),
    );
    _persistBooks();
    notifyListeners();
    return updated;
  }

  // ----- 章节 -----

  List<Chapter> _sortedChapters(List<Chapter> chapters) {
    final indexed = chapters.asMap().entries.toList()
      ..sort((a, b) {
        final byPage = a.value.page.compareTo(b.value.page);
        if (byPage != 0) return byPage;
        return a.key.compareTo(b.key);
      });
    return [for (final entry in indexed) entry.value];
  }

  Book? addChapter(String id, String title, int page, {int level = 0}) {
    final book = bookById(id);
    if (book == null) return null;
    final chapter = Chapter(
      id: newId(),
      title: title.trim().isEmpty
          ? (level == 0 ? '未命名章节' : '未命名小节')
          : title.trim(),
      page: page,
      level: level,
    );
    final updated = _replaceBook(
      book.copyWith(chapters: _sortedChapters([...book.chapters, chapter])),
    );
    _persistBooks();
    notifyListeners();
    return updated;
  }

  Book? updateChapter(
    String id,
    String chapterId, {
    String? title,
    int? page,
    int? level,
  }) {
    final book = bookById(id);
    if (book == null) return null;
    var changed = false;
    final chapters = [
      for (final chapter in book.chapters)
        if (chapter.id == chapterId)
          () {
            final next = chapter.copyWith(
              title: (title ?? chapter.title).trim().isEmpty
                  ? chapter.title
                  : (title ?? chapter.title).trim(),
              page: page ?? chapter.page,
              level: level ?? chapter.level,
            );
            changed =
                changed ||
                next.title != chapter.title ||
                next.page != chapter.page ||
                next.level != chapter.level;
            return next;
          }()
        else
          chapter,
    ];
    if (!changed) return book;
    final updated = _replaceBook(
      book.copyWith(chapters: _sortedChapters(chapters)),
    );
    _persistBooks();
    notifyListeners();
    return updated;
  }

  Book? removeChapter(String id, String chapterId) {
    final book = bookById(id);
    if (book == null) return null;
    final remaining = book.chapters
        .where((chapter) => chapter.id != chapterId)
        .toList();
    if (remaining.length == book.chapters.length) return book;
    final updated = _replaceBook(book.copyWith(chapters: remaining));
    _persistBooks();
    notifyListeners();
    return updated;
  }

  /// 用 PDF 自带目录替换或合并现有章节。
  Book? replaceChapters(
    String id,
    List<Chapter> chapters, {
    bool merge = false,
  }) {
    final book = bookById(id);
    if (book == null) return null;
    final next = merge ? [...book.chapters, ...chapters] : chapters;
    final updated = _replaceBook(
      book.copyWith(chapters: _sortedChapters(next)),
    );
    _persistBooks();
    notifyListeners();
    return updated;
  }

  // ----- 分享文件带来的阅读信息 -----

  /// 把分享文件里可选带的书签、章节、页码起点、阅读进度和封面应用到书上。
  Future<void> applySharedInfo(
    String id, {
    int pageOffset = 0,
    int lastPage = 1,
    List<Chapter> chapters = const [],
    List<Bookmark> bookmarks = const [],
    Uint8List? cover,
  }) async {
    if (bookById(id) == null) return;
    if (pageOffset != 0) setPageOffset(id, pageOffset);
    if (lastPage > 1) saveProgress(id, lastPage);
    if (chapters.isNotEmpty) {
      replaceChapters(id, [
        for (final chapter in chapters)
          Chapter(
            id: newId(),
            title: chapter.title,
            page: chapter.page,
            level: chapter.level,
          ),
      ]);
    }
    for (final bookmark in bookmarks) {
      addBookmark(id, bookmark.page, bookmark.title);
    }
    if (cover != null && cover.isNotEmpty) {
      try {
        await setCover(id, cover);
      } catch (_) {
        // 封面写入失败不影响导入。
      }
    }
  }

  // ----- 阅读偏好 -----

  void updatePrefs(ReaderPrefs prefs) {
    final sortChanged = prefs.shelfSort != _prefs.shelfSort;
    _prefs = prefs;
    if (sortChanged) {
      _sortBooks();
      _persistBooks();
    }
    _persistPrefs();
    notifyListeners();
  }

  Book _replaceBook(Book book) {
    final index = _books.indexWhere((item) => item.id == book.id);
    if (index < 0) return book;
    _books[index] = book;
    return book;
  }
}
