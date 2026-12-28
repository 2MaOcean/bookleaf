/// 文本按“页”切分，用于在阅读器里翻页。
///
/// 不按固定字符数硬切：优先在空行（段落）处分页，避免把一句话拆开，
/// 并且保留原始换行。
///
/// 每页目标字符数，越长越少页。
const int pageTargetChars = 1600;

List<String> paginateText(String text, {int targetChars = pageTargetChars}) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final trimmed = normalized.trim();
  if (trimmed.isEmpty) return const [''];
  final blocks = _splitBlocks(trimmed);
  final pages = <String>[];
  final buffer = StringBuffer();
  var length = 0;
  for (final block in blocks) {
    if (buffer.isNotEmpty && length + block.length + 2 > targetChars) {
      pages.add(buffer.toString().trimRight());
      buffer.clear();
      length = 0;
    }
    if (buffer.isNotEmpty) {
      buffer.write('\n\n');
      length += 2;
    }
    if (block.length > targetChars * 2) {
      // 特别长的单段（如无空行的长文本）按句子切开。
      for (final piece in _splitLongBlock(block, targetChars)) {
        if (buffer.isNotEmpty && length + piece.length + 2 > targetChars) {
          pages.add(buffer.toString().trimRight());
          buffer.clear();
          length = 0;
        }
        if (buffer.isNotEmpty) {
          buffer.write('\n\n');
          length += 2;
        }
        buffer.write(piece);
        length += piece.length;
      }
    } else {
      buffer.write(block);
      length += block.length;
    }
  }
  if (buffer.isNotEmpty) pages.add(buffer.toString().trimRight());
  if (pages.isEmpty) return const [''];
  return pages;
}

List<String> _splitBlocks(String text) {
  return text.split(RegExp(r'\n[ \t]*\n+'));
}

Iterable<String> _splitLongBlock(String block, int targetChars) sync* {
  // 先按换行拆，再按中文句末标点拆，最后按固定长度兜底。
  final pieces = <String>[];
  final buffer = StringBuffer();
  final pattern = RegExp(r'[。！？!?；;…]+[”’"”]?|\n+');
  var start = 0;
  for (final match in pattern.allMatches(block)) {
    final end = match.end;
    final segment = block.substring(start, end);
    start = end;
    if (buffer.isNotEmpty && buffer.length + segment.length > targetChars) {
      pieces.add(buffer.toString().trimRight());
      buffer.clear();
    }
    buffer.write(segment);
  }
  if (start < block.length) buffer.write(block.substring(start));
  if (buffer.isNotEmpty) pieces.add(buffer.toString().trimRight());
  for (final piece in pieces) {
    if (piece.length <= targetChars * 2) {
      yield piece;
      continue;
    }
    var offset = 0;
    while (offset < piece.length) {
      final end = (offset + targetChars).clamp(0, piece.length);
      yield piece.substring(offset, end);
      offset = end;
    }
  }
}

/// 估算文本页数，与 [paginateText] 使用同样的规则。
int countTextPages(String text, {int targetChars = pageTargetChars}) =>
    paginateText(text, targetChars: targetChars).length;
