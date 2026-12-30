import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/update/app_update_info.dart';
import 'package:ktuber/core/update/app_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final hash = 'a' * 64;
  for (final size in [0, -10, 'abc', null, 1.5]) {
    test('rejects explicit invalid APK size: $size', () async {
      expect(
        () => AppUpdateManifest.fromJson({
          'versionName': '1',
          'versionCode': 1,
          'apks': {
            'universal': {'file': 'a.apk', 'sha256': hash, 'sizeBytes': size},
          },
        }, manifestUri: Uri.parse('https://example.org/version.json')),
        throwsFormatException,
      );
      if (size is! int) return;
      final service = AppUpdateService(
        cacheDirectoryProvider: () =>
            fail('must reject before disk or network'),
      );
      addTearDown(service.dispose);
      await expectLater(
        service.downloadAndVerifyApk(
          RemoteApkAsset(
            abi: 'universal',
            file: 'a.apk',
            url: 'https://example.org/a.apk',
            sha256: hash,
            sizeBytes: size,
          ),
          versionCode: 1,
        ),
        throwsFormatException,
      );
    });
  }

  test('enforces HTTPS-only for manifest, base, asset, and remoteConfig URLs', () async {
    final validManifestUri = Uri.parse('https://example.org/releases/version.json');
    expect(
      () => AppUpdateManifest.fromJson(
        {'versionName': '1.0.0', 'versionCode': 1, 'apks': {}},
        manifestUri: Uri.parse('http://example.org/version.json'),
      ),
      throwsFormatException,
    );
    expect(
      () => AppUpdateManifest.fromJson(
        {
          'versionName': '1.0.0',
          'versionCode': 1,
          'baseDownloadUrl': 'http://example.org/downloads',
          'apks': {},
        },
        manifestUri: validManifestUri,
      ),
      throwsFormatException,
    );
    expect(
      () => AppUpdateManifest.fromJson(
        {
          'versionName': '1.0.0',
          'versionCode': 1,
          'apks': {
            'universal': {
              'url': 'http://example.org/app.apk',
              'file': 'app.apk',
              'sha256': hash,
            },
          },
        },
        manifestUri: validManifestUri,
      ),
      throwsFormatException,
    );
    expect(
      () => AppUpdateManifest.fromJson(
        {
          'versionName': '1.0.0',
          'versionCode': 1,
          'remoteConfigUrl': 'http://example.org/engine_config.json',
          'apks': {},
        },
        manifestUri: validManifestUri,
      ),
      throwsFormatException,
    );
    expect(
      () => AppUpdateManifest.fromJson(
        {
          'versionName': '1.0.0',
          'versionCode': 1,
          'remoteConfigUrl': 42,
          'apks': {},
        },
        manifestUri: validManifestUri,
      ),
      throwsFormatException,
    );

    final service = AppUpdateService(
      httpClient: MockClient((_) => fail('must reject HTTP before network')),
      cacheDirectoryProvider: () => fail('must reject HTTP before disk'),
    );
    addTearDown(service.dispose);
    await expectLater(
      service.checkForUpdate('http://example.org/version.json'),
      throwsFormatException,
    );
    await expectLater(
      service.downloadAndVerifyApk(
        RemoteApkAsset(
          abi: 'universal',
          file: 'a.apk',
          url: 'http://example.org/a.apk',
          sha256: hash,
        ),
        versionCode: 2,
      ),
      throwsFormatException,
    );
  });

  test('parses and resolves optional remoteConfigUrl against manifestUri', () {
    final manifestUri = Uri.parse('https://example.org/releases/version.json');
    final relative = AppUpdateManifest.fromJson(
      {
        'versionName': '1.0.0',
        'versionCode': 1,
        'remoteConfigUrl': 'engine_config.json',
        'apks': {},
      },
      manifestUri: manifestUri,
    );
    expect(
      relative.remoteConfigUrl,
      'https://example.org/releases/engine_config.json',
    );

    final absolute = AppUpdateManifest.fromJson(
      {
        'versionName': '1.0.0',
        'versionCode': 1,
        'remoteConfigUrl': 'https://cdn.example.org/cfg/engine_config.json',
        'apks': {},
      },
      manifestUri: manifestUri,
    );
    expect(
      absolute.remoteConfigUrl,
      'https://cdn.example.org/cfg/engine_config.json',
    );

    final blank = AppUpdateManifest.fromJson(
      {
        'versionName': '1.0.0',
        'versionCode': 1,
        'remoteConfigUrl': '   ',
        'apks': {},
      },
      manifestUri: manifestUri,
    );
    expect(blank.remoteConfigUrl, isNull);
  });

  test('cancels in-flight download, cleans stale files and .part file', () async {
    final tempDir = await Directory.systemTemp.createTemp('ktuber_update_cancel');
    addTearDown(() => tempDir.delete(recursive: true));
    final updatesDir = Directory('${tempDir.path}/updates');
    await updatesDir.create(recursive: true);
    final staleApk = File('${updatesDir.path}/old.apk')..writeAsStringSync('old');
    final stalePart = File('${updatesDir.path}/old.apk.part')
      ..writeAsStringSync('part');

    var cancelled = false;
    final streamController = StreamController<List<int>>();
    final client = MockClient.streaming((request, bodyStream) async {
      return http.StreamedResponse(
        streamController.stream,
        200,
        contentLength: 100,
      );
    });
    final service = AppUpdateService(
      httpClient: client,
      cacheDirectoryProvider: () async => tempDir,
    );
    addTearDown(service.dispose);

    final downloadFuture = service.downloadAndVerifyApk(
      RemoteApkAsset(
        abi: 'arm64-v8a',
        file: 'app.apk',
        url: 'https://example.org/app.apk',
        sha256: hash,
      ),
      versionCode: 9,
      isCancelled: () => cancelled,
    );

    streamController.add(utf8.encode('chunk-1'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    cancelled = true;
    streamController.add(utf8.encode('chunk-2'));
    await streamController.close();

    await expectLater(
      downloadFuture,
      throwsA(isA<AppUpdateDownloadCancelledException>()),
    );
    expect(staleApk.existsSync(), isFalse);
    expect(stalePart.existsSync(), isFalse);
    expect(
      updatesDir.listSync().whereType<File>(),
      isEmpty,
    );
  });

  test('maps PlatformException codes from installApk method channel', () async {
    const channel = MethodChannel('com.ktuber/system_player');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    var errorCode = 'invalid';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canInstallPackages') return true;
      if (call.method == 'installApk') {
        throw PlatformException(code: errorCode, message: 'bad package');
      }
      return null;
    });

    final service = AppUpdateService();
    addTearDown(service.dispose);

    expect(
      await service.installDownloadedApk('/tmp/bad.apk'),
      ApkInstallResult.invalidPackage,
    );

    errorCode = 'io_error';
    expect(
      await service.installDownloadedApk('/tmp/bad.apk'),
      ApkInstallResult.failed,
    );
  });
}
