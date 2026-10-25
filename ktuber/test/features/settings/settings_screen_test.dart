import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';

void main() {
  testWidgets('SettingsScreen renders appearance, playback, and storage sections', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SettingsScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Cài đặt'), findsOneWidget);
    expect(find.text('Giao diện & Chủ đề'), findsOneWidget);
    expect(find.text('Chất lượng phát mặc định'), findsOneWidget);
    expect(find.text('Ưu tiên lồng tiếng Tiếng Việt'), findsOneWidget);
    expect(find.text('Xóa bộ nhớ đệm (Cache)'), findsOneWidget);
  });
}
