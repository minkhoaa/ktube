import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/main.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets(
    'KTuberApp initializes and displays PersistentShell root with 4 tabs and top Search button',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedProvider.overrideWith(
              (ref) => FeedNotifier(
                ({continuation}) async => const HomePage(items: []),
              ),
            ),
          ],
          child: const KTuberApp(),
        ),
      );
      await tester.pump();
      expect(find.byType(KTuberApp), findsOneWidget);
      expect(find.byType(PersistentShell), findsOneWidget);

      final bottomNav = tester.widget<BottomNavigationBar>(
        find.byType(BottomNavigationBar),
      );
      expect(bottomNav.items, hasLength(4));
      expect(find.text('Kênh đăng ký'), findsOneWidget);
      expect(find.text('Trang chủ'), findsOneWidget);
      expect(find.text('Shorts'), findsOneWidget);
      expect(find.text('Thư viện'), findsOneWidget);
      expect(find.text('Tìm kiếm'), findsNothing);
      expect(find.byIcon(KtuberIcons.search), findsOneWidget);
    },
  );

  testWidgets('dark shell keeps label geometry and icon state across tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedProvider.overrideWith(
            (ref) => FeedNotifier(
              ({continuation}) async => const HomePage(items: []),
            ),
          ),
        ],
        child: const KTuberApp(),
      ),
    );
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.system);
    final theme = app.darkTheme!;
    expect(theme.scaffoldBackgroundColor, KtuberPalette.dark.canvas);
    expect(theme.colorScheme.primary, KtuberPalette.dark.actionBg);
    expect(
      theme.bottomSheetTheme.modalBackgroundColor,
      KtuberPalette.dark.sheet,
    );
    expect(theme.splashFactory, InkRipple.splashFactory);
    await tester.pumpWidget(const SizedBox());
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: theme,
          home: const PersistentShell(
            tabs: [SizedBox(), SizedBox(), SizedBox(), SizedBox()],
          ),
        ),
      ),
    );
    final nav = find.byType(BottomNavigationBar);
    expect(tester.getSize(nav), const Size(320, 56));
    final label = find.text('Trang chủ');
    final rect = tester.getRect(label);
    final widget = tester.widget<BottomNavigationBar>(nav);
    expect(widget.selectedFontSize, 10.5);
    expect(widget.unselectedFontSize, 10.5);
    expect(find.byIcon(KtuberIcons.homeActive), findsOneWidget);
    expect(find.byIcon(KtuberIcons.shorts), findsOneWidget);
    expect(find.byIcon(KtuberIcons.subscriptions), findsOneWidget);
    expect(find.byIcon(KtuberIcons.library), findsOneWidget);
    await tester.tap(find.text('Shorts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getRect(label), rect);
    await tester.pumpAndSettle();
    expect(tester.getRect(label), rect);
    expect(find.byIcon(KtuberIcons.home), findsOneWidget);
    expect(find.byIcon(KtuberIcons.shortsActive), findsOneWidget);
  });
}
