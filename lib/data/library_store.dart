import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/book.dart';
import '../models/reader_prefs.dart';
import 'blob_store_io.dart'
    if (dart.library.js_interop) 'blob_store_web.dart'
    as platform;
import 'pdf_source.dart';

/// 导入失败时给用户看的错误。
class ImportException implements Exception {
  ImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 书架的全部状态：书籍记录、阅读偏好，以及 PDF 文件本身。
class LibraryStore extends ChangeNotifier {
  LibraryStore({BlobStore? blobs})
    : _blobs = blobs ?? platform.createBlobStore();

  static const _booksKey = 'bookleaf.books.v1';
  static const _prefsKey = 'bookleaf.settings.v1';

  final BlobStore _blobs;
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
    _books.sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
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
  Future<ImportResult> importPdf(Uint8List bytes, String fileName) async {
    if (bytes.isEmpty) {
      throw ImportException('文件是空的，无法导入。');
    }
    final id = sha1.convert(bytes).toString();
    final existing = bookById(id);
    if (existing != null) {
      final touched = existing.copyWith(lastOpenedAt: DateTime.now());
      final updated = _replaceBook(touched);
      await flush();
      return ImportResult(book: updated, existed: true);
    }

    var pageCount = 0;
    try {
      await pdfrxFlutterInitialize();
      final document = await PdfDocument.openData(
        bytes,
        sourceName: 'bookleaf-import-$id',
        useProgressiveLoading: false,
      );
      pageCount = document.pages.length;
      await document.dispose();
    } on PdfPasswordException {
      // 加密文件先入库，打开时再向用户要密码。
      pageCount = 0;
    } catch (_) {
      throw ImportException('这不是有效的 PDF 文件，或文件已损坏。');
    }
    if (pageCount == 0) {
      // 无法识别的加密 PDF 没有页数；后续由阅读器补上。
    }

    await _blobs.put(id, bytes);
    final now = DateTime.now();
    final book = Book(
      id: id,
      title: bookTitleFromFileName(fileName),
      fileName: fileName,
      pageCount: pageCount,
      fileSize: bytes.length,
      importedAt: now,
      lastOpenedAt: now,
    );
    _books.insert(0, book);
    _sortBooks();
    _persistBooks();
    notifyListeners();
    await flush();
    return ImportResult(book: book, existed: false);
  }

  /// 等待尚未落盘的写入完成。
  Future<void> flush() => _writeQueue;

  Future<PdfSource?> sourceOf(String id) => _blobs.get(id);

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

  // ----- 阅读偏好 -----

  void updatePrefs(ReaderPrefs prefs) {
    _prefs = prefs;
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
