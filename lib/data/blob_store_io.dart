import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'pdf_source.dart';

BlobStore createBlobStore() => _IoBlobStore();

class _IoBlobStore implements BlobStore {
  Directory? _pdfDir;

  Future<Directory> _dir() async {
    final existing = _pdfDir;
    if (existing != null) return existing;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'pdfs'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _pdfDir = dir;
    return dir;
  }

  String _fileName(String id) => '$id.pdf';

  @override
  Future<PdfSource> put(String id, Uint8List bytes) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, _fileName(id)));
    await file.writeAsBytes(bytes, flush: true);
    return PdfSource(path: file.path);
  }

  @override
  Future<PdfSource?> get(String id) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, _fileName(id)));
    if (!await file.exists()) return null;
    return PdfSource(path: file.path);
  }

  @override
  Future<void> remove(String id) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, _fileName(id)));
    if (await file.exists()) {
      await file.delete();
    }
  }

  @override
  Future<void> retainOnly(Iterable<String> keep) async {
    final dir = await _dir();
    final wanted = {for (final id in keep) _fileName(id)};
    await for (final entity in dir.list()) {
      if (entity is File) {
        final name = p.basename(entity.path);
        if (name.endsWith('.pdf') && !wanted.contains(name)) {
          try {
            await entity.delete();
          } on FileSystemException {
            // 被其他进程占用时忽略，下次启动再清理。
          }
        }
      }
    }
  }
}
