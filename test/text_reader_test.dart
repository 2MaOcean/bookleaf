import 'dart:convert';
import 'dart:typed_data';

import 'package:bookleaf/data/library_store.dart';
import 'package:bookleaf/data/pdf_source.dart';
import 'package:bookleaf/models/book.dart';
import 'package:bookleaf/screens/text_reader_screen.dart';
import 'package:bookleaf/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryBlobStore implements BlobStore {
  final Map<String, PdfSource> files = {};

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
  }

  @override
  Future<void> retainOnly(Iterable<String> keep) async {}

  @override
  Future<void> putCover(String id, Uint8List bytes) async {}

  @override
  Future<Uint8List?> getCover(String id) async => null;

  @override
  Future<void> removeCover(String id) async {}
}

Future<LibraryStore> _storeWithText(String text, String fileName) async {
  final id = 'text-id';
  final blobs = _MemoryBlobStore();
  blobs.files[id] = PdfSource(bytes: Uint8List.fromList(utf8.encode(text)));
  SharedPreferences.setMockInitialValues({
    'bookleaf.books.v1': jsonEncode([
      Book(
        id: id,
        title: '文本之书',
        fileName: fileName,
        format: BookFormat.text,
        pageCount: 0,
        fileSize: text.length,
        importedAt: DateTime(2026, 1, 1),
        lastOpenedAt: DateTime(2026, 1, 2),
      ).toJson(),
    ]),
  });
  final store = LibraryStore(blobs: blobs);
  await store.load();
  return store;
}

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  theme: BookleafTheme.light(),
  home: home,
);

void main() {
  testWidgets('文本阅读器分页、翻页并记住进度', (tester) async {
    final text = [for (var i = 0; i < 300; i++) '第 $i 段，一些可以阅读的文字内容。']
        .join('\n\n');
    final store = await _storeWithText(text, '长文.txt');

    await tester.pumpWidget(
      _app(TextReaderScreen(store: store, bookId: 'text-id')),
    );
    await tester.pumpAndSettle();

    expect(find.text('文本之书'), findsOneWidget);
    expect(find.textContaining('第 0 段'), findsOneWidget);
    final book = store.bookById('text-id')!;
    expect(book.pageCount, greaterThan(1));

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2 / ${book.pageCount}'), findsOneWidget);
    expect(store.bookById('text-id')!.lastPage, 2);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放大字号'));
    await tester.pumpAndSettle();
    expect(store.prefs.textFontSize, 18);
  });

  testWidgets('文本缺失时显示提示', (tester) async {
    final store = await _storeWithText('内容', '文件.txt');
    await store.removeBook('text-id');
    await tester.pumpWidget(
      _app(TextReaderScreen(store: store, bookId: 'text-id')),
    );
    await tester.pumpAndSettle();
    expect(find.text('找不到这本书'), findsOneWidget);
  });
}
