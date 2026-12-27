import 'dart:typed_data';

import 'package:idb_shim/idb_browser.dart';

import 'pdf_source.dart';

BlobStore createBlobStore() => _WebBlobStore();

/// Web 上没有文件系统，PDF 内容存放在 IndexedDB 里。
class _WebBlobStore implements BlobStore {
  static const _dbName = 'bookleaf';
  static const _storeName = 'pdfs';
  static const _version = 1;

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
    final txn = db.transaction(_storeName, idbModeReadWrite);
    await txn.objectStore(_storeName).delete(id);
    await txn.completed;
  }

  @override
  Future<void> retainOnly(Iterable<String> keep) async {
    final wanted = keep.toSet();
    final db = await _database();
    final txn = db.transaction(_storeName, idbModeReadWrite);
    final store = txn.objectStore(_storeName);
    final keys = await store.getAllKeys();
    for (final key in keys) {
      if (key is String && !wanted.contains(key)) {
        await store.delete(key);
      }
    }
    await txn.completed;
  }
}
