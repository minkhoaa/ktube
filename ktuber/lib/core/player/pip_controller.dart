import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../navigation/deep_link_handler.dart';

enum PlaybackOwner { none, watch, shorts }

class PlaybackDecisionSnapshot {
  final PlaybackOwner owner;
  final int playGeneration;
  final int lifecycleRevision;
  final int settingsRevision;
  final bool isInPipMode;
  final bool userPauseIntent;

  const PlaybackDecisionSnapshot({
    required this.owner,
    required this.playGeneration,
    required this.lifecycleRevision,
    required this.settingsRevision,
    required this.isInPipMode,
    required this.userPauseIntent,
  });

  bool matches({
    required PlaybackOwner owner,
    required int playGeneration,
    required int lifecycleRevision,
    required int settingsRevision,
    required bool isInPipMode,
    required bool userPauseIntent,
  }) =>
      this.owner == owner &&
      this.playGeneration == playGeneration &&
      this.lifecycleRevision == lifecycleRevision &&
      this.settingsRevision == settingsRevision &&
      this.isInPipMode == isInPipMode &&
      this.userPauseIntent == userPauseIntent;
}

class PipController {
  final deepLinks = DeepLinkHandler();
  static const meteredNetworkTtl = Duration(seconds: 15);
  static const MethodChannel _defaultChannel = MethodChannel(
    'com.ktuber/system_player',
  );

  static final Map<String, PipController> _activeHandlers =
      <String, PipController>{};

  final MethodChannel _channel;
  final DateTime Function() _now;
  final StreamController<bool> _pipModeController =
      StreamController<bool>.broadcast();
  bool _isInPipMode = false;
  void Function(String)? onAction;
  bool _disposed = false;
  bool? _meteredNetwork;
  int? _meteredNetworkRevision;
  DateTime? _meteredNetworkAt;
  Future<({bool metered, int revision})>? _meteredNetworkRequest;
  int _lifecycleRevision = 0;
  int _settingsRevision = 0;
  int _connectivityRevision = 0;

  int get lifecycleRevision => _lifecycleRevision;
  int get settingsRevision => _settingsRevision;
  int get connectivityRevision => _connectivityRevision;

  int bumpLifecycleRevision() => ++_lifecycleRevision;
  int bumpSettingsRevision() => ++_settingsRevision;
  int bumpConnectivityRevision() {
    _connectivityRevision++;
    _meteredNetwork = null;
    _meteredNetworkRevision = null;
    _meteredNetworkAt = null;
    _meteredNetworkRequest = null;
    return _connectivityRevision;
  }

  PipController({MethodChannel? channel, DateTime Function()? clock})
    : _channel = channel ?? _defaultChannel,
      _now = clock ?? DateTime.now {
    try {
      _channel.setMethodCallHandler(_handleMethodCall);
      _activeHandlers[_channel.name] = this;
    } catch (_) {}
  }

  bool get isInPipMode => _isInPipMode;
  Stream<bool> get pipModeStream => _pipModeController.stream;

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onDeepLink') {
      deepLinks.receive(call.arguments);
      return true;
    }
    if (call.method == 'onPipAction' && call.arguments is String) {
      if (!_disposed && _isInPipMode) onAction?.call(call.arguments as String);
      return true;
    }
    if (call.method == 'onPipModeChanged') {
      final args = call.arguments;
      final bool next;
      if (args is Map) {
        next = args['isInPip'] == true;
      } else if (args is bool) {
        next = args;
      } else {
        next = false;
      }
      _setPipMode(next);
      return true;
    }
    return null;
  }

  Future<void> getInitialDeepLink() async {
    try {
      deepLinks.receive(
        await _channel.invokeMethod<Object?>('getInitialDeepLink'),
      );
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  void _setPipMode(bool inPip) {
    if (_disposed) return;
    if (_isInPipMode != inPip) {
      _isInPipMode = inPip;
      if (!_pipModeController.isClosed) {
        _pipModeController.add(inPip);
      }
    }
  }

  Future<bool> _systemFlag(
    String method, [
    bool? enabled,
    bool? detachedRecovery,
  ]) async {
    try {
      return await _channel.invokeMethod<bool>(
            method,
            enabled == null
                ? null
                : {'enabled': enabled, 'detachedRecovery': ?detachedRecovery},
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  bool? get cachedMeteredNetwork {
    final cached = _meteredNetwork;
    if (cached != null &&
        (_meteredNetworkAt == null ||
            _now().difference(_meteredNetworkAt!) >= meteredNetworkTtl)) {
      unawaited(_queryMeteredNetwork());
    }
    return cached;
  }

  ({bool metered, int revision})? get cachedMeteredNetworkSnapshot {
    final cached = cachedMeteredNetwork;
    final rev = _meteredNetworkRevision;
    if (cached == null || rev == null || rev != _connectivityRevision) {
      return null;
    }
    return (metered: cached, revision: rev);
  }

  Future<bool> isMeteredNetwork() async =>
      (await isMeteredNetworkWithRevision()).metered;

  Future<({bool metered, int revision})> isMeteredNetworkWithRevision() {
    final cached = cachedMeteredNetworkSnapshot;
    return cached == null ? _queryMeteredNetwork() : Future.value(cached);
  }

  void refreshMeteredNetwork() {
    bumpConnectivityRevision();
    unawaited(_queryMeteredNetwork());
  }

  Future<({bool metered, int revision})> _queryMeteredNetwork() {
    if (_disposed) {
      return Future.value((metered: false, revision: _connectivityRevision));
    }
    final existing = _meteredNetworkRequest;
    if (existing != null) return existing;
    final requestRevision = _connectivityRevision;
    late final Future<({bool metered, int revision})> request;
    request = _systemFlag('isMeteredNetwork')
        .then((metered) {
          if (_disposed || requestRevision != _connectivityRevision) {
            return (metered: metered, revision: requestRevision);
          }
          if (_meteredNetwork != null && _meteredNetwork != metered) {
            _connectivityRevision++;
          }
          final effectiveRevision = _connectivityRevision;
          _meteredNetwork = metered;
          _meteredNetworkRevision = effectiveRevision;
          _meteredNetworkAt = _now();
          return (metered: metered, revision: effectiveRevision);
        })
        .whenComplete(() {
          if (identical(_meteredNetworkRequest, request)) {
            _meteredNetworkRequest = null;
          }
        });
    _meteredNetworkRequest = request;
    return request;
  }

  Future<bool> hasExternalAudio() => _systemFlag('hasExternalAudio');
  Future<bool> inNativePip() => _systemFlag('isInPipMode');
  Future<bool> setKeepScreenOn(bool enabled) =>
      _systemFlag('setKeepScreenOn', enabled);
  Future<bool> setBackgroundPlaybackEnabled(
    bool enabled, {
    bool detachedRecovery = false,
  }) => _systemFlag('setBackgroundPlaybackEnabled', enabled, detachedRecovery);

  Future<bool> isPipSupported() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('isPipSupported');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static (int, int) _clampAspectRatio(
    int aspectRatioWidth,
    int aspectRatioHeight,
  ) {
    if (aspectRatioWidth <= 0 || aspectRatioHeight <= 0) {
      return (16, 9);
    }
    var width = aspectRatioWidth;
    var height = aspectRatioHeight;
    final ratio = width / height;
    if (ratio > 2.39) {
      width = 239;
      height = 100;
    } else if (ratio < 0.42) {
      width = 42;
      height = 100;
    }
    return (width, height);
  }

  Future<bool> enterPipMode({
    int aspectRatioWidth = 16,
    int aspectRatioHeight = 9,
  }) async {
    try {
      final (width, height) = _clampAspectRatio(
        aspectRatioWidth,
        aspectRatioHeight,
      );

      final bool? result = await _channel.invokeMethod<bool>(
        'enterPictureInPicture',
        {'width': width, 'height': height},
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setAutoPipEnabled({
    required bool enabled,
    int? width,
    int? height,
    int? aspectRatioWidth,
    int? aspectRatioHeight,
    ({bool previous, bool playing, bool next})? actions,
  }) async {
    try {
      final args = <String, dynamic>{
        'enabled': enabled,
        if (actions != null) ...{
          'previous': actions.previous,
          'playing': actions.playing,
          'next': actions.next,
        },
      };
      final rawWidth = width ?? aspectRatioWidth;
      final rawHeight = height ?? aspectRatioHeight;
      if (rawWidth != null &&
          rawWidth > 0 &&
          rawHeight != null &&
          rawHeight > 0) {
        final (clampedWidth, clampedHeight) = _clampAspectRatio(
          rawWidth,
          rawHeight,
        );
        args['width'] = clampedWidth;
        args['height'] = clampedHeight;
      }
      final bool? result = await _channel.invokeMethod<bool>(
        'setAutoPipEnabled',
        args,
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    deepLinks.dispose();
    if (identical(_activeHandlers[_channel.name], this)) {
      _activeHandlers.remove(_channel.name);
      try {
        _channel.setMethodCallHandler(null);
      } catch (_) {}
    }
    if (!_pipModeController.isClosed) {
      unawaited(_pipModeController.close());
    }
  }
}

final pipControllerProvider = Provider<PipController>((ref) {
  final controller = PipController();
  ref.onDispose(controller.dispose);
  return controller;
});

final _pipModeStreamProvider = StreamProvider<bool>((ref) {
  final controller = ref.watch(pipControllerProvider);
  return controller.pipModeStream;
});

final isInPipModeProvider = Provider<bool>((ref) {
  final controller = ref.watch(pipControllerProvider);
  final asyncPip = ref.watch(_pipModeStreamProvider);
  return asyncPip.valueOrNull ?? controller.isInPipMode;
});

final playbackOwnerProvider = StateProvider<PlaybackOwner>(
  (ref) => PlaybackOwner.none,
);
