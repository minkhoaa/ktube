import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

void main() {
  for (final (setting, current, alternate) in [
    ('Chế độ giao diện', 'Tối (Chuẩn YouTube)', 'Sáng'),
    ('Tua khi chạm đúp', '10 giây', '15 giây'),
    ('Mạng Wi-Fi', 'Auto', '1080p'),
    ('Mạng di động (4G/5G)', '480p', '720p'),
  ]) {
    testWidgets('$setting announces the current choice and updates it', (
      tester,
    ) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: SettingsScreen())),
      );
      Future<void> open() async {
        await tester.ensureVisible(find.text(setting));
        await tester.pumpAndSettle();
        await tester.tap(find.text(setting));
        await tester.pumpAndSettle();
      }

      Finder choice(String label) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(label),
      );

      await open();
      expect(
        tester.getSemantics(choice(current)),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(choice(alternate)),
        isSemantics(isSelected: false),
      );
      await tester.tap(choice(alternate));
      await tester.pumpAndSettle();
      await open();
      expect(
        tester.getSemantics(choice(alternate)),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(choice(current)),
        isSemantics(isSelected: false),
      );
    });
  }

  testWidgets('selected quality fits a narrow dialog at large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(240, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (_, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 1.6,
            maxScaleFactor: 1.6,
            child: child!,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Mạng Wi-Fi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mạng Wi-Fi'));
    await tester.pumpAndSettle();
    final selected = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('Auto'),
    );
    final text = tester.renderObject<RenderParagraph>(selected);
    expect(
      text.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 4),
      ),
      hasLength(1),
    );
  });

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

  testWidgets('seek duration dialog updates the selected duration', (
    tester,
  ) async {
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
