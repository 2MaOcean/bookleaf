import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library_store.dart';
import '../data/share_html.dart';
import '../models/book.dart';
import '../utils/format.dart';
import '../widgets/book_cover.dart';
import '../widgets/dialogs.dart';
import '../widgets/edit_book_dialog.dart';
import '../models/reader_prefs.dart';
import '../widgets/import_dialog.dart';
import '../widgets/reader_sheets.dart';
import '../widgets/share_options_dialog.dart';
import 'reader_screen.dart';
import 'text_reader_screen.dart';

enum _BookAction { edit, pageOffset, share, delete }

/// 一次导入队列里的一个任务。
class _ImportTask {
  _ImportTask({
    required this.label,
    required this.open,
    required this.fileName,
    required this.format,
    this.title,
    this.totalBytes,
    this.cover,
    this.autoCover = true,
    this.chapters = const [],
    this.bookmarks = const [],
    this.pageOffset = 0,
    this.lastPage = 1,
    this.shareCover,
  });

  final String label;
  final Stream<List<int>> Function() open;
  final String fileName;
  final BookFormat format;
  final String? title;
  final int? totalBytes;
  final Uint8List? cover;
  final bool autoCover;

  /// 分享文件里带的阅读信息。
  final List<Chapter> chapters;
  final List<Bookmark> bookmarks;
  final int pageOffset;
  final int lastPage;
  final Uint8List? shareCover;
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.store});

  final LibraryStore store;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _busy = false;
  bool _selecting = false;
  final Set<String> _selected = {};

  ValueNotifier<ImportProgress>? _progress;
  ValueNotifier<String>? _progressTitle;
  ValueNotifier<int>? _completed;
  ValueNotifier<int>? _total;

  @override
  void dispose() {
    _disposeProgress();
    super.dispose();
  }

  void _disposeProgress() {
    _progress?.dispose();
    _progressTitle?.dispose();
    _completed?.dispose();
    _total?.dispose();
    _progress = null;
    _progressTitle = null;
    _completed = null;
    _total = null;
  }

  Future<void> _showShelfSettings() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ShelfSettingsSheet(store: widget.store),
    );
  }

  void _showMessage(String message) {
    if (!mounted || message.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<String?> _showFailures(List<String> failures, String summary) async {
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导入完成'),
        content: SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(summary),
                const SizedBox(height: 12),
                for (final failure in failures.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '· $failure',
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                  ),
                if (failures.length > 8)
                  Text(
                    '还有 ${failures.length - 8} 个未列出',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _importBooks() async {
    if (_busy) return;
    setState(() => _busy = true);
    _disposeProgress();
    final progress = ValueNotifier<ImportProgress>(
      const ImportProgress(ImportStage.reading),
    );
    final progressTitle = ValueNotifier<String>('');
    final completed = ValueNotifier<int>(0);
    final total = ValueNotifier<int>(0);
    _progress = progress;
    _progressTitle = progressTitle;
    _completed = completed;
    _total = total;

    var progressOpen = false;
    Future<void>? progressDialog;
    var summary = '';
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择书籍或分享文件',
        type: FileType.any,
      );
      if (files.isEmpty || !mounted) return;

      final tasks = <_ImportTask>[];
      final prepareFailures = <String>[];
      var extracted = false;
      // 只有单文件时才让用户改书名、选封面；一次选很多本时直接按文件名导入。
      if (files.length == 1) {
        final file = files.single;
        final lower = file.name.toLowerCase();
        final isHtml = lower.endsWith('.html') || lower.endsWith('.htm');
        if (!isHtml) {
          int? totalBytes;
          try {
            totalBytes = await file.length();
          } catch (_) {
            totalBytes = null;
          }
          if (!mounted) return;
          final format = BookFormat.fromFileName(file.name);
          final draft = await showImportSetupDialog(
            context,
            fileName: file.name,
            fileSize: totalBytes,
            format: format,
          );
          if (draft == null || !mounted) return;
          tasks.add(
            _ImportTask(
              label: bookTitleFromFileName(file.name),
              open: file.readAsByteStream,
              fileName: file.name,
              format: format,
              title: draft.title,
              totalBytes: totalBytes,
              cover: draft.cover,
              autoCover: draft.autoCover,
            ),
          );
        }
      }

      if (tasks.isEmpty) {
        progressTitle.value = '正在准备…';
        for (final file in files) {
          final lower = file.name.toLowerCase();
          if (lower.endsWith('.html') || lower.endsWith('.htm')) {
            // 分享文件：提取所有内嵌书本；普通 HTML 当作文本导入。
            final Uint8List bytes;
            try {
              bytes = await file.readAsBytes();
            } catch (_) {
              prepareFailures.add('${file.name}：读取文件失败');
              continue;
            }
            final html = utf8.decode(bytes, allowMalformed: true);
            if (looksLikeShareHtml(html)) {
              List<SharedBook> shared;
              try {
                shared = parseShareHtml(html);
              } on ShareFormatException catch (error) {
                prepareFailures.add('${file.name}：${error.message}');
                continue;
              }
              extracted = extracted || shared.isNotEmpty;
              for (final book in shared) {
                tasks.add(
                  _ImportTask(
                    label: book.cleanTitle,
                    open: () => Stream.value(book.bytes),
                    fileName: book.fileName,
                    format: book.format,
                    title: book.cleanTitle,
                    totalBytes: book.bytes.length,
                    autoCover: book.format == BookFormat.pdf,
                    chapters: book.chapters,
                    bookmarks: book.bookmarks,
                    pageOffset: book.pageOffset,
                    lastPage: book.lastPage,
                    shareCover: book.cover,
                  ),
                );
              }
            } else {
              tasks.add(
                _ImportTask(
                  label: bookTitleFromFileName(file.name),
                  open: () => Stream.value(bytes),
                  fileName: file.name,
                  format: BookFormat.text,
                  totalBytes: bytes.length,
                  autoCover: false,
                ),
              );
            }
          } else {
            final format = BookFormat.fromFileName(file.name);
            int? totalBytes;
            try {
              totalBytes = await file.length();
            } catch (_) {
              totalBytes = null;
            }
            tasks.add(
              _ImportTask(
                label: bookTitleFromFileName(file.name),
                open: file.readAsByteStream,
                fileName: file.name,
                format: format,
                totalBytes: totalBytes,
                autoCover: format == BookFormat.pdf,
              ),
            );
          }
        }
      }
      if (!mounted) return;
      if (tasks.isEmpty) {
        if (prepareFailures.isNotEmpty) {
          await _showFailures(prepareFailures, '没有导入任何书本');
        } else {
          summary = '没有可以导入的内容。';
        }
        return;
      }

      total.value = tasks.length;
      progressTitle.value = tasks.first.label;
      progress.value = const ImportProgress(ImportStage.reading);
      progressDialog = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ImportQueueDialog(
          title: progressTitle,
          progress: progress,
          completed: completed,
          total: total,
        ),
      );
      progressOpen = true;

      var added = 0;
      var duplicates = 0;
      final failures = <String>[...prepareFailures];
      for (var i = 0; i < tasks.length; i++) {
        final task = tasks[i];
        progressTitle.value = task.label;
        progress.value = const ImportProgress(ImportStage.reading);
        try {
          final result = await widget.store.importFileStream(
            task.open(),
            task.fileName,
            format: task.format,
            title: task.title,
            cover: task.cover,
            autoCover: task.autoCover,
            totalBytes: task.totalBytes,
            onProgress: (value) {
              if (mounted) progress.value = value;
            },
          );
          if (result.existed) {
            duplicates++;
          } else {
            added++;
            await widget.store.applySharedInfo(
              result.book.id,
              pageOffset: task.pageOffset,
              lastPage: task.lastPage,
              chapters: task.chapters,
              bookmarks: task.bookmarks,
              cover: task.shareCover,
            );
          }
        } on ImportException catch (error) {
          failures.add('${task.label}：${error.message}');
        } catch (_) {
          failures.add('${task.label}：导入失败');
        }
        completed.value = i + 1;
      }

      final parts = <String>[];
      if (added > 0) parts.add('已添加 $added 本');
      if (duplicates > 0) parts.add('跳过 $duplicates 本重复');
      if (failures.isNotEmpty) parts.add('失败 ${failures.length} 本');
      summary = parts.join('，');
      if (extracted && added > 0) {
        summary = '从分享文件中$summary';
      }
      if (failures.isNotEmpty) {
        // 关闭进度框后再弹失败详情。
        if (mounted && progressOpen) {
          Navigator.of(context, rootNavigator: true).pop();
          progressOpen = false;
          await progressDialog;
        }
        await _showFailures(failures, summary);
        progressOpen = false;
        summary = '';
      }
    } on ImportException catch (error) {
      summary = error.message;
    } catch (_) {
      summary = '导入失败，请换一个文件再试。';
    } finally {
      if (mounted && progressOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        progressOpen = false;
        await progressDialog;
      }
      if (mounted) setState(() => _busy = false);
    }
    if (summary.isNotEmpty) _showMessage(summary);
  }

  Future<void> _shareBooks(List<Book> books) async {
    if (_busy || books.isEmpty) return;
    final options = await showShareOptionsDialog(context, books: books);
    if (options == null || !mounted) return;
    setState(() => _busy = true);
    final progress = ValueNotifier<int>(0);
    var dialogOpen = false;
    Future<void>? dialog;
    var message = '';
    try {
      final now = DateTime.now();
      final fileName = books.length == 1
          ? shareFileName(books.first.title, now)
          : shareFileName('分享${books.length}本', now);
      final ids = [for (final book in books) book.id];
      dialog = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            content: ValueListenableBuilder<int>(
              valueListenable: progress,
              builder: (context, value, _) => SizedBox(
                width: 280,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '正在生成分享文件…',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 10),
                    Text(
                      value > 0
                          ? '已生成 ${formatFileSize(value)}'
                          : '正在读取书本内容，大文件请稍候。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      dialogOpen = true;
      final stream = buildShareHtmlStream(
        widget.store,
        ids,
        options: options,
        onProgress: (bytes) {
          if (mounted) progress.value = bytes;
        },
      );
      Uri? saved;
      if (FilePicker.supportsSaveFileFromStream) {
        saved = await FilePicker.saveFileFromStream(
          fileName: fileName,
          mimeType: 'text/html',
          dialogTitle: '保存分享文件',
          data: stream,
        );
      } else {
        final builder = BytesBuilder(copy: true);
        await for (final chunk in stream) {
          builder.add(chunk);
        }
        if (!mounted) return;
        saved = await FilePicker.saveFile(
          fileName: fileName,
          mimeType: 'text/html',
          dialogTitle: '保存分享文件',
          bytes: builder.takeBytes(),
        );
      }
      if (kIsWeb || saved != null) {
        message = '已导出分享文件';
      }
    } catch (_) {
      message = '导出失败，请重试。';
    } finally {
      if (mounted && dialogOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogOpen = false;
        await dialog;
      }
      progress.dispose();
      if (mounted) setState(() => _busy = false);
    }
    if (message.isNotEmpty) _showMessage(message);
    if (message == '已导出分享文件' && _selecting && mounted) {
      setState(() {
        _selecting = false;
        _selected.clear();
      });
    }
  }

  void _open(Book book) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => book.format == BookFormat.pdf
            ? ReaderScreen(store: widget.store, bookId: book.id)
            : TextReaderScreen(store: widget.store, bookId: book.id),
      ),
    );
  }

  Future<void> _perform(Book book, _BookAction action) async {
    switch (action) {
      case _BookAction.edit:
        final changed = await showEditBookDialog(
          context,
          store: widget.store,
          book: book,
        );
        if (changed) {
          final title = widget.store.bookById(book.id)?.title ?? book.title;
          _showMessage('已更新《$title》的信息');
        }
      case _BookAction.pageOffset:
        await showPageOffsetDialog(
          context,
          store: widget.store,
          book: book,
          physicalPage: book.lastPage,
        );
      case _BookAction.share:
        await _shareBooks([book]);
      case _BookAction.delete:
        final confirmed = await showConfirmDialog(
          context,
          title: '删除这本书？',
          message: '《${book.title}》的阅读记录、书签和章节也会一起删除。',
          confirmLabel: '删除',
          destructive: true,
        );
        if (confirmed) {
          final removed = await widget.store.removeBook(book.id);
          if (removed) _showMessage('已删除《${book.title}》');
        }
    }
  }

  void _toggleSelection(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _enterSelection() {
    setState(() {
      _selecting = true;
      _selected.clear();
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  Future<void> _shareSelected(List<Book> books) async {
    final chosen = [
      for (final book in books)
        if (_selected.contains(book.id)) book,
    ];
    await _shareBooks(chosen);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final books = widget.store.books;
        return PopScope(
          canPop: !_selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _selecting) _exitSelection();
          },
          child: Scaffold(
            appBar: _selecting
                ? AppBar(
                    leading: IconButton(
                      tooltip: '取消选择',
                      onPressed: _exitSelection,
                      icon: const Icon(Icons.close),
                    ),
                    title: Text('已选 ${_selected.length} 本'),
                    actions: [
                      TextButton(
                        onPressed: () => setState(() {
                          final all = books.every(
                            (book) => _selected.contains(book.id),
                          );
                          _selected.clear();
                          if (!all) {
                            _selected.addAll(books.map((book) => book.id));
                          }
                        }),
                        child: Text(
                          books.every((book) => _selected.contains(book.id))
                              ? '取消全选'
                              : '全选',
                        ),
                      ),
                      IconButton(
                        tooltip: '分享所选',
                        onPressed: _busy || _selected.isEmpty
                            ? null
                            : () => _shareSelected(books),
                        icon: const Icon(Icons.ios_share),
                      ),
                      const SizedBox(width: 4),
                    ],
                  )
                : AppBar(
                    title: const Text('书页'),
                    actions: [
                      if (books.isNotEmpty)
                        IconButton(
                          tooltip: '分享书籍',
                          onPressed: _busy ? null : _enterSelection,
                          icon: const Icon(Icons.ios_share),
                        ),
                      IconButton(
                        tooltip: '书架设置',
                        onPressed: _busy ? null : _showShelfSettings,
                        icon: const Icon(Icons.tune),
                      ),
                      IconButton(
                        tooltip: '导入书籍',
                        onPressed: _busy ? null : _importBooks,
                        icon: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.library_add_outlined),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
            body: books.isEmpty
                ? _EmptyLibrary(onImport: _busy ? null : _importBooks)
                : widget.store.prefs.shelfView == ShelfView.list
                ? _buildList(books)
                : _buildGrid(books),
          ),
        );
      },
    );
  }

  Widget _buildList(List<Book> books) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      itemCount: books.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final book = books[index];
        final selecting = _selecting;
        return _BookRow(
          store: widget.store,
          book: book,
          selected: selecting && _selected.contains(book.id),
          selecting: selecting,
          onTap: () {
            if (selecting) {
              _toggleSelection(book.id);
            } else {
              _open(book);
            }
          },
          onLongPress: selecting
              ? null
              : () => _perform(book, _BookAction.edit),
          onAction: selecting ? null : (action) => _perform(book, action),
        );
      },
    );
  }

  Widget _buildGrid(List<Book> books) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 200,
        mainAxisSpacing: 18,
        crossAxisSpacing: 14,
        childAspectRatio: 0.58,
      ),
      itemCount: books.length,
      itemBuilder: (context, index) {
        final book = books[index];
        final selecting = _selecting;
        return _BookCard(
          store: widget.store,
          book: book,
          selected: selecting && _selected.contains(book.id),
          selecting: selecting,
          onTap: () {
            if (selecting) {
              _toggleSelection(book.id);
            } else {
              _open(book);
            }
          },
          onLongPress: selecting
              ? null
              : () => _perform(book, _BookAction.edit),
          onAction: selecting ? null : (action) => _perform(book, action),
        );
      },
    );
  }
}

/// 书架列表视图的一行。
class _BookRow extends StatelessWidget {
  const _BookRow({
    required this.store,
    required this.book,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    required this.onAction,
  });

  final LibraryStore store;
  final Book book;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<_BookAction>? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final progress = book.pageCount > 0
        ? (book.lastPage / book.pageCount).clamp(0.0, 1.0)
        : null;
    final prefix = book.format == BookFormat.pdf
        ? ''
        : '${book.format.label} · ';
    final subtitle = book.pageCount > 0
        ? (book.lastPage > 1
              ? '读到第 ${book.lastPage} / ${book.pageCount} 页'
              : '共 ${book.pageCount} 页')
        : '打开以识别页数';
    return Card(
      color: selected ? colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 52,
                  height: 72,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      BookCover(store: store, book: book),
                      if (progress != null && progress > 0 && !selecting)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 3,
                            backgroundColor: Colors.black.withValues(
                              alpha: 0.25,
                            ),
                            color: Colors.white.withValues(alpha: 0.92),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$prefix$subtitle · ${formatFileSize(book.fileSize)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (!selecting && onAction != null)
                PopupMenuButton<_BookAction>(
                  tooltip: '更多操作',
                  padding: EdgeInsets.zero,
                  iconSize: 20,
                  icon: const Icon(Icons.more_vert),
                  color: colorScheme.surfaceContainerHigh,
                  onSelected: onAction,
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: _BookAction.edit,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(Icons.edit_outlined),
                        title: Text('编辑书名与封面'),
                      ),
                    ),
                    PopupMenuItem(
                      value: _BookAction.pageOffset,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(Icons.numbers),
                        title: Text('设置页码起点'),
                      ),
                    ),
                    PopupMenuItem(
                      value: _BookAction.share,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(Icons.ios_share),
                        title: Text('分享这本书'),
                      ),
                    ),
                    PopupMenuItem(
                      value: _BookAction.delete,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(Icons.delete_outline),
                        title: Text('删除'),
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
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onImport});

  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_stories_outlined,
              size: 88,
              color: colorScheme.primary.withValues(alpha: 0.65),
            ),
            const SizedBox(height: 20),
            Text('书架还是空的', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '导入 PDF、Markdown 或文本，自定义书名和封面，像翻书一样阅读。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.library_add_outlined),
              label: const Text('导入书籍'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BookCard extends StatelessWidget {
  const _BookCard({
    required this.store,
    required this.book,
    required this.onTap,
    required this.onLongPress,
    required this.onAction,
    required this.selected,
    required this.selecting,
  });

  final LibraryStore store;
  final Book book;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<_BookAction>? onAction;
  final bool selected;
  final bool selecting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final progress = book.pageCount > 0
        ? (book.lastPage / book.pageCount).clamp(0.0, 1.0)
        : null;
    final prefix = book.format == BookFormat.pdf
        ? ''
        : '${book.format.label} · ';
    final subtitle = book.pageCount > 0
        ? (book.lastPage > 1
              ? '读到第 ${book.lastPage} / ${book.pageCount} 页'
              : '共 ${book.pageCount} 页')
        : '打开以识别页数';
    return Card(
      color: selected ? colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _Cover(
                store: store,
                book: book,
                progress: progress,
                onAction: onAction,
                selected: selected,
                selecting: selecting,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$prefix$subtitle · ${formatFileSize(book.fileSize)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({
    required this.store,
    required this.book,
    required this.progress,
    required this.onAction,
    required this.selected,
    required this.selecting,
  });

  final LibraryStore store;
  final Book book;
  final double? progress;
  final ValueChanged<_BookAction>? onAction;
  final bool selected;
  final bool selecting;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          BookCover(store: store, book: book),
          if (progress != null && progress! > 0 && !selecting)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: Colors.black.withValues(alpha: 0.25),
                color: Colors.white.withValues(alpha: 0.92),
              ),
            ),
          if (selecting)
            Positioned(
              top: 6,
              left: 6,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: selected
                      ? colorScheme.primary
                      : Colors.black.withValues(alpha: 0.35),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.6),
                ),
                child: selected
                    ? Icon(Icons.check, size: 16, color: colorScheme.onPrimary)
                    : null,
              ),
            ),
          if (!selecting && onAction != null)
            Positioned(
              top: 2,
              right: 2,
              child: PopupMenuButton<_BookAction>(
                tooltip: '更多操作',
                padding: EdgeInsets.zero,
                iconSize: 20,
                icon: Icon(
                  Icons.more_vert,
                  color: Colors.white.withValues(alpha: 0.92),
                  shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
                ),
                color: colorScheme.surfaceContainerHigh,
                onSelected: onAction,
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: _BookAction.edit,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(Icons.edit_outlined),
                      title: Text('编辑书名与封面'),
                    ),
                  ),
                  PopupMenuItem(
                    value: _BookAction.pageOffset,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(Icons.numbers),
                      title: Text('设置页码起点'),
                    ),
                  ),
                  PopupMenuItem(
                    value: _BookAction.share,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(Icons.ios_share),
                      title: Text('分享这本书'),
                    ),
                  ),
                  PopupMenuItem(
                    value: _BookAction.delete,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(Icons.delete_outline),
                      title: Text('删除'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
