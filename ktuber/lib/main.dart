import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme/yt_theme.dart';
import 'features/auth/providers/auth_provider.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/sound_effects/providers/equalizer_provider.dart';
import 'features/player/presentation/persistent_shell.dart';
import 'features/feed/presentation/feed_screen.dart';
import 'features/shorts/presentation/shorts_screen.dart';
import 'features/library/presentation/library_screen.dart';
import 'features/subscriptions/presentation/subscriptions_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(const ProviderScope(child: KTuberApp()));
}

class KTuberApp extends ConsumerWidget {
  const KTuberApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(equalizerProvider.notifier);
    final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
    return MaterialApp(
      title: 'KTuber',
      debugShowCheckedModeBanner: false,
      theme: YtTheme.light,
      darkTheme: YtTheme.dark,
      themeMode: mode,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.of(context).appBarTheme.systemOverlayStyle!,
        child: child!,
      ),
      home: ref.watch(authProvider.select((a) => a.isRestoring))
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : const PersistentShell(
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
