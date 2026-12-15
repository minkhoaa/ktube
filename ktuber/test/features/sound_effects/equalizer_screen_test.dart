import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/sound_effects/presentation/equalizer_screen.dart';

class _Player extends KtuberPlayerService {
  List<double>? gains;
  final effects = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get effectStatus => effects.stream;

  @override
  Future<void> setEqualizer(List<double> gainsDb, {int bassBoostStrength = 0, int virtualizerStrength = 0}) async => gains = gainsDb;

  @override
  Future<void> dispose() => effects.close();
}

void main() {
  testWidgets('each frequency is one labeled, adjustable dB control', (
    tester,
  ) async {
    final player = _Player();
    addTearDown(player.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [ktuberPlayerServiceProvider.overrideWithValue(player)],
        child: const MaterialApp(home: EqualizerScreen()),
      ),
    );

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widgetList<Slider>(find.byType(Slider)).where((s) => s.onChanged != null), hasLength(7));

    for (final label in ['60Hz', '230Hz', '910Hz', '3.6kHz', '14kHz']) {
      final band = find.semantics.byLabel(label);
      expect(band, findsOne);
      expect(
        band.evaluate().single,
        isSemantics(
          isSlider: true,
          value: '0.0 dB',
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
    }

    player.effects.add({
      'applied': false,
      'bassBoostSupported': false,
      'virtualizerSupported': true,
      'error': 'Bass Boost',
    });
    await tester.pumpAndSettle();
    expect(find.text('Thiết bị không hỗ trợ hiệu ứng này'), findsOneWidget);
    expect(tester.widgetList<Slider>(find.byType(Slider)).where((s) => s.onChanged != null), hasLength(6));

    final mid = find.semantics.byLabel('910Hz');
    tester.semantics.increase(mid);
    await tester.pumpAndSettle();
    expect(player.gains, [0, 0, 1, 0, 0]);
    expect(mid.evaluate().single, isSemantics(value: '1.0 dB'));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(player.gains, [0, 0, 0, 0, 0]);
    expect(
      mid.evaluate().single,
      isSemantics(
        isEnabled: false,
        hasIncreaseAction: false,
        hasDecreaseAction: false,
      ),
    );
  });

  testWidgets(
    'EqualizerScreen renders 5 EQ bands, preset selector, and bass boost knob',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: EqualizerScreen())),
        ),
      );

      expect(find.text('Bộ Cân Bằng Âm Thanh (EQ)'), findsOneWidget);
      expect(find.text('60Hz'), findsOneWidget);
      expect(find.text('230Hz'), findsOneWidget);
      expect(find.text('910Hz'), findsOneWidget);
      expect(find.text('3.6kHz'), findsOneWidget);
      expect(find.text('14kHz'), findsOneWidget);
      expect(find.text('Tăng âm trầm (Bass Boost)'), findsOneWidget);
    },
  );
}
