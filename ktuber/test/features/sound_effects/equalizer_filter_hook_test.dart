import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/sound_effects/providers/equalizer_provider.dart';

void main() {
  test('builds the five-band libmpv equalizer filter', () {
    expect(
      KtuberPlayerService.buildEqualizerFilter([1, -2, 3.5, 4, 0]),
      'lavfi=[equalizer=f=60:g=1.0:w=1:t=q,'
      'equalizer=f=230:g=-2.0:w=1:t=q,'
      'equalizer=f=910:g=3.5:w=1:t=q,'
      'equalizer=f=3600:g=4.0:w=1:t=q,'
      'equalizer=f=14000:g=0.0:w=1:t=q]',
    );
  });

  test('syncs gains, presets, and enabled changes to the player service', () async {
    final service = _RecordingPlayerService();
    final container = ProviderContainer(overrides: [
      ktuberPlayerServiceProvider.overrideWithValue(service),
    ]);
    addTearDown(container.dispose);

    final notifier = container.read(equalizerProvider.notifier);
    notifier.setGain(2, 5);
    notifier.setPreset('Pop');
    notifier.toggleEnabled(false);

    expect(service.updates.map((update) => update.$2), [true, true, false]);
    expect(service.updates[0].$1, [0.0, 0.0, 5.0, 0.0, 0.0]);
    expect(service.updates[1].$1, [-1.0, 1.0, 3.0, 2.0, -1.0]);
    expect(service.updates[2].$1, [-1.0, 1.0, 3.0, 2.0, -1.0]);
  });
}

class _RecordingPlayerService extends KtuberPlayerService {
  final updates = <(List<double>, bool)>[];

  @override
  Future<void> setEqualizer(List<double> gains, bool isEnabled) async {
    updates.add((List.of(gains), isEnabled));
  }
}
