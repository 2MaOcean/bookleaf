import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'cover_generator.dart';
import 'pdf_source.dart';

/// 导入时识别 PDF 的结果。
class PdfInspection {
  const PdfInspection({required this.pageCount, this.cover});

  /// 总页数；加密文件无法读取时为 0。
  final int pageCount;

  /// 第一页渲染出的封面；未要求或渲染失败时为 null。
  final Uint8List? cover;
}

/// PDF 无法用于导入的原因。
enum PdfImportProblem {
  /// 需要密码。
  encrypted,

  /// 不是有效的 PDF，或者已经损坏。
  invalid,
}

/// 导入时识别失败。
class PdfInspectionException implements Exception {
  const PdfInspectionException(this.problem);

  final PdfImportProblem problem;

  @override
  String toString() => 'PdfInspectionException(${problem.name})';
}

/// 读取 PDF 页数、生成默认封面。测试时可以替换成假的实现。
abstract class PdfInspector {
  /// 打开 PDF 并返回页数；[withCover] 为 true 时额外渲染第一页封面。
  Future<PdfInspection> inspect(PdfSource source, {bool withCover = false});
}

PdfInspector createPdfInspector() => PdfrxPdfInspector();

/// 用 pdfrx 打开 PDF。渐进加载只先测量第一页，大文件不用等全部页面测量完。
class PdfrxPdfInspector implements PdfInspector {
  @override
  Future<PdfInspection> inspect(
    PdfSource source, {
    bool withCover = false,
  }) async {
    PdfDocument? document;
    try {
      await pdfrxFlutterInitialize();
      final path = source.path;
      final bytes = source.bytes;
      if (path != null) {
        document = await PdfDocument.openFile(
          path,
          useProgressiveLoading: true,
        );
      } else if (bytes != null) {
        document = await PdfDocument.openData(
          bytes,
          sourceName: 'bookleaf-inspect',
          useProgressiveLoading: true,
        );
      } else {
        throw const PdfInspectionException(PdfImportProblem.invalid);
      }
      final pageCount = document.pages.length;
      final cover = withCover ? await renderFirstPageCover(document) : null;
      return PdfInspection(pageCount: pageCount, cover: cover);
    } on PdfPasswordException {
      throw const PdfInspectionException(PdfImportProblem.encrypted);
    } on PdfInspectionException {
      rethrow;
    } catch (_) {
      throw const PdfInspectionException(PdfImportProblem.invalid);
    } finally {
      try {
        await document?.dispose();
      } catch (_) {
        // 关闭失败不影响已经读到的结果。
      }
    }
  }
}
