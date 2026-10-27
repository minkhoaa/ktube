import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

void main() {
  testWidgets('theme dialog updates the selected theme mode', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );

    await tester.tap(find.text('Chế độ giao diện'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Theo hệ thống'));
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).themeMode, ThemeMode.system);
  });

  testWidgets('seek duration dialog updates the selected duration', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );

    await tester.tap(find.text('Tua khi chạm đúp'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 giây'));
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).doubleTapSeekSeconds, 15);
  });
}
