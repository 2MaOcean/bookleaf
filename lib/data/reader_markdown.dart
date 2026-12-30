import 'package:flutter/gestures.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// 把 Markdown 文本解析成顶层节点。
List<md.Node> parseMarkdown(String source) {
  return md.Document(extensionSet: md.ExtensionSet.gitHubFlavored)
      .parse(source);
}

/// 把顶层节点按大致字符数分页，只在块边界处分页，不拆散段落和代码块。
List<List<md.Node>> paginateMarkdownNodes(
  List<md.Node> nodes, {
  int targetChars = 1200,
}) {
  final pages = <List<md.Node>>[];
  var current = <md.Node>[];
  var length = 0;
  for (final node in nodes) {
    final size = node.textContent.length + 1;
    if (current.isNotEmpty && length + size > targetChars) {
      pages.add(current);
      current = <md.Node>[];
      length = 0;
    }
    current.add(node);
    length += size;
  }
  if (current.isNotEmpty) pages.add(current);
  if (pages.isEmpty) pages.add(const []);
  return pages;
}

/// 把 Markdown 节点渲染成 Flutter 组件。
List<Widget> buildMarkdownWidgets(
  BuildContext context,
  List<md.Node> nodes, {
  double textScale = 1,
  double? lineHeight,
  String? fontFamily,
  Color? foreground,
  Color? muted,
}) {
  final theme = Theme.of(context);
  final colorScheme = theme.colorScheme;
  final base = (theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 16))
      .copyWith(
        height: lineHeight ?? 1.7,
        fontSize: 17 * textScale,
        fontFamily: fontFamily,
        color: foreground,
      );
  final effective = colorScheme.copyWith(
    onSurface: foreground ?? colorScheme.onSurface,
    onSurfaceVariant: muted ?? colorScheme.onSurfaceVariant,
  );
  return [for (final node in nodes) ..._block(context, node, base, effective)];
}

List<Widget> _block(
  BuildContext context,
  md.Node node,
  TextStyle base,
  ColorScheme colorScheme,
) {
  if (node is! md.Element) {
    final text = node.textContent.trim();
    if (text.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text, style: base),
      ),
    ];
  }
  final tag = node.tag;
  final children = node.children ?? const <md.Node>[];
  switch (tag) {
    case 'h1':
    case 'h2':
    case 'h3':
    case 'h4':
    case 'h5':
    case 'h6':
      final level = int.tryParse(tag.substring(1)) ?? 1;
      final size = switch (level) {
        1 => 26.0,
        2 => 23.0,
        3 => 20.0,
        4 => 18.0,
        _ => 16.5,
      };
      return [
        Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 16 : 10, bottom: 8),
          child: Text.rich(
            _inlineSpan(
              context,
              children,
              base.copyWith(
                fontSize: size * ((base.fontSize ?? 17) / 17),
                fontWeight: FontWeight.w700,
                height: 1.35,
              ),
              colorScheme,
            ),
          ),
        ),
      ];
    case 'p':
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text.rich(_inlineSpan(context, children, base, colorScheme)),
        ),
      ];
    case 'pre':
      final code = children
          .map((child) => child.textContent)
          .join()
          .trimRight();
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                code,
                style: base.copyWith(
                  fontFamily: 'monospace',
                  fontSize: (base.fontSize ?? 17) * 0.82,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ),
      ];
    case 'blockquote':
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: colorScheme.primary.withValues(alpha: 0.45),
                  width: 3,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final child in children)
                  ..._block(
                    context,
                    child,
                    base.copyWith(color: colorScheme.onSurfaceVariant),
                    colorScheme,
                  ),
              ],
            ),
          ),
        ),
      ];
    case 'ul':
    case 'ol':
      final ordered = tag == 'ol';
      var index = int.tryParse(node.attributes['start'] ?? '1') ?? 1;
      final items = <Widget>[];
      for (final child in children) {
        if (child is! md.Element || child.tag != 'li') continue;
        final itemChildren = child.children ?? const <md.Node>[];
        final marker = ordered ? '${index++}.' : '•';
        final hasCheckbox = itemChildren.any(
          (item) => item is md.Element && item.tag == 'input',
        );
        final checkboxes = itemChildren.where(
          (item) => item is md.Element && item.tag == 'input',
        );
        final rest = itemChildren
            .where((item) => item is! md.Element || item.tag != 'input')
            .toList();
        final prefix = hasCheckbox
            ? ((checkboxes.first as md.Element).attributes['checked'] != null
                  ? '☑'
                  : '☐')
            : marker;
        items.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6, left: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: ordered ? 26 : 18,
                  child: Text(prefix, style: base),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (rest.isEmpty)
                        Text(prefix, style: base)
                      else
                        ..._inlineFlow(context, rest, base, colorScheme),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: items,
          ),
        ),
      ];
    case 'table':
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _table(node, base, colorScheme),
          ),
        ),
      ];
    case 'hr':
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(color: colorScheme.outlineVariant),
        ),
      ];
    case 'img':
      final alt = node.attributes['alt'] ?? '';
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            alt.isEmpty ? '图片' : '图片：$alt',
            style: base.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      ];
    default:
      return _inlineFlow(context, children, base, colorScheme);
  }
}

/// 把一组行内节点显示为可换行的文本。
List<Widget> _inlineFlow(
  BuildContext context,
  List<md.Node> nodes,
  TextStyle base,
  ColorScheme colorScheme,
) {
  if (nodes.isEmpty) return const [];
  final hasBlock = nodes.any(
    (node) =>
        node is md.Element &&
        const {
          'p',
          'h1',
          'h2',
          'h3',
          'h4',
          'h5',
          'h6',
          'ul',
          'ol',
          'blockquote',
          'pre',
          'table',
          'hr',
        }.contains(node.tag),
  );
  if (!hasBlock) {
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text.rich(_inlineSpan(context, nodes, base, colorScheme)),
      ),
    ];
  }
  return [
    for (final node in nodes) ..._block(context, node, base, colorScheme),
  ];
}

Widget _table(md.Element table, TextStyle base, ColorScheme colorScheme) {
  final rows = <Widget>[];
  for (final section in table.children ?? const <md.Node>[]) {
    if (section is! md.Element) continue;
    for (final row in section.children ?? const <md.Node>[]) {
      if (row is! md.Element || row.tag != 'tr') continue;
      final header = section.tag == 'thead';
      final cells = <Widget>[];
      for (final cell in row.children ?? const <md.Node>[]) {
        if (cell is! md.Element) continue;
        cells.add(
          Container(
            constraints: const BoxConstraints(minWidth: 72, maxWidth: 280),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outlineVariant,
                  width: 0.6,
                ),
              ),
            ),
            child: Text.rich(
              _inlineSpan(
                null,
                cell.children ?? const <md.Node>[],
                base.copyWith(
                  fontSize: (base.fontSize ?? 17) * 0.85,
                  fontWeight: header ? FontWeight.w600 : FontWeight.normal,
                  height: 1.4,
                ),
                colorScheme,
              ),
            ),
          ),
        );
      }
      if (cells.isEmpty) continue;
      rows.add(Row(mainAxisSize: MainAxisSize.min, children: cells));
    }
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: rows,
  );
}

InlineSpan _inlineSpan(
  BuildContext? context,
  List<md.Node> nodes,
  TextStyle base,
  ColorScheme colorScheme,
) {
  return TextSpan(
    style: base,
    children: [for (final node in nodes) _inline(node, base, colorScheme)],
  );
}

InlineSpan _inline(md.Node node, TextStyle base, ColorScheme colorScheme) {
  if (node is md.Text) return TextSpan(text: node.text);
  if (node is md.UnparsedContent) return TextSpan(text: node.textContent);
  if (node is! md.Element) return TextSpan(text: node.textContent);
  final children = node.children ?? const <md.Node>[];
  switch (node.tag) {
    case 'strong':
      return TextSpan(
        style: const TextStyle(fontWeight: FontWeight.w700),
        children: [
          for (final child in children) _inline(child, base, colorScheme),
        ],
      );
    case 'em':
      return TextSpan(
        style: const TextStyle(fontStyle: FontStyle.italic),
        children: [
          for (final child in children) _inline(child, base, colorScheme),
        ],
      );
    case 'del':
      return TextSpan(
        style: const TextStyle(decoration: TextDecoration.lineThrough),
        children: [
          for (final child in children) _inline(child, base, colorScheme),
        ],
      );
    case 'code':
      return TextSpan(
        text: node.textContent,
        style: base.copyWith(
          fontFamily: 'monospace',
          fontSize: (base.fontSize ?? 17) * 0.86,
          backgroundColor: colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.7,
          ),
        ),
      );
    case 'a':
      final href = node.attributes['href'] ?? '';
      return TextSpan(
        text: node.textContent,
        style: TextStyle(
          color: colorScheme.primary,
          decoration: TextDecoration.underline,
          decorationColor: colorScheme.primary.withValues(alpha: 0.5),
        ),
        recognizer: href.isEmpty
            ? null
            : (TapGestureRecognizer()..onTap = () => _openLink(href)),
      );
    case 'img':
      final alt = node.attributes['alt'] ?? '';
      return TextSpan(text: alt.isEmpty ? '〔图片〕' : '〔图片：$alt〕');
    case 'br':
      return const TextSpan(text: '\n');
    case 'input':
      return TextSpan(text: node.attributes['checked'] != null ? '☑ ' : '☐ ');
    default:
      return TextSpan(
        children: [
          for (final child in children) _inline(child, base, colorScheme),
        ],
      );
  }
}

Future<void> _openLink(String href) async {
  final uri = Uri.tryParse(href);
  if (uri == null) return;
  if (uri.scheme != 'http' && uri.scheme != 'https' && uri.scheme != 'mailto') {
    return;
  }
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // 打不开链接不影响阅读。
  }
}
