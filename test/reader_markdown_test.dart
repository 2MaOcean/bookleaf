import 'dart:typed_data';

import 'package:bookleaf/data/reader_markdown.dart';
import 'package:bookleaf/data/text_decoder.dart';
import 'package:bookleaf/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

void main() {
  test('解析 GFM：标题、列表、表格、代码和删除线', () {
    final nodes = parseMarkdown('''
# 标题

- [x] 已办
- [ ] 待办

| 名 | 值 |
| --- | --- |
| 甲 | 1 |

~~旧~~ **新**
''');
    final tags = nodes.whereType<md.Element>().map((node) => node.tag).toList();
    expect(tags, containsAll(['h1', 'ul', 'table', 'p']));
    expect(nodes.map((node) => node.textContent).join(), contains('待办'));
  });

  test('按块分页，不拆散节点', () {
    final nodes = List.generate(
      10,
      (index) => md.Element.text('p', '第 $index 段' * 20),
    );
    final pages = paginateMarkdownNodes(nodes, targetChars: 100);
    expect(pages.length, greaterThan(1));
    expect(pages.expand((page) => page).length, 10);
    expect(pages.every((page) => page.isNotEmpty), isTrue);
  });

  test('空文档仍返回一页', () {
    expect(paginateMarkdownNodes(const [], targetChars: 100).length, 1);
  });

  testWidgets('Markdown 节点可渲染成组件', (tester) async {
    final nodes = parseMarkdown('''
# 标题

正文里有 **加粗**、*斜体*、`代码` 和 [链接](https://example.com)，还有 ~~删除~~。

1. 第一
2. 第二

```dart
final x = 1;
```

> 引用

![图片](https://example.com/a.png)
''');
    await tester.pumpWidget(
      MaterialApp(
        theme: BookleafTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: buildMarkdownWidgets(context, nodes),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('标题'), findsOneWidget);
    expect(find.textContaining('加粗'), findsOneWidget);
    expect(find.text('final x = 1;'), findsOneWidget);
    expect(find.textContaining('引用'), findsOneWidget);
    expect(find.textContaining('图片'), findsOneWidget);
  });

  testWidgets('表格和任务列表可以渲染', (tester) async {
    final nodes = parseMarkdown('''
- [x] 已完成

| 名称 | 数量 |
| --- | --- |
| 书页 | 3 |
''');
    await tester.pumpWidget(
      MaterialApp(
        theme: BookleafTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: buildMarkdownWidgets(context, nodes),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已完成'), findsWidgets);
    expect(find.text('名称'), findsOneWidget);
    expect(find.text('书页'), findsOneWidget);
  });

  test('文本编码与 Markdown 入口一致', () {
    expect(decodeText(Uint8List.fromList([0x23, 0x20, 0x41])), '# A');
  });
}
