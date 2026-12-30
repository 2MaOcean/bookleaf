import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/library_store.dart';
import '../data/pdf_source.dart';
import '../models/book.dart';
import '../models/reader_prefs.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/facing_spread_layout.dart';
import '../widgets/reader_sheets.dart';

/// 阅读页面。
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.store, required this.bookId});

  final LibraryStore store;
  final String bookId;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late final PdfViewerController _controller = PdfViewerController();
  late final PdfLinkHandlerParams _linkHandlerParams = PdfLinkHandlerParams(
    onLinkTap: _onLinkTap,
  );

  PdfSource? _source;
  bool _sourceLoaded = false;
  bool _sourceMissing = false;

  /// 当前显示的物理页（从 1 开始）。
  int _currentPage = 1;

  /// 文档真实页数；0 表示还没加载出来。
  int _pageCount = 0;

  bool _barsVisible = true;
  bool _ready = false;

  /// 用户输入的密码；null 表示还没输入过。
  String? _password;

  /// 每次重新打开文档（输入密码、重试）递增，用于生成新的文档引用。
  int _attempt = 0;

  PdfTextSearcher? _searcher;
  List<PdfViewerPagePaintCallback>? _paintCallbacks;
  double? _sliderValue;
  bool _keepAwake = false;

  @override
  void initState() {
    super.initState();
    final book = widget.store.bookById(widget.bookId);
    _currentPage = math.max(1, book?.lastPage ?? 1);
    _pageCount = math.max(0, book?.pageCount ?? 0);
    _keepAwake = widget.store.prefs.keepAwake;
    widget.store.touch(widget.bookId);
    widget.store.addListener(_onStore);
    unawaited(_loadSource());
    if (_keepAwake) unawaited(_toggleWakelock(true));
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    // 记下最后阅读的物理页。
    widget.store.saveProgress(widget.bookId, _currentPage);
    _searcher?.dispose();
    _searcher = null;
    if (_keepAwake) unawaited(_toggleWakelock(false));
    super.dispose();
  }

  Future<void> _toggleWakelock(bool enable) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (_) {
      // 某些平台（如部分 Web 浏览器）不支持，忽略即可。
    }
  }

  Future<void> _loadSource() async {
    PdfSource? source;
    try {
      source = await widget.store.sourceOf(widget.bookId);
    } catch (_) {
      source = null;
    }
    if (!mounted) return;
    setState(() {
      _source = source;
      _sourceLoaded = true;
      _sourceMissing =
          source == null || (source.path == null && source.bytes == null);
    });
  }

  void _retryLoadSource() {
    setState(() {
      _source = null;
      _sourceLoaded = false;
      _sourceMissing = false;
    });
    unawaited(_loadSource());
  }

  /// 阅读底色与 App 外观明暗不一致时，阅读器内部换成与底色匹配的主题，
  /// 让图标、滑块和按钮的颜色保持足够对比度。
  ThemeData _readerTheme(ReaderPrefs prefs) {
    final base = Theme.of(context);
    final palette = ReaderPalette.of(base, prefs);
    final wantDark = palette.isDark;
    if ((base.brightness == Brightness.dark) == wantDark) return base;
    return wantDark
        ? BookleafTheme.dark(seed: prefs.seedColor)
        : BookleafTheme.light(seed: prefs.seedColor);
  }

  void _onStore() {
    if (!mounted) return;
    final keep = widget.store.prefs.keepAwake;
    if (keep != _keepAwake) {
      _keepAwake = keep;
      unawaited(_toggleWakelock(keep));
    }
    setState(() {});
  }

  Future<void> _snack(String message) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.store.bookById(widget.bookId);
    if (book == null) {
      return _messageScreen(
        icon: Icons.menu_book_outlined,
        title: '找不到这本书',
        message: '它可能已经从书架中移除了。',
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('返回书架'),
          ),
        ],
      );
    }
    if (!_sourceLoaded) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 20),
                Text(
                  '正在打开《${book.title}》',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  '大文件首次打开可能需要几秒。',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: Theme.of(context).colorScheme.outline),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_sourceMissing) {
      return _messageScreen(
        icon: Icons.error_outline,
        title: '找不到这个 PDF 文件',
        message: '原始文件可能被移动或删除了。可以重新从书架导入一份。',
        actions: [
          OutlinedButton.icon(
            onPressed: _retryLoadSource,
            icon: const Icon(Icons.refresh),
            label: const Text('重试读取'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('返回书架'),
          ),
        ],
      );
    }
    final palette = ReaderPalette.of(Theme.of(context), widget.store.prefs);
    final dark = palette.isDark;
    final readerTheme = _readerTheme(widget.store.prefs);
    return Theme(
      data: readerTheme,
      child: Scaffold(
        backgroundColor: palette.background,
        body: Stack(
          children: [
            Positioned.fill(child: _buildViewer(book, dark)),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _bar(
                visible: _barsVisible,
                hiddenOffset: const Offset(0, -1.3),
                child: _buildTopBar(book, dark),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _bar(
                visible: _barsVisible,
                hiddenOffset: const Offset(0, 1.3),
                child: _buildBottomBar(book),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _messageScreen({
    required IconData icon,
    required String title,
    required String message,
    required List<Widget> actions,
  }) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 64, color: theme.colorScheme.outline),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: actions,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar({
    required bool visible,
    required Offset hiddenOffset,
    required Widget child,
  }) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        offset: visible ? Offset.zero : hiddenOffset,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: child,
        ),
      ),
    );
  }

  Widget _buildTopBar(Book book, bool dark) {
    final prefs = widget.store.prefs;
    final theme = _readerTheme(prefs);
    final chapter = book.chapterAt(_currentPage);
    final bookmarked = book.bookmarkAt(_currentPage) != null;
    final foreground = theme.colorScheme.onSurface;
    return Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.96),
      elevation: 2,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              IconButton(
                tooltip: '返回书架',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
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
                  color: bookmarked ? theme.colorScheme.primary : foreground,
                ),
                onPressed: () => _toggleBookmark(book),
              ),
              PopupMenuButton<_ReaderMenu>(
                tooltip: '更多',
                iconColor: foreground,
                onSelected: _handleMenu,
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: _ReaderMenu.jump,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.numbers),
                      title: Text('跳页'),
                    ),
                  ),
                  PopupMenuItem(
                    value: _ReaderMenu.search,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.search),
                      title: Text('全文搜索'),
                    ),
                  ),
                  PopupMenuItem(
                    value: _ReaderMenu.contents,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.toc),
                      title: Text('目录与书签'),
                    ),
                  ),
                  PopupMenuItem(
                    value: _ReaderMenu.pageOffset,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.tag),
                      title: Text('设置页码起点'),
                    ),
                  ),
                  PopupMenuItem(
                    value: _ReaderMenu.settings,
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
      ),
    );
  }

  Widget _buildBottomBar(Book book) {
    final prefs = widget.store.prefs;
    final theme = _readerTheme(prefs);
    final maxPage = math.max(1, _pageCount);
    final value = (_sliderValue ?? _currentPage.toDouble())
        .clamp(1.0, maxPage.toDouble())
        .toDouble();
    final compact = theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    return Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.96),
      elevation: 3,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.5,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 16,
                  ),
                ),
                child: Slider(
                  value: value,
                  min: 1,
                  max: maxPage.toDouble(),
                  divisions: _pageCount > 1 ? _pageCount - 1 : null,
                  label: '${book.labelOf(value.round())}',
                  onChanged: _pageCount > 1
                      ? (value) => setState(() => _sliderValue = value)
                      : null,
                  onChangeEnd: _pageCount > 1
                      ? (value) => _goToPage(value.round())
                      : null,
                ),
              ),
              Row(
                children: [
                  IconButton(
                    tooltip: '上一页',
                    onPressed: _canTurn(-1) ? () => _turn(-1) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: TextButton(
                      onPressed: _showGoToDialog,
                      child: Text(
                        _pageLabel(book),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '下一页',
                    onPressed: _canTurn(1) ? () => _turn(1) : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              if (!_ready)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    _pageCount > 0 ? '正在打开文档，已读取 $_pageCount 页…' : '正在准备文档…',
                    style: compact.copyWith(color: theme.colorScheme.outline),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _pageLabel(Book book) {
    final label = book.labelOf(_currentPage);
    if (_pageCount > 1 && _ready && _controller.isReady) {
      final range = _controller.currentPageRange;
      if (range != null && range.length > 1 && range.contains(_currentPage)) {
        final first = book.labelOf(range.firstPageNumber);
        final last = book.labelOf(range.lastPageNumber);
        return '第 $first–$last 页 / 共 $_pageCount 页';
      }
    }
    return _pageCount > 0 ? '第 $label 页 / 共 $_pageCount 页' : '第 $label 页';
  }

  // ----- 阅读器 -----

  Widget _buildViewer(Book book, bool dark) {
    final prefs = widget.store.prefs;
    final params = _buildParams(prefs, dark);
    final source = _source!;
    final key = PdfDocumentRefKey('bookleaf:${widget.bookId}', [_attempt]);
    final passwordProvider = _password == null
        ? null
        : createSimplePasswordProvider(_password);
    final PdfDocumentRef ref;
    if (source.path != null) {
      ref = PdfDocumentRefFile(
        source.path!,
        key: key,
        passwordProvider: passwordProvider,
        firstAttemptByEmptyPassword: _password == null,
      );
    } else {
      ref = PdfDocumentRefData(
        source.bytes!,
        sourceName: 'bookleaf:${widget.bookId}',
        key: key,
        passwordProvider: passwordProvider,
        firstAttemptByEmptyPassword: _password == null,
      );
    }
    return PdfViewer(
      ref,
      controller: _controller,
      params: params,
      initialPageNumber: _currentPage,
    );
  }

  PdfViewerParams _buildParams(ReaderPrefs prefs, bool dark) {
    final palette = ReaderPalette.of(Theme.of(context), prefs);
    final layout = switch (prefs.layout) {
      ReaderLayout.continuous => const SequentialPagesLayout(
        fitMode: PdfFitMode.fill,
      ),
      ReaderLayout.singlePage => const SequentialPagesLayout(
        scrollDirection: Axis.horizontal,
        fitMode: PdfFitMode.fit,
        spacing: 16,
      ),
      ReaderLayout.facing => const FacingSpreadLayout(fitMode: PdfFitMode.fit),
    };
    return PdfViewerParams(
      layoutStrategy: layout,
      paging: prefs.layout == ReaderLayout.continuous
          ? null
          : const PdfPaging(),
      backgroundColor: palette.background,
      darkMode: dark
          ? PdfDarkModeSettings(excludeImages: !prefs.invertImages)
          : null,
      calculateCurrentPageNumber: prefs.layout == ReaderLayout.facing
          ? _calculateFacingCurrentPage
          : null,
      linkHandlerParams: _linkHandlerParams,
      onViewerReady: _onViewerReady,
      onPageChanged: _onPageChanged,
      onGeneralTap: _onGeneralTap,
      pagePaintCallbacks: _paintCallbacks,
      loadingBannerBuilder: (context, bytesDownloaded, totalBytes) {
        final total = totalBytes;
        final percent = total != null && total > 0
            ? (bytesDownloaded / total * 100).clamp(0, 100).round()
            : null;
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 14),
              Text(
                percent == null ? '正在加载页面…' : '正在打开文档 $percent%',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: dark ? Colors.white70 : Colors.black54),
              ),
            ],
          ),
        );
      },
      errorBannerBuilder: _buildErrorBanner,
      pageAnchor: PdfPageAnchor.top,
    );
  }

  /// 横排双页时，按对开判断当前页，并尽量沿用已经停留的页面。
  int? _calculateFacingCurrentPage(
    Rect visibleRect,
    List<Rect> pageRects,
    PdfViewerController controller,
  ) {
    if (!controller.isReady) return null;
    final layout = controller.layout;
    if (layout.effectivePrimaryAxis != Axis.horizontal) return null;
    final slots = layout.spreadSlots;
    var best = -1;
    var bestVisible = 0.0;
    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final start = math.max(slot.left, visibleRect.left);
      final end = math.min(slot.right, visibleRect.right);
      final visible = end - start;
      if (visible > bestVisible + 0.5) {
        best = i;
        bestVisible = visible;
      }
    }
    if (best < 0 || best >= layout.spreads.length) return null;
    final spread = layout.spreads[best];
    final current = controller.pageNumber;
    if (current != null && spread.contains(current)) return current;
    return spread.firstPageNumber;
  }

  void _onViewerReady(PdfDocument document, PdfViewerController controller) {
    if (!mounted || !identical(controller, _controller)) return;
    final count = controller.pageCount;
    final current = (controller.pageNumber ?? _currentPage)
        .clamp(1, math.max(1, count))
        .toInt();
    _searcher?.dispose();
    final searcher = PdfTextSearcher(controller);
    _searcher = searcher;
    setState(() {
      _pageCount = count;
      _currentPage = current;
      _ready = true;
      _paintCallbacks = <PdfViewerPagePaintCallback>[
        searcher.pageTextMatchPaintCallback,
      ];
    });
    widget.store.updatePageCount(widget.bookId, count);
    widget.store.saveProgress(widget.bookId, current);
  }

  void _onPageChanged(int? pageNumber) {
    if (!mounted || pageNumber == null) return;
    final page = math.max(1, pageNumber);
    if (page != _currentPage) {
      setState(() {
        _currentPage = page;
        _sliderValue = null;
      });
    } else if (_sliderValue != null) {
      setState(() => _sliderValue = null);
    }
    widget.store.saveProgress(widget.bookId, page);
  }

  bool _onGeneralTap(
    BuildContext context,
    PdfViewerController controller,
    PdfViewerGeneralTapHandlerDetails details,
  ) {
    if (details.type == PdfViewerGeneralTapType.tap) {
      if (controller.textSelectionDelegate.hasSelectedText) return false;
      setState(() => _barsVisible = !_barsVisible);
      return true;
    }
    if (details.type == PdfViewerGeneralTapType.doubleTap) {
      if (controller.textSelectionDelegate.hasSelectedText) return false;
      final fit = controller.alternativeFitScale ?? controller.coverScale;
      final zoomed = (controller.currentZoom - fit).abs() < 0.02;
      final target = zoomed ? math.min(controller.maxScale, fit * 2.5) : fit;
      unawaited(controller.setZoom(details.documentPosition, target));
      return true;
    }
    return false;
  }

  Future<void> _onLinkTap(PdfLink link) async {
    final dest = link.dest;
    if (dest != null) {
      if (_ready && _controller.isReady) {
        try {
          await _controller.goToDest(dest);
        } catch (_) {}
      }
      return;
    }
    final url = link.url;
    if (url == null) return;
    final scheme = url.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https' && scheme != 'mailto') {
      if (mounted) await _snack('只支持打开网页或邮件链接。');
      return;
    }
    try {
      final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!ok && mounted) await _snack('无法打开链接。');
    } catch (_) {
      if (mounted) await _snack('无法打开链接。');
    }
  }

  Widget _buildErrorBanner(
    BuildContext context,
    Object error,
    StackTrace? stackTrace,
    PdfDocumentRef documentRef,
  ) {
    final theme = Theme.of(context);
    final isPassword = error is PdfPasswordException;
    final hasPassword = _password != null;
    final title = isPassword
        ? (hasPassword ? '密码不正确' : '这份 PDF 有密码保护')
        : '无法打开这个 PDF';
    final message = isPassword
        ? (hasPassword ? '请重新输入密码。' : '需要输入密码才能阅读。')
        : '文件可能已损坏，或者不是有效的 PDF。';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isPassword ? Icons.lock_outline : Icons.error_outline,
              size: 56,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
              textAlign: TextAlign.center,
            ),
            if (!isPassword) ...[
              const SizedBox(height: 12),
              Text(
                '$error',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: isPassword ? _promptPassword : _reopen,
              icon: Icon(isPassword ? Icons.lock_open_outlined : Icons.refresh),
              label: Text(
                isPassword ? (hasPassword ? '重新输入密码' : '输入密码') : '重试',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _promptPassword() async {
    final password = await showTextInputDialog(
      context,
      title: '输入密码',
      label: 'PDF 密码',
      obscure: true,
      trim: false,
      allowEmpty: false,
      confirmLabel: '打开',
    );
    if (!mounted || password == null) return;
    _reopen(password: password);
  }

  /// 重新加载文档：不带参数时清除密码重试，带参数时使用新密码。
  void _reopen({String? password}) {
    _searcher?.dispose();
    _searcher = null;
    _password = password;
    _attempt++;
    if (!mounted) return;
    setState(() {
      _ready = false;
      _paintCallbacks = null;
      _sliderValue = null;
    });
  }

  void _goToPage(int page) {
    final maxPage = _pageCount;
    if (maxPage <= 0) return;
    final target = page.clamp(1, maxPage);
    setState(() {
      _currentPage = target;
      _sliderValue = null;
    });
    widget.store.saveProgress(widget.bookId, target);
    if (_ready && _controller.isReady) {
      unawaited(_controller.goToPage(pageNumber: target));
    }
  }

  bool _canTurn(int delta) {
    if (_pageCount <= 1) return false;
    final layout = widget.store.prefs.layout;
    if (layout == ReaderLayout.facing && _ready && _controller.isReady) {
      final pageLayout = _controller.layout;
      final index = pageLayout.spreadIndexOf(_currentPage);
      if (index < 0) return false;
      final next = index + delta;
      return next >= 0 && next < pageLayout.spreads.length;
    }
    final next = _currentPage + delta;
    return next >= 1 && next <= _pageCount;
  }

  void _turn(int delta) {
    if (!_canTurn(delta)) return;
    final layout = widget.store.prefs.layout;
    if (layout == ReaderLayout.facing && _ready && _controller.isReady) {
      final pageLayout = _controller.layout;
      final index = pageLayout.spreadIndexOf(_currentPage);
      final target = pageLayout.spreads[index + delta];
      _goToPage(target.firstPageNumber);
      return;
    }
    _goToPage(_currentPage + delta);
  }

  // ----- 书签 -----

  Future<void> _toggleBookmark(Book book) async {
    final bookmarks = widget.store.bookById(widget.bookId);
    if (bookmarks == null) return;
    final existing = bookmarks.bookmarkAt(_currentPage);
    if (existing != null) {
      widget.store.removeBookmark(widget.bookId, existing.id);
      await _snack('已移除书签');
      return;
    }
    final defaultTitle = '第 ${book.labelOf(_currentPage)} 页';
    final title = await showTextInputDialog(
      context,
      title: '添加书签',
      label: '标题',
      initialText: defaultTitle,
      allowEmpty: true,
      confirmLabel: '添加',
    );
    if (!mounted || title == null) return;
    final trimmed = title.trim();
    widget.store.addBookmark(
      widget.bookId,
      _currentPage,
      trimmed.isEmpty ? defaultTitle : trimmed,
    );
    await _snack('已添加书签');
  }

  // ----- 菜单与面板 -----

  Future<void> _handleMenu(_ReaderMenu action) async {
    switch (action) {
      case _ReaderMenu.jump:
        await _showGoToDialog();
      case _ReaderMenu.search:
        await _showSearch();
      case _ReaderMenu.contents:
        await _showContents();
      case _ReaderMenu.pageOffset:
        await _showPageOffset();
      case _ReaderMenu.settings:
        await _showSettings();
    }
  }

  Future<void> _showGoToDialog() async {
    if (!mounted) return;
    if (_pageCount <= 0) {
      await _snack('页数还在读取，请稍后再试。');
      return;
    }
    final book = widget.store.bookById(widget.bookId);
    if (book == null) return;
    final page = await showDialog<int>(
      context: context,
      builder: (context) => _GoToPageDialog(
        book: book,
        pageCount: _pageCount,
        currentPage: _currentPage,
      ),
    );
    if (!mounted || page == null) return;
    _goToPage(page);
  }

  Future<void> _showContents() async {
    if (!mounted) return;
    if (!_ready) {
      await _snack('文档还在加载，请稍后再试。');
      return;
    }
    final book = widget.store.bookById(widget.bookId);
    if (book == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => ContentsSheet(
        store: widget.store,
        bookId: widget.bookId,
        currentPage: _currentPage,
        loadOutline: _loadOutline,
        onJump: _goToPage,
        onGoToOutline: (dest) {
          if (_ready && _controller.isReady) {
            unawaited(_controller.goToDest(dest));
          }
        },
      ),
    );
  }

  Future<List<PdfOutlineNode>> _loadOutline() async {
    if (!_ready || !_controller.isReady) return const [];
    return _controller.document.loadOutline();
  }

  Future<void> _showSearch() async {
    if (!mounted) return;
    final searcher = _searcher;
    final book = widget.store.bookById(widget.bookId);
    if (searcher == null || book == null) {
      await _snack('文档还在加载，请稍后再试。');
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SearchSheet(searcher: searcher, book: book),
    );
  }

  Future<void> _showPageOffset() async {
    if (!mounted) return;
    final book = widget.store.bookById(widget.bookId);
    if (book == null) return;
    await showPageOffsetDialog(
      context,
      store: widget.store,
      book: book,
      physicalPage: _currentPage,
    );
  }

  Future<void> _showSettings() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SettingsSheet(store: widget.store, showPaper: true),
    );
  }
}

enum _ReaderMenu { jump, search, contents, pageOffset, settings }

/// 跳页对话框：输入的是带页码起点的“显示页码”。
class _GoToPageDialog extends StatefulWidget {
  const _GoToPageDialog({
    required this.book,
    required this.pageCount,
    required this.currentPage,
  });

  final Book book;
  final int pageCount;
  final int currentPage;

  @override
  State<_GoToPageDialog> createState() => _GoToPageDialogState();
}

class _GoToPageDialogState extends State<_GoToPageDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.book.labelOf(widget.currentPage)}',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final label = int.tryParse(_controller.text.trim());
    if (label == null) {
      setState(() => _error = '请输入页码数字');
      return;
    }
    final physical = label - widget.book.pageOffset;
    if (physical < 1 || physical > widget.pageCount) {
      setState(
        () => _error =
            '请输入第 ${widget.book.labelOf(1)}–${widget.book.labelOf(widget.pageCount)} 页之间的页码',
      );
      return;
    }
    Navigator.of(context).pop(physical);
  }

  @override
  Widget build(BuildContext context) {
    final first = widget.book.labelOf(1);
    final last = widget.book.labelOf(widget.pageCount);
    return AlertDialog(
      title: const Text('跳页'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '当前第 ${widget.book.labelOf(widget.currentPage)} 页，共 ${widget.pageCount} 页。',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(signed: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^-?\d*')),
            ],
            decoration: InputDecoration(
              labelText: '显示页码',
              helperText: '输入第 $first–$last 页之间的页码',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('跳转')),
      ],
    );
  }
}
