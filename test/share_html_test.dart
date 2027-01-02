import 'dart:convert';
import 'dart:typed_data';

import 'package:bookleaf/data/library_store.dart';
import 'package:bookleaf/data/pdf_inspector.dart';
import 'package:bookleaf/data/pdf_source.dart';
import 'package:bookleaf/data/share_html.dart';
import 'package:bookleaf/data/text_decoder.dart';
import 'package:bookleaf/data/text_pager.dart';
import 'package:bookleaf/models/book.dart';
import 'package:bookleaf/models/reader_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryBlobStore implements BlobStore {
  final Map<String, PdfSource> files = {};
  final Map<String, Uint8List> covers = {};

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
  }) async => const PdfInspection(pageCount: 5);
}

List<Object?> _booksJson(String html) {
  final match = RegExp(
    r'''<script\b[^>]*\bid\s*=\s*["']bookleaf-books["'][^>]*>([\s\S]*?)</script\s*>''',
  ).firstMatch(html);
  return jsonDecode(match!.group(1)!) as List<Object?>;
}

Map<String, dynamic>? _prefsJson(String html) {
  final match = RegExp(
    r'''<script\b[^>]*\bid\s*=\s*["']bookleaf-prefs["'][^>]*>([\s\S]*?)</script\s*>''',
  ).firstMatch(html);
  if (match == null) return null;
  return jsonDecode(match.group(1)!) as Map<String, dynamic>;
}

Future<LibraryStore> _storeWith(
  List<Book> books,
  _MemoryBlobStore blobs,
) async {
  SharedPreferences.setMockInitialValues({
    'bookleaf.books.v1': jsonEncode([for (final book in books) book.toJson()]),
  });
  final store = LibraryStore(blobs: blobs);
  await store.load();
  return store;
}

Future<Uint8List> _readAll(Stream<Uint8List> stream) async {
  final builder = BytesBuilder(copy: true);
  await for (final chunk in stream) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('文本解码', () {
    test('UTF-8 与带 BOM 的 UTF-8', () {
      expect(decodeText(Uint8List.fromList(utf8.encode('你好，书页'))), '你好，书页');
      expect(
        decodeText(
          Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode('书页')]),
        ),
        '书页',
      );
    });

    test('UTF-16 LE 带 BOM', () {
      final bytes = <int>[0xFF, 0xFE];
      for (final unit in '书页'.codeUnits) {
        bytes.add(unit & 0xFF);
        bytes.add(unit >> 8);
      }
      expect(decodeText(Uint8List.fromList(bytes)), '书页');
    });

    test('GBK 回退', () {
      // “书页”的 GBK 编码
      final bytes = Uint8List.fromList([0xCA, 0xE9, 0xD2, 0xB3]);
      expect(decodeText(bytes), '书页');
    });

    test('空内容与截断上限', () {
      expect(decodeText(Uint8List(0)), '');
      final long = Uint8List.fromList(utf8.encode('abcdef'));
      expect(decodeText(long, maxLength: 3), 'abc');
    });
  });

  group('文本分页', () {
    test('空文本一页', () {
      expect(paginateText(''), ['']);
      expect(paginateText('   \n\n '), ['']);
      expect(countTextPages(''), 1);
    });

    test('在段落处分页并保留全部文字', () {
      final paragraphs = [for (var i = 0; i < 20; i++) '第 $i 段，内容内容内容内容。'];
      final pages = paginateText(paragraphs.join('\n\n'), targetChars: 40);
      expect(pages.length, greaterThan(1));
      final joined = pages.join('\n\n');
      for (final paragraph in paragraphs) {
        expect(joined, contains(paragraph));
      }
      for (final page in pages) {
        expect(page.trim(), isNotEmpty);
      }
    });

    test('很长的单段按句子切开', () {
      final text = List.filled(100, '这是一个句子。').join();
      final pages = paginateText(text, targetChars: 40);
      expect(pages.length, greaterThan(1));
    });
  });

  group('分享 HTML', () {
    late _MemoryBlobStore blobs;
    late LibraryStore store;
    final date = DateTime(2026, 1, 1);

    setUp(() async {
      blobs = _MemoryBlobStore();
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4 fake content'));
      final md = Uint8List.fromList(utf8.encode('# 标题\n\n正文 **加粗**'));
      final txt = Uint8List.fromList(utf8.encode('纯文本内容'));
      final books = [
        Book(
          id: 'pdf-id',
          title: '样本 PDF',
          fileName: '样本.pdf',
          format: BookFormat.pdf,
          pageCount: 2,
          fileSize: pdf.length,
          importedAt: date,
          lastOpenedAt: date,
        ),
        Book(
          id: 'md-id',
          title: '笔记',
          fileName: '笔记.md',
          format: BookFormat.markdown,
          pageCount: 1,
          fileSize: md.length,
          importedAt: date,
          lastOpenedAt: date,
        ),
        Book(
          id: 'txt-id',
          title: '文本',
          fileName: '文本.txt',
          format: BookFormat.text,
          pageCount: 1,
          fileSize: txt.length,
          importedAt: date,
          lastOpenedAt: date,
        ),
      ];
      blobs.files['pdf-id'] = PdfSource(bytes: pdf);
      blobs.files['md-id'] = PdfSource(bytes: md);
      blobs.files['txt-id'] = PdfSource(bytes: txt);
      store = await _storeWith(books, blobs);
    });

    test('多本书分享 HTML 能往返解析', () async {
      final bytes = await _readAll(
        buildShareHtmlStream(store, const ['pdf-id', 'md-id', 'txt-id']),
      );
      final html = utf8.decode(bytes);
      expect(html, contains('id="bookleaf-books"'));
      expect(html, contains('pdfjsLib'));
      expect(html, contains("script id=\"bookleaf-resources\""));
      final shared = parseShareHtml(html);
      expect(shared.length, 3);
      expect(shared[0].title, '样本 PDF');
      expect(shared[0].format, BookFormat.pdf);
      expect(utf8.decode(shared[0].bytes), '%PDF-1.4 fake content');
      expect(shared[1].format, BookFormat.markdown);
      expect(utf8.decode(shared[1].bytes), '# 标题\n\n正文 **加粗**');
      expect(shared[2].format, BookFormat.text);
      expect(utf8.decode(shared[2].bytes), '纯文本内容');
    });

    test('分享文件包含 Markdown 渲染结果', () async {
      final bytes = await _readAll(
        buildShareHtmlStream(store, const ['md-id']),
      );
      final html = utf8.decode(bytes);
      final shared = parseShareHtml(html);
      expect(shared.single.title, '笔记');
      // JSON 放在 script 里时 < 会被转义成 \\u003c，浏览器解析后仍是 HTML。
      expect(html, contains(r'\u003ch1\u003e标题\u003c/h1\u003e'));
    });

    test('HTML 中没有内嵌书本时报 error:no book', () async {
      final bytes = await _readAll(buildShareHtmlStream(store, const []));
      final html = utf8.decode(bytes);
      expect(html, contains('bookleaf-books'));
      expect(() => parseShareHtml(html), throwsA(isA<ShareFormatException>()));
      expect(
        () => parseShareHtml('<html><body>hello</body></html>'),
        throwsA(
          isA<ShareFormatException>().having(
            (error) => error.message,
            'message',
            contains('error:no book'),
          ),
        ),
      );
      expect(html, contains('error:no book'));
    });

    test('标题中的特殊字符不会破坏脚本标签', () async {
      final odd = Book(
        id: 'pdf-id',
        title: 'a </script><script>alert(1)</script>',
        fileName: '样本.pdf',
        format: BookFormat.pdf,
        pageCount: 1,
        fileSize: 1,
        importedAt: date,
        lastOpenedAt: date,
      );
      store = await _storeWith([odd], blobs);
      final html = utf8.decode(
        await _readAll(buildShareHtmlStream(store, const ['pdf-id'])),
      );
      // only the real closing tags, no injected script from the title
      expect(
        RegExp(r'</script\s*>', caseSensitive: false).allMatches(html).length,
        lessThan(20),
      );
      final shared = parseShareHtml(html);
      expect(shared.single.title, odd.title);
    });

    test('空书单也能导出，且 no book 文案在模板中', () async {
      final html = utf8.decode(
        await _readAll(buildShareHtmlStream(store, const [])),
      );
      expect(html, contains('未指定书本'));
    });

    test('从 HTML 去除相邻脚本不会改变解析', () {
      final html =
          '<html><head><script id="bookleaf-books" type="application/json">'
          '[{"title":"T","fileName":"t.txt","format":"text","source":"hi"}]'
          '</script></head></html>';
      final shared = parseShareHtml(html);
      expect(shared.single.bytes, utf8.encode('hi'));
    });

    test('分享文件可以被导入（自动提取多本）', () async {
      final html = utf8.decode(
        await _readAll(
          buildShareHtmlStream(store, const ['pdf-id', 'md-id', 'txt-id']),
        ),
      );
      final shared = parseShareHtml(html);
      final target = _MemoryBlobStore();
      SharedPreferences.setMockInitialValues({});
      final targetStore = LibraryStore(
        blobs: target,
        inspector: _FakeInspector(),
      );
      await targetStore.load();
      var added = 0;
      var duplicates = 0;
      for (final book in shared) {
        final result = await targetStore.importFile(
          book.bytes,
          book.fileName,
          format: book.format,
          title: book.cleanTitle,
          autoCover: false,
        );
        if (result.existed) {
          duplicates++;
        } else {
          added++;
        }
      }
      expect(added, 3);
      expect(duplicates, 0);
      expect(targetStore.books.length, 3);
      final restored = {
        for (final book in targetStore.books) book.title: book.format,
      };
      expect(restored['样本 PDF'], BookFormat.pdf);
      expect(restored['笔记'], BookFormat.markdown);
      expect(restored['文本'], BookFormat.text);
      // 同样的内容再次导入时去重。
      final again = await targetStore.importFile(
        shared[1].bytes,
        shared[1].fileName,
        format: shared[1].format,
        title: shared[1].cleanTitle,
        autoCover: false,
      );
      expect(again.existed, isTrue);
    });

    test('普通 HTML 不会被误判为分享文件', () {
      expect(looksLikeShareHtml('<p>bookleaf-books</p>'), isFalse);
      expect(
        looksLikeShareHtml(
          '<meta name="bookleaf-share" content="1"><script id="bookleaf-books"></script>',
        ),
        isTrue,
      );
    });

    test('文件名清理', () {
      final name = shareFileName('a/b:c*d?', DateTime(2026, 12, 29));
      expect(name, 'bookleaf-a b c d-20261229.html');
      expect(
        shareFileName('', DateTime(2026, 1, 2)),
        'bookleaf-分享-20260102.html',
      );
    });
  });

  group('分享选项', () {
    late _MemoryBlobStore blobs;
    late LibraryStore store;
    final date = DateTime(2026, 1, 1);
    const coverBytes = [137, 80, 78, 71, 13, 10, 26, 10];

    setUp(() async {
      blobs = _MemoryBlobStore();
      final txt = Uint8List.fromList(utf8.encode('纯文本内容'));
      final books = [
        Book(
          id: 'txt-id',
          title: '文本',
          fileName: '文本.txt',
          format: BookFormat.text,
          pageCount: 1,
          fileSize: txt.length,
          importedAt: date,
          lastOpenedAt: date,
          lastPage: 2,
          pageOffset: 3,
          coverUpdatedAt: date,
          bookmarks: [
            Bookmark(id: 'mark-1', page: 1, title: '第一章', createdAt: date),
          ],
          chapters: [Chapter(id: 'chapter-1', title: '开始', page: 1, level: 1)],
        ),
        Book(
          id: 'plain-id',
          title: '干净',
          fileName: '干净.txt',
          format: BookFormat.text,
          pageCount: 1,
          fileSize: txt.length,
          importedAt: date,
          lastOpenedAt: date,
        ),
      ];
      blobs.files['txt-id'] = PdfSource(bytes: txt);
      blobs.files['plain-id'] = PdfSource(bytes: txt);
      blobs.covers['txt-id'] = Uint8List.fromList(coverBytes);
      store = await _storeWith(books, blobs);
      store.updatePrefs(store.prefs.copyWith(themeMode: AppThemeMode.dark));
    });

    test('关闭选项时书签、章节、进度、封面和外观都不导出', () async {
      final bytes = await _readAll(
        buildShareHtmlStream(store, const [
          'txt-id',
        ], options: ShareOptions.minimal),
      );
      final html = utf8.decode(bytes);
      final entry = _booksJson(html).single as Map<String, dynamic>;
      expect(entry.containsKey('bookmarks'), isFalse);
      expect(entry.containsKey('chapters'), isFalse);
      expect(entry.containsKey('pageOffset'), isFalse);
      expect(entry.containsKey('lastPage'), isFalse);
      expect(entry.containsKey('cover'), isFalse);
      expect(_prefsJson(html), isNull);
      expect(entry['data'], isNotEmpty);
    });

    test('默认导出书签、章节、进度和外观', () async {
      final bytes = await _readAll(
        buildShareHtmlStream(store, const ['txt-id']),
      );
      final html = utf8.decode(bytes);
      final entry = _booksJson(html).single as Map<String, dynamic>;
      expect(entry.containsKey('bookmarks'), isTrue);
      expect(entry.containsKey('chapters'), isTrue);
      expect(entry['pageOffset'], 3);
      expect(entry['lastPage'], 2);
      final prefs = _prefsJson(html);
      expect(prefs, isNotNull);
      expect(prefs!['themeMode'], 'dark');
    });

    test('封面以 data URI 导出，解析时回落为字节', () async {
      final bytes = await _readAll(
        buildShareHtmlStream(store, const ['txt-id']),
      );
      final html = utf8.decode(bytes);
      final entry = _booksJson(html).single as Map<String, dynamic>;
      expect(entry['cover'], startsWith('data:image/png;base64,'));
      final shared = parseShareHtml(html);
      expect(shared.single.cover, isNotNull);
      expect(shared.single.cover!.first, 137);
    });

    test('解析分享文件能恢复章节、书签和页码进度', () async {
      final bytes = await _readAll(
        buildShareHtmlStream(store, const [
          'txt-id',
        ], options: const ShareOptions(readerPrefs: false)),
      );
      final shared = parseShareHtml(utf8.decode(bytes)).single;
      expect(shared.bookmarks.single.title, '第一章');
      expect(shared.bookmarks.single.page, 1);
      expect(shared.chapters.single.title, '开始');
      expect(shared.chapters.single.level, 1);
      expect(shared.pageOffset, 3);
      expect(shared.lastPage, 2);
      expect(shared.cover, isNotNull);
    });

    test('没有可选内容的书在默认选项下不写空字段', () async {
      final html = utf8.decode(
        await _readAll(buildShareHtmlStream(store, const ['plain-id'])),
      );
      final entry = _booksJson(html).single as Map<String, dynamic>;
      expect(entry.containsKey('bookmarks'), isFalse);
      expect(entry.containsKey('chapters'), isFalse);
      expect(entry['pageOffset'], 0);
      expect(entry['lastPage'], 1);
      expect(entry.containsKey('cover'), isFalse);
    });
  });

  group('分享信息导入', () {
    test('导入后恢复书签、章节、页码起点、进度和封面', () async {
      final date = DateTime(2026, 1, 1);
      final txt = Uint8List.fromList(utf8.encode('内容'));
      final blobs = _MemoryBlobStore();
      final source = await _storeWith([
        Book(
          id: 'src',
          title: '来源',
          fileName: '来源.txt',
          format: BookFormat.text,
          pageCount: 3,
          fileSize: txt.length,
          importedAt: date,
          lastOpenedAt: date,
          lastPage: 2,
          pageOffset: 5,
          coverUpdatedAt: date,
          bookmarks: [Bookmark(id: 'b', page: 2, title: '这里', createdAt: date)],
          chapters: [Chapter(id: 'c', title: '章节', page: 2, level: 1)],
        ),
      ], blobs);
      blobs.files['src'] = PdfSource(bytes: txt);
      blobs.covers['src'] = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4]);
      final html = utf8.decode(
        await _readAll(buildShareHtmlStream(source, const ['src'])),
      );
      final shared = parseShareHtml(html).single;

      final targetBlobs = _MemoryBlobStore();
      SharedPreferences.setMockInitialValues({});
      final target = LibraryStore(blobs: targetBlobs);
      await target.load();
      final result = await target.importFile(
        shared.bytes,
        shared.fileName,
        format: shared.format,
        title: shared.cleanTitle,
        autoCover: false,
      );
      await target.applySharedInfo(
        result.book.id,
        pageOffset: shared.pageOffset,
        lastPage: shared.lastPage,
        chapters: shared.chapters,
        bookmarks: shared.bookmarks,
        cover: shared.cover,
      );
      final book = target.bookById(result.book.id)!;
      expect(book.pageOffset, 5);
      expect(book.lastPage, 2);
      expect(book.chapters.single.title, '章节');
      expect(book.chapters.single.level, 1);
      expect(book.bookmarks.single.title, '这里');
      expect(book.coverUpdatedAt, isNotNull);
      expect(targetBlobs.covers[book.id], isNotNull);

      // 分享文件没有进度/书签时不会改动已有的值。
      await target.applySharedInfo(book.id, pageOffset: 0, lastPage: 1);
      final unchanged = target.bookById(book.id)!;
      expect(unchanged.pageOffset, 5);
      expect(unchanged.lastPage, 2);
      expect(unchanged.chapters.length, 1);
      expect(unchanged.bookmarks.length, 1);
    });
  });

  group('多格式导入', () {
    test('未知扩展名按文本导入并估算页数', () async {
      final blobs = _MemoryBlobStore();
      SharedPreferences.setMockInitialValues({});
      final store = LibraryStore(blobs: blobs);
      await store.load();
      final result = await store.importFile(
        Uint8List.fromList(utf8.encode('不知名格式的文本')),
        '未知.abc',
      );
      expect(result.existed, isFalse);
      expect(result.book.format, BookFormat.text);
      expect(result.book.pageCount, greaterThan(0));
      expect(result.book.title, '未知');
      expect(blobs.files.length, 1);
    });

    test('Markdown 与文本格式', () async {
      final blobs = _MemoryBlobStore();
      SharedPreferences.setMockInitialValues({});
      final store = LibraryStore(blobs: blobs);
      await store.load();
      final md = await store.importFile(
        Uint8List.fromList(utf8.encode('# 标题')),
        '笔记.md',
      );
      expect(md.book.format, BookFormat.markdown);
      final txt = await store.importFile(
        Uint8List.fromList(utf8.encode('正文')),
        '正文.txt',
      );
      expect(txt.book.format, BookFormat.text);
      expect(await store.readText(txt.book.id), '正文');
    });

    test('相同内容的文本不会重复导入', () async {
      final blobs = _MemoryBlobStore();
      SharedPreferences.setMockInitialValues({});
      final store = LibraryStore(blobs: blobs);
      await store.load();
      final bytes = Uint8List.fromList(utf8.encode('同一段文本'));
      final first = await store.importFile(bytes, '一.txt');
      final second = await store.importFile(bytes, '二.txt');
      expect(first.existed, isFalse);
      expect(second.existed, isTrue);
      expect(store.books.length, 1);
    });
  });
}
