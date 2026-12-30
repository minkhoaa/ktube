import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/storage/settings_store.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../player/providers/player_provider.dart';

class EqualizerState {
  final bool isEnabled;
  final String preset;
  final List<double> bandGains;
  final double bassBoost;
  final double virtualizer;
  final double loudnessBoost;

  final bool bassSupported;
  final bool virtualizerSupported;
  final bool loudnessSupported;
  final String? error;

  const EqualizerState({
    this.bassSupported = true,
    this.virtualizerSupported = true,
    this.loudnessSupported = true,
    this.error,
    this.isEnabled = false,
    this.preset = 'Bình thường',
    this.bandGains = const [0.0, 0.0, 0.0, 0.0, 0.0],
    this.bassBoost = 0.0,
    this.virtualizer = 0.0,
    this.loudnessBoost = 0.0,
  });

  EqualizerState copyWith({
    bool? isEnabled,
    String? preset,
    List<double>? bandGains,
    double? bassBoost,
    double? virtualizer,
    double? loudnessBoost,
    bool? bassSupported,
    bool? virtualizerSupported,
    bool? loudnessSupported,
    String? error,
  }) {
    return EqualizerState(
      isEnabled: isEnabled ?? this.isEnabled,
      preset: preset ?? this.preset,
      bandGains: bandGains ?? this.bandGains,
      bassBoost: bassBoost ?? this.bassBoost,
      virtualizer: virtualizer ?? this.virtualizer,
      loudnessBoost: loudnessBoost ?? this.loudnessBoost,
      bassSupported: bassSupported ?? this.bassSupported,
      virtualizerSupported: virtualizerSupported ?? this.virtualizerSupported,
      loudnessSupported: loudnessSupported ?? this.loudnessSupported,
      error: error,
    );
  }
}

class EqualizerNotifier extends StateNotifier<EqualizerState> {
  final SettingsStore _store;
  final KtuberPlayerService _player;
  late final Future<void> ready;
  Timer? _pendingSave;
  bool _edited = false;
  late final StreamSubscription<Map<String, dynamic>> _status;

  EqualizerNotifier(this._store, this._player) : super(const EqualizerState()) {
    _status = _player.effectStatus.listen((event) {
      if (!mounted) return;
      state = state.copyWith(
        bassSupported: event['bassBoostSupported'] as bool?,
        virtualizerSupported: event['virtualizerSupported'] as bool?,
        loudnessSupported: event['loudnessSupported'] as bool?,
        error: event['error'] as String?,
      );
    });
    ready = _restoreSavedEqualizer();
  }

  Future<void> _restoreSavedEqualizer() async {
    final values = await _store.load();
    if (!mounted || _edited) return;
    final preset = values['eqPreset'] as String;
    state = state.copyWith(
      error: state.error,
      isEnabled: values['eqEnabled'] as bool,
      preset: preset == 'Normal' ? 'Bình thường' : preset,
      bandGains: (values['eqBands'] as List<double>)
          .map((v) => v.clamp(-10.0, 10.0))
          .toList(),
      bassBoost: (values['bassBoostStrength'] as int) / 1000,
      virtualizer: (values['virtualizerStrength'] as int) / 1000,
      loudnessBoost: ((values['loudnessGainMb'] as int?) ?? 0) / 1000,
    );
    _syncWithPlayer(persist: false);
  }

  void _syncWithPlayer({bool persist = true}) {
    final bass = (state.bassBoost * 1000).round();
    final surround = (state.virtualizer * 1000).round();
    final loudness = (state.loudnessBoost * 1000).round();
    try {
      _player.stageLoudnessBoost(state.isEnabled ? loudness : 0);
    } catch (_) {}
    unawaited(
      _player.setEqualizer(
        state.isEnabled ? state.bandGains : const [0, 0, 0, 0, 0],
        bassBoostStrength: state.isEnabled ? bass : 0,
        virtualizerStrength: state.isEnabled ? surround : 0,
      ),
    );
    if (persist) {
      _edited = true;
      unawaited(_persistEqualizerSettings());
    }
  }

  void _applyEqualizerPreview() {
    _edited = true;
    _syncWithPlayer(persist: false);
    _pendingSave?.cancel();
    _pendingSave = Timer(
      const Duration(milliseconds: 250),
      _persistEqualizerSettings,
    );
  }

  Future<void> flushPendingSave() async {
    if (_pendingSave != null) await _persistEqualizerSettings();
  }

  Future<void> _persistEqualizerSettings() {
    _pendingSave?.cancel();
    _pendingSave = null;
    return _store
        .save({
          'eqEnabled': state.isEnabled,
          'eqPreset': state.preset,
          'eqBands': state.bandGains,
          'bassBoostStrength': (state.bassBoost * 1000).round(),
          'virtualizerStrength': (state.virtualizer * 1000).round(),
          'loudnessGainMb': (state.loudnessBoost * 1000).round(),
        })
        .then<void>(
          (_) {},
          onError: (Object error) {
            debugPrint('Cannot save equalizer: $error');
          },
        );
  }

  @override
  void dispose() {
    if (_pendingSave != null) unawaited(_persistEqualizerSettings());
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
    'Podcast / Giọng nói': [-3.0, -1.0, 4.0, 3.0, -2.0],
    'Đêm khuya': [-4.0, 1.0, 2.0, 0.0, -3.0],
  };

  void setGain(int bandIndex, double gain) {
    final list = [...state.bandGains];
    list[bandIndex] = gain.clamp(-10.0, 10.0);
    state = state.copyWith(bandGains: list, preset: 'Tùy chỉnh');
    _applyEqualizerPreview();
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
    _applyEqualizerPreview();
  }

  void setVirtualizer(double value) {
    state = state.copyWith(virtualizer: value.clamp(0.0, 1.0));
    _applyEqualizerPreview();
  }

  void setLoudnessBoost(double value) {
    state = state.copyWith(loudnessBoost: value.clamp(0.0, 1.0));
    _applyEqualizerPreview();
  }

  void reset() {
    state = state.copyWith(
      preset: 'Bình thường',
      bandGains: const [0.0, 0.0, 0.0, 0.0, 0.0],
      bassBoost: 0.0,
      virtualizer: 0.0,
      loudnessBoost: 0.0,
    );
    _syncWithPlayer();
  }

  void toggleEnabled(bool enabled) {
    state = state.copyWith(isEnabled: enabled);
    _syncWithPlayer();
  }
}

final equalizerProvider =
    StateNotifierProvider<EqualizerNotifier, EqualizerState>((ref) {
      return EqualizerNotifier(
        ref.watch(settingsStoreProvider),
        ref.watch(ktuberPlayerServiceProvider),
      );
    });
