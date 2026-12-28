import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/library_store.dart';
import '../data/reader_markdown.dart';
import '../data/text_pager.dart';
import '../models/book.dart';
import '../models/reader_prefs.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';

/// 纯文本 / Markdown 阅读器。
///
/// 文本和 Markdown 都以“页”为单位翻页；Markdown 在块边界处切页，
/// 不会把段落或代码块拆开。
class TextReaderScreen extends StatefulWidget {
  const TextReaderScreen({
    super.key,
    required this.store,
    required this.bookId,
  });

  final LibraryStore store;
  final String bookId;

  @override
  State<TextReaderScreen> createState() => _TextReaderScreenState();
}

class _TextReaderScreenState extends State<TextReaderScreen> {
  bool _loading = true;
  bool _missing = false;
  bool _markdown = false;
  String? _error;
  String? _sourceText;
  List<String> _textPages = const [];
  List<List<md.Node>> _markdownPages = const [];
  int _currentPage = 1;
  bool _keepAwake = false;
  double _fontSize = 17;

  @override
  void initState() {
    super.initState();
    final book = widget.store.bookById(widget.bookId);
    _markdown = book?.format == BookFormat.markdown;
    _currentPage = math.max(1, book?.lastPage ?? 1);
    _keepAwake = widget.store.prefs.keepAwake;
    _fontSize = widget.store.prefs.textFontSize;
    widget.store.touch(widget.bookId);
    widget.store.addListener(_onStore);
    unawaited(_load());
    if (_keepAwake) unawaited(_toggleWakelock(true));
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    widget.store.saveProgress(widget.bookId, _currentPage);
    if (_keepAwake) unawaited(_toggleWakelock(false));
    super.dispose();
  }

  Future<void> _toggleWakelock(bool enable) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (_) {
      // 不支持的平台忽略即可。
    }
  }

  void _onStore() {
    if (!mounted) return;
    final prefs = widget.store.prefs;
    final keep = prefs.keepAwake;
    final font = prefs.textFontSize;
    if (keep != _keepAwake) {
      _keepAwake = keep;
      unawaited(_toggleWakelock(keep));
    }
    if (font != _fontSize) {
      _fontSize = font;
      // 字号变化后尽量停在原来的内容附近。
      final ratio = _currentPage <= 1
          ? 0.0
          : (_currentPage - 1) / math.max(1, _pageCount - 1);
      _repaginate(keepFraction: ratio);
    }
    setState(() {});
  }

  int get _pageCount => _markdown ? _markdownPages.length : _textPages.length;

  Future<void> _load() async {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '找不到这本书';
      });
      return;
    }
    String? text;
    try {
      text = await widget.store.readText(widget.bookId);
    } catch (_) {
      text = null;
    }
    if (!mounted) return;
    if (text == null) {
      setState(() {
        _loading = false;
        _missing = true;
      });
      return;
    }
    _sourceText = text;
    _repaginate(initial: true);
    final pages = _pageCount;
    if (pages > 0) {
      widget.store.updatePageCount(widget.bookId, pages);
      if (_currentPage > pages) _currentPage = pages;
      widget.store.saveProgress(widget.bookId, _currentPage);
    }
    setState(() => _loading = false);
  }

  void _repaginate({double? keepFraction, bool initial = false}) {
    final source = _sourceText;
    if (source == null) return;
    if (_markdown) {
      final nodes = parseMarkdown(source);
      // 字号越大，每页容纳的内容越少。
      final target = (1200 * (17 / _fontSize)).round().clamp(400, 3000);
      _markdownPages = paginateMarkdownNodes(nodes, targetChars: target);
      if (initial) {
        _currentPage = _currentPage.clamp(1, _markdownPages.length);
      } else if (keepFraction != null) {
        _currentPage = (keepFraction * (_markdownPages.length - 1)).round() + 1;
        _currentPage = _currentPage.clamp(1, _markdownPages.length);
      }
    } else {
      final target = (1600 * (17 / _fontSize)).round().clamp(600, 4200);
      _textPages = paginateText(source, targetChars: target);
      if (initial) {
        _currentPage = _currentPage.clamp(1, _textPages.length);
      } else if (keepFraction != null) {
        _currentPage = (keepFraction * (_textPages.length - 1)).round() + 1;
        _currentPage = _currentPage.clamp(1, _textPages.length);
      }
    }
    widget.store.updatePageCount(widget.bookId, _pageCount);
    if (!initial) widget.store.saveProgress(widget.bookId, _currentPage);
  }

  void _goToPage(int page) {
    final count = _pageCount;
    if (count == 0) return;
    final next = page.clamp(1, count);
    if (next == _currentPage) return;
    setState(() => _currentPage = next);
    widget.store.saveProgress(widget.bookId, _currentPage);
  }

  void _turn(int delta) => _goToPage(_currentPage + delta);

  void _changeFontSize(double delta) {
    final prefs = widget.store.prefs;
    final next = (prefs.textFontSize + delta).clamp(
      ReaderPrefs.minTextFontSize,
      ReaderPrefs.maxTextFontSize,
    );
    widget.store.updatePrefs(prefs.copyWith(textFontSize: next));
  }

  Future<void> _showSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TextSettingsSheet(store: widget.store),
    );
  }

  Future<void> _toggleBookmark(Book book) async {
    final existing = book.bookmarkAt(_currentPage);
    if (existing != null) {
      widget.store.removeBookmark(book.id, existing.id);
      return;
    }
    final title = await showTextInputDialog(
      context,
      title: '添加书签',
      label: '书签名',
      initialText: '第 ${book.labelOf(_currentPage)} 页',
    );
    if (title == null) return;
    widget.store.addBookmark(book.id, _currentPage, title);
  }

  Future<void> _showGoToDialog() async {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) return;
    final label = await showTextInputDialog(
      context,
      title: '跳转页码',
      label: '页码',
      helperText: '共 ${book.pageCount} 页，可输入第 1–${book.pageCount} 页',
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    );
    if (label == null) return;
    final number = int.tryParse(label);
    if (number == null || number < 1 || number > _pageCount) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('请输入 1 到 $_pageCount 之间的页码')));
      return;
    }
    _goToPage(number);
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) {
      return _message('找不到这本书', '它可能已经从书架中移除了。', showBack: true);
    }
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(book.title, maxLines: 1)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_missing) {
      return _message('找不到这本书的内容', '原始文件可能被移动或删除了。', showBack: true);
    }
    if (_error != null) {
      return _message(_error!, '请返回书架重试。', showBack: true);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onSurface;
    final background = dark
        ? BookleafTheme.readerDark
        : BookleafTheme.readerLight;
    final pageCount = _pageCount;
    final pageText = _markdown
        ? ''
        : (pageCount == 0 ? '' : _textPages[_currentPage - 1]);
    final markdownNodes = _markdown && pageCount > 0
        ? _markdownPages[_currentPage - 1]
        : const <md.Node>[];
    final bookmarked = book.bookmarkAt(_currentPage) != null;
    final chapter = book.chapterAt(_currentPage);
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '返回书架',
                    icon: Icon(Icons.arrow_back, color: foreground),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          book.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (chapter != null)
                          Text(
                            chapter.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: bookmarked ? '移除本页书签' : '为本页添加书签',
                    icon: Icon(
                      bookmarked ? Icons.bookmark : Icons.bookmark_border,
                      color: bookmarked
                          ? theme.colorScheme.primary
                          : foreground,
                    ),
                    onPressed: () => _toggleBookmark(book),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '更多',
                    iconColor: foreground,
                    onSelected: (value) {
                      switch (value) {
                        case 'jump':
                          _showGoToDialog();
                        case 'settings':
                          _showSettings();
                        case 'smaller':
                          _changeFontSize(-1);
                        case 'larger':
                          _changeFontSize(1);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'jump',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.numbers),
                          title: Text('跳页'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'smaller',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.text_decrease),
                          title: Text('缩小字号'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'larger',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.text_increase),
                          title: Text('放大字号'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'settings',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.tune),
                          title: Text('阅读设置'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (velocity < -220) _turn(1);
                  if (velocity > 220) _turn(-1);
                },
                child: SingleChildScrollView(
                  key: ValueKey('page-$_currentPage-${book.format.name}'),
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 780),
                    child: _markdown
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: buildMarkdownWidgets(
                              context,
                              markdownNodes,
                              textScale: _fontSize / 17,
                            ),
                          )
                        : Text(
                            pageText,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontSize: _fontSize,
                              height: 1.75,
                              color: foreground,
                            ),
                          ),
                  ),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.86),
                border: Border(
                  top: BorderSide(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '上一页',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _currentPage > 1 ? () => _turn(-1) : null,
                  ),
                  Expanded(
                    child: Slider(
                      value: pageCount == 0
                          ? 1.0
                          : _currentPage.toDouble().clamp(
                              1.0,
                              math.max(1, pageCount).toDouble(),
                            ),
                      min: 1,
                      max: math.max(2, pageCount).toDouble(),
                      divisions: math.max(1, pageCount - 1).toInt(),
                      onChanged: pageCount == 0
                          ? null
                          : (value) => _goToPage(value.round()),
                    ),
                  ),
                  TextButton(
                    onPressed: pageCount == 0 ? null : _showGoToDialog,
                    child: Text('$_currentPage / $pageCount'),
                  ),
                  IconButton(
                    tooltip: '下一页',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _currentPage < pageCount ? () => _turn(1) : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _message(String title, String message, {bool showBack = false}) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('书页')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book_outlined,
                size: 64,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 16),
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (showBack) ...[
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('返回书架'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 文本阅读设置：主题和字号。
class _TextSettingsSheet extends StatelessWidget {
  const _TextSettingsSheet({required this.store});

  final LibraryStore store;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final prefs = store.prefs;
        final theme = Theme.of(context);
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('外观', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<AppThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: AppThemeMode.system,
                      label: Text('跟随系统'),
                    ),
                    ButtonSegment(value: AppThemeMode.light, label: Text('日间')),
                    ButtonSegment(value: AppThemeMode.dark, label: Text('夜间')),
                  ],
                  selected: {prefs.themeMode},
                  onSelectionChanged: (selection) => store.updatePrefs(
                    prefs.copyWith(themeMode: selection.first),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Text('字号', style: theme.textTheme.titleSmall),
                    const Spacer(),
                    Text('${prefs.textFontSize.round()}'),
                  ],
                ),
                Slider(
                  value: prefs.textFontSize,
                  min: ReaderPrefs.minTextFontSize,
                  max: ReaderPrefs.maxTextFontSize,
                  divisions:
                      (ReaderPrefs.maxTextFontSize -
                              ReaderPrefs.minTextFontSize)
                          .round(),
                  onChanged: (value) =>
                      store.updatePrefs(prefs.copyWith(textFontSize: value)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('阅读时保持屏幕常亮'),
                  value: prefs.keepAwake,
                  onChanged: (value) =>
                      store.updatePrefs(prefs.copyWith(keepAwake: value)),
                ),
                const SizedBox(height: 8),
                Text(
                  '文本内容只保存在这台设备上，分享时请自行确认版权。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
