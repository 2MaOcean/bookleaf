import 'dart:typed_data';

import 'package:idb_shim/idb_browser.dart';

import 'pdf_source.dart';

BlobStore createBlobStore() => _WebBlobStore();

/// Web 上没有文件系统，PDF 和封面存放在 IndexedDB 里。
class _WebBlobStore implements BlobStore {
  static const _dbName = 'bookleaf';
  static const _storeName = 'pdfs';
  static const _coverStoreName = 'covers';
  static const _version = 2;

  Database? _db;
  Future<Database>? _opening;

  Future<Database> _database() async {
    final existing = _db;
    if (existing != null) return existing;
    final pending = _opening;
    if (pending != null) return pending;
    final future = idbFactoryBrowser
        .open(
          _dbName,
          version: _version,
          onUpgradeNeeded: (event) {
            final db = event.database;
            if (!db.objectStoreNames.contains(_storeName)) {
              db.createObjectStore(_storeName);
            }
            if (!db.objectStoreNames.contains(_coverStoreName)) {
              db.createObjectStore(_coverStoreName);
            }
          },
        )
        .then((db) {
          _db = db;
          _opening = null;
          return db;
        });
    _opening = future;
    return future;
  }

  @override
  Future<PdfSource> put(String id, Uint8List bytes) async {
    final db = await _database();
    final txn = db.transaction(_storeName, idbModeReadWrite);
    await txn.objectStore(_storeName).put(bytes, id);
    await txn.completed;
    return PdfSource(bytes: bytes);
  }

  @override
  Future<StagedPdf> stage(
    Stream<List<int>> chunks, {
    void Function(int bytesRead)? onProgress,
  }) async {
    final builder = BytesBuilder(copy: true);
    var length = 0;
    await for (final chunk in chunks) {
      builder.add(chunk);
      length += chunk.length;
      onProgress?.call(length);
    }
    final bytes = builder.takeBytes();
    return StagedPdf(
      source: PdfSource(bytes: bytes),
      length: length,
      commit: (id) => put(id, bytes),
      discard: () async {},
    );
  }

  @override
  Future<Uint8List?> readBytes(String id) async {
    final source = await get(id);
    return source?.bytes;
  }

  @override
  Future<Stream<List<int>>?> openRead(String id) async {
    final source = await get(id);
    final bytes = source?.bytes;
    return bytes == null ? null : Stream.value(bytes);
  }

  @override
  Future<PdfSource?> get(String id) async {
    final db = await _database();
    final txn = db.transaction(_storeName, idbModeReadOnly);
    final value = await txn.objectStore(_storeName).getObject(id);
    if (value == null) return null;
    if (value is Uint8List) return PdfSource(bytes: value);
    if (value is List<int>) return PdfSource(bytes: Uint8List.fromList(value));
    return null;
  }

  @override
  Future<void> remove(String id) async {
    final db = await _database();
    final txn = db.transaction([_storeName, _coverStoreName], idbModeReadWrite);
    await txn.objectStore(_storeName).delete(id);
    await txn.objectStore(_coverStoreName).delete(id);
    await txn.completed;
  }

  @override
  Future<void> retainOnly(Iterable<String> keep) async {
    final wanted = keep.toSet();
    final db = await _database();
    final txn = db.transaction([_storeName, _coverStoreName], idbModeReadWrite);
    for (final name in const [_storeName, _coverStoreName]) {
      final store = txn.objectStore(name);
      final keys = await store.getAllKeys();
      for (final key in keys) {
        if (key is String && !wanted.contains(key)) {
          await store.delete(key);
        }
      }
    }
    await txn.completed;
  }

  @override
  Future<void> putCover(String id, Uint8List bytes) async {
    final db = await _database();
    final txn = db.transaction(_coverStoreName, idbModeReadWrite);
    await txn.objectStore(_coverStoreName).put(bytes, id);
    await txn.completed;
  }

  @override
  Future<Uint8List?> getCover(String id) async {
    final db = await _database();
    final txn = db.transaction(_coverStoreName, idbModeReadOnly);
    final value = await txn.objectStore(_coverStoreName).getObject(id);
    if (value == null) return null;
    if (value is Uint8List) return value;
    if (value is List<int>) return Uint8List.fromList(value);
    return null;
  }

  @override
  Future<void> removeCover(String id) async {
    final db = await _database();
    final txn = db.transaction(_coverStoreName, idbModeReadWrite);
    await txn.objectStore(_coverStoreName).delete(id);
    await txn.completed;
  }
}
