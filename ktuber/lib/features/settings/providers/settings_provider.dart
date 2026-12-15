import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/settings_store.dart';

class SettingsState {
  final ThemeMode themeMode;
  final String defaultWifiQuality;
  final String defaultCellularQuality;
  final bool prioritizeVietnameseDub;
  final int doubleTapSeekSeconds;
  final bool autoplayEnabled;
  final bool autoPipEnabled;
  final String backgroundPlayMode;

  const SettingsState({
    this.themeMode = ThemeMode.dark,
    this.defaultWifiQuality = 'Auto',
    this.defaultCellularQuality = '480p',
    this.prioritizeVietnameseDub = true,
    this.doubleTapSeekSeconds = 10,
    this.autoplayEnabled = true,
    this.autoPipEnabled = true,
    this.backgroundPlayMode = 'always',
  });

  SettingsState copyWith({
    ThemeMode? themeMode,
    String? defaultWifiQuality,
    String? defaultCellularQuality,
    bool? prioritizeVietnameseDub,
    int? doubleTapSeekSeconds,
    bool? autoplayEnabled,
    bool? autoPipEnabled,
    String? backgroundPlayMode,
  }) {
    return SettingsState(
      themeMode: themeMode ?? this.themeMode,
      defaultWifiQuality: defaultWifiQuality ?? this.defaultWifiQuality,
      defaultCellularQuality:
          defaultCellularQuality ?? this.defaultCellularQuality,
      prioritizeVietnameseDub:
          prioritizeVietnameseDub ?? this.prioritizeVietnameseDub,
      doubleTapSeekSeconds: doubleTapSeekSeconds ?? this.doubleTapSeekSeconds,
      autoplayEnabled: autoplayEnabled ?? this.autoplayEnabled,
      autoPipEnabled: autoPipEnabled ?? this.autoPipEnabled,
      backgroundPlayMode: backgroundPlayMode ?? this.backgroundPlayMode,
    );
  }

  factory SettingsState.fromMap(Map<String, Object?> map) => SettingsState(
    themeMode: ThemeMode.values.byName(map['themeMode'] as String),
    defaultWifiQuality: map['defaultWifiQuality'] as String,
    defaultCellularQuality: map['defaultCellularQuality'] as String,
    prioritizeVietnameseDub: map['prioritizeVietnameseDub'] as bool,
    doubleTapSeekSeconds: map['doubleTapSeekSeconds'] as int,
    autoplayEnabled: map['autoplayEnabled'] as bool? ?? true,
    autoPipEnabled: map['autoPipEnabled'] as bool? ?? true,
    backgroundPlayMode: map['backgroundPlayMode'] as String? ?? 'always',
  );
}

class SettingsNotifier extends StateNotifier<SettingsState> {
  SettingsNotifier([SettingsStore? store])
    : _store = store ?? SettingsStore(),
      super(const SettingsState()) {
    ready = _sync(_store.load());
  }

  final SettingsStore _store;
  late final Future<void> ready;
  int _revision = 0;

  Future<void> _sync(Future<Map<String, Object?>> operation) async {
    final revision = ++_revision;
    try {
      final values = await operation;
      if (!mounted || revision != _revision) return;
      state = SettingsState.fromMap(values);
    } catch (error) {
      debugPrint('Cannot persist settings: $error');
    }
  }

  void setThemeMode(ThemeMode mode) {
    state = state.copyWith(themeMode: mode);
    _sync(_store.save({'themeMode': mode.name}));
  }

  void setDefaultWifiQuality(String quality) {
    state = state.copyWith(defaultWifiQuality: quality);
    _sync(_store.save({'defaultWifiQuality': quality}));
  }

  void setDefaultCellularQuality(String quality) {
    state = state.copyWith(defaultCellularQuality: quality);
    _sync(_store.save({'defaultCellularQuality': quality}));
  }

  void toggleVietnameseDub(bool value) {
    state = state.copyWith(prioritizeVietnameseDub: value);
    _sync(_store.save({'prioritizeVietnameseDub': value}));
  }

  void setAutoplayEnabled(bool value) {
    state = state.copyWith(autoplayEnabled: value);
    _sync(_store.save({'autoplayEnabled': value}));
  }

  void setAutoPipEnabled(bool value) {
    state = state.copyWith(autoPipEnabled: value);
    _sync(_store.save({'autoPipEnabled': value}));
  }

  void setBackgroundPlayMode(String mode) {
    state = state.copyWith(backgroundPlayMode: mode);
    _sync(_store.save({'backgroundPlayMode': mode}));
  }

  void setDoubleTapSeekSeconds(int seconds) {
    state = state.copyWith(doubleTapSeekSeconds: seconds);
    _sync(_store.save({'doubleTapSeekSeconds': seconds}));
  }
}

final settingsProvider = StateNotifierProvider<SettingsNotifier, SettingsState>(
  (ref) {
    return SettingsNotifier(ref.watch(settingsStoreProvider));
  },
);
