import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';

void main() {
  testWidgets(
    'each tab retains its own stack and Back only pops the active one',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: PersistentShell(
              tabs: [
                for (var i = 0; i < 3; i++)
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Text('page $i'),
                        ),
                      ),
                      child: Text('open $i'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('open 2', skipOffstage: false), findsNothing);
      await tester.tap(find.text('open 0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thư viện'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open 2'));
      await tester.pumpAndSettle();
      expect(find.text('page 2'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('open 2'), findsOneWidget);
      await tester.tap(find.text('Trang chủ'));
      await tester.pumpAndSettle();
      expect(find.text('page 0'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('open 0'), findsOneWidget);
    },
  );
  testWidgets(
    'PersistentShell renders 3 YouTube-style tabs (Trang chủ, Shorts, Thư viện) without bottom Search tab',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: PersistentShell(
              tabs: [
                SizedBox(key: ValueKey('feed')),
                ShortsScreen(),
                SizedBox(key: ValueKey('library')),
              ],
            ),
          ),
        ),
      );

      final bottomNav = tester.widget<BottomNavigationBar>(
        find.byType(BottomNavigationBar),
      );
      expect(bottomNav.items, hasLength(3));
      expect(find.text('Trang chủ'), findsOneWidget);
      expect(find.text('Shorts'), findsOneWidget);
      expect(find.text('Thư viện'), findsOneWidget);
      expect(find.text('Tìm kiếm'), findsNothing);

      // Switch to Shorts tab (index 1)
      await tester.tap(find.text('Shorts'));
      await tester.pump();
      expect(find.byType(ShortsScreen), findsOneWidget);

      // Switch to Library tab (index 2)
      await tester.tap(find.text('Thư viện'));
      await tester.pump();
      expect(find.byKey(const ValueKey('library')), findsOneWidget);
    },
  );
}
