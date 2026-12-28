import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';

/// 纯文本的最大解码大小。超过后只读前一部分，避免把超大文件全部转成字符串。
const int maxTextLength = 8 * 1024 * 1024;

/// 把文本文件字节解码成字符串。
///
/// 依次尝试 UTF-8、UTF-16（带 BOM）、GBK/GB18030；都无法严格解码时按
/// UTF-8 容错解码。返回值会在末尾带上不含 BOM 的文本。
String decodeText(Uint8List bytes, {int? maxLength = maxTextLength}) {
  final data = maxLength != null && bytes.length > maxLength
      ? Uint8List.sublistView(bytes, 0, maxLength)
      : bytes;
  if (data.isEmpty) return '';
  try {
    final decoded = utf8.decode(data);
    return _stripBom(decoded);
  } on FormatException {
    // 继续尝试其他编码。
  }
  if (_hasBom(data, [0xFF, 0xFE]) && data.length >= 3) {
    return _stripBom(utf16.decode(data));
  }
  if (_hasBom(data, [0xFE, 0xFF]) && data.length >= 3) {
    final swapped = Uint8List(data.length);
    for (var i = 0; i + 1 < data.length; i += 2) {
      swapped[i] = data[i + 1];
      swapped[i + 1] = data[i];
    }
    swapped[data.length - 1] = data[data.length - 1];
    if (data.length.isOdd) swapped[data.length - 1] = data.last;
    return _stripBom(utf16.decode(swapped));
  }
  try {
    return _stripBom(gbk.decode(data));
  } on FormatException {
    return _stripBom(utf8.decode(data, allowMalformed: true));
  }
}

bool _hasBom(Uint8List data, List<int> bom) {
  if (data.length < bom.length) return false;
  for (var i = 0; i < bom.length; i++) {
    if (data[i] != bom[i]) return false;
  }
  return true;
}

String _stripBom(String text) =>
    text.startsWith('\uFEFF') ? text.substring(1) : text;
