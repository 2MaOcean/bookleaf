import 'package:material_ui/material_ui.dart';

import '../data/share_html.dart';
import '../models/book.dart';

/// 导出分享文件前询问要带入哪些"需要存储"的阅读信息。
///
/// 只影响随文件写出的信息；书本内容始终会包含。
Future<ShareOptions?> showShareOptionsDialog(
  BuildContext context, {
  required List<Book> books,
}) {
  return showDialog<ShareOptions>(
    context: context,
    builder: (_) => _ShareOptionsDialog(books: books),
  );
}

class _ShareOptionsDialog extends StatefulWidget {
  const _ShareOptionsDialog({required this.books});

  final List<Book> books;

  @override
  State<_ShareOptionsDialog> createState() => _ShareOptionsDialogState();
}

class _ShareOptionsDialogState extends State<_ShareOptionsDialog> {
  bool _bookmarks = true;
  bool _chapters = true;
  bool _cover = true;
  bool _progress = true;
  bool _readerPrefs = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final books = widget.books;
    final hasBookmarks = books.any((book) => book.bookmarks.isNotEmpty);
    final hasChapters = books.any((book) => book.chapters.isNotEmpty);
    final hasCover = books.any((book) => book.coverUpdatedAt != null);
    final hasProgress = books.any(
      (book) => book.lastPage > 1 || book.pageOffset != 0,
    );
    final colorScheme = theme.colorScheme;

    Widget option({
      required bool value,
      required bool enabled,
      required ValueChanged<bool?>? onChanged,
      required String title,
      required String subtitle,
    }) {
      return CheckboxListTile(
        value: value && enabled,
        onChanged: enabled ? onChanged : null,
        contentPadding: EdgeInsets.zero,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(title),
        subtitle: Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return AlertDialog(
      title: const Text('导出分享文件'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '分享页面会包含书本内容和文件信息。以下阅读信息可以选择是否写进文件；'
                '不勾选的内容只留在你的设备上。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              option(
                value: _bookmarks,
                enabled: hasBookmarks,
                onChanged: (value) =>
                    setState(() => _bookmarks = value ?? false),
                title: '书签',
                subtitle: hasBookmarks ? '所选书籍中的书签' : '所选书籍没有书签',
              ),
              option(
                value: _chapters,
                enabled: hasChapters,
                onChanged: (value) =>
                    setState(() => _chapters = value ?? false),
                title: '章节',
                subtitle: hasChapters ? '所选书籍中的章节' : '所选书籍没有章节',
              ),
              option(
                value: _cover,
                enabled: hasCover,
                onChanged: (value) => setState(() => _cover = value ?? false),
                title: '封面',
                subtitle: hasCover ? '随书导出封面图片' : '所选书籍没有图片封面',
              ),
              option(
                value: _progress,
                enabled: hasProgress,
                onChanged: (value) =>
                    setState(() => _progress = value ?? false),
                title: '阅读进度与页码起点',
                subtitle: hasProgress ? '上次读到的页和页码偏移' : '所选书籍没有阅读进度',
              ),
              option(
                value: _readerPrefs,
                enabled: true,
                onChanged: (value) =>
                    setState(() => _readerPrefs = value ?? false),
                title: '阅读外观',
                subtitle: '主题、阅读底色、字体、字号和行距作为分享页的初始外观',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            ShareOptions(
              bookmarks: _bookmarks && hasBookmarks,
              chapters: _chapters && hasChapters,
              cover: _cover && hasCover,
              progress: _progress && hasProgress,
              readerPrefs: _readerPrefs,
            ),
          ),
          child: const Text('导出'),
        ),
      ],
    );
  }
}
