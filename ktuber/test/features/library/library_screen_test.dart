import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/sound_effects/presentation/equalizer_screen.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';

void main() {
  testWidgets('LibraryScreen renders history, settings, equalizer, and trending links', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: LibraryScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Lịch sử xem'), findsOneWidget);
    expect(find.text('Cài đặt KTuber'), findsOneWidget);
    expect(find.text('Bộ Cân Bằng Âm Thanh (EQ)'), findsOneWidget);
    expect(find.text('Thịnh hành & BXH Âm nhạc'), findsOneWidget);

    // Tap Cài đặt KTuber
    await tester.tap(find.text('Cài đặt KTuber'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });
}
