import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'pdf_source.dart';

BlobStore createBlobStore() => _IoBlobStore();

class _IoBlobStore implements BlobStore {
  Directory? _pdfDir;
  Directory? _coverDir;

  Future<Directory> _dir(String name) async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, name));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> _pdfDirectory() async => _pdfDir ??= await _dir('pdfs');

  Future<Directory> _coverDirectory() async =>
      _coverDir ??= await _dir('covers');

  String _fileName(String id) => '$id.pdf';

  String _coverName(String id) => '$id.png';

  @override
  Future<PdfSource> put(String id, Uint8List bytes) async {
    final dir = await _pdfDirectory();
    final file = File(p.join(dir.path, _fileName(id)));
    await file.writeAsBytes(bytes, flush: true);
    return PdfSource(path: file.path);
  }

  @override
  Future<StagedPdf> stage(
    Stream<List<int>> chunks, {
    void Function(int bytesRead)? onProgress,
  }) async {
    final dir = await _pdfDirectory();
    final temp = File(
      p.join(
        dir.path,
        '.import-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(0x7fffffff)}.part',
      ),
    );
    final sink = temp.openWrite();
    var length = 0;
    try {
      await for (final chunk in chunks) {
        sink.add(chunk);
        length += chunk.length;
        onProgress?.call(length);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {
        // 已经出错的流，忽略关闭时的二次错误。
      }
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // 临时文件由下次启动的清理处理。
      }
      rethrow;
    }
    var discarded = false;
    return StagedPdf(
      source: PdfSource(path: temp.path),
      length: length,
      commit: (id) async {
        final target = File(p.join(dir.path, _fileName(id)));
        if (await target.exists()) await target.delete();
        final committed = await temp.rename(target.path);
        discarded = true;
        return PdfSource(path: committed.path);
      },
      discard: () async {
        if (discarded) return;
        discarded = true;
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {
          // 临时文件由下次启动的清理处理。
        }
      },
    );
  }

  @override
  Future<Uint8List?> readBytes(String id) async {
    final dir = await _pdfDirectory();
    final file = File(p.join(dir.path, _fileName(id)));
    try {
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Stream<List<int>>?> openRead(String id) async {
    final dir = await _pdfDirectory();
    final file = File(p.join(dir.path, _fileName(id)));
    try {
      if (!await file.exists()) return null;
      return file.openRead();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PdfSource?> get(String id) async {
    final dir = await _pdfDirectory();
    final file = File(p.join(dir.path, _fileName(id)));
    if (!await file.exists()) return null;
    return PdfSource(path: file.path);
  }

  @override
  Future<void> remove(String id) async {
    final pdf = File(p.join((await _pdfDirectory()).path, _fileName(id)));
    if (await pdf.exists()) await pdf.delete();
    final cover = File(p.join((await _coverDirectory()).path, _coverName(id)));
    if (await cover.exists()) await cover.delete();
  }

  @override
  Future<void> retainOnly(Iterable<String> keep) async {
    final wantedPdfs = {for (final id in keep) _fileName(id)};
    final pdfDir = await _pdfDirectory();
    final staleBefore = DateTime.now().subtract(const Duration(days: 1));
    await for (final entity in pdfDir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      try {
        if (name.endsWith('.pdf')) {
          if (!wantedPdfs.contains(name)) await entity.delete();
        } else if (name.endsWith('.part')) {
          // 只清理一天前的半成品，避免误删正在进行的导入。
          final stat = await entity.stat();
          if (stat.modified.isBefore(staleBefore)) await entity.delete();
        }
      } on FileSystemException {
        // 被其他进程占用时忽略，下次启动再清理。
      }
    }
    final wantedCovers = {for (final id in keep) _coverName(id)};
    final coverDir = await _coverDirectory();
    await for (final entity in coverDir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!wantedCovers.contains(name)) {
        try {
          await entity.delete();
        } on FileSystemException {
          // 同上。
        }
      }
    }
  }

  @override
  Future<void> putCover(String id, Uint8List bytes) async {
    final dir = await _coverDirectory();
    final file = File(p.join(dir.path, _coverName(id)));
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<Uint8List?> getCover(String id) async {
    try {
      final dir = await _coverDirectory();
      final file = File(p.join(dir.path, _coverName(id)));
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> removeCover(String id) async {
    final dir = await _coverDirectory();
    final file = File(p.join(dir.path, _coverName(id)));
    if (await file.exists()) await file.delete();
  }
}
