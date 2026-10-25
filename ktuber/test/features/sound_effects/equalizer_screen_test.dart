import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/sound_effects/presentation/equalizer_screen.dart';

void main() {
  testWidgets('EqualizerScreen renders 5 EQ bands, preset selector, and bass boost knob', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: EqualizerScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Bộ Cân Bằng Âm Thanh (EQ)'), findsOneWidget);
    expect(find.text('60Hz'), findsOneWidget);
    expect(find.text('230Hz'), findsOneWidget);
    expect(find.text('910Hz'), findsOneWidget);
    expect(find.text('3.6kHz'), findsOneWidget);
    expect(find.text('14kHz'), findsOneWidget);
    expect(find.text('Tăng âm trầm (Bass Boost)'), findsOneWidget);
  });
}
