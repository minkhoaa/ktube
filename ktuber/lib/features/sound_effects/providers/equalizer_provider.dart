import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/storage/settings_store.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../player/providers/player_provider.dart';

class EqualizerState {
  final bool isEnabled;
  final String preset;
  final List<double> bandGains; // 5 bands in dB (-10.0 to +10.0)
  final double bassBoost; // 0.0 to 1.0
  final double virtualizer; // 0.0 to 1.0

  final bool bassSupported;
  final bool virtualizerSupported;
  final String? error;

  const EqualizerState({
    this.bassSupported = true,
    this.virtualizerSupported = true,
    this.error,
    this.isEnabled = false,
    this.preset = 'Bình thường',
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
    bool? bassSupported,
    bool? virtualizerSupported,
    String? error,
  }) {
    return EqualizerState(
      isEnabled: isEnabled ?? this.isEnabled,
      preset: preset ?? this.preset,
      bandGains: bandGains ?? this.bandGains,
      bassBoost: bassBoost ?? this.bassBoost,
      virtualizer: virtualizer ?? this.virtualizer,
      bassSupported: bassSupported ?? this.bassSupported,
      virtualizerSupported: virtualizerSupported ?? this.virtualizerSupported,
      error: error,
    );
  }
}

class EqualizerNotifier extends StateNotifier<EqualizerState> {
  final SettingsStore _store;
  final KtuberPlayerService _player;
  late final Future<void> ready;
  late final StreamSubscription<Map<String, dynamic>> _status;

  EqualizerNotifier(this._store, this._player) : super(const EqualizerState()) {
    _status = _player.effectStatus.listen((event) {
      if (!mounted) return;
      state = state.copyWith(
        bassSupported: event['bassBoostSupported'] as bool?,
        virtualizerSupported: event['virtualizerSupported'] as bool?,
        error: event['error'] as String?,
      );
    });
    ready = _restore();
  }

  Future<void> _restore() async {
    final initial = state;
    final values = await _store.load();
    if (!mounted || initial != state) return;
    final preset = values['eqPreset'] as String;
    state = EqualizerState(
      isEnabled: values['eqEnabled'] as bool,
      preset: preset == 'Normal' ? 'Bình thường' : preset,
      bandGains: (values['eqBands'] as List<double>).map((v) => v.clamp(-10.0, 10.0)).toList(),
      bassBoost: (values['bassBoostStrength'] as int) / 1000,
      virtualizer: (values['virtualizerStrength'] as int) / 1000,
    );
    _syncWithPlayer(persist: false);
  }

  void _syncWithPlayer({bool persist = true}) {
    final bass = (state.bassBoost * 1000).round();
    final surround = (state.virtualizer * 1000).round();
    unawaited(_player.setEqualizer(
      state.isEnabled ? state.bandGains : const [0, 0, 0, 0, 0],
      bassBoostStrength: state.isEnabled ? bass : 0,
      virtualizerStrength: state.isEnabled ? surround : 0,
    ));
    if (persist) {
      unawaited(_store.save({
        'eqEnabled': state.isEnabled,
        'eqPreset': state.preset,
        'eqBands': state.bandGains,
        'bassBoostStrength': bass,
        'virtualizerStrength': surround,
      }).then<void>((_) {}, onError: (Object error) {
        debugPrint('Cannot save equalizer: $error');
      }));
    }
  }

  @override
  void dispose() {
    _status.cancel();
    super.dispose();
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
    list[bandIndex] = gain.clamp(-10.0, 10.0);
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
    state = state.copyWith(bassBoost: value.clamp(0.0, 1.0));
    _syncWithPlayer();
  }

  void setVirtualizer(double value) {
    state = state.copyWith(virtualizer: value.clamp(0.0, 1.0));
    _syncWithPlayer();
  }

  void toggleEnabled(bool enabled) {
    state = state.copyWith(isEnabled: enabled);
    _syncWithPlayer();
  }
}

final equalizerProvider = StateNotifierProvider<EqualizerNotifier, EqualizerState>((ref) {
  return EqualizerNotifier(ref.watch(settingsStoreProvider), ref.watch(ktuberPlayerServiceProvider));
});
