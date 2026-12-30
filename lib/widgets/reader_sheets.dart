import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/library_store.dart';
import '../models/book.dart';
import '../models/reader_prefs.dart';
import '../theme.dart';
import 'dialogs.dart';

/// 书籍内容面板：PDF 自带目录、自定义章节、书签。
class ContentsSheet extends StatefulWidget {
  const ContentsSheet({
    super.key,
    required this.store,
    required this.bookId,
    required this.currentPage,
    required this.loadOutline,
    required this.onJump,
    required this.onGoToOutline,
  });

  final LibraryStore store;
  final String bookId;
  final int currentPage;

  /// 加载 PDF 自带目录（可重复调用）。
  final Future<List<PdfOutlineNode>> Function() loadOutline;

  /// 跳转到某个物理页（在面板内调用，不需要关闭面板）。
  final void Function(int page) onJump;

  /// 跳转到目录节点。
  final void Function(PdfDest dest) onGoToOutline;

  @override
  State<ContentsSheet> createState() => _ContentsSheetState();
}

class _ContentsSheetState extends State<ContentsSheet> {
  List<PdfOutlineNode>? _outline;
  Object? _outlineError;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStore);
    _loadOutline();
  }

  Future<void> _loadOutline() async {
    setState(() {
      _outline = null;
      _outlineError = null;
    });
    try {
      final outline = await widget.loadOutline();
      if (!mounted) return;
      setState(() => _outline = outline);
    } catch (error) {
      if (!mounted) return;
      setState(() => _outlineError = error);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  Future<void> _importOutline() async {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) return;
    final outline = _outline;
    if (outline == null || outline.isEmpty) return;
    final replaced = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入目录为章节'),
        content: const Text('会读取 PDF 自带目录，生成可编辑的章节和小节。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'merge'),
            child: const Text('追加到现有章节'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'replace'),
            child: const Text('替换现有章节'),
          ),
        ],
      ),
    );
    if (replaced == null || !mounted) return;
    final chapters = <Chapter>[];
    void flatten(List<PdfOutlineNode> nodes, int depth) {
      for (final node in nodes) {
        final dest = node.dest;
        final page = dest?.pageNumber.clamp(
          1,
          book.pageCount > 0 ? book.pageCount : 0x7fffffff,
        );
        if (dest != null && page != null) {
          chapters.add(
            Chapter(
              id: newId(),
              title: node.title.trim().isEmpty ? '未命名章节' : node.title.trim(),
              page: page,
              level: depth == 0 ? 0 : 1,
            ),
          );
        }
        flatten(node.children, depth + 1);
      }
    }

    flatten(outline, 0);
    if (chapters.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这份 PDF 的目录里没有可用的页码')));
      return;
    }
    widget.store.replaceChapters(
      widget.bookId,
      chapters,
      merge: replaced == 'merge',
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已${replaced == 'merge' ? '追加' : '导入'} ${chapters.length} 个章节',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DefaultTabController(
      length: 3,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.74,
        child: Column(
          children: [
            const TabBar(
              tabs: [
                Tab(text: 'PDF 目录'),
                Tab(text: '章节'),
                Tab(text: '书签'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildOutline(theme),
                  _buildChapters(theme),
                  _buildBookmarks(theme),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ----- PDF 自带目录 -----

  Widget _buildOutline(ThemeData theme) {
    final outline = _outline;
    if (outline == null) {
      if (_outlineError != null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('读取目录失败。', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: _loadOutline,
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        );
      }
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(height: 12),
            Text('正在读取目录…'),
          ],
        ),
      );
    }
    if (outline.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('这份 PDF 没有自带目录。', textAlign: TextAlign.center),
        ),
      );
    }
    final rows = <({PdfOutlineNode node, int depth})>[];
    void flatten(List<PdfOutlineNode> nodes, int depth) {
      for (final node in nodes) {
        rows.add((node: node, depth: depth));
        flatten(node.children, depth + 1);
      }
    }

    flatten(outline, 0);
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              final dest = row.node.dest;
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.only(
                  left: 12.0 + row.depth.clamp(0, 4) * 16,
                  right: 12,
                ),
                title: Text(
                  row.node.title.trim().isEmpty ? '未命名' : row.node.title.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: dest == null
                    ? const Text('无页码')
                    : Text(
                        '第 ${widget.store.bookById(widget.bookId)?.labelOf(dest.pageNumber) ?? dest.pageNumber} 页',
                      ),
                enabled: dest != null,
                onTap: dest == null
                    ? null
                    : () {
                        widget.onGoToOutline(dest);
                        Navigator.of(context).pop();
                      },
              );
            },
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '可把目录保存为自己的章节，之后能改名或调整。',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: _importOutline,
                child: const Text('导入为章节'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ----- 自定义章节 -----

  Future<void> _addChapter(int level) async {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) return;
    final title = await showTextInputDialog(
      context,
      title: level == 0 ? '添加章' : '添加小节',
      label: '标题',
      hintText: level == 0 ? '例如：第一章 起程' : '例如：夜色中的港口',
      allowEmpty: true,
      helperText: '会添加到第 ${book.labelOf(widget.currentPage)} 页，之后可修改页码。',
    );
    if (title == null) return;
    widget.store.addChapter(
      widget.bookId,
      title,
      widget.currentPage,
      level: level,
    );
  }

  Future<void> _renameChapter(Chapter chapter) async {
    final title = await showTextInputDialog(
      context,
      title: '重命名',
      label: '标题',
      initialText: chapter.title,
    );
    if (title == null) return;
    widget.store.updateChapter(widget.bookId, chapter.id, title: title);
  }

  Future<void> _deleteChapter(Chapter chapter) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除章节',
      message: '确定删除「${chapter.title}」吗？',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    widget.store.removeChapter(widget.bookId, chapter.id);
  }

  Widget _buildChapters(ThemeData theme) {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) {
      return const Center(child: Text('这本书已不存在'));
    }
    // 未排序时 sort 一次即可，store 每次通知都会重建。
    final chapters = [...book.chapters]
      ..sort((a, b) => a.page.compareTo(b.page));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _addChapter(0),
                icon: const Icon(Icons.playlist_add),
                label: const Text('添加章'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _addChapter(1),
                icon: const Icon(Icons.add),
                label: const Text('添加小节'),
              ),
              const Spacer(),
            ],
          ),
        ),
        Expanded(
          child: chapters.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '还没有章节。\n打开阅读页右上角菜单，在当前页添加章或小节。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: chapters.length,
                  itemBuilder: (context, index) {
                    final chapter = chapters[index];
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.only(
                        left: chapter.isSection ? 32 : 12,
                        right: 4,
                      ),
                      leading: Icon(
                        chapter.isSection
                            ? Icons.subdirectory_arrow_right
                            : Icons.menu_book_outlined,
                        size: 20,
                      ),
                      title: Text(
                        chapter.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text('第 ${book.labelOf(chapter.page)} 页'),
                      onTap: () {
                        widget.onJump(chapter.page);
                        Navigator.of(context).pop();
                      },
                      trailing: PopupMenuButton<String>(
                        tooltip: '章节操作',
                        onSelected: (value) {
                          if (value == 'rename') _renameChapter(chapter);
                          if (value == 'delete') _deleteChapter(chapter);
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(value: 'rename', child: Text('重命名')),
                          PopupMenuItem(value: 'delete', child: Text('删除')),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ----- 书签 -----

  Widget _buildBookmarks(ThemeData theme) {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) {
      return const Center(child: Text('这本书已不存在'));
    }
    final bookmarks = [...book.bookmarks]
      ..sort((a, b) => a.page.compareTo(b.page));
    if (bookmarks.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('还没有书签。在阅读页点右上角的书签按钮添加。', textAlign: TextAlign.center),
        ),
      );
    }
    return ListView.builder(
      itemCount: bookmarks.length,
      itemBuilder: (context, index) {
        final bookmark = bookmarks[index];
        return ListTile(
          leading: const Icon(Icons.bookmark_outline),
          title: Text(
            bookmark.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('第 ${book.labelOf(bookmark.page)} 页'),
          onTap: () {
            widget.onJump(bookmark.page);
            Navigator.of(context).pop();
          },
          trailing: PopupMenuButton<String>(
            tooltip: '书签操作',
            onSelected: (value) async {
              if (value == 'rename') {
                final title = await showTextInputDialog(
                  context,
                  title: '重命名书签',
                  label: '标题',
                  initialText: bookmark.title,
                );
                if (title != null) {
                  widget.store.renameBookmark(
                    widget.bookId,
                    bookmark.id,
                    title,
                  );
                }
              } else if (value == 'delete') {
                widget.store.removeBookmark(widget.bookId, bookmark.id);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'rename', child: Text('重命名')),
              PopupMenuItem(value: 'delete', child: Text('删除')),
            ],
          ),
        );
      },
    );
  }
}

/// 全文搜索面板。
class SearchSheet extends StatefulWidget {
  const SearchSheet({super.key, required this.searcher, required this.book});

  final PdfTextSearcher searcher;
  final Book book;

  @override
  State<SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<SearchSheet> {
  final _queryController = TextEditingController();
  bool _caseInsensitive = true;

  @override
  void initState() {
    super.initState();
    widget.searcher.addListener(_onSearch);
  }

  @override
  void dispose() {
    widget.searcher.removeListener(_onSearch);
    _queryController.dispose();
    super.dispose();
  }

  void _onSearch() {
    if (mounted) setState(() {});
  }

  void _start() {
    final query = _queryController.text.trim();
    if (query.isEmpty) {
      widget.searcher.resetTextSearch();
      setState(() {});
      return;
    }
    widget.searcher.stopTextSearch();
    widget.searcher.startTextSearch(
      query,
      caseInsensitive: _caseInsensitive,
      goToFirstMatch: true,
      searchImmediately: true,
    );
    if (mounted) setState(() {});
  }

  /// 当前匹配项在页面文本里的上下文片段。
  String _context(PdfPageTextRange match) {
    final full = match.pageText.fullText.replaceAll(RegExp(r'\s+'), ' ');
    final text = match.text.replaceAll(RegExp(r'\s+'), ' ');
    final start = match.start < full.length ? match.start : 0;
    var begin = start - 18;
    if (begin < 0) begin = 0;
    var end = start + text.length + 26;
    if (end > full.length) end = full.length;
    if (begin > end) begin = end;
    final snippet = full.substring(begin, end).trim();
    return '${begin > 0 ? '…' : ''}$snippet${end < full.length ? '…' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final searcher = widget.searcher;
    final matches = searcher.matches;
    final current = searcher.currentIndex;
    final insets = MediaQuery.viewInsetsOf(context).bottom;

    String status;
    if (searcher.searchError != null) {
      status = '搜索失败';
    } else if (searcher.isSearching) {
      final progress = searcher.searchProgress;
      status = progress == null ? '搜索中…' : '搜索中… ${(progress * 100).round()}%';
    } else if (matches.isNotEmpty) {
      status = searcher.isSearchComplete
          ? '共 ${matches.length} 处'
          : '已找到 ${matches.length} 处…';
    } else if (searcher.pattern != null) {
      status = searcher.isSearchComplete ? '没有找到匹配内容' : '搜索中…';
    } else {
      status = '输入关键词开始搜索';
    }

    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _queryController,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      decoration: const InputDecoration(
                        hintText: '搜索全文',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onSubmitted: (_) => _start(),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: _caseInsensitive
                          ? theme.colorScheme.secondaryContainer
                          : null,
                    ),
                    onPressed: () {
                      setState(() => _caseInsensitive = !_caseInsensitive);
                      _start();
                    },
                    child: Text(
                      'Aa',
                      style: TextStyle(
                        decoration: _caseInsensitive
                            ? null
                            : TextDecoration.lineThrough,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '开始搜索',
                    icon: const Icon(Icons.arrow_forward),
                    onPressed: _start,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(status, style: theme.textTheme.bodySmall),
                  ),
                  IconButton(
                    tooltip: '上一处',
                    onPressed: matches.isEmpty
                        ? null
                        : () => searcher.goToPrevMatch(),
                    icon: const Icon(Icons.keyboard_arrow_up),
                  ),
                  IconButton(
                    tooltip: '下一处',
                    onPressed: matches.isEmpty
                        ? null
                        : () => searcher.goToNextMatch(),
                    icon: const Icon(Icons.keyboard_arrow_down),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(
                        searcher.searchError != null
                            ? '搜索时出错，请换个词再试。'
                            : (searcher.isSearching ? '正在搜索…' : '没有找到匹配内容'),
                        style: theme.textTheme.bodyMedium,
                      ),
                    )
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final match = matches[index];
                        final selected = index == current;
                        return ListTile(
                          selected: selected,
                          selectedTileColor:
                              theme.colorScheme.secondaryContainer,
                          title: Text(
                            '第 ${widget.book.labelOf(match.pageNumber)} 页',
                            style: theme.textTheme.labelLarge,
                          ),
                          subtitle: Text(
                            _context(match),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () async {
                            await searcher.goToMatchOfIndex(index);
                            if (context.mounted) Navigator.of(context).pop();
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 阅读设置面板。
class SettingsSheet extends StatelessWidget {
  const SettingsSheet({
    super.key,
    required this.store,
    this.showLayout = true,
    this.showPdfOptions = true,
    this.showFontSize = false,
    this.showReaderStyle = false,
    this.showPaper = false,
  });

  final LibraryStore store;

  /// 只对 PDF 有意义的阅读方式。
  final bool showLayout;

  /// 只对 PDF 有意义的“夜间图片反色”。
  final bool showPdfOptions;

  /// 只对文本/Markdown 有意义的字号。
  final bool showFontSize;

  /// 只对文本/Markdown 有意义的阅读底色、字体与行距。
  final bool showReaderStyle;

  /// 显示阅读底色（PDF 只改背景，不改字体）。
  final bool showPaper;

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
                if (showLayout) ...[
                  Text('阅读方式', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  SegmentedButton<ReaderLayout>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ReaderLayout.continuous,
                        label: Text('连续'),
                        icon: Icon(Icons.view_agenda_outlined),
                      ),
                      ButtonSegment(
                        value: ReaderLayout.singlePage,
                        label: Text('单页'),
                        icon: Icon(Icons.view_day_outlined),
                      ),
                      ButtonSegment(
                        value: ReaderLayout.facing,
                        label: Text('双页'),
                        icon: Icon(Icons.menu_book_outlined),
                      ),
                    ],
                    selected: {prefs.layout},
                    onSelectionChanged: (selection) => store.updatePrefs(
                      prefs.copyWith(layout: selection.first),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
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
                const SizedBox(height: 16),
                Text('主题色', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SeedColorPicker(
                  selected: prefs.seedColor,
                  onSelected: (color) => store.updatePrefs(
                    color == null
                        ? prefs.copyWith(clearSeedColor: true)
                        : prefs.copyWith(seedColor: color),
                  ),
                ),
                if (showReaderStyle || showPaper) ...[
                  const SizedBox(height: 20),
                  Text('阅读底色', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  ReaderPaperSegment(
                    selected: prefs.readerPaper,
                    onSelected: (paper) =>
                        store.updatePrefs(prefs.copyWith(readerPaper: paper)),
                  ),
                ],
                if (showReaderStyle) ...[
                  const SizedBox(height: 16),
                  Text('阅读字体', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  ReaderTypefaceSegment(
                    selected: prefs.readerTypeface,
                    onSelected: (typeface) => store.updatePrefs(
                      prefs.copyWith(readerTypeface: typeface),
                    ),
                  ),
                ],
                if (showFontSize) ...[
                  const SizedBox(height: 16),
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
                ],
                if (showReaderStyle) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text('行距', style: theme.textTheme.titleSmall),
                      const Spacer(),
                      Text(prefs.readerLineHeight.toStringAsFixed(2)),
                    ],
                  ),
                  Slider(
                    value: prefs.readerLineHeight,
                    min: ReaderPrefs.minLineHeight,
                    max: ReaderPrefs.maxLineHeight,
                    divisions: 11,
                    onChanged: (value) => store.updatePrefs(
                      prefs.copyWith(readerLineHeight: value),
                    ),
                  ),
                ],
                if (showPdfOptions) ...[
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('夜间时图片一并反色'),
                    subtitle: const Text('适合扫描版 PDF 和漫画'),
                    value: prefs.invertImages,
                    onChanged: (value) =>
                        store.updatePrefs(prefs.copyWith(invertImages: value)),
                  ),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('阅读时保持屏幕常亮'),
                  value: prefs.keepAwake,
                  onChanged: (value) async {
                    store.updatePrefs(prefs.copyWith(keepAwake: value));
                    try {
                      await WakelockPlus.toggle(enable: value);
                    } catch (_) {}
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  '内容和阅读记录只保存在这台设备上。',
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

/// 主题色选择：默认橄榄绿加五个预设色。
class SeedColorPicker extends StatelessWidget {
  const SeedColorPicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final Color? selected;
  final ValueChanged<Color?> onSelected;

  static const _names = ['橄榄', '黛青', '湖蓝', '琥珀', '梅紫', '石墨'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReaderPrefs.seedColors;
    return Wrap(
      spacing: 12,
      runSpacing: 10,
      children: [
        for (var i = 0; i < colors.length; i++)
          _SeedSwatch(
            color: colors[i] == null
                ? BookleafTheme.seedColor
                : Color(colors[i]!),
            label: _names[i],
            selected:
                (selected == null && colors[i] == null) ||
                (selected != null &&
                    colors[i] != null &&
                    selected!.toARGB32() == colors[i]),
            onTap: () =>
                onSelected(colors[i] == null ? null : Color(colors[i]!)),
            theme: theme,
          ),
      ],
    );
  }
}

class _SeedSwatch extends StatelessWidget {
  const _SeedSwatch({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.theme,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? theme.colorScheme.onSurface
                  : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: selected
              ? const Icon(Icons.check, color: Colors.white, size: 20)
              : null,
        ),
      ),
    );
  }
}

/// 阅读底色选择。
class ReaderPaperSegment extends StatelessWidget {
  const ReaderPaperSegment({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final ReaderPaper selected;
  final ValueChanged<ReaderPaper> onSelected;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<ReaderPaper>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: ReaderPaper.paper, label: Text('纸感')),
        ButtonSegment(value: ReaderPaper.warm, label: Text('暖黄')),
        ButtonSegment(value: ReaderPaper.white, label: Text('纯白')),
        ButtonSegment(value: ReaderPaper.night, label: Text('暗夜')),
      ],
      selected: {selected},
      onSelectionChanged: (selection) => onSelected(selection.first),
    );
  }
}

/// 阅读字体选择。
class ReaderTypefaceSegment extends StatelessWidget {
  const ReaderTypefaceSegment({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final ReaderTypeface selected;
  final ValueChanged<ReaderTypeface> onSelected;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<ReaderTypeface>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: ReaderTypeface.system, label: Text('默认')),
        ButtonSegment(value: ReaderTypeface.serif, label: Text('衬线')),
        ButtonSegment(value: ReaderTypeface.sans, label: Text('无衬线')),
      ],
      selected: {selected},
      onSelectionChanged: (selection) => onSelected(selection.first),
    );
  }
}

/// 书架设置：排序与视图。
class ShelfSettingsSheet extends StatelessWidget {
  const ShelfSettingsSheet({super.key, required this.store});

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
                Text('书架排序', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<ShelfSort>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: ShelfSort.recent,
                      label: Text('最近阅读'),
                      icon: Icon(Icons.history),
                    ),
                    ButtonSegment(
                      value: ShelfSort.title,
                      label: Text('书名'),
                      icon: Icon(Icons.sort_by_alpha),
                    ),
                    ButtonSegment(
                      value: ShelfSort.imported,
                      label: Text('导入时间'),
                      icon: Icon(Icons.schedule),
                    ),
                  ],
                  selected: {prefs.shelfSort},
                  onSelectionChanged: (selection) => store.updatePrefs(
                    prefs.copyWith(shelfSort: selection.first),
                  ),
                ),
                const SizedBox(height: 20),
                Text('书架视图', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<ShelfView>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: ShelfView.grid,
                      label: Text('网格'),
                      icon: Icon(Icons.grid_view),
                    ),
                    ButtonSegment(
                      value: ShelfView.list,
                      label: Text('列表'),
                      icon: Icon(Icons.view_list),
                    ),
                  ],
                  selected: {prefs.shelfView},
                  onSelectionChanged: (selection) => store.updatePrefs(
                    prefs.copyWith(shelfView: selection.first),
                  ),
                ),
                const SizedBox(height: 24),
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
                const SizedBox(height: 16),
                Text('主题色', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SeedColorPicker(
                  selected: prefs.seedColor,
                  onSelected: (color) => store.updatePrefs(
                    color == null
                        ? prefs.copyWith(clearSeedColor: true)
                        : prefs.copyWith(seedColor: color),
                  ),
                ),
                const SizedBox(height: 20),
                Text('阅读偏好', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Text(
                  '阅读底色、字体、行距和字号在阅读页右上角的「阅读设置」里调整。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '书架、主题和阅读记录只保存在这台设备上。',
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
