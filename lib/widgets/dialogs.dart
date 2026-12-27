import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library_store.dart';
import '../models/book.dart';

/// 一个简单的文字输入对话框。返回去掉首尾空白（或原文，取决于 [trim]）的文本；
/// 取消返回 null。
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  required String label,
  String initialText = '',
  String hintText = '',
  String helperText = '',
  String confirmLabel = '确定',
  bool allowEmpty = false,
  bool obscure = false,
  bool trim = true,
  TextInputType? keyboardType,
  List<TextInputFormatter>? inputFormatters,
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => _TextInputDialog(
      title: title,
      label: label,
      initialText: initialText,
      hintText: hintText,
      helperText: helperText,
      confirmLabel: confirmLabel,
      allowEmpty: allowEmpty,
      obscure: obscure,
      trim: trim,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
    ),
  );
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.label,
    required this.initialText,
    required this.hintText,
    required this.helperText,
    required this.confirmLabel,
    required this.allowEmpty,
    required this.obscure,
    required this.trim,
    this.keyboardType,
    this.inputFormatters,
  });

  final String title;
  final String label;
  final String initialText;
  final String hintText;
  final String helperText;
  final String confirmLabel;
  final bool allowEmpty;
  final bool obscure;
  final bool trim;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = widget.trim ? _controller.text.trim() : _controller.text;
    if (!widget.allowEmpty && value.isEmpty) {
      setState(() => _error = '请输入内容');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: widget.obscure,
        keyboardType: widget.keyboardType,
        inputFormatters: widget.inputFormatters,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hintText.isEmpty ? null : widget.hintText,
          helperText: widget.helperText.isEmpty ? null : widget.helperText,
          helperMaxLines: 3,
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// 一个确认对话框；取消或点外部关闭时返回 false。
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final colorScheme = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: colorScheme.error,
                    foregroundColor: colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// 设置页码起点：让物理第 [physicalPage] 页显示为用户输入的页码。
Future<void> showPageOffsetDialog(
  BuildContext context, {
  required LibraryStore store,
  required Book book,
  required int physicalPage,
}) async {
  final page = physicalPage < 1 ? 1 : physicalPage;
  final label = await showDialog<int>(
    context: context,
    builder: (dialogContext) =>
        _PageOffsetDialog(book: book, physicalPage: page),
  );
  if (label == null) return;
  store.setPageOffset(book.id, label - page);
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text('第 $page 页现在显示为第 $label 页'),
      duration: const Duration(seconds: 2),
    ),
  );
}

class _PageOffsetDialog extends StatefulWidget {
  const _PageOffsetDialog({required this.book, required this.physicalPage});

  final Book book;
  final int physicalPage;

  @override
  State<_PageOffsetDialog> createState() => _PageOffsetDialogState();
}

class _PageOffsetDialogState extends State<_PageOffsetDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.book.labelOf(widget.physicalPage)}',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null) {
      setState(() => _error = '请输入整数，例如 1、12 或 -2');
      return;
    }
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('设置页码起点'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '物理第 ${widget.physicalPage} 页现在显示为第 ${widget.book.labelOf(widget.physicalPage)} 页。',
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 6),
          Text(
            '在这里填上它应该显示的页码，全书会按新的起点重新标注。',
            style: textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(signed: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^-?\d*')),
            ],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: '这一页显示的页码',
              helperText: '可以是 0 或负数，用于前言、封面等不编号的页面。',
              helperMaxLines: 2,
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(widget.physicalPage),
          child: const Text('恢复标准页码'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}
