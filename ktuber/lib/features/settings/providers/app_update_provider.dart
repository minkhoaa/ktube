import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/update/app_update_info.dart';
import '../../../core/update/app_update_service.dart';
import 'settings_provider.dart';

enum AppUpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  readyToInstall,
  needsInstallPermission,
  error,
}

class AppUpdateState {
  final AppUpdateStatus status;
  final AppVersionInfo? currentVersion;
  final AppUpdateManifest? availableUpdate;
  final RemoteApkAsset? selectedAsset;
  final double downloadProgress;
  final String? downloadedApkPath;
  final String? errorMessage;

  const AppUpdateState({
    this.status = AppUpdateStatus.idle,
    this.currentVersion,
    this.availableUpdate,
    this.selectedAsset,
    this.downloadProgress = 0,
    this.downloadedApkPath,
    this.errorMessage,
  });

  bool get isBusy =>
      status == AppUpdateStatus.checking ||
      status == AppUpdateStatus.downloading ||
      status == AppUpdateStatus.verifying;

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    AppVersionInfo? currentVersion,
    AppUpdateManifest? availableUpdate,
    bool clearAvailableUpdate = false,
    RemoteApkAsset? selectedAsset,
    bool clearSelectedAsset = false,
    double? downloadProgress,
    String? downloadedApkPath,
    bool clearDownloadedApkPath = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) => AppUpdateState(
    status: status ?? this.status,
    currentVersion: currentVersion ?? this.currentVersion,
    availableUpdate: clearAvailableUpdate
        ? null
        : (availableUpdate ?? this.availableUpdate),
    selectedAsset: clearSelectedAsset
        ? null
        : (selectedAsset ?? this.selectedAsset),
    downloadProgress: downloadProgress ?? this.downloadProgress,
    downloadedApkPath: clearDownloadedApkPath
        ? null
        : (downloadedApkPath ?? this.downloadedApkPath),
    errorMessage: clearErrorMessage
        ? null
        : (errorMessage ?? this.errorMessage),
  );
}

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final service = AppUpdateService();
  ref.onDispose(service.dispose);
  return service;
});

class AppUpdateNotifier extends StateNotifier<AppUpdateState> {
  static const Duration autoCheckInterval = Duration(hours: 12);

  final Ref _ref;
  final AppUpdateService _service;
  final DateTime Function() _clock;
  int _generation = 0;
  AppUpdateCancelToken? _activeCancelToken;
  String? _latestRemoteConfigUrl;

  String? get latestRemoteConfigUrl => _latestRemoteConfigUrl;

  AppUpdateNotifier(
    this._ref,
    this._service, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       super(const AppUpdateState()) {
    unawaited(loadCurrentVersion());
  }

  Future<void> loadCurrentVersion() async {
    try {
      final info = await _service.getCurrentVersionInfo();
      if (mounted) {
        state = state.copyWith(currentVersion: info);
      }
    } catch (_) {}
  }

  Future<bool> checkForUpdate({bool silent = false}) async {
    if (state.isBusy) return false;
    final settings = _ref.read(settingsProvider);
    final url = settings.updateManifestUrl.trim();
    if (url.isEmpty) {
      if (!silent) {
        state = state.copyWith(
          status: AppUpdateStatus.error,
          errorMessage:
              'Chưa cấu hình URL nguồn cập nhật (version.json) trong Cài đặt.',
        );
      }
      return false;
    }
    if (silent) {
      if (!settings.autoCheckUpdates) return false;
      final nowMs = _clock().millisecondsSinceEpoch;
      if (settings.lastUpdateCheckMs > 0 &&
          nowMs - settings.lastUpdateCheckMs <
              autoCheckInterval.inMilliseconds) {
        return false;
      }
    }

    final gen = ++_generation;
    state = state.copyWith(
      status: AppUpdateStatus.checking,
      clearErrorMessage: true,
    );

    try {
      final result = await _service.checkForUpdate(url);
      if (!mounted || gen != _generation) return false;
      _ref
          .read(settingsProvider.notifier)
          .markUpdateChecked(_clock().millisecondsSinceEpoch);
      _latestRemoteConfigUrl = result.manifest.remoteConfigUrl;
      if (result.hasUpdate) {
        state = state.copyWith(
          status: AppUpdateStatus.available,
          currentVersion: result.currentVersion,
          availableUpdate: result.manifest,
          selectedAsset: result.matchingAsset,
          clearErrorMessage: true,
        );
        return true;
      }
      state = state.copyWith(
        status: AppUpdateStatus.upToDate,
        currentVersion: result.currentVersion,
        clearAvailableUpdate: true,
        clearSelectedAsset: true,
        clearErrorMessage: true,
      );
      return false;
    } catch (e) {
      if (!mounted || gen != _generation) return false;
      if (silent) {
        state = state.copyWith(
          status: AppUpdateStatus.idle,
          clearErrorMessage: true,
        );
      } else {
        state = state.copyWith(
          status: AppUpdateStatus.error,
          errorMessage: e.toString().replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), ''),
        );
      }
      return false;
    }
  }

  Future<void> downloadAndInstall() async {
    final manifest = state.availableUpdate;
    final asset = state.selectedAsset;
    if (manifest == null || asset == null || state.isBusy) return;

    final gen = ++_generation;
    _activeCancelToken?.cancel();
    final cancelToken = AppUpdateCancelToken();
    _activeCancelToken = cancelToken;
    state = state.copyWith(
      status: AppUpdateStatus.downloading,
      downloadProgress: 0,
      clearErrorMessage: true,
    );

    try {
      final path = await _service.downloadAndVerifyApk(
        asset,
        versionCode: manifest.versionCode,
        cancelToken: cancelToken,
        isCancelled: () => cancelToken.isCancelled || gen != _generation || !mounted,
        onProgress: (p) {
          if (mounted && gen == _generation) {
            state = state.copyWith(downloadProgress: p);
          }
        },
        onVerifying: () {
          if (mounted && gen == _generation) {
            state = state.copyWith(
              status: AppUpdateStatus.verifying,
              downloadProgress: 1.0,
            );
          }
        },
      );
      if (!mounted || gen != _generation) return;
      state = state.copyWith(
        status: AppUpdateStatus.readyToInstall,
        downloadedApkPath: path,
        downloadProgress: 1.0,
      );
      await _launchInstaller(path, gen);
    } on AppUpdateDownloadCancelledException {
      if (!mounted || gen != _generation) return;
      state = state.copyWith(
        status: AppUpdateStatus.available,
        downloadProgress: 0,
        clearErrorMessage: true,
      );
    } catch (e) {
      if (!mounted || gen != _generation) return;
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: e.toString().replaceFirst(RegExp(r'^[A-Za-z]+(?:Exception|Error):\s*'), ''),
      );
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }

  void cancelDownload() {
    if (state.status != AppUpdateStatus.downloading) return;
    _activeCancelToken?.cancel();
    _activeCancelToken = null;
    _generation++;
    state = state.copyWith(
      status: AppUpdateStatus.available,
      downloadProgress: 0,
      clearErrorMessage: true,
    );
  }

  @override
  void dispose() {
    _activeCancelToken?.cancel();
    _activeCancelToken = null;
    super.dispose();
  }

  Future<void> openInstallPermissionSettings() async {
    await _service.openInstallUnknownAppsSettings();
  }

  Future<void> resumeInstallIfPermissionGranted() async {
    if (state.status != AppUpdateStatus.needsInstallPermission) return;
    final path = state.downloadedApkPath;
    if (path == null || path.isEmpty) return;
    final gen = _generation;
    final allowed = await _service.canInstallPackages();
    if (!mounted ||
        gen != _generation ||
        state.status != AppUpdateStatus.needsInstallPermission) {
      return;
    }
    if (allowed) {
      await _launchInstaller(path, gen);
    }
  }

  Future<void> retryInstallDownloadedApk() async {
    final path = state.downloadedApkPath;
    if (path == null || path.isEmpty) return;
    await _launchInstaller(path, _generation);
  }

  Future<void> _launchInstaller(String apkPath, int gen) async {
    final result = await _service.installDownloadedApk(apkPath);
    if (!mounted || gen != _generation) return;
    switch (result) {
      case ApkInstallResult.launched:
        state = state.copyWith(
          status: AppUpdateStatus.readyToInstall,
          clearErrorMessage: true,
        );
      case ApkInstallResult.needsPermission:
        state = state.copyWith(
          status: AppUpdateStatus.needsInstallPermission,
          clearErrorMessage: true,
        );
      case ApkInstallResult.invalidPackage:
        state = state.copyWith(
          status: AppUpdateStatus.error,
          errorMessage:
              'Gói APK không hợp lệ hoặc chữ ký không khớp với phiên bản đang cài.',
        );
      case ApkInstallResult.failed:
        state = state.copyWith(
          status: AppUpdateStatus.error,
          errorMessage: 'Không thể mở trình cài đặt gói của Android.',
        );
    }
  }

  void dismiss() {
    if (state.isBusy) return;
    state = state.copyWith(
      status: AppUpdateStatus.idle,
      clearErrorMessage: true,
    );
  }
}

final appUpdateProvider =
    StateNotifierProvider<AppUpdateNotifier, AppUpdateState>((ref) {
      return AppUpdateNotifier(ref, ref.watch(appUpdateServiceProvider));
    });
