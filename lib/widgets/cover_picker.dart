import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../data/cover_generator.dart';

/// 让用户选一张图片作为封面，返回缩小后的图片字节。
/// 取消返回 null；图片无法读取时抛出 [FormatException]。
Future<Uint8List?> pickCoverImage() async {
  final file = await FilePicker.pickFile(
    dialogTitle: '选择封面图片',
    type: FileType.image,
  );
  if (file == null) return null;
  final raw = await file.readAsBytes();
  final prepared = await prepareCoverImage(raw);
  if (prepared == null || prepared.isEmpty) {
    throw const FormatException('无法读取这张图片。');
  }
  return prepared;
}
