import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../player/system_player.dart';
import 'app_update_info.dart';

enum ApkInstallResult { launched, needsPermission, invalidPackage, failed }

class AppUpdateDownloadCancelledException implements Exception {
  const AppUpdateDownloadCancelledException();
}

class AppUpdateCancelToken {
  bool _cancelled = false;
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _cancelled;
  Future<void> get onCancel => _completer.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }
}

class UpdateCheckResult {
  final AppVersionInfo currentVersion;
  final AppUpdateManifest manifest;
  final RemoteApkAsset? matchingAsset;

  const UpdateCheckResult({
    required this.currentVersion,
    required this.manifest,
    required this.matchingAsset,
  });

  bool get hasUpdate =>
      manifest.isNewerThan(currentVersion.versionCode) && matchingAsset != null;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

class AppUpdateService {
  static const Duration _manifestTimeout = Duration(seconds: 15);
  static const Duration _downloadTimeout = Duration(minutes: 5);

  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final Future<AppVersionInfo> Function()? _versionInfoProvider;
  final Future<Directory> Function()? _cacheDirectoryProvider;
  final Future<bool> Function()? _canInstallPackagesOverride;
  final Future<bool> Function()? _openInstallSettingsOverride;
  final Future<bool> Function(String path)? _installApkOverride;

  AppUpdateService({
    http.Client? httpClient,
    Future<AppVersionInfo> Function()? versionInfoProvider,
    Future<Directory> Function()? cacheDirectoryProvider,
    Future<bool> Function()? canInstallPackagesOverride,
    Future<bool> Function()? openInstallSettingsOverride,
    Future<bool> Function(String path)? installApkOverride,
  }) : _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _versionInfoProvider = versionInfoProvider,
       _cacheDirectoryProvider = cacheDirectoryProvider,
       _canInstallPackagesOverride = canInstallPackagesOverride,
       _openInstallSettingsOverride = openInstallSettingsOverride,
       _installApkOverride = installApkOverride;

  void dispose() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  Future<AppVersionInfo> getCurrentVersionInfo() async {
    if (_versionInfoProvider != null) {
      return _versionInfoProvider();
    }
    final raw = await systemPlayer<Map<dynamic, dynamic>>('getAppVersionInfo');
    if (raw == null) {
      return const AppVersionInfo(
        versionName: '1.0.0',
        versionCode: 1,
        supportedAbis: ['arm64-v8a'],
      );
    }
    final versionName = (raw['versionName'] as String?)?.trim();
    final versionCode = (raw['versionCode'] as num?)?.toInt() ?? 1;
    final abis = (raw['supportedAbis'] as List?)
            ?.map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList() ??
        const <String>[];
    return AppVersionInfo(
      versionName: (versionName != null && versionName.isNotEmpty)
          ? versionName
          : '1.0.0',
      versionCode: versionCode > 0 ? versionCode : 1,
      supportedAbis: abis.isEmpty ? const ['arm64-v8a'] : abis,
    );
  }

  Future<bool> canInstallPackages() async {
    if (_canInstallPackagesOverride != null) {
      return _canInstallPackagesOverride();
    }
    return (await systemPlayer<bool>('canInstallPackages')) ?? false;
  }

  Future<bool> openInstallUnknownAppsSettings() async {
    if (_openInstallSettingsOverride != null) {
      return _openInstallSettingsOverride();
    }
    return (await systemPlayer<bool>('openInstallUnknownAppsSettings')) ??
        false;
  }

  Future<UpdateCheckResult> checkForUpdate(String manifestUrl) async {
    final uri = AppUpdateManifest.requireHttpsUri(
      manifestUrl,
      message: 'URL nguồn cập nhật phải sử dụng HTTPS hợp lệ.',
    );

    final current = await getCurrentVersionInfo();
    final response = await _httpClient
        .get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'Cache-Control': 'no-cache',
          },
        )
        .timeout(_manifestTimeout);

    if (response.statusCode != 200) {
      throw HttpException(
        'Không thể tải thông tin cập nhật (HTTP ${response.statusCode}).',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Định dạng version.json không hợp lệ.');
    }

    final manifest = AppUpdateManifest.fromJson(decoded, manifestUri: uri);
    final asset = manifest.selectApkForAbis(current.supportedAbis);
    return UpdateCheckResult(
      currentVersion: current,
      manifest: manifest,
      matchingAsset: asset,
    );
  }

  Future<String> downloadAndVerifyApk(
    RemoteApkAsset asset, {
    required int versionCode,
    void Function(double progress)? onProgress,
    void Function()? onVerifying,
    bool Function()? isCancelled,
    AppUpdateCancelToken? cancelToken,
  }) async {
    bool cancelled() =>
        (cancelToken?.isCancelled ?? false) || (isCancelled?.call() ?? false);
    final expectedSha = RemoteApkAsset.requireSha256(asset.sha256);
    final expectedSize = asset.sizeBytes == null
        ? null
        : RemoteApkAsset.requireSize(asset.sizeBytes);
    final uri = AppUpdateManifest.requireHttpsUri(
      asset.url,
      message: 'Liên kết tải APK phải sử dụng HTTPS hợp lệ.',
    );
    if (cancelled()) {
      throw const AppUpdateDownloadCancelledException();
    }

    final cacheDir = await (_cacheDirectoryProvider ?? getTemporaryDirectory)();
    final updatesDir = Directory('${cacheDir.path}/updates');
    await updatesDir.create(recursive: true);

    try {
      await for (final entity in updatesDir.list()) {
        if (entity is File &&
            (entity.path.endsWith('.apk') || entity.path.endsWith('.part'))) {
          await entity.delete();
        }
      }
    } catch (_) {}

    if (cancelled()) {
      throw const AppUpdateDownloadCancelledException();
    }

    final targetFile = File(
      '${updatesDir.path}/ktuber-update-$versionCode.apk',
    );
    final tempFile = File('${targetFile.path}.part');

    final request = http.Request('GET', uri);
    final streamed = await _httpClient.send(request).timeout(_downloadTimeout);
    if (cancelled()) {
      await streamed.stream.listen((_) {}).cancel();
      throw const AppUpdateDownloadCancelledException();
    }
    if (streamed.statusCode != 200) {
      throw HttpException(
        'Tải bản cập nhật thất bại (HTTP ${streamed.statusCode}).',
      );
    }

    final totalBytes = streamed.contentLength ?? asset.sizeBytes ?? 0;
    var receivedBytes = 0;
    final digestSink = _DigestSink();
    final hashSink = sha256.startChunkedConversion(digestSink);
    final fileSink = tempFile.openWrite();

    final done = Completer<void>();
    late final StreamSubscription<List<int>> subscription;
    subscription = streamed.stream
        .timeout(_downloadTimeout)
        .listen(
          (chunk) {
            if (cancelled()) {
              if (!done.isCompleted) {
                done.completeError(const AppUpdateDownloadCancelledException());
              }
              return;
            }
            fileSink.add(chunk);
            hashSink.add(chunk);
            receivedBytes += chunk.length;
            if (totalBytes > 0 && onProgress != null) {
              onProgress((receivedBytes / totalBytes).clamp(0.0, 1.0));
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!done.isCompleted) {
              done.completeError(error, stackTrace);
            }
          },
          onDone: () {
            if (!done.isCompleted) {
              done.complete();
            }
          },
          cancelOnError: true,
        );

    if (cancelToken != null) {
      unawaited(
        cancelToken.onCancel.then((_) {
          if (!done.isCompleted) {
            done.completeError(const AppUpdateDownloadCancelledException());
          }
        }),
      );
    }

    try {
      await done.future;
      if (cancelled()) {
        throw const AppUpdateDownloadCancelledException();
      }
      await fileSink.flush();
      await fileSink.close();
      hashSink.close();
    } catch (_) {
      await subscription.cancel();
      await fileSink.close();
      if (await tempFile.exists()) await tempFile.delete();
      rethrow;
    }

    if (cancelled()) {
      if (await tempFile.exists()) await tempFile.delete();
      throw const AppUpdateDownloadCancelledException();
    }

    onVerifying?.call();
    final actualSha = digestSink.value?.toString().toLowerCase() ?? '';
    if (expectedSize != null && receivedBytes != expectedSize) {
      await tempFile.delete();
      throw StateError('Kích thước APK không khớp với thông tin cập nhật.');
    }
    if (actualSha != expectedSha) {
      if (await tempFile.exists()) await tempFile.delete();
      throw StateError(
        'File APK không khớp mã kiểm tra SHA-256. Đã hủy để đảm bảo an toàn.',
      );
    }

    if (await targetFile.exists()) await targetFile.delete();
    await tempFile.rename(targetFile.path);
    return targetFile.path;
  }

  Future<ApkInstallResult> installDownloadedApk(String apkPath) async {
    final allowed = await canInstallPackages();
    if (!allowed) {
      return ApkInstallResult.needsPermission;
    }
    try {
      final launched = _installApkOverride != null
          ? await _installApkOverride(apkPath)
          : (await invokeSystemPlayerOrThrow<bool>('installApk', {
                'path': apkPath,
              })) ??
              false;
      return launched ? ApkInstallResult.launched : ApkInstallResult.failed;
    } on PlatformException catch (error) {
      if (error.code == 'invalid') {
        return ApkInstallResult.invalidPackage;
      }
      return ApkInstallResult.failed;
    }
  }
}
