import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../player/providers/player_provider.dart';

class EqualizerState {
  final bool isEnabled;
  final String preset;
  final List<double> bandGains; // 5 bands in dB (-10.0 to +10.0)
  final double bassBoost; // 0.0 to 1.0
  final double virtualizer; // 0.0 to 1.0

  const EqualizerState({
    this.isEnabled = true,
    this.preset = 'Tùy chỉnh',
    this.bandGains = const [0.0, 0.0, 0.0, 0.0, 0.0],
    this.bassBoost = 0.0,
    this.virtualizer = 0.0,
  });

  EqualizerState copyWith({
    bool? isEnabled,
    String? preset,
    List<double>? bandGains,
    double? bassBoost,
    double? virtualizer,
  }) {
    return EqualizerState(
      isEnabled: isEnabled ?? this.isEnabled,
      preset: preset ?? this.preset,
      bandGains: bandGains ?? this.bandGains,
      bassBoost: bassBoost ?? this.bassBoost,
      virtualizer: virtualizer ?? this.virtualizer,
    );
  }
}

class EqualizerNotifier extends StateNotifier<EqualizerState> {
  final Ref _ref;

  EqualizerNotifier(this._ref) : super(const EqualizerState());

  void _syncWithPlayer() {
    final gainsToApply = state.isEnabled
        ? state.bandGains
        : List<double>.filled(state.bandGains.length, 0.0);
    _ref.read(ktuberPlayerServiceProvider).setEqualizer(gainsToApply);
  }

  static const Map<String, List<double>> presets = {
    'Bình thường': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Pop': [-1.0, 1.0, 3.0, 2.0, -1.0],
    'Rock': [4.0, 2.0, -1.0, 2.0, 4.0],
    'Jazz': [3.0, 1.0, 0.0, 1.0, 3.0],
    'Bass Mạnh': [6.0, 4.0, 1.0, 0.0, 0.0],
    'Cổ điển': [4.0, 2.0, 0.0, 2.0, 4.0],
  };

  void setGain(int bandIndex, double gain) {
    final list = [...state.bandGains];
    list[bandIndex] = gain;
    state = state.copyWith(bandGains: list, preset: 'Tùy chỉnh');
    _syncWithPlayer();
  }

  void setPreset(String presetName) {
    if (presets.containsKey(presetName)) {
      state = state.copyWith(
        preset: presetName,
        bandGains: presets[presetName]!,
      );
      _syncWithPlayer();
    }
  }

  void setBassBoost(double value) {
    state = state.copyWith(bassBoost: value);
  }

  void setVirtualizer(double value) {
    state = state.copyWith(virtualizer: value);
  }

  void toggleEnabled(bool enabled) {
    state = state.copyWith(isEnabled: enabled);
    _syncWithPlayer();
  }
}

final equalizerProvider = StateNotifierProvider<EqualizerNotifier, EqualizerState>((ref) {
  return EqualizerNotifier(ref);
});
