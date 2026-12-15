import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/sound_effects/providers/equalizer_provider.dart';

import '../../core/player/player_service_test.dart' show FakeKtuberPlayerBackend;

void main() {
  test('persists EQ and sends gains and strengths to both Media3 slots', () async {
    final store = SettingsStore();
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    ProviderContainer open() => ProviderContainer(overrides: [
      settingsStoreProvider.overrideWithValue(store),
      ktuberPlayerServiceProvider.overrideWithValue(service),
    ]);
    final container = open();
    final eq = container.read(equalizerProvider.notifier);
    await eq.ready;
    await service.initialize();
    await service.initializeShortsSlot();
    eq.toggleEnabled(true);
    eq.setGain(2, 5);
    expect(backend.calls.last.args['gainsDb'], [0, 0, 5, 0, 0]);
    eq.setPreset('Pop');
    eq.setBassBoost(.42);
    eq.setVirtualizer(.75);
    eq.toggleEnabled(false);
    expect(backend.calls.last.args['gainsDb'], [0, 0, 0, 0, 0]);
    expect(backend.calls.last.args['bassBoostStrength'], 0);
    expect(backend.calls.last.args['virtualizerStrength'], 0);
    eq.toggleEnabled(true);
    await store.load();
    container.dispose();

    final restored = open();
    addTearDown(restored.dispose);
    backend.calls.clear();
    await restored.read(equalizerProvider.notifier).ready;
    final state = restored.read(equalizerProvider);
    expect(state.isEnabled, isTrue);
    expect(state.preset, 'Pop');
    expect(state.bassBoost, .42);
    expect(state.virtualizer, .75);
    expect(backend.calls.map((c) => c.args['slot']), ['main', 'shorts']);
    for (final call in backend.calls) {
      expect(call.args['gainsDb'], [-1, 1, 3, 2, -1]);
      expect(call.args['bassBoostStrength'], 420);
      expect(call.args['virtualizerStrength'], 750);
    }
  });
}
