import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'features/player/presentation/persistent_shell.dart';
import 'features/feed/presentation/feed_screen.dart';
import 'features/shorts/presentation/shorts_screen.dart';
import 'features/search/presentation/search_screen.dart';
import 'features/library/presentation/library_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    MediaKit.ensureInitialized();
  } catch (_) {}

  runApp(
    const ProviderScope(
      child: KTuberApp(),
    ),
  );
}

class KTuberApp extends StatelessWidget {
  const KTuberApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KTuber',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F0F0F),
        colorScheme: const ColorScheme.dark(
          primary: Colors.red,
          secondary: Colors.redAccent,
          surface: Color(0xFF212121),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0F0F0F),
          elevation: 0,
        ),
      ),
      home: const PersistentShell(
        tabs: [
          FeedScreen(),
          ShortsScreen(),
          SearchScreen(),
          LibraryScreen(),
        ],
      ),
    );
  }
}
