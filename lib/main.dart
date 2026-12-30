import 'package:material_ui/material_ui.dart';

import 'data/library_store.dart';
import 'models/reader_prefs.dart';
import 'screens/library_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = LibraryStore();
  await store.load();
  runApp(BookleafApp(store: store));
}

class BookleafApp extends StatefulWidget {
  const BookleafApp({super.key, required this.store});

  final LibraryStore store;

  @override
  State<BookleafApp> createState() => _BookleafAppState();
}

class _BookleafAppState extends State<BookleafApp> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChanged);
  }

  @override
  void didUpdateWidget(covariant BookleafApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  ThemeMode get _themeMode {
    switch (widget.store.prefs.themeMode) {
      case AppThemeMode.system:
        return ThemeMode.system;
      case AppThemeMode.light:
        return ThemeMode.light;
      case AppThemeMode.dark:
        return ThemeMode.dark;
    }
  }

  @override
  Widget build(BuildContext context) {
    final seed = widget.store.prefs.seedColor;
    return MaterialApp(
      title: '书页',
      debugShowCheckedModeBanner: false,
      theme: BookleafTheme.light(seed: seed),
      darkTheme: BookleafTheme.dark(seed: seed),
      themeMode: _themeMode,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      home: LibraryScreen(store: widget.store),
    );
  }
}
