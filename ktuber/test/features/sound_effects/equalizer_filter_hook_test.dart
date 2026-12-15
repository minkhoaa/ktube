import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/sound_effects/providers/equalizer_provider.dart';

void main() {
  test('syncs gains, presets, and enabled changes to Media3 player service', () async {
    final service = _RecordingPlayerService();
    final container = ProviderContainer(
      overrides: [
        ktuberPlayerServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(equalizerProvider.notifier);
    notifier.setGain(2, 5);
    notifier.setPreset('Pop');
    notifier.toggleEnabled(false);
    notifier.toggleEnabled(true);

    expect(service.updates, hasLength(4));
    expect(service.updates[0], [0.0, 0.0, 5.0, 0.0, 0.0]);
    expect(service.updates[1], [-1.0, 1.0, 3.0, 2.0, -1.0]);
    // Disabling equalizer sends flat 0.0 dB gains to Media3
    expect(service.updates[2], [0.0, 0.0, 0.0, 0.0, 0.0]);
    // Re-enabling restores the active preset gains
    expect(service.updates[3], [-1.0, 1.0, 3.0, 2.0, -1.0]);
  });
}

class _RecordingPlayerService extends KtuberPlayerService {
  final updates = <List<double>>[];

  @override
  Future<void> setEqualizer(List<double> gainsDb) async {
    updates.add(List.of(gainsDb));
  }

  @override
  Future<void> dispose() async {}
}
