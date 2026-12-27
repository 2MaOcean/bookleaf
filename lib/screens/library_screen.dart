import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library_store.dart';
import '../models/book.dart';
import '../widgets/dialogs.dart';
import 'reader_screen.dart';

enum _BookAction { rename, pageOffset, delete }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.store});

  final LibraryStore store;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _importing = false;

  Future<void> _importPdf() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '选择 PDF',
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final result = await widget.store.importPdf(bytes, file.name);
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
      case _BookAction.rename:
        final title = await showTextInputDialog(
          context,
          title: '重命名',
          label: '书名',
          initialText: book.title,
          confirmLabel: '保存',
        );
        if (title != null) widget.store.rename(book.id, title);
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
        childAspectRatio: 0.62,
      ),
      itemCount: books.length,
      itemBuilder: (context, index) {
        final book = books[index];
        return _BookCard(
          book: book,
          onTap: () => _open(book),
          onLongPress: () => _perform(book, _BookAction.rename),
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
              '导入一本 PDF，像翻书一样阅读。',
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
    required this.book,
    required this.onTap,
    required this.onLongPress,
    required this.onAction,
  });

  final Book book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<_BookAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final open = book.pageCount > 0 && book.lastPage > 1;
    return Card(
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _Cover(book: book, onAction: onAction),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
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
                  const SizedBox(height: 3),
                  Text(
                    book.pageCount > 0
                        ? (open
                              ? '第 ${book.lastPage} / ${book.pageCount} 页'
                              : '共 ${book.pageCount} 页')
                        : '打开以识别页数',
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
  const _Cover({required this.book, required this.onAction});

  final Book book;
  final ValueChanged<_BookAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final palette = _paletteFor(book.id, colorScheme.brightness);
    final initial = book.title.characters.first;

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 书脊
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 10,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.black.withValues(alpha: 0.22),
                    Colors.black.withValues(alpha: 0.04),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: Text(
              initial,
              style: theme.textTheme.displaySmall?.copyWith(
                color: Colors.white.withValues(alpha: 0.94),
                fontWeight: FontWeight.w600,
                fontFamily: 'serif',
              ),
            ),
          ),
          if (book.pageCount > 0 && book.lastPage > 1)
            Positioned(
              left: 18,
              right: 12,
              bottom: 12,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (book.lastPage / book.pageCount).clamp(0.0, 1.0),
                  minHeight: 3,
                  backgroundColor: Colors.white.withValues(alpha: 0.25),
                  color: Colors.white.withValues(alpha: 0.85),
                ),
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
                color: Colors.white.withValues(alpha: 0.9),
              ),
              color: colorScheme.surfaceContainerHigh,
              onSelected: onAction,
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: _BookAction.rename,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(Icons.edit_outlined),
                    title: Text('重命名'),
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

  List<Color> _paletteFor(String seed, Brightness brightness) {
    final hue = (seed.hashCode.abs() % 360).toDouble();
    final base = HSLColor.fromAHSL(
      1,
      hue,
      0.34,
      brightness == Brightness.dark ? 0.3 : 0.38,
    ).toColor();
    final dark = HSLColor.fromAHSL(
      1,
      (hue + 18) % 360,
      0.36,
      brightness == Brightness.dark ? 0.2 : 0.26,
    ).toColor();
    return [base, dark];
  }
}
