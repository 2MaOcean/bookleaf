import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/library_store.dart';
import '../models/book.dart';

/// 书本封面：有自定义（或从 PDF 第一页生成）的图片时显示图片，
/// 否则用书名首字生成一张纯色封面。
class BookCover extends StatefulWidget {
  const BookCover({super.key, required this.store, required this.book});

  final LibraryStore store;
  final Book book;

  @override
  State<BookCover> createState() => _BookCoverState();
}

class _BookCoverState extends State<BookCover> {
  Uint8List? _bytes;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant BookCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book.id != widget.book.id ||
        oldWidget.book.coverUpdatedAt != widget.book.coverUpdatedAt ||
        oldWidget.store != widget.store) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final book = widget.book;
    if (book.coverUpdatedAt == null) {
      if (mounted) {
        setState(() => _bytes = null);
      } else {
        _bytes = null;
      }
      return;
    }
    Uint8List? bytes;
    try {
      bytes = await widget.store.coverOf(book.id);
    } catch (_) {
      bytes = null;
    }
    if (!mounted || generation != _generation) return;
    setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final palette = _paletteFor(widget.book.id, colorScheme.brightness);
    final bytes = _bytes;
    final initial = widget.book.title.characters.isEmpty
        ? '书'
        : widget.book.title.characters.first;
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
          if (bytes != null && bytes.isNotEmpty)
            Image.memory(
              bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            )
          else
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
