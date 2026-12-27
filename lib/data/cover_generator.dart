import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

/// 生成封面的目标宽度（像素）。书架上的封面宽度约 150–200 逻辑像素。
const int coverWidth = 480;

/// 把 PDF 第一页渲染成 PNG 字节，用作默认封面。
/// 失败或无法打开时返回 null，由调用方回退到纯色封面。
Future<Uint8List?> renderFirstPageCover(PdfDocument document) async {
  try {
    if (document.pages.isEmpty) return null;
    final page = document.pages.first;
    final width = page.width;
    final height = page.height;
    if (width <= 0 || height <= 0) return null;
    final targetWidth = coverWidth.toDouble();
    final targetHeight = targetWidth * height / width;
    final rendered = await page.render(
      fullWidth: targetWidth,
      fullHeight: targetHeight,
    );
    if (rendered == null) return null;
    try {
      final image = await rendered.createImage(pixelSizeThreshold: coverWidth);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data?.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      rendered.dispose();
    }
  } catch (_) {
    return null;
  }
}

/// 从用户选择的图片生成统一大小的封面。
/// 图片本身不合法时返回 null。
Future<Uint8List?> prepareCoverImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: coverWidth,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        return data?.buffer.asUint8List();
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } catch (_) {
    return null;
  }
}
