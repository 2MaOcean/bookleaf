import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library_store.dart';
import '../models/book.dart';
import '../utils/format.dart';
import 'cover_picker.dart';

/// 导入时选的封面方式。
enum CoverChoice {
  /// 用 PDF 第一页自动生成。
  auto,

  /// 从图片中选择。
  image,

  /// 不设置封面。
  none,
}

/// 导入前填写的信息。
class ImportDraft {
  const ImportDraft({required this.title, required this.autoCover, this.cover});

  final String title;
  final bool autoCover;

  /// 用户选择的封面（已缩小），没有选择时为 null。
  final Uint8List? cover;
}

/// 让用户在导入前修改书名、选择封面。取消返回 null。
Future<ImportDraft?> showImportSetupDialog(
  BuildContext context, {
  required String fileName,
  int? fileSize,
  BookFormat format = BookFormat.pdf,
}) {
  return showDialog<ImportDraft>(
    context: context,
    builder: (_) => ImportSetupDialog(
      fileName: fileName,
      fileSize: fileSize,
      format: format,
    ),
  );
}

class ImportSetupDialog extends StatefulWidget {
  const ImportSetupDialog({
    super.key,
    required this.fileName,
    this.fileSize,
    this.format = BookFormat.pdf,
  });

  final String fileName;
  final int? fileSize;
  final BookFormat format;

  @override
  State<ImportSetupDialog> createState() => _ImportSetupDialogState();
}

class _ImportSetupDialogState extends State<ImportSetupDialog> {
  late final TextEditingController _title = TextEditingController(
    text: bookTitleFromFileName(widget.fileName),
  );
  CoverChoice _choice = CoverChoice.auto;
  Uint8List? _cover;
  bool _preparing = false;
  String? _coverError;
  String? _titleError;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    if (_preparing) return;
    setState(() {
      _preparing = true;
      _coverError = null;
    });
    try {
      final prepared = await pickCoverImage();
      if (!mounted || prepared == null) return;
      setState(() {
        _cover = prepared;
        _choice = CoverChoice.image;
      });
    } on FormatException {
      if (mounted) setState(() => _coverError = '无法读取这张图片，请换一张试试。');
    } catch (_) {
      if (mounted) setState(() => _coverError = '读取图片失败，请换一张试试。');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  void _submit() {
    final title = _title.text.trim();
    if (_choice == CoverChoice.image && _cover == null) {
      setState(() => _coverError = '请先选择一张封面图片，或改用其他封面方式。');
      return;
    }
    Navigator.of(context).pop(
      ImportDraft(
        title: title.isEmpty ? bookTitleFromFileName(widget.fileName) : title,
        autoCover:
            widget.format == BookFormat.pdf && _choice == CoverChoice.auto,
        cover: widget.format == BookFormat.pdf && _choice == CoverChoice.image
            ? _cover
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final fileSize = widget.fileSize;
    return AlertDialog(
      title: const Text('添加到书架'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                fileSize == null
                    ? widget.fileName
                    : '${widget.fileName} · ${formatFileSize(fileSize)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_titleError != null) setState(() => _titleError = null);
                },
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: '书名',
                  hintText: '例如：三体',
                  helperText: '留空则使用文件名',
                  errorText: _titleError,
                ),
              ),
              if (widget.format == BookFormat.pdf) ...[
                const SizedBox(height: 16),
                Text('封面', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('自动'),
                      selected: _choice == CoverChoice.auto,
                      onSelected: (_) => setState(() {
                        _choice = CoverChoice.auto;
                        _coverError = null;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('自选图片'),
                      selected: _choice == CoverChoice.image,
                      onSelected: (_) => setState(() {
                        _choice = CoverChoice.image;
                        _coverError = null;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('不设置'),
                      selected: _choice == CoverChoice.none,
                      onSelected: (_) => setState(() {
                        _choice = CoverChoice.none;
                        _coverError = null;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _buildCoverArea(theme, colorScheme),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    '导入后可在书本菜单里修改书名与封面。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _preparing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _preparing ? null : _submit,
          child: const Text('导入'),
        ),
      ],
    );
  }

  Widget _buildCoverArea(ThemeData theme, ColorScheme colorScheme) {
    final cover = _cover;
    switch (_choice) {
      case CoverChoice.auto:
        return Text(
          '导入时会用 PDF 第一页生成封面。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        );
      case CoverChoice.none:
        return Text(
          '不设置封面，书架里显示用书名生成的纯色封面。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        );
      case CoverChoice.image:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (cover != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.memory(
                  cover,
                  width: 96,
                  height: 128,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox(
                    width: 96,
                    height: 128,
                    child: Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _preparing ? null : _pickCover,
              icon: _preparing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.image_outlined),
              label: Text(cover == null ? '选择图片' : '更换图片'),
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
        );
    }
  }
}

/// 导入过程中的进度对话框。由调用方在导入结束后关闭。
class ImportProgressDialog extends StatelessWidget {
  const ImportProgressDialog({
    super.key,
    required this.title,
    required this.progress,
  });

  final String title;
  final ValueListenable<ImportProgress> progress;

  String _label(ImportProgress value) {
    switch (value.stage) {
      case ImportStage.reading:
        return '正在读取文件…';
      case ImportStage.checking:
        return '正在检查文件、生成封面…';
      case ImportStage.saving:
        return '正在保存到书架…';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: ValueListenableBuilder<ImportProgress>(
          valueListenable: progress,
          builder: (context, value, _) {
            final fraction = value.stage == ImportStage.reading
                ? value.fraction
                : null;
            final percent = fraction == null
                ? null
                : '${(fraction * 100).round()}%';
            return SizedBox(
              width: 280,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '正在导入《$title》',
                    style: theme.textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: fraction),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _label(value),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (percent != null)
                        Text(percent, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 批量导入时显示当前文件和总进度。
class ImportQueueDialog extends StatelessWidget {
  const ImportQueueDialog({
    super.key,
    required this.title,
    required this.progress,
    required this.completed,
    required this.total,
  });

  /// 当前正在导入的文件名或书名。
  final ValueListenable<String> title;

  final ValueListenable<ImportProgress> progress;

  /// 已完成的数量。
  final ValueListenable<int> completed;

  /// 本次选择的总数量。
  final ValueListenable<int> total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<String>(
                valueListenable: title,
                builder: (context, value, _) =>
                    Text('正在导入', style: theme.textTheme.titleMedium),
              ),
              const SizedBox(height: 4),
              ValueListenableBuilder<String>(
                valueListenable: title,
                builder: (context, value, _) => Text(
                  value,
                  style: theme.textTheme.bodyMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 16),
              ValueListenableBuilder<ImportProgress>(
                valueListenable: progress,
                builder: (context, value, _) {
                  final fraction = value.stage == ImportStage.reading
                      ? value.fraction
                      : null;
                  final label = switch (value.stage) {
                    ImportStage.reading => '正在读取文件…',
                    ImportStage.checking => '正在检查文件、生成封面…',
                    ImportStage.saving => '正在保存到书架…',
                  };
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(value: fraction),
                      const SizedBox(height: 10),
                      Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),
              ValueListenableBuilder<int>(
                valueListenable: completed,
                builder: (context, done, _) => ValueListenableBuilder<int>(
                  valueListenable: total,
                  builder: (context, all, _) => Text(
                    '已完成 $done / $all',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
