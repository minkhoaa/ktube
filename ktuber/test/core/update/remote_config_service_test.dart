import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_context.dart';
import 'package:ktuber/core/update/remote_config_service.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    InnertubeContext.resetRemoteConfig();
    tempDir = await Directory.systemTemp.createTemp('ktuber_remote_cfg_');
  });

  tearDown(() async {
    InnertubeContext.resetRemoteConfig();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('deriveConfigUri', () {
    test('resolves engine_config.json relative to HTTPS manifest URL', () {
      final uri = RemoteConfigService.deriveConfigUri(
        'https://github.com/minkhoaa/ktube/releases/latest/download/version.json',
      );
      expect(
        uri.toString(),
        'https://github.com/minkhoaa/ktube/releases/latest/download/engine_config.json',
      );
    });

    test('uses valid explicit HTTPS override and rejects non-HTTPS URLs', () {
      final explicit = RemoteConfigService.deriveConfigUri(
        'https://example.com/version.json',
        explicitRemoteConfigUrl: 'https://cdn.example.com/custom.json',
      );
      expect(explicit.toString(), 'https://cdn.example.com/custom.json');

      expect(
        RemoteConfigService.deriveConfigUri(
          'https://example.com/version.json',
          explicitRemoteConfigUrl: 'http://cdn.example.com/custom.json',
        ),
        isNull,
      );
      expect(
        RemoteConfigService.deriveConfigUri('http://example.com/version.json'),
        isNull,
      );
      expect(RemoteConfigService.deriveConfigUri('not a url'), isNull);
    });
  });

  group('RemoteEngineConfig and InnertubeContext', () {
    test('validates schemaVersion, version bounds, and client entries', () {
      expect(RemoteEngineConfig.fromJson({'schemaVersion': 2}), isNull);
      expect(RemoteEngineConfig.fromJson('not-a-map'), isNull);
      expect(
        RemoteEngineConfig.fromJson({
          'schemaVersion': 1,
          'minAppVersionCode': 20,
          'maxAppVersionCode': 10,
        }),
        isNull,
      );

      final parsed = RemoteEngineConfig.fromJson({
        'schemaVersion': 1,
        'revision': 5,
        'minAppVersionCode': 10,
        'maxAppVersionCode': 50,
        'sabrEnabled': true,
        'roleOrder': {
          'watch': ['mweb', 'visionos', 'unknown', 'MWEB'],
        },
        'VISIONOS': {'clientVersion': '1.08', 'supportsSabr': false},
        'ANDROID': {'clientVersion': 'bad version'},
        'IOS': {'clientVersion': '20.11.1', 'userAgent': 'bad\nua'},
      });

      expect(parsed, isNotNull);
      expect(parsed!.isCompatibleWith(9), isFalse);
      expect(parsed.isCompatibleWith(10), isTrue);
      expect(parsed.isCompatibleWith(50), isTrue);
      expect(parsed.isCompatibleWith(51), isFalse);
      expect(parsed.roleOrder, {
        'WATCH': ['MWEB', 'VISIONOS'],
      });
      expect(parsed.clients['VISIONOS'], {
        'clientVersion': '1.08',
        'supportsSabr': false,
      });
      expect(parsed.clients.containsKey('ANDROID'), isFalse);
      expect(parsed.clients.containsKey('IOS'), isFalse);
    });

    test('applies dynamic overrides, substitutes UA version, and resets', () {
      final beforeRevision = InnertubeContext.overrideRevision;
      final applied = InnertubeContext.applyRemoteConfig({
        'WEB': {'clientVersion': '2.20261230.01.00'},
        'IOS_PRODUCER': {'clientVersion': '0.199.12'},
        'ANDROID': {
          'clientVersion': '20.99.1',
          'userAgent': 'com.google.android.youtube/20.99.1 (Custom)',
        },
      });
      expect(applied, isTrue);
      expect(InnertubeContext.overrideRevision, greaterThan(beforeRevision));
      expect(InnertubeContext.webClientVersion, '2.20261230.01.00');
      expect(InnertubeContext.iosProducerClientVersion, '0.199.12');
      expect(
        InnertubeContext.iosProducerUserAgent,
        contains('com.google.ios.youtubeproducer/0.199.12'),
      );
      expect(InnertubeContext.androidClientVersion, '20.99.1');
      expect(
        InnertubeContext.androidUserAgent,
        'com.google.android.youtube/20.99.1 (Custom)',
      );

      InnertubeContext.resetRemoteConfig();
      expect(
        InnertubeContext.webClientVersion,
        InnertubeContext.defaultWebClientVersion,
      );
      expect(
        InnertubeContext.iosProducerClientVersion,
        InnertubeContext.defaultIosProducerClientVersion,
      );
      expect(
        InnertubeContext.iosProducerUserAgent,
        InnertubeContext.defaultIosProducerUserAgent,
      );
      expect(
        InnertubeContext.androidUserAgent,
        InnertubeContext.defaultAndroidUserAgent,
      );
    });
  });

  group('RemoteConfigService', () {
    test('fetches, validates, applies, caches, and throttles for 6 hours', () async {
      var now = DateTime.utc(2026, 12, 30, 8, 0);
      var requests = 0;
      String? appliedNativeJson;
      final configPayload = {
        'schemaVersion': 1,
        'revision': 3,
        'minAppVersionCode': 5,
        'maxAppVersionCode': 20,
        'sabrEnabled': false,
        'ANDROID': {'clientVersion': '20.42.0'},
      };

      final service = RemoteConfigService(
        directoryProvider: () async => tempDir,
        clock: () => now,
        httpClient: MockClient((request) async {
          requests++;
          return http.Response.bytes(
            utf8.encode(jsonEncode(configPayload)),
            200,
          );
        }),
        applyNativeConfig: (rawJson) async {
          appliedNativeJson = rawJson;
          return true;
        },
      );

      final uri = Uri.parse('https://example.com/engine_config.json');
      final first = await service.refreshIfDue(
        configUri: uri,
        currentVersionCode: 10,
      );
      expect(first, isTrue);
      expect(requests, 1);
      expect(appliedNativeJson, contains('"20.42.0"'));
      expect(InnertubeContext.androidClientVersion, '20.42.0');

      now = now.add(const Duration(hours: 5, minutes: 59));
      final throttled = await service.refreshIfDue(
        configUri: uri,
        currentVersionCode: 10,
      );
      expect(throttled, isFalse);
      expect(requests, 1);

      final forced = await service.refreshIfDue(
        configUri: uri,
        currentVersionCode: 10,
        force: true,
      );
      expect(forced, isTrue);
      expect(requests, 2);

      now = now.add(const Duration(hours: 6, minutes: 1));
      final afterInterval = await service.refreshIfDue(
        configUri: uri,
        currentVersionCode: 10,
      );
      expect(afterInterval, isTrue);
      expect(requests, 3);
    });

    test('rejects non-HTTPS URL, oversized body, and incompatible versionCode', () async {
      var requests = 0;
      final service = RemoteConfigService(
        directoryProvider: () async => tempDir,
        httpClient: MockClient((request) async {
          requests++;
          if (request.url.path.endsWith('big.json')) {
            return http.Response.bytes(
              List<int>.filled(RemoteConfigService.maxResponseBytes + 1, 97),
              200,
            );
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'schemaVersion': 1,
                'minAppVersionCode': 100,
                'ANDROID': {'clientVersion': '99.0.0'},
              }),
            ),
            200,
          );
        }),
      );

      expect(
        await service.refreshIfDue(
          configUri: Uri.parse('http://example.com/engine_config.json'),
          currentVersionCode: 10,
        ),
        isFalse,
      );
      expect(requests, 0);

      expect(
        await service.refreshIfDue(
          configUri: Uri.parse('https://example.com/big.json'),
          currentVersionCode: 10,
        ),
        isFalse,
      );
      expect(
        await service.refreshIfDue(
          configUri: Uri.parse('https://example.com/incompatible.json'),
          currentVersionCode: 10,
        ),
        isFalse,
      );
      expect(
        InnertubeContext.androidClientVersion,
        InnertubeContext.defaultAndroidClientVersion,
      );
    });

    test('rolls back automatically after two unverified boots and clears on markBootStable', () async {
      var resetCalls = 0;
      final storeFile = File('${tempDir.path}/${RemoteConfigService.storeFileName}');
      await storeFile.writeAsString(
        jsonEncode({
          'lastFetchedMs': DateTime.utc(2026, 12, 30, 8, 0).millisecondsSinceEpoch,
          'pendingVerification': true,
          'consecutiveFailures': 0,
          'config': {
            'schemaVersion': 1,
            'VISIONOS': {'clientVersion': '1.77'},
          },
        }),
      );

      final service = RemoteConfigService(
        directoryProvider: () async => tempDir,
        applyNativeConfig: (_) async => true,
        resetNativeConfig: () async {
          resetCalls++;
          return true;
        },
      );

      final firstBoot = await service.hydrateCachedConfig(
        currentVersionCode: 10,
      );
      expect(firstBoot, isTrue);
      expect(InnertubeContext.visionOsClientVersion, '1.77');
      expect(resetCalls, 0);

      InnertubeContext.resetRemoteConfig();
      final secondBoot = await service.hydrateCachedConfig(
        currentVersionCode: 10,
      );
      expect(secondBoot, isFalse);
      expect(resetCalls, 1);
      expect(
        InnertubeContext.visionOsClientVersion,
        InnertubeContext.defaultVisionOsClientVersion,
      );

      final savedAfterRollback =
          jsonDecode(await storeFile.readAsString()) as Map<String, dynamic>;
      expect(savedAfterRollback['config'], isNull);
      expect(savedAfterRollback['pendingVerification'], isFalse);
      expect(savedAfterRollback['consecutiveFailures'], 0);

      await storeFile.writeAsString(
        jsonEncode({
          'lastFetchedMs': DateTime.utc(2026, 12, 30, 9, 0).millisecondsSinceEpoch,
          'pendingVerification': false,
          'consecutiveFailures': 0,
          'config': {
            'schemaVersion': 1,
            'VISIONOS': {'clientVersion': '1.88'},
          },
        }),
      );

      final stableService = RemoteConfigService(
        directoryProvider: () async => tempDir,
        applyNativeConfig: (_) async => true,
        resetNativeConfig: () async {
          resetCalls++;
          return true;
        },
      );
      expect(
        await stableService.hydrateCachedConfig(currentVersionCode: 10),
        isTrue,
      );
      await stableService.markBootStable();
      expect(
        await stableService.hydrateCachedConfig(currentVersionCode: 10),
        isTrue,
      );
      await stableService.markBootStable();
      expect(resetCalls, 1);
      expect(InnertubeContext.visionOsClientVersion, '1.88');
    });

    test('rolls back when applyNativeConfig throws during refresh', () async {
      var resetCalls = 0;
      final service = RemoteConfigService(
        directoryProvider: () async => tempDir,
        httpClient: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'schemaVersion': 1,
                'WEB': {'clientVersion': '2.20261230.99.00'},
              }),
            ),
            200,
          ),
        ),
        applyNativeConfig: (_) async => throw StateError('bridge failed'),
        resetNativeConfig: () async {
          resetCalls++;
          return true;
        },
      );

      final result = await service.refreshIfDue(
        configUri: Uri.parse('https://example.com/engine_config.json'),
        currentVersionCode: 10,
      );
      expect(result, isFalse);
      expect(resetCalls, 1);
      expect(
        InnertubeContext.webClientVersion,
        InnertubeContext.defaultWebClientVersion,
      );
    });

    test('rolls back stale incompatible cached config after app upgrade', () async {
      var resetCalls = 0;
      final storeFile = File('${tempDir.path}/${RemoteConfigService.storeFileName}');
      await storeFile.writeAsString(
        jsonEncode({
          'lastFetchedMs': DateTime.utc(2026, 12, 30, 8, 0).millisecondsSinceEpoch,
          'pendingVerification': false,
          'consecutiveFailures': 0,
          'config': {
            'schemaVersion': 1,
            'maxAppVersionCode': 10,
            'ANDROID': {'clientVersion': '20.50.0'},
          },
        }),
      );
      InnertubeContext.applyRemoteConfig({
        'ANDROID': {'clientVersion': '20.50.0'},
      });

      final service = RemoteConfigService(
        directoryProvider: () async => tempDir,
        resetNativeConfig: () async {
          resetCalls++;
          return true;
        },
      );

      expect(
        await service.hydrateCachedConfig(currentVersionCode: 11),
        isFalse,
      );
      expect(resetCalls, 1);
      expect(
        InnertubeContext.androidClientVersion,
        InnertubeContext.defaultAndroidClientVersion,
      );
      final saved =
          jsonDecode(await storeFile.readAsString()) as Map<String, dynamic>;
      expect(saved['config'], isNull);
    });

    test('replacing remote config clears keys removed in newer snapshot', () async {
      var step = 0;
      final service = RemoteConfigService(
        directoryProvider: () async => tempDir,
        httpClient: MockClient((_) async {
          step++;
          final payload = step == 1
              ? {
                  'schemaVersion': 1,
                  'WEB': {'clientVersion': '2.20261230.01.00'},
                  'ANDROID': {'clientVersion': '20.88.0'},
                }
              : {
                  'schemaVersion': 1,
                  'ANDROID': {'clientVersion': '20.99.0'},
                };
          return http.Response.bytes(utf8.encode(jsonEncode(payload)), 200);
        }),
      );
      final uri = Uri.parse('https://example.com/engine_config.json');

      expect(
        await service.refreshIfDue(
          configUri: uri,
          currentVersionCode: 10,
          force: true,
        ),
        isTrue,
      );
      expect(InnertubeContext.webClientVersion, '2.20261230.01.00');
      expect(InnertubeContext.androidClientVersion, '20.88.0');

      expect(
        await service.refreshIfDue(
          configUri: uri,
          currentVersionCode: 10,
          force: true,
        ),
        isTrue,
      );
      expect(
        InnertubeContext.webClientVersion,
        InnertubeContext.defaultWebClientVersion,
      );
      expect(InnertubeContext.androidClientVersion, '20.99.0');
    });
  });
}
