import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/sound_effects/providers/equalizer_provider.dart';

import '../../core/player/player_service_test.dart' show FakeKtuberPlayerBackend;

class _CountingStore extends SettingsStore {
  int writes = 0;

  @override
  Future<Map<String, Object?>> save(Map<String, Object?> changes) {
    writes++;
    return super.save(changes);
  }
}

void main() {
  testWidgets('slider previews immediately but only persists the final gains', (
    t,
  ) async {
    final store = _CountingStore();
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    await service.initialize();
    final eq = EqualizerNotifier(store, service);
    await eq.ready;
    eq.toggleEnabled(true);
    store.writes = 0;
    backend.calls.clear();
    for (var i = 1; i <= 50; i++) {
      eq.setGain(0, i / 5);
      expect(backend.calls.last.args['gainsDb'][0], i / 5);
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(store.writes, 0);
    await t.pump(const Duration(milliseconds: 250));
    expect(store.writes, 1);
    expect((await store.load())['eqBands'], [10, 0, 0, 0, 0]);
    eq.setGain(0, 4);
    eq.setPreset('Rock');
    await t.pump(const Duration(milliseconds: 300));
    expect(store.writes, 2);
    expect((await store.load())['eqBands'], EqualizerNotifier.presets['Rock']);
    eq.setBassBoost(.62);
    eq.dispose();
    expect(store.writes, 3);
    expect((await store.load())['bassBoostStrength'], 620);
  });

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
