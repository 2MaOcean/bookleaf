import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;

import '../models/book.dart';
import 'library_store.dart';
import 'reader_markdown.dart';
import 'text_pager.dart';
import 'text_decoder.dart';

/// 分享 HTML 中一本书的原始数据。
class SharedBook {
  const SharedBook({
    required this.title,
    required this.fileName,
    required this.format,
    required this.bytes,
    this.chapters = const [],
    this.bookmarks = const [],
    this.pageOffset = 0,
    this.lastPage = 1,
    this.cover,
  });

  final String title;
  final String fileName;
  final BookFormat format;
  final Uint8List bytes;

  /// 分享文件里带的章节、书签、阅读进度和封面；没有时不导出。
  final List<Chapter> chapters;
  final List<Bookmark> bookmarks;
  final int pageOffset;
  final int lastPage;
  final Uint8List? cover;

  /// 去掉首尾空白的书名，空书名回退到文件名。
  String get cleanTitle {
    final value = title.trim();
    return value.isEmpty ? bookTitleFromFileName(fileName) : value;
  }
}

/// 没有内嵌书本（或不是书页分享文件）时抛出。
class ShareFormatException implements Exception {
  ShareFormatException(this.message);

  final String message;

  /// 分享文件里没有书本时给用户看的统一文案。
  static const noBook = '未指定书本（error:no book）';

  @override
  String toString() => message;
}

/// 导出分享文件时可选附带的内容。
///
/// 书页的偏好设置保存在各设备本地；这些是随书导出的内容，
/// 是否带进分享文件由用户在导出时决定。
class ShareOptions {
  const ShareOptions({
    this.bookmarks = true,
    this.chapters = true,
    this.cover = true,
    this.progress = true,
    this.readerPrefs = true,
  });

  /// 全部关闭：只导书本本身。
  static const ShareOptions minimal = ShareOptions(
    bookmarks: false,
    chapters: false,
    cover: false,
    progress: false,
    readerPrefs: false,
  );

  final bool bookmarks;
  final bool chapters;
  final bool cover;

  /// 上次读到哪一页、页码起点。
  final bool progress;

  /// 导出时使用的阅读外观（主题、底色、字体、行距、字号），
  /// 作为分享页面首次打开时的默认值；接收方仍可自行调整。
  final bool readerPrefs;

  bool get includesAnything =>
      bookmarks || chapters || cover || progress || readerPrefs;
}

/// 每个分享 HTML 都需要的样式、脚本和模板。
class _ShareChrome {
  _ShareChrome({
    required this.css,
    required this.js,
    required this.template,
    required this.purify,
    required this.icons,
    required this.palettes,
  });

  final String css;
  final String js;
  final String template;
  final String purify;
  final String icons;

  /// 六种主题色在日/夜间下的 Material 3 色板。
  final String palettes;
}

/// 只有分享 PDF 时才需要内嵌的 PDF.js 和字形资源。
class _SharePdfAssets {
  _SharePdfAssets({
    required this.lib,
    required this.worker,
    required this.resources,
  });

  final String lib;
  final String worker;
  final String resources;
}

Future<_ShareChrome>? _cachedChrome;
Future<_SharePdfAssets>? _cachedPdfAssets;

Future<String> _readAsset(String name) =>
    rootBundle.loadString('assets/share/$name', cache: false);

Future<_ShareChrome> _loadChrome() {
  return _cachedChrome ??= Future(() async {
    final values = await Future.wait([
      _readAsset('viewer.css'),
      _readAsset('viewer.js'),
      _readAsset('viewer.template.html'),
      _readAsset('purify.min.js'),
      _readAsset('icons.js'),
      _readAsset('palettes.js'),
    ]);
    return _ShareChrome(
      css: values[0],
      js: values[1],
      template: values[2],
      purify: values[3],
      icons: values[4],
      palettes: values[5],
    );
  });
}

Future<_SharePdfAssets> _loadPdfAssets() {
  return _cachedPdfAssets ??= Future(() async {
    final values = await Future.wait([
      _readAsset('pdf.min.js'),
      _readAsset('pdf.worker.min.js'),
      _readAsset('resources.json'),
    ]);
    return _SharePdfAssets(
      lib: values[0],
      worker: values[1],
      resources: values[2],
    );
  });
}

/// JSON 放进 HTML 内联脚本时，防止内容提前闭合标签或破坏 HTML 解析。
String _safeJson(Object? value) {
  return jsonEncode(value)
      .replaceAll('<', r'\u003c')
      .replaceAll('>', r'\u003e')
      .replaceAll('&', r'\u0026')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
}

/// 一本书在分享 HTML 中的数据来源。
class _ShareEntry {
  _ShareEntry(this.book, {this.bytes, this.stream});

  final Book book;
  final Uint8List? bytes;
  final Stream<List<int>>? stream;
}

/// 把字节流按 base64 编码；每个输入块立即编码，避免整份数据进内存。
Stream<String> _base64Chunks(Stream<List<int>> bytes) async* {
  final buffer = StringBuffer();
  final sink = base64.encoder.startChunkedConversion(_StringSink(buffer));
  await for (final chunk in bytes) {
    sink.add(chunk);
    if (buffer.isNotEmpty) {
      yield buffer.toString();
      buffer.clear();
    }
  }
  sink.close();
  if (buffer.isNotEmpty) yield buffer.toString();
}

/// 根据图片字节判断 MIME；识别不出时返回 null。
String? _imageMime(Uint8List bytes) {
  bool at(int offset, int a, int b, [int? c, int? d]) =>
      bytes[offset] == a &&
      bytes[offset + 1] == b &&
      (c == null || bytes[offset + 2] == c) &&
      (d == null || bytes[offset + 3] == d);
  if (bytes.length >= 8 && at(0, 0x89, 0x50, 0x4E, 0x47)) return 'image/png';
  if (bytes.length >= 3 && at(0, 0xFF, 0xD8, 0xFF)) return 'image/jpeg';
  if (bytes.length >= 6 && at(0, 0x47, 0x49, 0x46)) return 'image/gif';
  if (bytes.length >= 12 && bytes[0] == 0x52 && bytes[8] == 0x57) {
    return 'image/webp';
  }
  return null;
}

class _StringSink implements Sink<String> {
  _StringSink(this.buffer);

  final StringBuffer buffer;

  @override
  void add(String data) => buffer.write(data);

  @override
  void close() {}
}

/// 生成分享 HTML 的字节流。可以同时分享多本书。
///
/// 如果 [bookIds] 为空，导出的 HTML 不内嵌书本，打开时会显示
/// “未指定书本（error:no book）”。
Stream<Uint8List> buildShareHtmlStream(
  LibraryStore store,
  List<String> bookIds, {
  ShareOptions options = const ShareOptions(),
  void Function(int bytesWritten)? onProgress,
}) async* {
  final chrome = await _loadChrome();
  final entries = <_ShareEntry>[];
  for (final id in bookIds) {
    final book = store.bookById(id);
    if (book == null) continue;
    if (book.format == BookFormat.pdf) {
      final stream = await store.openContent(id);
      if (stream == null) continue;
      entries.add(_ShareEntry(book, stream: stream));
    } else {
      final bytes = await store.readBytes(id);
      if (bytes == null) continue;
      entries.add(_ShareEntry(book, bytes: bytes));
    }
  }

  final needsPdf = entries.any((entry) => entry.book.format == BookFormat.pdf);
  final pdf = needsPdf ? await _loadPdfAssets() : null;
  final head = chrome.template.split('/*BOOKLEAF_CSS*/');
  final afterCss = head[1].split('<!--BOOKLEAF_LIBS-->');
  final afterLibs = afterCss[1].split('<!--BOOKLEAF_BOOKS-->');
  final afterBooks = afterLibs[1].split('<!--BOOKLEAF_APP-->');

  var written = 0;
  final pending = StringBuffer();
  Uint8List? take() {
    if (pending.isEmpty) return null;
    final bytes = utf8.encode(pending.toString());
    pending.clear();
    written += bytes.length;
    onProgress?.call(written);
    return Uint8List.fromList(bytes);
  }

  void write(String text) => pending.write(text);

  write(head[0]);
  write(chrome.css);
  write(afterCss[0]);
  if (pdf != null) {
    write('<script>\n${pdf.lib}\n</script>\n');
    // 在工作页面主线程加载 worker 脚本。PDF.js 会识别 globalThis.pdfjsWorker，
    // 改用内置 fake worker；这样从本地文件（file://）打开也不会受 Worker 限制。
    write('<script>\n');
    write(pdf.worker);
    write('\n</script>\n');
    write('<script id="bookleaf-resources" type="application/json">');
    write(pdf.resources);
    write('</script>\n');
  }
  // 浏览器端净化 Markdown 中的原始 HTML，并把 Material 图标路径提供给界面。
  write('<script>\n${chrome.purify}\n</script>\n');
  write(afterLibs[0]);
  write('<script id="bookleaf-books" type="application/json">[');
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final book = entry.book;
    if (i > 0) write(',');
    final format = book.format == BookFormat.pdf
        ? 'pdf'
        : book.format == BookFormat.markdown
        ? 'markdown'
        : 'text';
    final base = <String, Object?>{
      // 浏览器端用本地存储保存进度、书签和页码起点，按这个键区分书本。
      'id': book.id,
      'title': book.title,
      'fileName': book.fileName,
      'format': format,
      'size': entry.bytes?.length ?? book.fileSize,
    };
    if (options.progress) {
      base['pageOffset'] = book.pageOffset;
      base['lastPage'] = book.lastPage;
    }
    if (options.chapters && book.chapters.isNotEmpty) {
      base['chapters'] = [
        for (final chapter in book.chapters)
          {
            'title': chapter.title,
            'page': chapter.page,
            'level': chapter.level,
          },
      ];
    }
    if (options.bookmarks && book.bookmarks.isNotEmpty) {
      base['bookmarks'] = [
        for (final bookmark in book.bookmarks)
          {'title': bookmark.title, 'page': bookmark.page},
      ];
    }
    if (options.cover && book.coverUpdatedAt != null) {
      try {
        final loaded = await store.coverOf(book.id);
        final cover = loaded ?? Uint8List(0);
        final mime = cover.isEmpty ? null : _imageMime(cover);
        if (mime != null) {
          base['cover'] = 'data:$mime;base64,${base64Encode(cover)}';
        }
      } catch (_) {
        // 封面读取失败时忽略，界面会退回生成的纯色封面。
      }
    }
    if (format == 'pdf') {
      // pages 要写在 data 之前：PDF 的 data 是流式拼接的，只保留它之前的字段。
      base['pages'] = book.pageCount;
      base['data'] = '';
      final encoded = _safeJson(base);
      const marker = '"data":""';
      final start = encoded.lastIndexOf(marker);
      write('${encoded.substring(0, start)}"data":"');
      final stream = entry.stream;
      if (stream != null) {
        await for (final chunk in _base64Chunks(stream)) {
          write(chunk);
          final out = take();
          if (out != null) yield out;
        }
      }
      write('"}');
    } else {
      final bytes = entry.bytes ?? Uint8List(0);
      // 保留原始字节：在另一台设备导入后仍能识别为同一本书，
      // 也能保持 TXT 原来的编码。浏览器端直接展示服务端渲染好的 HTML。
      base['data'] = base64Encode(bytes);
      final text = decodeText(bytes, maxLength: null);
      base['chars'] = text.length;
      // 与 App 一致：在块边界按字符数分页，浏览器端按页展示。
      if (format == 'markdown') {
        final pageNodes = paginateMarkdownNodes(parseMarkdown(text));
        base['pages'] = [
          for (final page in pageNodes)
            md.renderToHtml(page, enableTagfilter: true),
        ];
      } else {
        base['pages'] = paginateText(text);
      }
      write(_safeJson(base));
    }
  }
  write(']</script>\n');
  if (options.readerPrefs) {
    write('<script id="bookleaf-prefs" type="application/json">');
    write(_safeJson(store.prefs.toJson()));
    write('</script>\n');
  }
  write(afterBooks[0]);
  write('<script>\n${chrome.icons}\n</script>\n');
  write('<script>\n${chrome.palettes}\n</script>\n');
  write('<script>\n${chrome.js}\n</script>\n');
  write(afterBooks[1]);
  final rest = take();
  if (rest != null) yield rest;
}

/// 从分享 HTML 里提取内嵌书本。没有内嵌书本时抛出 [ShareFormatException]。
List<SharedBook> parseShareHtml(String html) {
  final match = RegExp(
    r'''<script\b[^>]*\bid\s*=\s*["']bookleaf-books["'][^>]*>([\s\S]*?)</script\s*>''',
    caseSensitive: false,
  ).firstMatch(html);
  if (match == null) {
    throw ShareFormatException(ShareFormatException.noBook);
  }
  final raw = match.group(1)?.trim() ?? '';
  if (raw.isEmpty) {
    throw ShareFormatException(ShareFormatException.noBook);
  }
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    throw ShareFormatException(ShareFormatException.noBook);
  }
  if (decoded is! List || decoded.isEmpty) {
    throw ShareFormatException(ShareFormatException.noBook);
  }
  final books = <SharedBook>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    final title = item['title'];
    final fileName = item['fileName'];
    final formatName = item['format'];
    final data = item['data'];
    final source = item['source'];
    if (title is! String || fileName is! String) continue;
    final format = switch (formatName) {
      'pdf' => BookFormat.pdf,
      'markdown' => BookFormat.markdown,
      _ => BookFormat.text,
    };
    final chapters = <Chapter>[];
    final rawChapters = item['chapters'];
    if (rawChapters is List) {
      for (final entry in rawChapters) {
        if (entry is! Map) continue;
        final title = entry['title'];
        final page = entry['page'];
        if (title is! String || page is! num) continue;
        chapters.add(
          Chapter(
            id: newId(),
            title: title,
            page: page.toInt(),
            level: entry['level'] is num ? (entry['level'] as num).toInt() : 0,
          ),
        );
      }
    }
    final bookmarks = <Bookmark>[];
    final rawBookmarks = item['bookmarks'];
    final now = DateTime.now();
    if (rawBookmarks is List) {
      for (final entry in rawBookmarks) {
        if (entry is! Map) continue;
        final title = entry['title'];
        final page = entry['page'];
        if (title is! String || page is! num) continue;
        bookmarks.add(
          Bookmark(
            id: newId(),
            title: title,
            page: page.toInt(),
            createdAt: now,
          ),
        );
      }
    }
    var coverBytes = item['cover'] is String
        ? _decodeImage(item['cover'] as String)
        : null;
    Uint8List? bytes;
    if (format == BookFormat.pdf) {
      if (data is! String || data.isEmpty) continue;
      try {
        bytes = base64Decode(data);
      } catch (_) {
        continue;
      }
    } else {
      if (data is String && data.isNotEmpty) {
        try {
          bytes = base64Decode(data);
        } catch (_) {
          bytes = null;
        }
      }
      if (bytes == null) {
        final text = source is String ? source : (data is String ? data : '');
        bytes = Uint8List.fromList(utf8.encode(text));
      }
    }
    books.add(
      SharedBook(
        title: title,
        fileName: fileName,
        format: format,
        bytes: bytes,
        chapters: chapters,
        bookmarks: bookmarks,
        pageOffset: item['pageOffset'] is num
            ? (item['pageOffset'] as num).toInt()
            : 0,
        lastPage: item['lastPage'] is num
            ? (item['lastPage'] as num).toInt()
            : 1,
        cover: coverBytes,
      ),
    );
  }
  if (books.isEmpty) {
    throw ShareFormatException(ShareFormatException.noBook);
  }
  return books;
}

Uint8List? _decodeImage(String value) {
  final comma = value.indexOf(',');
  if (comma < 0 || !value.substring(0, comma).contains('base64')) return null;
  try {
    return base64Decode(value.substring(comma + 1));
  } catch (_) {
    return null;
  }
}

/// 快速判断一段内容是不是书页分享 HTML。
///
/// 只认标记或数据脚本，避免普通 HTML 正文里恰好出现相同字样时被误判。
bool looksLikeShareHtml(String html) {
  return RegExp(
        r'''<meta\b[^>]*name\s*=\s*["']bookleaf-share["']''',
        caseSensitive: false,
      ).hasMatch(html) ||
      RegExp(
        r'''<script\b[^>]*id\s*=\s*["']bookleaf-books["']''',
        caseSensitive: false,
      ).hasMatch(html);
}

/// 分享导出时用的文件名。
String shareFileName(String title, DateTime now) {
  final safe = title
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final date =
      '${now.year.toString().padLeft(4, '0')}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
  if (safe.isEmpty) return 'bookleaf-分享-$date.html';
  final clipped = safe.length > 40 ? safe.substring(0, 40) : safe;
  return 'bookleaf-$clipped-$date.html';
}
