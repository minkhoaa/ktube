import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/update/remote_config_service.dart';
import '../../player/providers/player_provider.dart';

final remoteConfigServiceProvider = Provider<RemoteConfigService>((ref) {
  return RemoteConfigService(
    applyNativeConfig: (rawJson) async {
      try {
        return await ref
            .read(ktuberPlayerServiceProvider)
            .applyRemoteClientConfig(rawJson);
      } catch (_) {
        return false;
      }
    },
    resetNativeConfig: () async {
      try {
        return await ref
            .read(ktuberPlayerServiceProvider)
            .resetRemoteClientConfig();
      } catch (_) {
        return false;
      }
    },
  );
});

class RemoteConfigController {
  RemoteConfigController(this._service);

  final RemoteConfigService _service;
  int _generation = 0;

  Future<void> hydrateAndRefresh({
    required String manifestUrl,
    required int currentVersionCode,
    String? explicitRemoteConfigUrl,
    bool force = false,
  }) async {
    final generation = ++_generation;
    try {
      await _service.hydrateCachedConfig(
        currentVersionCode: currentVersionCode,
      );
    } catch (_) {}
    if (generation != _generation) return;
    final configUri = RemoteConfigService.deriveConfigUri(
      manifestUrl,
      explicitRemoteConfigUrl: explicitRemoteConfigUrl,
    );
    if (configUri == null) return;
    try {
      await _service.refreshIfDue(
        configUri: configUri,
        currentVersionCode: currentVersionCode,
        force: force,
      );
    } catch (_) {}
  }

  Future<void> markBootStable() async {
    try {
      await _service.markBootStable();
    } catch (_) {}
  }
}

final remoteConfigControllerProvider = Provider<RemoteConfigController>((ref) {
  return RemoteConfigController(ref.watch(remoteConfigServiceProvider));
});
