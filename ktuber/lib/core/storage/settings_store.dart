import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'atomic_json_store.dart';

const String kDefaultUpdateManifestUrl = String.fromEnvironment(
  'KTUBER_UPDATE_URL',
  defaultValue:
      'https://github.com/minkhoaa/ktube/releases/latest/download/version.json',
);

class SettingsStore {
  static const playbackSpeeds = <double>[.5, .75, 1, 1.25, 1.5, 1.75, 2];

  static const defaultSponsorCategories = <String>[
    'sponsor',
    'selfpromo',
    'interaction',
    'intro',
    'outro',
    'preview',
    'filler',
    'music_offtopic',
  ];

  static const supportedCountries = <String, String>{
    'VN': 'Việt Nam',
    'US': 'Hoa Kỳ (United States)',
    'KR': 'Hàn Quốc (South Korea)',
    'JP': 'Nhật Bản (Japan)',
    'GB': 'Vương quốc Anh (UK)',
    'SG': 'Singapore',
    'TW': 'Đài Loan (Taiwan)',
    'DE': 'Đức (Germany)',
    'FR': 'Pháp (France)',
  };

  static const breakReminderOptions = <int>[0, 15, 30, 45, 60, 90, 120];

  static const deviceOnlyKeys = {'updateManifestUrl', 'lastUpdateCheckMs'};

  static const defaults = <String, Object?>{
    'themeMode': 'system',
    'sponsorBlockEnabled': false,
    'sponsorBlockAutoSkip': true,
    'sponsorBlockCategories': defaultSponsorCategories,
    'oledTrueBlack': false,
    'hideShorts': false,
    'hideComments': false,
    'hideRelatedVideos': false,
    'defaultPlaybackSpeed': 1.0,
    'gesturesEnabled': true,
    'skipSilence': false,
    'contentCountry': 'VN',
    'breakReminderMinutes': 0,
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
    'captionBgOpacity': .75,
    'eqEnabled': false,
    'eqPreset': 'Normal',
    'eqBands': <double>[0, 0, 0, 0, 0],
    'bassBoostStrength': 0,
    'virtualizerStrength': 0,
    'loudnessGainMb': 0,
    'autoCheckUpdates': true,
    'updateManifestUrl': kDefaultUpdateManifestUrl,
    'lastUpdateCheckMs': 0,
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
        'defaultPlaybackSpeed' => playbackSpeeds.contains(value),
        'sponsorBlockCategories' =>
          value is List &&
              value.every(
                (v) => v is String && defaultSponsorCategories.contains(v),
              ),
        'contentCountry' =>
          value is String && supportedCountries.containsKey(value),
        'breakReminderMinutes' => value is int && value >= 0 && value <= 480,
        'captionBgOpacity' => value is num && value >= 0 && value <= 1,
        'captionFontScale' => value is num && value.isFinite && value > 0,
        'eqBands' =>
          value is List &&
              value.length == 5 &&
              value.every((v) => v is num && v.isFinite),
        'doubleTapSeekSeconds' => value is int && value > 0,
        'bassBoostStrength' ||
        'virtualizerStrength' ||
        'loudnessGainMb' => value is int && value >= 0 && value <= 1000,
        'updateManifestUrl' => value is String,
        'lastUpdateCheckMs' => value is int && value >= 0,
        _ =>
          defaults[key] is bool
              ? value is bool
              : value is String && value.isNotEmpty,
      };
      if (!valid) result[key] = defaults[key];
    }
    result['defaultPlaybackSpeed'] = (result['defaultPlaybackSpeed'] as num)
        .toDouble();
    result['captionBgOpacity'] = (result['captionBgOpacity'] as num).toDouble();
    result['captionFontScale'] = (result['captionFontScale'] as num).toDouble();
    result['eqBands'] = List<double>.unmodifiable(
      (result['eqBands'] as List).map((v) => (v as num).toDouble()),
    );
    result['sponsorBlockCategories'] = List<String>.unmodifiable(
      (result['sponsorBlockCategories'] as List).cast<String>().toSet(),
    );
    return Map.unmodifiable(result);
  }

  Future<Map<String, Object?>> load() => _store.read();

  AtomicJsonReplacement backupReplacement(Map<String, Object?> json) {
    final normalized = _validated(json);
    for (final key in defaults.keys.where(json.containsKey)) {
      final input = json[key];
      final value = normalized[key];
      final valid = input is List && value is List
          ? input.length == value.length &&
                Iterable<int>.generate(
                  input.length,
                ).every((i) => input[i] == value[i])
          : input == value;
      if (!valid) throw const FormatException('Cài đặt sao lưu không hợp lệ.');
    }
    return _store.replacement(normalized);
  }

  Future<Map<String, Object?>> save(Map<String, Object?> changes) =>
      _store.update((old) => _validated({...old, ...changes}));
}

final settingsStoreProvider = Provider((ref) => SettingsStore());
