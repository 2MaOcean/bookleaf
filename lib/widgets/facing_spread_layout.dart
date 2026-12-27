import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// 横向排列的双页布局：奇数页在左、偶数页在右，每对页面沿水平方向依次排开。
///
/// pdfrx 自带的 [FacingPagesLayout] 沿竖直方向排列对开页，配合分页时是上下翻。
/// 这里把长轴改为水平，配合 [PdfPaging] 就是左右翻的“摊开的书”。
///
/// 第一页单独作为封面，之后每两页组成一个对开。
class FacingSpreadLayout extends PdfPageLayoutStrategy {
  const FacingSpreadLayout({
    this.margin = 8.0,
    this.coverPage = true,
    this.fitMode = PdfFitMode.fit,
  });

  final double margin;
  final bool coverPage;
  final PdfFitMode fitMode;

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final pages = context.pages;
    if (pages.isEmpty) {
      return PdfPageLayout(
        pageLayouts: const [],
        documentSize: Size.zero,
        margin: margin,
        fitMode: fitMode,
        primaryAxis: Axis.horizontal,
      );
    }
    final viewport = context.viewport;
    final hasViewport = viewport.width > 0 && viewport.height > 0;
    final availWidth = hasViewport ? viewport.width - margin * 2 : 0.0;
    final availHeight = hasViewport ? viewport.height - margin * 2 : 0.0;

    // 分组：封面单独一组，之后每两页一组。
    final spreads = <PdfPageRange>[];
    var index = 0;
    if (coverPage) {
      spreads.add(const PdfPageRange.single(1));
      index = 1;
    }
    for (; index < pages.length; index += 2) {
      spreads.add(PdfPageRange(index + 1, min(index + 2, pages.length)));
    }

    final rects = List<Rect>.filled(pages.length, Rect.zero);
    final spreadWidth = hasViewport
        ? availWidth
        : pages.fold<double>(0, (sum, page) => sum + page.width + margin);
    final baseHeight =
        pages.fold<double>(0, (h, page) => max(h, page.height)) + margin * 2;
    var x = margin;

    for (final spread in spreads) {
      final numbers = spread.pageNumbers.toList();
      final isSingle = numbers.length == 1;
      final cellWidth = isSingle ? spreadWidth : (spreadWidth - margin) / 2;
      for (var position = 0; position < numbers.length; position++) {
        final page = pages[numbers[position] - 1];
        final scale = _scaleFor(
          page.width,
          page.height,
          cellWidth,
          hasViewport ? availHeight : baseHeight - margin * 2,
        );
        final w = page.width * scale;
        final h = page.height * scale;
        final cellLeft = x + (isSingle ? 0 : (cellWidth + margin) * position);
        final left = cellLeft + (cellWidth - w) / 2;
        final top = hasViewport
            ? margin + (availHeight - h) / 2
            : margin + (baseHeight - margin * 2 - h) / 2;
        rects[numbers[position] - 1] = Rect.fromLTWH(left, top, w, h);
      }
      x += spreadWidth + margin;
    }

    return PdfPageLayout(
      pageLayouts: rects,
      documentSize: Size(x, hasViewport ? viewport.height : baseHeight),
      margin: margin,
      fitMode: fitMode,
      primaryAxis: Axis.horizontal,
      spreads: spreads,
    );
  }

  double _scaleFor(
    double pageWidth,
    double pageHeight,
    double cellWidth,
    double availHeight,
  ) {
    final w = max(pageWidth, 0.001);
    final h = max(pageHeight, 0.001);
    switch (fitMode) {
      case PdfFitMode.none:
        return 1.0;
      case PdfFitMode.cover:
        // 覆盖整个可用区域（可能裁切）。
        return max(cellWidth / w, availHeight / h);
      case PdfFitMode.fill:
        return cellWidth / w;
      case PdfFitMode.fit:
        return min(cellWidth / w, availHeight / h);
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FacingSpreadLayout &&
          other.margin == margin &&
          other.coverPage == coverPage &&
          other.fitMode == fitMode;

  @override
  int get hashCode => Object.hash(margin, coverPage, fitMode);
}
