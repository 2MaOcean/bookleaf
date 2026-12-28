import 'dart:io';

import 'dart:typed_data';

import 'package:bookleaf/data/library_store.dart';
import 'package:bookleaf/data/pdf_inspector.dart';
import 'package:bookleaf/data/pdf_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 只保存在内存里的存储，用来验证导入流程。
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

/// 用真实的 pdfrx/PDFium 打开一份测试 PDF，验证页数与封面生成。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // 测试环境没有 path_provider 插件；指定一个可写的缓存目录即可。
    final dir = Directory.systemTemp.createTempSync('bookleaf-pdfrx');
    Pdfrx.cacheDirectoryPath = dir.path;
  });

  test('读取页数并渲染第一页封面', () async {
    final file = File('test/fixtures/two_pages.pdf');
    final inspector = PdfrxPdfInspector();
    final result = await inspector.inspect(
      PdfSource(path: file.absolute.path),
      withCover: true,
    );
    expect(result.pageCount, 2);
    final cover = result.cover;
    expect(cover, isNotNull);
    // PNG 文件头。
    expect(cover!.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
  });

  test('导入真实 PDF 时读取页数并保存第一页封面', () async {
    SharedPreferences.setMockInitialValues({});
    final blobs = _MemoryBlobStore();
    final store = LibraryStore(blobs: blobs, inspector: PdfrxPdfInspector());
    await store.load();
    final file = File('test/fixtures/two_pages.pdf');
    final stages = <ImportStage>[];
    final result = await store.importPdfStream(
      file.openRead(),
      '两页.pdf',
      title: '我的两页书',
      totalBytes: file.lengthSync(),
      onProgress: (progress) => stages.add(progress.stage),
    );
    expect(result.book.title, '我的两页书');
    expect(result.book.pageCount, 2);
    expect(result.book.fileSize, file.lengthSync());
    final cover = blobs.covers[result.book.id];
    expect(cover, isNotNull);
    expect(cover!.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(
      stages,
      containsAllInOrder([
        ImportStage.reading,
        ImportStage.checking,
        ImportStage.saving,
      ]),
    );
  });

  test('不是 PDF 的文件被识别为无效', () async {
    final dir = await Directory.systemTemp.createTemp('bookleaf-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/not.pdf');
    await file.writeAsString('hello, not a pdf');
    final inspector = PdfrxPdfInspector();
    await expectLater(
      inspector.inspect(PdfSource(path: file.path)),
      throwsA(
        isA<PdfInspectionException>().having(
          (error) => error.problem,
          'problem',
          PdfImportProblem.invalid,
        ),
      ),
    );
  });
}
