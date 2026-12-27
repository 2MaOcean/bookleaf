import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library_store.dart';
import '../models/book.dart';
import '../utils/format.dart';
import '../widgets/book_cover.dart';
import '../widgets/dialogs.dart';
import '../widgets/edit_book_dialog.dart';
import '../widgets/import_dialog.dart';
import 'reader_screen.dart';

enum _BookAction { edit, pageOffset, delete }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.store});

  final LibraryStore store;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _importing = false;
  ValueNotifier<ImportProgress>? _progress;

  @override
  void dispose() {
    _progress?.dispose();
    super.dispose();
  }

  Future<void> _importPdf() async {
    if (_importing) return;
    setState(() => _importing = true);
    var progressOpen = false;
    // 上一次导入的通知器留到这次再释放，避免弹窗退场动画期间还在监听。
    _progress?.dispose();
    final progress = ValueNotifier<ImportProgress>(
      const ImportProgress(ImportStage.reading),
    );
    _progress = progress;
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '选择 PDF',
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      if (file == null || !mounted) return;
      int? totalBytes;
      try {
        totalBytes = await file.length();
      } catch (_) {
        totalBytes = null;
      }
      if (!mounted) return;
      final draft = await showImportSetupDialog(
        context,
        fileName: file.name,
        fileSize: totalBytes,
      );
      if (draft == null || !mounted) return;

      final dialog = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            ImportProgressDialog(title: draft.title, progress: progress),
      );
      progressOpen = true;
      final result = await widget.store.importPdfStream(
        file.readAsByteStream(),
        file.name,
        title: draft.title,
        cover: draft.cover,
        autoCover: draft.autoCover,
        totalBytes: totalBytes,
        onProgress: (value) => progress.value = value,
      );
      if (!mounted) return;
      if (progressOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        progressOpen = false;
        await dialog;
      }
      if (!mounted) return;
      _showMessage(
        result.existed
            ? '书架里已有《${result.book.title}》'
            : '已添加《${result.book.title}》',
      );
    } on ImportException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('导入失败，请换一个文件再试。');
    } finally {
      if (mounted && progressOpen) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (mounted) setState(() => _importing = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  void _open(Book book) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(store: widget.store, bookId: book.id),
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

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final books = widget.store.books;
        return Scaffold(
          appBar: AppBar(
            title: const Text('书页'),
            actions: [
              IconButton(
                tooltip: '导入 PDF',
                onPressed: _importing ? null : _importPdf,
                icon: _importing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.library_add_outlined),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: books.isEmpty
              ? _EmptyLibrary(onImport: _importing ? null : _importPdf)
              : _buildGrid(books),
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
        return _BookCard(
          store: widget.store,
          book: book,
          onTap: () => _open(book),
          onLongPress: () => _perform(book, _BookAction.edit),
          onAction: (action) => _perform(book, action),
        );
      },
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
              '导入 PDF，自定义书名和封面，像翻书一样阅读。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.library_add_outlined),
              label: const Text('导入 PDF'),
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
  });

  final LibraryStore store;
  final Book book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<_BookAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final progress = book.pageCount > 0
        ? (book.lastPage / book.pageCount).clamp(0.0, 1.0)
        : null;
    final subtitle = book.pageCount > 0
        ? (book.lastPage > 1
              ? '读到第 ${book.lastPage} / ${book.pageCount} 页'
              : '共 ${book.pageCount} 页')
        : '打开以识别页数';
    return Card(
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
                    '$subtitle · ${formatFileSize(book.fileSize)}',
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
  });

  final LibraryStore store;
  final Book book;
  final double? progress;
  final ValueChanged<_BookAction> onAction;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          BookCover(store: store, book: book),
          if (progress != null && progress! > 0)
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
