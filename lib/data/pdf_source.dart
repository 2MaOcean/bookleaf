import 'dart:typed_data';

import 'blob_store_io.dart'
    if (dart.library.js_interop) 'blob_store_web.dart'
    as platform;

/// 一本书的 PDF 内容所在位置：桌面/移动端是本地文件路径，Web 是内存里的字节。
class PdfSource {
  const PdfSource({this.path, this.bytes});

  final String? path;
  final Uint8List? bytes;
}

/// 保存 PDF 原始文件的地方。各平台分别用本地目录或 IndexedDB。
abstract class BlobStore {
  Future<PdfSource> put(String id, Uint8List bytes);

  Future<PdfSource?> get(String id);

  Future<void> remove(String id);

  /// 删除不在 [keep] 中的文件（清理孤儿文件）。
  Future<void> retainOnly(Iterable<String> keep);
}

BlobStore createBlobStore() => platform.createBlobStore();
