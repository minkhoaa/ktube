import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme/yt_theme.dart';
import 'features/player/presentation/persistent_shell.dart';
import 'features/feed/presentation/feed_screen.dart';
import 'features/shorts/presentation/shorts_screen.dart';
import 'features/library/presentation/library_screen.dart';
import 'features/subscriptions/presentation/subscriptions_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(const ProviderScope(child: KTuberApp()));
}

class KTuberApp extends StatelessWidget {
  const KTuberApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KTuber',
      debugShowCheckedModeBanner: false,
      theme: YtTheme.dark,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: YtTheme.systemBars,
        child: child!,
      ),
      home: const PersistentShell(
        tabs: [
          FeedScreen(),
          ShortsScreen(),
          SubscriptionsScreen(),
          LibraryScreen(),
        ],
      ),
    );
  }
}
