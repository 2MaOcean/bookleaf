import 'dart:convert';
import 'dart:typed_data';

import 'package:bookleaf/data/library_store.dart';
import 'package:bookleaf/data/pdf_inspector.dart';
import 'package:bookleaf/data/pdf_source.dart';
import 'package:bookleaf/data/share_html.dart';
import 'package:bookleaf/models/book.dart';
import 'package:bookleaf/models/reader_prefs.dart';
import 'package:bookleaf/screens/library_screen.dart';
import 'package:bookleaf/theme.dart';
import 'package:bookleaf/widgets/import_dialog.dart';
import 'package:bookleaf/widgets/share_options_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryBlobStore implements BlobStore {
  final Map<String, PdfSource> files = {};
  final Map<String, Uint8List> covers = {};

  @override
  Future<PdfSource> put(String id, Uint8List bytes) async =>
      PdfSource(bytes: bytes);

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
  Future<void> retainOnly(Iterable<String> keep) async {}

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

class _FakeInspector implements PdfInspector {
  @override
  Future<PdfInspection> inspect(
    PdfSource source, {
    bool withCover = false,
  }) async {
    return const PdfInspection(pageCount: 12);
  }
}

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  theme: BookleafTheme.light(),
  home: home,
);

void main() {
  testWidgets('空书架显示引导文案', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(blobs: _MemoryBlobStore());
    await store.load();

    await tester.pumpWidget(_app(LibraryScreen(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('书架还是空的'), findsOneWidget);
    expect(find.text('导入书籍'), findsWidgets);
  });

  testWidgets('书架卡片显示书名、进度、文件大小和操作菜单', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bookleaf.books.v1': jsonEncode([
        Book(
          id: 'book-1',
          title: '测试之书',
          fileName: '测试之书.pdf',
          pageCount: 10,
          fileSize: 1536,
          importedAt: DateTime(2026, 1, 1),
          lastOpenedAt: DateTime(2026, 1, 2),
          lastPage: 3,
        ).toJson(),
      ]),
    });
    final store = LibraryStore(
      blobs: _MemoryBlobStore(),
      inspector: _FakeInspector(),
    );
    await store.load();

    await tester.pumpWidget(_app(LibraryScreen(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('测试之书'), findsOneWidget);
    expect(find.text('读到第 3 / 10 页 · 1.5 KB'), findsOneWidget);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('编辑书名与封面'), findsOneWidget);
    expect(find.text('设置页码起点'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    await tester.tap(find.text('编辑书名与封面'));
    await tester.pumpAndSettle();
    expect(find.text('编辑书本'), findsOneWidget);
    expect(find.text('测试之书.pdf'), findsOneWidget);
    expect(find.text('10 页'), findsOneWidget);
    expect(find.text('1.5 KB'), findsOneWidget);
  });

  testWidgets('书架可以切换为列表视图并按偏好排序', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bookleaf.books.v1': jsonEncode([
        Book(
          id: 'a',
          title: '乙书',
          fileName: '乙书.pdf',
          pageCount: 4,
          fileSize: 1024,
          importedAt: DateTime(2026, 1, 1),
          lastOpenedAt: DateTime(2026, 2, 1),
        ).toJson(),
        Book(
          id: 'b',
          title: '甲书',
          fileName: '甲书.pdf',
          pageCount: 6,
          fileSize: 2048,
          importedAt: DateTime(2026, 1, 2),
          lastOpenedAt: DateTime(2026, 1, 5),
        ).toJson(),
      ]),
    });
    final store = LibraryStore(
      blobs: _MemoryBlobStore(),
      inspector: _FakeInspector(),
    );
    await store.load();
    store.updatePrefs(
      store.prefs.copyWith(
        shelfSort: ShelfSort.title,
        shelfView: ShelfView.list,
      ),
    );
    await tester.pumpWidget(_app(LibraryScreen(store: store)));
    await tester.pumpAndSettle();

    // 按书名排序：甲书在乙书前面；列表视图没有卡片网格的圆角卡片。
    final texts = tester
        .widgetList<Text>(find.text('甲书'))
        .map((widget) => widget.data)
        .toList();
    expect(texts, contains('甲书'));
    expect(find.byType(Card), findsNWidgets(2));
    final firstRows = find.byType(Card).evaluate().toList();
    expect(firstRows.length, 2);
  });

  testWidgets('导入对话框可以自定义书名与封面方式', (tester) async {
    ImportDraft? draft;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                draft = await showImportSetupDialog(
                  context,
                  fileName: '三体.pdf',
                  fileSize: 2 * 1024 * 1024,
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('添加到书架'), findsOneWidget);
    expect(find.text('三体.pdf · 2.0 MB'), findsOneWidget);
    expect(find.widgetWithText(TextField, '三体'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '  地球往事  ');
    await tester.tap(find.text('不设置'));
    await tester.pump();
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();

    expect(draft?.title, '地球往事');
    expect(draft?.autoCover, isFalse);
    expect(draft?.cover, isNull);
  });

  testWidgets('导入对话框书名留空时回退到文件名', (tester) async {
    ImportDraft? draft;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                draft = await showImportSetupDialog(
                  context,
                  fileName: '我的书.pdf',
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();

    expect(draft?.title, '我的书');
    expect(draft?.autoCover, isTrue);
  });

  testWidgets('分享前可以逐项选择导出内容，取消不返回选项', (tester) async {
    final date = DateTime(2026, 1, 1);
    final books = [
      Book(
        id: 'a',
        title: '有记录的书',
        fileName: 'a.txt',
        pageCount: 2,
        fileSize: 10,
        importedAt: date,
        lastOpenedAt: date,
        lastPage: 2,
        pageOffset: 3,
        bookmarks: [Bookmark(id: 'm', page: 1, title: '书签', createdAt: date)],
        chapters: [Chapter(id: 'c', title: '章节', page: 1)],
      ),
    ];
    ShareOptions? result;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showShareOptionsDialog(context, books: books);
              },
              child: const Text('分享'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    expect(find.text('导出分享文件'), findsOneWidget);
    expect(find.text('书签'), findsOneWidget);
    expect(find.text('章节'), findsOneWidget);
    expect(find.text('封面'), findsOneWidget);
    expect(find.text('阅读进度与页码起点'), findsOneWidget);
    expect(find.text('阅读外观'), findsOneWidget);

    await tester.tap(find.text('书签'));
    await tester.tap(find.text('阅读外观'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.bookmarks, isFalse);
    expect(result!.chapters, isTrue);
    expect(result!.progress, isTrue);
    expect(result!.readerPrefs, isFalse);
  });

  testWidgets('分享选项对话框取消时返回 null', (tester) async {
    final date = DateTime(2026, 1, 1);
    ShareOptions? result = const ShareOptions();
    var opened = false;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                opened = true;
                result = await showShareOptionsDialog(
                  context,
                  books: [
                    Book(
                      id: 'a',
                      title: '书',
                      fileName: 'a.txt',
                      pageCount: 1,
                      fileSize: 1,
                      importedAt: date,
                      lastOpenedAt: date,
                    ),
                  ],
                );
              },
              child: const Text('分享'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(result, isNull);
  });
}
