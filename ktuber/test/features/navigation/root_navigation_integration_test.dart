import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';

void main() {
  testWidgets('PersistentShell integrates Shorts tab in bottom navigation', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: PersistentShell(
            tabs: [
              SizedBox(key: ValueKey('feed')),
              ShortsScreen(),
              SizedBox(key: ValueKey('search')),
              SizedBox(key: ValueKey('library')),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Trang chủ'), findsOneWidget);
    expect(find.text('Shorts'), findsOneWidget);
    expect(find.text('Tìm kiếm'), findsOneWidget);
    expect(find.text('Thư viện'), findsOneWidget);

    // Switch to Shorts tab
    await tester.tap(find.text('Shorts'));
    await tester.pump();
    expect(find.byType(ShortsScreen), findsOneWidget);
  });
}
