import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class SettingsState {
  final ThemeMode themeMode;
  final String defaultWifiQuality;
  final String defaultCellularQuality;
  final bool prioritizeVietnameseDub;
  final int doubleTapSeekSeconds;

  const SettingsState({
    this.themeMode = ThemeMode.dark,
    this.defaultWifiQuality = '1080p',
    this.defaultCellularQuality = '480p',
    this.prioritizeVietnameseDub = true,
    this.doubleTapSeekSeconds = 10,
  });

  SettingsState copyWith({
    ThemeMode? themeMode,
    String? defaultWifiQuality,
    String? defaultCellularQuality,
    bool? prioritizeVietnameseDub,
    int? doubleTapSeekSeconds,
  }) {
    return SettingsState(
      themeMode: themeMode ?? this.themeMode,
      defaultWifiQuality: defaultWifiQuality ?? this.defaultWifiQuality,
      defaultCellularQuality: defaultCellularQuality ?? this.defaultCellularQuality,
      prioritizeVietnameseDub: prioritizeVietnameseDub ?? this.prioritizeVietnameseDub,
      doubleTapSeekSeconds: doubleTapSeekSeconds ?? this.doubleTapSeekSeconds,
    );
  }
}

class SettingsNotifier extends StateNotifier<SettingsState> {
  SettingsNotifier() : super(const SettingsState());

  void setThemeMode(ThemeMode mode) {
    state = state.copyWith(themeMode: mode);
  }

  void setDefaultWifiQuality(String quality) {
    state = state.copyWith(defaultWifiQuality: quality);
  }

  void setDefaultCellularQuality(String quality) {
    state = state.copyWith(defaultCellularQuality: quality);
  }

  void toggleVietnameseDub(bool value) {
    state = state.copyWith(prioritizeVietnameseDub: value);
  }

  void setDoubleTapSeekSeconds(int seconds) {
    state = state.copyWith(doubleTapSeekSeconds: seconds);
  }
}

final settingsProvider = StateNotifierProvider<SettingsNotifier, SettingsState>((ref) {
  return SettingsNotifier();
});
