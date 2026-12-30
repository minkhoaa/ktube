import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/settings_store.dart';

class SettingsState {
  final ThemeMode themeMode;
  final bool sponsorBlockEnabled;
  final bool sponsorBlockAutoSkip;
  final List<String> sponsorBlockCategories;
  final bool oledTrueBlack;
  final bool hideShorts;
  final bool hideComments;
  final bool hideRelatedVideos;
  final double defaultPlaybackSpeed;
  final bool gesturesEnabled;
  final bool skipSilence;
  final String contentCountry;
  final int breakReminderMinutes;
  final String defaultWifiQuality;
  final String defaultCellularQuality;
  final bool prioritizeVietnameseDub;
  final int doubleTapSeekSeconds;
  final bool autoplayEnabled;
  final bool captionsEnabled;
  final String? captionLanguageCode;
  final double captionFontScale;
  final double captionBgOpacity;
  final bool autoPipEnabled;
  final String backgroundPlayMode;
  final bool autoCheckUpdates;
  final String updateManifestUrl;
  final int lastUpdateCheckMs;

  const SettingsState({
    this.themeMode = ThemeMode.system,
    this.sponsorBlockEnabled = false,
    this.sponsorBlockAutoSkip = true,
    this.sponsorBlockCategories = SettingsStore.defaultSponsorCategories,
    this.oledTrueBlack = false,
    this.hideShorts = false,
    this.hideComments = false,
    this.hideRelatedVideos = false,
    this.defaultPlaybackSpeed = 1.0,
    this.gesturesEnabled = true,
    this.skipSilence = false,
    this.contentCountry = 'VN',
    this.breakReminderMinutes = 0,
    this.defaultWifiQuality = 'Auto',
    this.defaultCellularQuality = '480p',
    this.prioritizeVietnameseDub = true,
    this.doubleTapSeekSeconds = 10,
    this.autoplayEnabled = true,
    this.captionsEnabled = false,
    this.captionLanguageCode,
    this.captionFontScale = 1,
    this.captionBgOpacity = .75,
    this.autoPipEnabled = true,
    this.backgroundPlayMode = 'always',
    this.autoCheckUpdates = true,
    this.updateManifestUrl = kDefaultUpdateManifestUrl,
    this.lastUpdateCheckMs = 0,
  });

  SettingsState copyWith({
    ThemeMode? themeMode,
    bool? sponsorBlockEnabled,
    bool? sponsorBlockAutoSkip,
    List<String>? sponsorBlockCategories,
    bool? oledTrueBlack,
    bool? hideShorts,
    bool? hideComments,
    bool? hideRelatedVideos,
    double? defaultPlaybackSpeed,
    bool? gesturesEnabled,
    bool? skipSilence,
    String? contentCountry,
    int? breakReminderMinutes,
    String? defaultWifiQuality,
    String? defaultCellularQuality,
    bool? prioritizeVietnameseDub,
    int? doubleTapSeekSeconds,
    bool? autoplayEnabled,
    bool? captionsEnabled,
    String? captionLanguageCode,
    double? captionFontScale,
    double? captionBgOpacity,
    bool? autoPipEnabled,
    String? backgroundPlayMode,
    bool? autoCheckUpdates,
    String? updateManifestUrl,
    int? lastUpdateCheckMs,
  }) {
    return SettingsState(
      themeMode: themeMode ?? this.themeMode,
      sponsorBlockEnabled: sponsorBlockEnabled ?? this.sponsorBlockEnabled,
      sponsorBlockAutoSkip: sponsorBlockAutoSkip ?? this.sponsorBlockAutoSkip,
      sponsorBlockCategories:
          sponsorBlockCategories ?? this.sponsorBlockCategories,
      oledTrueBlack: oledTrueBlack ?? this.oledTrueBlack,
      hideShorts: hideShorts ?? this.hideShorts,
      hideComments: hideComments ?? this.hideComments,
      hideRelatedVideos: hideRelatedVideos ?? this.hideRelatedVideos,
      defaultPlaybackSpeed: defaultPlaybackSpeed ?? this.defaultPlaybackSpeed,
      gesturesEnabled: gesturesEnabled ?? this.gesturesEnabled,
      skipSilence: skipSilence ?? this.skipSilence,
      contentCountry: contentCountry ?? this.contentCountry,
      breakReminderMinutes: breakReminderMinutes ?? this.breakReminderMinutes,
      defaultWifiQuality: defaultWifiQuality ?? this.defaultWifiQuality,
      defaultCellularQuality:
          defaultCellularQuality ?? this.defaultCellularQuality,
      prioritizeVietnameseDub:
          prioritizeVietnameseDub ?? this.prioritizeVietnameseDub,
      doubleTapSeekSeconds: doubleTapSeekSeconds ?? this.doubleTapSeekSeconds,
      autoplayEnabled: autoplayEnabled ?? this.autoplayEnabled,
      captionsEnabled: captionsEnabled ?? this.captionsEnabled,
      captionLanguageCode: captionLanguageCode ?? this.captionLanguageCode,
      captionFontScale: captionFontScale ?? this.captionFontScale,
      captionBgOpacity: captionBgOpacity ?? this.captionBgOpacity,
      autoPipEnabled: autoPipEnabled ?? this.autoPipEnabled,
      backgroundPlayMode: backgroundPlayMode ?? this.backgroundPlayMode,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      updateManifestUrl: updateManifestUrl ?? this.updateManifestUrl,
      lastUpdateCheckMs: lastUpdateCheckMs ?? this.lastUpdateCheckMs,
    );
  }

  factory SettingsState.fromMap(Map<String, Object?> map) => SettingsState(
    themeMode: ThemeMode.values.byName(map['themeMode'] as String),
    sponsorBlockEnabled: map['sponsorBlockEnabled'] as bool? ?? false,
    sponsorBlockAutoSkip: map['sponsorBlockAutoSkip'] as bool? ?? true,
    sponsorBlockCategories:
        (map['sponsorBlockCategories'] as List?)?.cast<String>() ??
        SettingsStore.defaultSponsorCategories,
    oledTrueBlack: map['oledTrueBlack'] as bool? ?? false,
    hideShorts: map['hideShorts'] as bool? ?? false,
    hideComments: map['hideComments'] as bool? ?? false,
    hideRelatedVideos: map['hideRelatedVideos'] as bool? ?? false,
    defaultPlaybackSpeed:
        (map['defaultPlaybackSpeed'] as num?)?.toDouble() ?? 1.0,
    gesturesEnabled: map['gesturesEnabled'] as bool? ?? true,
    skipSilence: map['skipSilence'] as bool? ?? false,
    contentCountry: map['contentCountry'] as String? ?? 'VN',
    breakReminderMinutes: map['breakReminderMinutes'] as int? ?? 0,
    defaultWifiQuality: map['defaultWifiQuality'] as String,
    defaultCellularQuality: map['defaultCellularQuality'] as String,
    prioritizeVietnameseDub: map['prioritizeVietnameseDub'] as bool,
    doubleTapSeekSeconds: map['doubleTapSeekSeconds'] as int,
    autoplayEnabled: map['autoplayEnabled'] as bool? ?? true,
    captionsEnabled: map['captionsEnabled'] as bool? ?? false,
    captionLanguageCode: map['captionLanguageCode'] as String?,
    captionFontScale: (map['captionFontScale'] as num?)?.toDouble() ?? 1,
    captionBgOpacity: (map['captionBgOpacity'] as num?)?.toDouble() ?? .75,
    autoPipEnabled: map['autoPipEnabled'] as bool? ?? true,
    backgroundPlayMode: map['backgroundPlayMode'] as String? ?? 'always',
    autoCheckUpdates: map['autoCheckUpdates'] as bool? ?? true,
    updateManifestUrl:
        map['updateManifestUrl'] as String? ?? kDefaultUpdateManifestUrl,
    lastUpdateCheckMs: map['lastUpdateCheckMs'] as int? ?? 0,
  );
}

class SettingsNotifier extends StateNotifier<SettingsState> {
  SettingsNotifier([SettingsStore? store])
    : _store = store ?? SettingsStore(),
      super(const SettingsState()) {
    ready = _syncWithSettingsStore(
      _store.load(),
    ).whenComplete(() => _isReady = true);
  }

  final SettingsStore _store;
  late final Future<void> ready;
  bool _isReady = false;
  bool get isReady => _isReady;
  int _revision = 0;

  Future<void> _syncWithSettingsStore(
    Future<Map<String, Object?>> operation,
  ) async {
    final revision = ++_revision;
    try {
      final values = await operation;
      if (!mounted || revision != _revision) return;
      state = SettingsState.fromMap(values);
    } catch (error) {
      debugPrint('Cannot persist settings: $error');
    }
  }

  void setHideShorts(bool value) {
    state = state.copyWith(hideShorts: value);
    _syncWithSettingsStore(_store.save({'hideShorts': value}));
  }

  void setHideComments(bool value) {
    state = state.copyWith(hideComments: value);
    _syncWithSettingsStore(_store.save({'hideComments': value}));
  }

  void setHideRelatedVideos(bool value) {
    state = state.copyWith(hideRelatedVideos: value);
    _syncWithSettingsStore(_store.save({'hideRelatedVideos': value}));
  }

  void setDefaultPlaybackSpeed(double value) {
    if (!SettingsStore.playbackSpeeds.contains(value)) return;
    state = state.copyWith(defaultPlaybackSpeed: value);
    _syncWithSettingsStore(_store.save({'defaultPlaybackSpeed': value}));
  }

  void setGesturesEnabled(bool value) {
    state = state.copyWith(gesturesEnabled: value);
    _syncWithSettingsStore(_store.save({'gesturesEnabled': value}));
  }

  void setSkipSilence(bool value) {
    state = state.copyWith(skipSilence: value);
    _syncWithSettingsStore(_store.save({'skipSilence': value}));
  }

  void setContentCountry(String countryCode) {
    if (!SettingsStore.supportedCountries.containsKey(countryCode)) return;
    state = state.copyWith(contentCountry: countryCode);
    _syncWithSettingsStore(_store.save({'contentCountry': countryCode}));
  }

  void setBreakReminderMinutes(int minutes) {
    if (minutes < 0 || minutes > 480) return;
    state = state.copyWith(breakReminderMinutes: minutes);
    _syncWithSettingsStore(_store.save({'breakReminderMinutes': minutes}));
  }

  void setSponsorBlockEnabled(bool value) {
    state = state.copyWith(sponsorBlockEnabled: value);
    _syncWithSettingsStore(_store.save({'sponsorBlockEnabled': value}));
  }

  void setSponsorBlockAutoSkip(bool value) {
    state = state.copyWith(sponsorBlockAutoSkip: value);
    _syncWithSettingsStore(_store.save({'sponsorBlockAutoSkip': value}));
  }

  void setSponsorBlockCategories(List<String> categories) {
    final clean = List<String>.unmodifiable(
      categories.where(SettingsStore.defaultSponsorCategories.contains).toSet(),
    );
    state = state.copyWith(sponsorBlockCategories: clean);
    _syncWithSettingsStore(_store.save({'sponsorBlockCategories': clean}));
  }

  void toggleSponsorBlockCategory(String category, bool enabled) {
    if (!SettingsStore.defaultSponsorCategories.contains(category)) return;
    final next = {...state.sponsorBlockCategories};
    if (enabled) {
      next.add(category);
    } else {
      next.remove(category);
    }
    setSponsorBlockCategories(
      SettingsStore.defaultSponsorCategories
          .where(next.contains)
          .toList(growable: false),
    );
  }

  void setOledTrueBlack(bool value) {
    state = state.copyWith(oledTrueBlack: value);
    _syncWithSettingsStore(_store.save({'oledTrueBlack': value}));
  }

  void setThemeMode(ThemeMode mode) {
    state = state.copyWith(themeMode: mode);
    _syncWithSettingsStore(_store.save({'themeMode': mode.name}));
  }

  void setDefaultWifiQuality(String quality) {
    state = state.copyWith(defaultWifiQuality: quality);
    _syncWithSettingsStore(_store.save({'defaultWifiQuality': quality}));
  }

  void setDefaultCellularQuality(String quality) {
    state = state.copyWith(defaultCellularQuality: quality);
    _syncWithSettingsStore(_store.save({'defaultCellularQuality': quality}));
  }

  void toggleVietnameseDub(bool value) {
    state = state.copyWith(prioritizeVietnameseDub: value);
    _syncWithSettingsStore(_store.save({'prioritizeVietnameseDub': value}));
  }

  void setCaptions(bool enabled, {String? languageCode}) {
    state = state.copyWith(
      captionsEnabled: enabled,
      captionLanguageCode: languageCode,
    );
    _syncWithSettingsStore(
      _store.save({
        'captionsEnabled': enabled,
        'captionLanguageCode': ?languageCode,
      }),
    );
  }

  void setCaptionBgOpacity(double opacity) {
    if (!opacity.isFinite || opacity < 0 || opacity > 1) return;
    state = state.copyWith(captionBgOpacity: opacity);
    _syncWithSettingsStore(_store.save({'captionBgOpacity': opacity}));
  }

  void setCaptionFontScale(double scale) {
    state = state.copyWith(captionFontScale: scale);
    _syncWithSettingsStore(_store.save({'captionFontScale': scale}));
  }

  void setAutoplayEnabled(bool value) {
    state = state.copyWith(autoplayEnabled: value);
    _syncWithSettingsStore(_store.save({'autoplayEnabled': value}));
  }

  void setAutoPipEnabled(bool value) {
    state = state.copyWith(autoPipEnabled: value);
    _syncWithSettingsStore(_store.save({'autoPipEnabled': value}));
  }

  void setBackgroundPlayMode(String mode) {
    state = state.copyWith(backgroundPlayMode: mode);
    _syncWithSettingsStore(_store.save({'backgroundPlayMode': mode}));
  }

  void setDoubleTapSeekSeconds(int seconds) {
    state = state.copyWith(doubleTapSeekSeconds: seconds);
    _syncWithSettingsStore(_store.save({'doubleTapSeekSeconds': seconds}));
  }

  void setAutoCheckUpdates(bool value) {
    state = state.copyWith(autoCheckUpdates: value);
    _syncWithSettingsStore(_store.save({'autoCheckUpdates': value}));
  }

  void setUpdateManifestUrl(String url) {
    final trimmed = url.trim();
    state = state.copyWith(updateManifestUrl: trimmed);
    _syncWithSettingsStore(_store.save({'updateManifestUrl': trimmed}));
  }

  void markUpdateChecked(int timestampMs) {
    state = state.copyWith(lastUpdateCheckMs: timestampMs);
    _syncWithSettingsStore(_store.save({'lastUpdateCheckMs': timestampMs}));
  }
}

final settingsProvider = StateNotifierProvider<SettingsNotifier, SettingsState>(
  (ref) {
    return SettingsNotifier(ref.watch(settingsStoreProvider));
  },
);
