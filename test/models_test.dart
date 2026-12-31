import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:bookleaf/data/library_store.dart';
import 'package:bookleaf/data/pdf_inspector.dart';
import 'package:bookleaf/data/pdf_source.dart';
import 'package:bookleaf/models/book.dart';
import 'package:bookleaf/models/reader_prefs.dart';
import 'package:bookleaf/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 不在 test 中真正读写文件。
class _FakeBlobStore implements BlobStore {
  final Map<String, PdfSource> files = {};
  final Map<String, Uint8List> covers = {};
  final List<int> stagedLengths = [];

  @override
  Future<PdfSource> put(String id, Uint8List bytes) async {
    final source = PdfSource(bytes: bytes);
    files[id] = source;
    return source;
  }

  @override
  Future<StagedPdf> stage(
    Stream<List<int>> chunks, {
    void Function(int bytesRead)? onProgress,
  }) async {
    final builder = BytesBuilder(copy: true);
    var length = 0;
    await for (final chunk in chunks) {
      builder.add(chunk);
      length += chunk.length;
      onProgress?.call(length);
    }
    final bytes = builder.takeBytes();
    stagedLengths.add(length);
    return StagedPdf(
      source: PdfSource(bytes: bytes),
      length: length,
      commit: (id) async {
        final source = PdfSource(bytes: bytes);
        files[id] = source;
        return source;
      },
      discard: () async {},
    );
  }

  @override
  Future<PdfSource?> get(String id) async => files[id];

  @override
  Future<Uint8List?> readBytes(String id) async => files[id]?.bytes;

  @override
  Future<Stream<List<int>>?> openRead(String id) async {
    final bytes = files[id]?.bytes;
    return bytes == null ? null : Stream.value(bytes);
  }

  @override
  Future<void> remove(String id) async {
    files.remove(id);
    covers.remove(id);
  }

  @override
  Future<void> retainOnly(Iterable<String> keep) async {
    final keepSet = keep.toSet();
    files.removeWhere((id, value) => !keepSet.contains(id));
    covers.removeWhere((id, value) => !keepSet.contains(id));
  }

  @override
  Future<void> putCover(String id, Uint8List bytes) async {
    covers[id] = bytes;
  }

  @override
  Future<Uint8List?> getCover(String id) async => covers[id];

  @override
  Future<void> removeCover(String id) async {
    covers.remove(id);
  }
}

/// 不真正打开 PDF 的检测器。
class _FakeInspector implements PdfInspector {
  _FakeInspector({Uint8List? cover}) : cover = cover ?? _coverBytes;

  final int pageCount = 5;

  /// 测试默认带一张封面。
  final Uint8List? cover;
  PdfInspectionException? error;
  int calls = 0;
  bool lastWithCover = false;

  @override
  Future<PdfInspection> inspect(
    PdfSource source, {
    bool withCover = false,
  }) async {
    calls++;
    lastWithCover = withCover;
    if (error != null) throw error!;
    return PdfInspection(pageCount: pageCount, cover: withCover ? cover : null);
  }
}

final Uint8List _coverBytes = Uint8List.fromList([9, 9, 9]);
final _date = DateTime(2026, 1, 1);

Book _book() {
  return Book(
    id: 'book-1',
    title: '测试之书',
    fileName: '测试之书.pdf',
    pageCount: 10,
    fileSize: 1234,
    importedAt: DateTime(2026, 1, 1),
    lastOpenedAt: DateTime(2026, 1, 2),
    lastPage: 3,
    pageOffset: 2,
    bookmarks: [Bookmark(id: 'b1', page: 3, title: '第 5 页', createdAt: _date)],
    chapters: const [
      Chapter(id: 'c1', title: '第一章', page: 1),
      Chapter(id: 'c2', title: '第一节', page: 3, level: 1),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('书名与路径', () {
    test('去掉路径和 .pdf 后缀', () {
      expect(bookBaseName(r'/tmp/books/三体.PDF'), '三体');
      expect(bookBaseName('a/b.pdf'), 'b');
      expect(bookBaseName('noext'), 'noext');
    });

    test('用文件名作为书名', () {
      expect(bookTitleFromFileName('/tmp/三体.pdf'), '三体');
      expect(bookTitleFromFileName('.pdf'), '未命名');
    });
  });

  group('Book', () {
    test('显示页码等于物理页加偏移', () {
      final book = _book();
      expect(book.labelOf(1), 3);
      expect(book.labelOf(10), 12);
    });

    test('查找当前页书签和章节', () {
      final book = _book();
      expect(book.bookmarkAt(3)?.title, '第 5 页');
      expect(book.bookmarkAt(4), isNull);
      expect(book.chapterAt(2)?.title, '第一章');
      expect(book.chapterAt(3)?.title, '第一节');
      expect(book.chapterAt(9)?.title, '第一节');
    });

    test('JSON 往返保留字段', () {
      final book = _book();
      final restored = Book.fromJson(
        jsonDecode(jsonEncode(book.toJson())) as Map<String, dynamic>,
      );
      expect(restored.id, book.id);
      expect(restored.title, book.title);
      expect(restored.pageOffset, 2);
      expect(restored.lastPage, 3);
      expect(restored.bookmarks.single.page, 3);
      expect(restored.chapters.length, 2);
      expect(restored.chapters.last.isSection, isTrue);
    });

    test('封面更新时间可以往返和清除', () {
      final withCover = _book().copyWith(coverUpdatedAt: _date);
      final restored = Book.fromJson(
        jsonDecode(jsonEncode(withCover.toJson())) as Map<String, dynamic>,
      );
      expect(restored.coverUpdatedAt, _date);
      expect(restored.copyWith(title: '新名字').coverUpdatedAt, _date);
      expect(restored.copyWith(clearCover: true).coverUpdatedAt, isNull);
      expect(Book.fromJson(_book().toJson()).coverUpdatedAt, isNull);
      expect(
        Book.fromJson({'id': 'a', 'coverUpdatedAt': '不是时间'}).coverUpdatedAt,
        isNull,
      );
    });

    test('格式字段可以往返，旧记录按 PDF 读取', () {
      final markdown = _book().copyWith(format: BookFormat.markdown);
      final restored = Book.fromJson(
        jsonDecode(jsonEncode(markdown.toJson())) as Map<String, dynamic>,
      );
      expect(restored.format, BookFormat.markdown);
      expect(restored.formatLabel, 'Markdown');
      final legacy = Map<String, dynamic>.from(_book().toJson())
        ..remove('format');
      expect(Book.fromJson(legacy).format, BookFormat.pdf);
    });

    test('copyWith 不改变其他字段', () {
      final book = _book();
      final renamed = book.copyWith(title: '新名字', pageCount: 20);
      expect(renamed.title, '新名字');
      expect(renamed.pageCount, 20);
      expect(renamed.pageOffset, 2);
      expect(renamed.bookmarks, same(book.bookmarks));
    });

    test('Bookmark 和 Chapter 的 JSON', () {
      final bookmark = Bookmark.fromJson({
        'id': 'b',
        'page': '4',
        'title': '标题',
      });
      expect(bookmark.page, 4);
      expect(bookmark.title, '标题');
      expect(bookmark.copyWith(title: '新').title, '新');

      final chapter = Chapter.fromJson({'id': 'c', 'page': 2, 'level': 1});
      expect(chapter.isSection, isTrue);
      expect(chapter.copyWith(page: 5).page, 5);
    });
  });

  group('主题与阅读底色', () {
    test('种子色会改变主题主色', () {
      final olive = BookleafTheme.light();
      final teal = BookleafTheme.light(seed: const Color(0xFF3E6B6B));
      expect(teal.colorScheme.primary, isNot(olive.colorScheme.primary));
      expect(
        BookleafTheme.dark(seed: const Color(0xFF3E6B6B)).colorScheme.primary,
        isNot(BookleafTheme.dark().colorScheme.primary),
      );
    });

    test('阅读底色随外观明暗变化，暗夜底色始终是深色', () {
      final light = BookleafTheme.light();
      final dark = BookleafTheme.dark();
      final paperLight = ReaderPalette.of(light, const ReaderPrefs());
      expect(paperLight.background, BookleafTheme.readerLight);
      expect(paperLight.isDark, isFalse);
      final warm = ReaderPalette.of(
        light,
        const ReaderPrefs(readerPaper: ReaderPaper.warm),
      );
      expect(warm.background, isNot(paperLight.background));
      final night = ReaderPalette.of(
        light,
        const ReaderPrefs(readerPaper: ReaderPaper.night),
      );
      expect(night.isDark, isTrue);
      final paperDark = ReaderPalette.of(dark, const ReaderPrefs());
      expect(paperDark.background, BookleafTheme.readerDark);
      expect(paperDark.isDark, isTrue);
    });
  });

  group('阅读偏好', () {
    test('JSON 往返', () {
      const prefs = ReaderPrefs(
        layout: ReaderLayout.facing,
        themeMode: AppThemeMode.dark,
        keepAwake: false,
        invertImages: true,
      );
      final restored = ReaderPrefs.fromJson(
        jsonDecode(jsonEncode(prefs.toJson())) as Map<String, dynamic>,
      );
      expect(restored.layout, ReaderLayout.facing);
      expect(restored.themeMode, AppThemeMode.dark);
      expect(restored.keepAwake, isFalse);
      expect(restored.invertImages, isTrue);
    });

    test('未知值回退到默认', () {
      final prefs = ReaderPrefs.fromJson({'layout': 'unknown', 'themeMode': 3});
      expect(prefs.layout, ReaderLayout.singlePage);
      expect(prefs.themeMode, AppThemeMode.system);
    });

    test('个性化设置会保存并在重启后恢复', () async {
      SharedPreferences.setMockInitialValues({});
      final blobs = _FakeBlobStore();
      final store = LibraryStore(blobs: blobs);
      await store.load();
      store.updatePrefs(
        const ReaderPrefs(
          seedColor: Color(0xFF3E6B6B),
          readerPaper: ReaderPaper.warm,
          readerTypeface: ReaderTypeface.serif,
          readerLineHeight: 2.1,
          shelfSort: ShelfSort.title,
          shelfView: ShelfView.list,
        ),
      );
      await store.flush();
      final reopened = LibraryStore(blobs: blobs);
      await reopened.load();
      final prefs = reopened.prefs;
      expect(prefs.seedColor, const Color(0xFF3E6B6B));
      expect(prefs.readerPaper, ReaderPaper.warm);
      expect(prefs.readerTypeface, ReaderTypeface.serif);
      expect(prefs.readerLineHeight, 2.1);
      expect(prefs.shelfSort, ShelfSort.title);
      expect(prefs.shelfView, ShelfView.list);
    });

    test('行距和种子色越界时回退或裁剪', () {
      final prefs = ReaderPrefs.fromJson({
        'readerLineHeight': 99,
        'seedColor': 'ff112233',
      });
      expect(prefs.readerLineHeight, ReaderPrefs.maxLineHeight);
      expect(prefs.seedColor, const Color(0xFF112233));
      final cleared = const ReaderPrefs(seedColor: Color(0xFF3E6B6B))
          .copyWith(clearSeedColor: true);
      expect(cleared.seedColor, isNull);
    });
  });

  group('LibraryStore', () {
    late _FakeBlobStore blobs;
    late LibraryStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'bookleaf.books.v1': jsonEncode([_book().toJson()]),
      });
      blobs = _FakeBlobStore();
      blobs.files['book-1'] = PdfSource(bytes: Uint8List.fromList([1, 2, 3]));
      store = LibraryStore(blobs: blobs);
      await store.load();
    });

    test('读取已有书籍并改名', () async {
      final book = store.books.single;
      expect(book.title, '测试之书');
      expect(await store.sourceOf(book.id), isNotNull);
      expect(store.rename(book.id, '新书名')?.title, '新书名');
      expect(store.bookById(book.id)?.title, '新书名');
    });

    test('设置页码起点与书签', () async {
      final book = store.books.single;
      store.setPageOffset(book.id, -2);
      expect(store.bookById(book.id)?.labelOf(3), 1);
      store.removeBookmark(book.id, 'b1');
      expect(store.bookById(book.id)!.bookmarks, isEmpty);

      store.addBookmark(book.id, 3, '');
      final updated = store.bookById(book.id)!;
      expect(updated.bookmarks.single.title, '第 3 页');
      expect(updated.bookmarkAt(3), isNotNull);
      store.renameBookmark(book.id, updated.bookmarks.single.id, '新书签');
      expect(store.bookById(book.id)!.bookmarks.single.title, '新书签');
      store.removeBookmark(book.id, updated.bookmarks.single.id);
      expect(store.bookById(book.id)!.bookmarks, isEmpty);
    });

    test('章节增删改与合并导入', () async {
      final book = store.books.single;
      store.addChapter(book.id, '第二章', 6);
      store.addChapter(book.id, '第二节', 7, level: 1);
      store.addChapter(book.id, '', 8);
      var updated = store.bookById(book.id)!;
      expect(updated.chapters.length, 5);
      expect(updated.chapters.last.title, '未命名章节');
      expect(updated.chapterAt(7)?.title, '第二节');

      final second = updated.chapters.firstWhere(
        (chapter) => chapter.title == '第二章',
      );
      store.updateChapter(book.id, second.id, title: '改名', page: 5);
      expect(
        store
            .bookById(book.id)!
            .chapters
            .firstWhere((chapter) => chapter.id == second.id)
            .title,
        '改名',
      );

      final extra = [Chapter(id: newId(), title: '附记', page: 9)];
      store.replaceChapters(book.id, extra, merge: true);
      updated = store.bookById(book.id)!;
      expect(updated.chapters.length, 6);
      expect(updated.chapters.last.title, '附记');

      store.replaceChapters(book.id, extra);
      updated = store.bookById(book.id)!;
      expect(updated.chapters.length, 1);
      store.removeChapter(book.id, updated.chapters.single.id);
      expect(store.bookById(book.id)!.chapters, isEmpty);
    });

    test('阅读偏好会持久化', () async {
      store.updatePrefs(
        const ReaderPrefs(
          layout: ReaderLayout.facing,
          themeMode: AppThemeMode.dark,
          keepAwake: false,
        ),
      );
      await store.flush();
      final reopened = LibraryStore(blobs: blobs);
      await reopened.load();
      expect(reopened.prefs.layout, ReaderLayout.facing);
      expect(reopened.prefs.themeMode, AppThemeMode.dark);
      expect(reopened.prefs.keepAwake, isFalse);
    });

    test('删除书籍同时删除文件', () async {
      final book = store.books.single;
      expect(await store.removeBook(book.id), isTrue);
      expect(store.books, isEmpty);
      expect(blobs.files, isEmpty);
      expect(await store.sourceOf(book.id), isNull);
    });

    test('进度读取与页数更新', () async {
      final book = store.books.single;
      store.saveProgress(book.id, 7);
      await store.flush();
      final reopened = LibraryStore(blobs: blobs);
      await reopened.load();
      expect(reopened.bookById(book.id)!.lastPage, 7);
      reopened.updatePageCount(book.id, 12);
      expect(reopened.bookById(book.id)!.pageCount, 12);
    });
  });

  group('导入 PDF', () {
    late _FakeBlobStore blobs;
    late _FakeInspector inspector;
    late LibraryStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      blobs = _FakeBlobStore();
      inspector = _FakeInspector();
      store = LibraryStore(blobs: blobs, inspector: inspector);
      await store.load();
    });

    Future<ImportResult> importStream(
      List<List<int>> chunks, {
      String? title,
      Uint8List? cover,
      bool autoCover = true,
      List<ImportProgress>? progress,
      String fileName = '我的书.pdf',
    }) {
      return store.importPdfStream(
        Stream.fromIterable(chunks),
        fileName,
        title: title,
        cover: cover,
        autoCover: autoCover,
        totalBytes: 6,
        onProgress: progress?.add,
      );
    }

    test('分块读取，按内容去重，带自定义书名', () async {
      final progress = <ImportProgress>[];
      final result = await importStream(
        [
          [1, 2],
          [3, 4, 5, 6],
        ],
        title: ' 自定义书名 ',
        progress: progress,
      );
      expect(result.existed, isFalse);
      expect(result.book.title, '自定义书名');
      expect(result.book.fileSize, 6);
      expect(result.book.pageCount, 5);
      expect(result.book.coverUpdatedAt, isNotNull);
      expect(blobs.stagedLengths, [6]);
      expect(blobs.stagedLengths.single, 6);
      expect(blobs.files.keys.single, result.book.id);
      expect(blobs.covers.keys.single, result.book.id);
      expect(progress.map((item) => item.stage).toList(), [
        ImportStage.reading,
        ImportStage.reading,
        ImportStage.checking,
        ImportStage.saving,
      ]);
      expect(progress.first.fraction, closeTo(1 / 3, 0.001));
      expect(progress.last.fraction, 1);

      final again = await importStream([
        [1, 2, 3],
        [4, 5, 6],
      ], fileName: '另一个文件.pdf');
      expect(again.existed, isTrue);
      expect(again.book.id, result.book.id);
      expect(store.books.length, 1);
      expect(blobs.files.length, 1);
      expect(again.book.title, '自定义书名');
    });

    test('书名留空时用文件名', () async {
      final result = await importStream(
        [
          [1, 2, 3],
          [4, 5, 6],
        ],
        title: '   ',
        fileName: '三体.pdf',
      );
      expect(result.book.title, '三体');
    });

    test('用户封面优先，关闭自动封面时不询问', () async {
      final result = await importStream(
        [
          [1, 2, 3],
          [4, 5, 6],
        ],
        cover: _coverBytes,
        autoCover: true,
      );
      expect(inspector.lastWithCover, isFalse);
      expect(blobs.covers[result.book.id], _coverBytes);

      final noCover = await importStream([
        [7, 8, 9, 10, 11, 12],
      ], autoCover: false);
      expect(noCover.book.coverUpdatedAt, isNull);
      expect(blobs.covers.containsKey(noCover.book.id), isFalse);
    });

    test('加密 PDF 仍导入，页数留给阅读器补充', () async {
      inspector.error = const PdfInspectionException(
        PdfImportProblem.encrypted,
      );
      final result = await importStream([
        [1, 2, 3],
        [4, 5, 6],
      ]);
      expect(result.existed, isFalse);
      expect(result.book.pageCount, 0);
      expect(blobs.files.length, 1);
    });

    test('无效 PDF 不留下文件', () async {
      inspector.error = const PdfInspectionException(PdfImportProblem.invalid);
      await expectLater(
        importStream([
          [1, 2, 3],
          [4, 5, 6],
        ]),
        throwsA(
          isA<ImportException>().having(
            (error) => error.message,
            'message',
            contains('损坏'),
          ),
        ),
      );
      expect(blobs.files, isEmpty);
      expect(store.books, isEmpty);
    });

    test('空文件被拒绝', () async {
      await expectLater(
        importStream(const [], fileName: '空.pdf'),
        throwsA(isA<ImportException>()),
      );
      expect(blobs.files, isEmpty);
      expect(store.books, isEmpty);
    });

    test('读取流失败不会留下文件', () async {
      final failing = Stream<List<int>>.error(StateError('读取失败'));
      await expectLater(
        store.importPdfStream(failing, '坏文件.pdf'),
        throwsA(isA<StateError>()),
      );
      expect(blobs.files, isEmpty);
      expect(store.books, isEmpty);
    });
  });

  group('封面', () {
    late _FakeBlobStore blobs;
    late LibraryStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      blobs = _FakeBlobStore();
      store = LibraryStore(blobs: blobs, inspector: _FakeInspector());
      await store.load();
      await store.importPdfStream(Stream.value([1, 2, 3]), '书.pdf');
    });

    test('设置、读取、移除封面', () async {
      final book = store.books.single;
      final cover = Uint8List.fromList([7, 7, 7]);
      final updated = await store.setCover(book.id, cover);
      expect(updated?.coverUpdatedAt, isNotNull);
      expect(await store.coverOf(book.id), cover);

      final removed = await store.removeCover(book.id);
      expect(removed?.coverUpdatedAt, isNull);
      expect(await store.coverOf(book.id), isNull);
    });

    test('删除书籍同时删除封面', () async {
      final book = store.books.single;
      await store.setCover(book.id, Uint8List.fromList([7]));
      await store.removeBook(book.id);
      expect(blobs.covers, isEmpty);
    });

    test('孤儿清理同时清理封面', () async {
      final book = store.books.single;
      await store.setCover(book.id, Uint8List.fromList([7]));
      blobs.covers['stale'] = Uint8List.fromList([8]);
      await blobs.retainOnly([book.id]);
      expect(blobs.covers.keys, [book.id]);
    });
  });
}
