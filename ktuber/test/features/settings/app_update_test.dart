import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/core/update/app_update_info.dart';
import 'package:ktuber/core/update/app_update_service.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/settings/presentation/widgets/app_update_dialog.dart';
import 'package:ktuber/features/settings/providers/app_update_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

class _MemorySettingsStore extends Fake implements SettingsStore {
  Map<String, Object?> values = {...SettingsStore.defaults};

  @override
  Future<Map<String, Object?>> load() async => Map.unmodifiable(values);

  @override
  Future<Map<String, Object?>> save(Map<String, Object?> changes) async {
    values = {...values, ...changes};
    return load();
  }
}

void main() {
  group('AppUpdateManifest parsing & ABI selection', () {
    test('resolves relative APK file URLs and selects matching ABI', () {
      final manifest = AppUpdateManifest.fromJson(
        {
          'versionName': '1.2.0',
          'versionCode': 5,
          'version': '1.2.0+5',
          'changelog': '- Đồng bộ lịch sử xem\n- Sửa lỗi phát nền',
          'minSupportedVersionCode': 3,
          'apks': {
            'arm64-v8a': {
              'file': 'KTuber-v1.2.0+5-arm64-v8a.apk',
              'sha256': 'ABCD' * 16,
              'sizeBytes': 22020096,
            },
            'x86_64': {
              'file': 'KTuber-v1.2.0+5-x86_64.apk',
              'sha256': '1234' * 16,
              'sizeBytes': 25165824,
            },
          },
        },
        manifestUri: Uri.parse(
          'https://example.com/releases/latest/download/version.json',
        ),
      );

      expect(manifest.isNewerThan(4), isTrue);
      expect(manifest.isNewerThan(5), isFalse);
      expect(manifest.isForcedFor(2), isTrue);
      expect(manifest.isForcedFor(3), isFalse);
      expect(
        const AppVersionInfo(versionName: '1.0.0', versionCode: 4).displayLabel,
        'v1.0.0 (build 4)',
      );

      final arm64 = manifest.selectApkForAbis(['arm64-v8a', 'armeabi-v7a']);
      expect(arm64, isNotNull);
      expect(
        arm64!.url,
        'https://example.com/releases/latest/download/KTuber-v1.2.0+5-arm64-v8a.apk',
      );
      expect(arm64.sha256, 'abcd' * 16);
      expect(arm64.formattedSize, '21.0 MB');

      final x64 = manifest.selectApkForAbis(['x86_64']);
      expect(x64?.abi, 'x86_64');
    });
  });

  group('AppUpdateService download & SHA-256 verification', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ktuber_update_test');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'rejects missing or malformed hashes and mismatched declared lengths',
      () async {
        final bytes = utf8.encode('apk');
        var requests = 0;
        final service = AppUpdateService(
          httpClient: MockClient((_) async {
            requests++;
            return http.Response.bytes(bytes, 200);
          }),
          cacheDirectoryProvider: () async => tempDir,
        );
        addTearDown(service.dispose);
        Future<String> download(String? hash, int size) =>
            service.downloadAndVerifyApk(
              RemoteApkAsset(
                abi: 'universal',
                file: 'a.apk',
                url: 'https://trusted.example/a.apk',
                sha256: hash,
                sizeBytes: size,
              ),
              versionCode: 3,
            );
        for (final hash in [null, '', 'abcd', 'z' * 64]) {
          expect(
            () => AppUpdateManifest.fromJson({
              'versionName': '3',
              'versionCode': 3,
              'apks': {
                'universal': {'file': 'a.apk', 'sha256': hash},
              },
            }, manifestUri: Uri.parse('https://trusted.example/version.json')),
            throwsFormatException,
          );
          await expectLater(
            download(hash, bytes.length),
            throwsFormatException,
          );
        }
        expect(
          requests,
          0,
          reason: 'Reject unverified artifacts before download',
        );
        for (final size in [bytes.length - 1, bytes.length + 1]) {
          await expectLater(
            download(sha256.convert(bytes).toString(), size),
            throwsStateError,
          );
        }
        expect(tempDir.listSync(recursive: true).whereType<File>(), isEmpty);
      },
    );

    test('downloads APK, verifies matching SHA-256, and rejects tampered APK', () async {
      final apkBytes = utf8.encode('fake-apk-binary-payload-for-test');
      final validSha = sha256.convert(apkBytes).toString();
      final httpClient = MockClient((req) async {
        return http.Response.bytes(apkBytes, 200);
      });

      final service = AppUpdateService(
        httpClient: httpClient,
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(service.dispose);

      var sawVerify = false;
      final progressEvents = <double>[];
      final savedPath = await service.downloadAndVerifyApk(
        RemoteApkAsset(
          abi: 'arm64-v8a',
          file: 'KTuber-v1.1.0+2-arm64-v8a.apk',
          url: 'https://example.com/KTuber-v1.1.0+2-arm64-v8a.apk',
          sha256: validSha,
          sizeBytes: apkBytes.length,
        ),
        versionCode: 2,
        onProgress: progressEvents.add,
        onVerifying: () => sawVerify = true,
      );

      expect(sawVerify, isTrue);
      expect(progressEvents, isNotEmpty);
      expect(File(savedPath).existsSync(), isTrue);
      expect(File(savedPath).readAsBytesSync(), apkBytes);

      await expectLater(
        service.downloadAndVerifyApk(
          const RemoteApkAsset(
            abi: 'arm64-v8a',
            file: 'KTuber-v1.1.0+3-arm64-v8a.apk',
            url: 'https://example.com/KTuber-v1.1.0+3-arm64-v8a.apk',
            sha256: '0000000000000000000000000000000000000000000000000000000000000000',
          ),
          versionCode: 3,
        ),
        throwsA(isA<StateError>()),
      );
      expect(
        File('${tempDir.path}/updates/ktuber-update-3.apk').existsSync(),
        isFalse,
      );
    });
  });

  group('AppUpdateNotifier & SettingsScreen UI', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ktuber_update_ui');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test('checks manifest, respects 12h silent throttle, downloads & handles permission flow', () async {
      final apkBytes = utf8.encode('ktuber-release-apk-v2');
      final validSha = sha256.convert(apkBytes).toString();
      var canInstall = false;
      var openedSettings = 0;
      String? installedPath;

      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('version.json')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'versionName': '1.1.0',
                'versionCode': 2,
                'changelog': 'Cải tiến đồng bộ tài khoản',
                'apks': {
                  'arm64-v8a': {
                    'file': 'KTuber-v1.1.0+2-arm64-v8a.apk',
                    'sha256': validSha,
                    'sizeBytes': apkBytes.length,
                  },
                },
              }),
            ),
            200,
          );
        }
        return http.Response.bytes(apkBytes, 200);
      });

      final service = AppUpdateService(
        httpClient: mockHttp,
        versionInfoProvider: () async => const AppVersionInfo(
          versionName: '1.0.0',
          versionCode: 1,
          supportedAbis: ['arm64-v8a'],
        ),
        cacheDirectoryProvider: () async => tempDir,
        canInstallPackagesOverride: () async => canInstall,
        openInstallSettingsOverride: () async {
          openedSettings++;
          return true;
        },
        installApkOverride: (path) async {
          installedPath = path;
          return true;
        },
      );
      addTearDown(service.dispose);

      var now = DateTime(2026, 12, 25, 12, 0);
      final settingsStore = SettingsStore(directoryProvider: () async => tempDir);
      final container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(settingsStore),
          appUpdateServiceProvider.overrideWithValue(service),
          appUpdateProvider.overrideWith(
            (ref) => AppUpdateNotifier(ref, service, clock: () => now),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).ready;
      container
          .read(settingsProvider.notifier)
          .setUpdateManifestUrl('https://updates.example.com/version.json');

      final notifier = container.read(appUpdateProvider.notifier);
      final found = await notifier.checkForUpdate(silent: true);
      expect(found, isTrue);
      expect(container.read(appUpdateProvider).status, AppUpdateStatus.available);

      final saved = await settingsStore.load();
      expect(saved['lastUpdateCheckMs'], now.millisecondsSinceEpoch);
      expect(saved['updateManifestUrl'], 'https://updates.example.com/version.json');

      now = now.add(const Duration(hours: 2));
      expect(await notifier.checkForUpdate(silent: true), isFalse);

      await notifier.downloadAndInstall();
      expect(
        container.read(appUpdateProvider).status,
        AppUpdateStatus.needsInstallPermission,
      );
      expect(installedPath, isNull);

      await notifier.openInstallPermissionSettings();
      expect(openedSettings, 1);

      canInstall = true;
      await notifier.retryInstallDownloadedApk();
      expect(
        container.read(appUpdateProvider).status,
        AppUpdateStatus.readyToInstall,
      );
      expect(installedPath, isNotNull);
      expect(File(installedPath!).existsSync(), isTrue);
    });

    testWidgets('SettingsScreen checks update and opens AppUpdateDialog', (
      tester,
    ) async {
      final apkBytes = utf8.encode('apk-bytes');
      final validSha = sha256.convert(apkBytes).toString();
      final service = AppUpdateService(
        httpClient: MockClient((req) async {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'versionName': '1.2.0',
                'versionCode': 3,
                'changelog': 'Bản cập nhật tự động mới',
                'apks': {
                  'arm64-v8a': {
                    'file': 'KTuber-v1.2.0+3-arm64-v8a.apk',
                    'sha256': validSha,
                    'sizeBytes': 22000000,
                  },
                },
              }),
            ),
            200,
          );
        }),
        versionInfoProvider: () async => const AppVersionInfo(
          versionName: '1.0.0',
          versionCode: 1,
          supportedAbis: ['arm64-v8a'],
        ),
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(service.dispose);

      final settingsStore = _MemorySettingsStore();
      final container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(settingsStore),
          appUpdateServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).ready;
      container
          .read(settingsProvider.notifier)
          .setUpdateManifestUrl('https://updates.example.com/version.json');
      await container.read(appUpdateProvider.notifier).loadCurrentVersion();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cập nhật ứng dụng'), findsOneWidget);
      expect(find.text('Kiểm tra cập nhật'), findsOneWidget);

      await tester.tap(find.text('Kiểm tra cập nhật'));
      await tester.pumpAndSettle();

      expect(find.byType(AppUpdateDialog), findsOneWidget);
      expect(find.text('Bản cập nhật mới v1.2.0'), findsOneWidget);
      expect(find.text('Bản cập nhật tự động mới'), findsOneWidget);
      expect(find.text('Cập nhật ngay'), findsOneWidget);
    });

    test('cancelDownload returns to available without error and deletes .part', () async {
      final streamController = StreamController<List<int>>();
      final validSha = 'a' * 64;
      final service = AppUpdateService(
        httpClient: MockClient.streaming((request, bodyStream) async {
          if (request.url.path.endsWith('version.json')) {
            final payload = utf8.encode(
              jsonEncode({
                'versionName': '1.3.0',
                'versionCode': 4,
                'apks': {
                  'arm64-v8a': {
                    'file': 'KTuber-v1.3.0+4-arm64-v8a.apk',
                    'sha256': validSha,
                    'sizeBytes': 1024,
                  },
                },
              }),
            );
            return http.StreamedResponse(Stream.value(payload), 200);
          }
          return http.StreamedResponse(
            streamController.stream,
            200,
            contentLength: 1024,
          );
        }),
        versionInfoProvider: () async => const AppVersionInfo(
          versionName: '1.0.0',
          versionCode: 1,
          supportedAbis: ['arm64-v8a'],
        ),
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(service.dispose);

      final settingsStore = SettingsStore(directoryProvider: () async => tempDir);
      final container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(settingsStore),
          appUpdateServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).ready;
      container
          .read(settingsProvider.notifier)
          .setUpdateManifestUrl('https://updates.example.com/version.json');
      final notifier = container.read(appUpdateProvider.notifier);
      expect(await notifier.checkForUpdate(), isTrue);

      final downloadFuture = notifier.downloadAndInstall();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      streamController.add(utf8.encode('partial-data'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(container.read(appUpdateProvider).status, AppUpdateStatus.downloading);
      notifier.cancelDownload();
      expect(container.read(appUpdateProvider).status, AppUpdateStatus.available);
      expect(container.read(appUpdateProvider).downloadProgress, 0);
      expect(container.read(appUpdateProvider).errorMessage, isNull);

      await downloadFuture.timeout(const Duration(seconds: 2));
      await streamController.close();

      expect(container.read(appUpdateProvider).status, AppUpdateStatus.available);
      expect(container.read(appUpdateProvider).errorMessage, isNull);
      final updatesDir = Directory('${tempDir.path}/updates');
      expect(
        updatesDir.existsSync()
            ? updatesDir.listSync().whereType<File>().toList()
            : <File>[],
        isEmpty,
      );
    });

    test('surfaces distinct Vietnamese error for invalid APK package', () async {
      final apkBytes = utf8.encode('signed-with-wrong-key');
      final validSha = sha256.convert(apkBytes).toString();
      final service = AppUpdateService(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('version.json')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'versionName': '1.4.0',
                  'versionCode': 5,
                  'apks': {
                    'arm64-v8a': {
                      'file': 'KTuber-v1.4.0+5-arm64-v8a.apk',
                      'sha256': validSha,
                      'sizeBytes': apkBytes.length,
                    },
                  },
                }),
              ),
              200,
            );
          }
          return http.Response.bytes(apkBytes, 200);
        }),
        versionInfoProvider: () async => const AppVersionInfo(
          versionName: '1.0.0',
          versionCode: 1,
          supportedAbis: ['arm64-v8a'],
        ),
        cacheDirectoryProvider: () async => tempDir,
        canInstallPackagesOverride: () async => true,
        installApkOverride: (_) async =>
            throw PlatformException(code: 'invalid', message: 'bad sig'),
      );
      addTearDown(service.dispose);

      final settingsStore = SettingsStore(directoryProvider: () async => tempDir);
      final container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(settingsStore),
          appUpdateServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).ready;
      container
          .read(settingsProvider.notifier)
          .setUpdateManifestUrl('https://updates.example.com/version.json');
      final notifier = container.read(appUpdateProvider.notifier);
      expect(await notifier.checkForUpdate(), isTrue);

      await notifier.downloadAndInstall();
      final state = container.read(appUpdateProvider);
      expect(state.status, AppUpdateStatus.error);
      expect(
        state.errorMessage,
        'Gói APK không hợp lệ hoặc chữ ký không khớp với phiên bản đang cài.',
      );
    });

    testWidgets(
      'forced update dialog blocks dismissal and hides Để sau button',
      (tester) async {
        final apkBytes = utf8.encode('forced-apk');
        final validSha = sha256.convert(apkBytes).toString();
        final service = AppUpdateService(
          httpClient: MockClient((req) async {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'versionName': '2.0.0',
                  'versionCode': 10,
                  'minSupportedVersionCode': 5,
                  'apks': {
                    'arm64-v8a': {
                      'file': 'KTuber-v2.0.0+10-arm64-v8a.apk',
                      'sha256': validSha,
                      'sizeBytes': apkBytes.length,
                    },
                  },
                }),
              ),
              200,
            );
          }),
          versionInfoProvider: () async => const AppVersionInfo(
            versionName: '1.0.0',
            versionCode: 2,
            supportedAbis: ['arm64-v8a'],
          ),
          cacheDirectoryProvider: () async => tempDir,
        );
        addTearDown(service.dispose);

        final settingsStore = _MemorySettingsStore();
        final container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(settingsStore),
            appUpdateServiceProvider.overrideWithValue(service),
          ],
        );
        addTearDown(container.dispose);

        await container.read(settingsProvider.notifier).ready;
        container
            .read(settingsProvider.notifier)
            .setUpdateManifestUrl('https://updates.example.com/version.json');
        await container.read(appUpdateProvider.notifier).checkForUpdate();

        late BuildContext rootContext;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (context) {
                  rootContext = context;
                  return const Scaffold(body: SizedBox.shrink());
                },
              ),
            ),
          ),
        );

        unawaited(showAppUpdateDialog(rootContext));
        await tester.pumpAndSettle();

        expect(find.byType(AppUpdateDialog), findsOneWidget);
        expect(find.text('Bắt buộc cập nhật để tiếp tục sử dụng.'), findsOneWidget);
        expect(find.text('Để sau'), findsNothing);

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byType(AppUpdateDialog), findsOneWidget);
      },
    );

    testWidgets(
      'AppUpdateDialog auto-resumes install on app resume after permission grant',
      (tester) async {
        final apkBytes = utf8.encode('resume-apk');
        final validSha = sha256.convert(apkBytes).toString();
        var canInstall = false;
        String? installedPath;

        final service = AppUpdateService(
          httpClient: MockClient((req) async {
            if (req.url.path.endsWith('version.json')) {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'versionName': '1.5.0',
                    'versionCode': 6,
                    'apks': {
                      'arm64-v8a': {
                        'file': 'KTuber-v1.5.0+6-arm64-v8a.apk',
                        'sha256': validSha,
                        'sizeBytes': apkBytes.length,
                      },
                    },
                  }),
                ),
                200,
              );
            }
            return http.Response.bytes(apkBytes, 200);
          }),
          versionInfoProvider: () async => const AppVersionInfo(
            versionName: '1.0.0',
            versionCode: 1,
            supportedAbis: ['arm64-v8a'],
          ),
          cacheDirectoryProvider: () async => tempDir,
          canInstallPackagesOverride: () async => canInstall,
          installApkOverride: (path) async {
            installedPath = path;
            return true;
          },
        );
        addTearDown(service.dispose);

        final settingsStore = _MemorySettingsStore();
        final container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(settingsStore),
            appUpdateServiceProvider.overrideWithValue(service),
          ],
        );
        addTearDown(container.dispose);

        await tester.runAsync(() async {
          await container.read(settingsProvider.notifier).ready;
          container
              .read(settingsProvider.notifier)
              .setUpdateManifestUrl('https://updates.example.com/version.json');
          final notifier = container.read(appUpdateProvider.notifier);
          await notifier.checkForUpdate();
          await notifier.downloadAndInstall();
        });

        expect(
          container.read(appUpdateProvider).status,
          AppUpdateStatus.needsInstallPermission,
        );
        expect(installedPath, isNull);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AppUpdateDialog()),
          ),
        );
        await tester.pumpAndSettle();

        canInstall = true;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(
          container.read(appUpdateProvider).status,
          AppUpdateStatus.readyToInstall,
        );
        expect(installedPath, isNotNull);
      },
    );
  });
}
