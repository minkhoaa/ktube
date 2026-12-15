import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'atomic_json_store.dart';

class SettingsStore {
  static const defaults = <String, Object?>{
    'themeMode': 'dark',
    'defaultWifiQuality': 'Auto',
    'defaultCellularQuality': '480p',
    'prioritizeVietnameseDub': true,
    'doubleTapSeekSeconds': 10,
    'autoplayEnabled': true,
    'autoPipEnabled': true,
    'backgroundPlayMode': 'always',
    'captionsEnabled': false,
    'captionLanguageCode': null,
    'captionFontScale': 1.0,
    'eqEnabled': false,
    'eqPreset': 'Normal',
    'eqBands': <double>[0, 0, 0, 0, 0],
    'bassBoostStrength': 0,
    'virtualizerStrength': 0,
  };

  SettingsStore({DirectoryProvider? directoryProvider})
    : _store = AtomicJsonStore(
        'ktuber_settings.json',
        directoryProvider: directoryProvider,
        defaults: () => defaults,
        decode: (json) => _validated(json as Map<String, dynamic>),
        encode: (values) => values,
      );

  final AtomicJsonStore<Map<String, Object?>> _store;

  static Map<String, Object?> _validated(Map<String, Object?> values) {
    final result = {...defaults, ...values};
    for (final key in defaults.keys) {
      final value = result[key];
      final valid = switch (key) {
        'themeMode' => const ['dark', 'light', 'system'].contains(value),
        'backgroundPlayMode' => const [
          'always',
          'headphones',
          'off',
        ].contains(value),
        'captionLanguageCode' => value == null || value is String,
        'captionFontScale' => value is num && value.isFinite && value > 0,
        'eqBands' =>
          value is List &&
              value.length == 5 &&
              value.every((v) => v is num && v.isFinite),
        'doubleTapSeekSeconds' => value is int && value > 0,
        'bassBoostStrength' ||
        'virtualizerStrength' => value is int && value >= 0 && value <= 1000,
        _ =>
          defaults[key] is bool
              ? value is bool
              : value is String && value.isNotEmpty,
      };
      if (!valid) result[key] = defaults[key];
    }
    result['captionFontScale'] = (result['captionFontScale'] as num).toDouble();
    result['eqBands'] = List<double>.unmodifiable(
      (result['eqBands'] as List).map((v) => (v as num).toDouble()),
    );
    return Map.unmodifiable(result);
  }

  Future<Map<String, Object?>> load() => _store.read();

  Future<Map<String, Object?>> save(Map<String, Object?> changes) =>
      _store.update((old) => _validated({...old, ...changes}));
}

final settingsStoreProvider = Provider((ref) => SettingsStore());
