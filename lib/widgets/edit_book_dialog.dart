import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/library_store.dart';
import '../models/book.dart';
import '../utils/format.dart';
import 'book_cover.dart';
import 'cover_picker.dart';

/// 编辑书本信息：书名和封面。取消返回 false。
Future<bool> showEditBookDialog(
  BuildContext context, {
  required LibraryStore store,
  required Book book,
}) async {
  final changed = await showDialog<bool>(
    context: context,
    builder: (_) => EditBookDialog(store: store, book: book),
  );
  return changed ?? false;
}

class EditBookDialog extends StatefulWidget {
  const EditBookDialog({super.key, required this.store, required this.book});

  final LibraryStore store;
  final Book book;

  @override
  State<EditBookDialog> createState() => _EditBookDialogState();
}

class _EditBookDialogState extends State<EditBookDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.book.title,
  );
  Uint8List? _newCover;
  bool _removeCover = false;
  bool _picking = false;
  bool _saving = false;
  String? _titleError;
  String? _coverError;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    if (_picking || _saving) return;
    setState(() {
      _picking = true;
      _coverError = null;
    });
    try {
      final prepared = await pickCoverImage();
      if (!mounted || prepared == null) return;
      setState(() {
        _newCover = prepared;
        _removeCover = false;
      });
    } on FormatException {
      if (mounted) setState(() => _coverError = '无法读取这张图片，请换一张试试。');
    } catch (_) {
      if (mounted) setState(() => _coverError = '读取图片失败，请换一张试试。');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = '书名不能为空');
      return;
    }
    setState(() => _saving = true);
    final id = widget.book.id;
    var coverFailed = false;
    widget.store.rename(id, title);
    if (_removeCover) {
      try {
        await widget.store.removeCover(id);
      } catch (_) {
        coverFailed = true;
      }
    } else if (_newCover != null) {
      final saved = await widget.store.setCover(id, _newCover!);
      coverFailed = saved == null;
    }
    if (!mounted) return;
    if (coverFailed) {
      setState(() {
        _saving = false;
        _coverError = '封面保存失败，请重试。';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return AlertDialog(
      title: const Text('编辑书本'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _title,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_titleError != null) {
                    setState(() => _titleError = null);
                  }
                },
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: '书名',
                  errorText: _titleError,
                ),
              ),
              const SizedBox(height: 16),
              Text('封面', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: 84,
                      height: 112,
                      child: _buildCoverPreview(),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _picking || _saving ? null : _pickCover,
                          icon: _picking
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.image_outlined),
                          label: Text(_newCover == null ? '选择图片' : '更换图片'),
                        ),
                        if (widget.book.coverUpdatedAt != null &&
                            _newCover == null)
                          TextButton(
                            onPressed: _saving || _removeCover
                                ? null
                                : () => setState(() => _removeCover = true),
                            child: const Text('移除封面'),
                          ),
                        if (_removeCover)
                          Text(
                            '保存后将显示用书名生成的纯色封面。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        if (_coverError != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            _coverError!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text('文件信息', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              _infoRow(theme, '文件名', widget.book.fileName),
              _infoRow(theme, '大小', formatFileSize(widget.book.fileSize)),
              _infoRow(
                theme,
                '页数',
                widget.book.pageCount > 0
                    ? '${widget.book.pageCount} 页'
                    : '打开后识别',
              ),
              _infoRow(theme, '导入时间', formatDateTime(widget.book.importedAt)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('保存'),
        ),
      ],
    );
  }

  Widget _buildCoverPreview() {
    final newCover = _newCover;
    if (newCover != null) {
      return Image.memory(
        newCover,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      );
    }
    if (_removeCover) {
      final preview = _withoutCover(widget.book);
      return BookCover(store: widget.store, book: preview);
    }
    return BookCover(store: widget.store, book: widget.book);
  }

  Book _withoutCover(Book book) => book.copyWith(clearCover: true);

  Widget _infoRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodySmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
