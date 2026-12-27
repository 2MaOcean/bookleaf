import 'dart:typed_data';

import 'package:bookleaf/data/library_store.dart';
import 'package:bookleaf/data/pdf_source.dart';
import 'package:bookleaf/screens/library_screen.dart';
import 'package:bookleaf/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyBlobStore implements BlobStore {
  @override
  Future<PdfSource> put(String id, Uint8List bytes) async =>
      PdfSource(bytes: bytes);

  @override
  Future<PdfSource?> get(String id) async => null;

  @override
  Future<void> remove(String id) async {}

  @override
  Future<void> retainOnly(Iterable<String> keep) async {}
}

void main() {
  testWidgets('空书架显示引导文案', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(blobs: _EmptyBlobStore());
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh', 'CN'),
        theme: BookleafTheme.light(),
        home: LibraryScreen(store: store),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('书架还是空的'), findsOneWidget);
    expect(find.text('导入 PDF'), findsWidgets);
  });
}
