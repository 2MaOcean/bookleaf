import 'dart:async';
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

/// 正在导入的 PDF 暂存。流式读完并算出内容 ID 后，才用 [commit] 落位；
/// 中途取消或发现重复时调用 [discard]。
class StagedPdf {
  StagedPdf({
    required this.source,
    required this.length,
    required this.commit,
    required this.discard,
  });

  /// 供导入时校验 PDF、读取页数、渲染封面。
  final PdfSource source;

  /// 已写入的字节数。
  final int length;

  /// 以 [id] 为文件名保存，返回正式的位置。
  final Future<PdfSource> Function(String id) commit;

  /// 丢弃暂存内容。
  final Future<void> Function() discard;
}

/// 保存 PDF 和封面的地方。各平台分别用本地目录或 IndexedDB。
abstract class BlobStore {
  Future<PdfSource> put(String id, Uint8List bytes);

  /// 边读边存，不要求整份文件在内存里；返回暂存对象等待落位。
  /// [onProgress] 报告已经读取的字节数。
  Future<StagedPdf> stage(
    Stream<List<int>> chunks, {
    void Function(int bytesRead)? onProgress,
  });

  Future<PdfSource?> get(String id);

  /// 读取书的原始内容。Web 上返回内存内容，原生平台读取本地文件。
  Future<Uint8List?> readBytes(String id);

  /// 以流的方式读取原始内容，用于分享大文件；没有内容时返回 null。
  Future<Stream<List<int>>?> openRead(String id);

  /// 删除 PDF 和封面。
  Future<void> remove(String id);

  /// 删除不在 [keep] 中的 PDF 和封面（清理孤儿文件）。
  Future<void> retainOnly(Iterable<String> keep);

  /// 保存封面图片的字节（已是缩小后的图片）。
  Future<void> putCover(String id, Uint8List bytes);

  /// 读取封面图片；没有封面时返回 null。
  Future<Uint8List?> getCover(String id);

  Future<void> removeCover(String id);
}

BlobStore createBlobStore() => platform.createBlobStore();
