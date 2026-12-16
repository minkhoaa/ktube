import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../navigation/deep_link_handler.dart';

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
  bool _disposed = false;
  bool? _meteredNetwork;
  DateTime? _meteredNetworkAt;
  Future<bool>? _meteredNetworkRequest;

  PipController({MethodChannel? channel, DateTime Function()? clock})
    : _channel = channel ?? _defaultChannel,
      _now = clock ?? DateTime.now {
    try {
      _channel.setMethodCallHandler(_handleMethodCall);
      _activeHandlers[_channel.name] = this;
    } catch (_) {
      // Headless unit tests without ServicesBinding initialized.
    }
  }

  bool get isInPipMode => _isInPipMode;
  Stream<bool> get pipModeStream => _pipModeController.stream;

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onDeepLink') {
      deepLinks.receive(call.arguments);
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
      // No Android intent bridge on other platforms.
    } on PlatformException {
      // A failed initial intent must not prevent subsequent live links.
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

  Future<bool> _systemFlag(String method, [bool? enabled]) async {
    try {
      return await _channel.invokeMethod<bool>(
        method, enabled == null ? null : {'enabled': enabled},
      ) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Returns the last classification immediately and refreshes stale values.
  bool? get cachedMeteredNetwork {
    final cached = _meteredNetwork;
    if (cached != null &&
        (_meteredNetworkAt == null ||
            _now().difference(_meteredNetworkAt!) >= meteredNetworkTtl)) {
      unawaited(_queryMeteredNetwork());
    }
    return cached;
  }

  Future<bool> isMeteredNetwork() {
    final cached = cachedMeteredNetwork;
    return cached == null ? _queryMeteredNetwork() : Future.value(cached);
  }

  void refreshMeteredNetwork() {
    _meteredNetworkAt = null;
    unawaited(_queryMeteredNetwork());
  }

  Future<bool> _queryMeteredNetwork() {
    if (_disposed) return Future.value(false);
    return _meteredNetworkRequest ??= _systemFlag('isMeteredNetwork')
        .then((metered) {
          _meteredNetwork = metered;
          _meteredNetworkAt = _now();
          return metered;
        })
        .whenComplete(() => _meteredNetworkRequest = null);
  }

  Future<bool> hasExternalAudio() => _systemFlag('hasExternalAudio');
  Future<bool> inNativePip() => _systemFlag('isInPipMode');
  Future<bool> setKeepScreenOn(bool enabled) => _systemFlag('setKeepScreenOn', enabled);
  Future<bool> setBackgroundPlaybackEnabled(bool enabled) =>
      _systemFlag('setBackgroundPlaybackEnabled', enabled);

  Future<bool> isPipSupported() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('isPipSupported');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static (int, int) _clampAspectRatio(int aspectRatioWidth, int aspectRatioHeight) {
    // Fallback cleanly to 16:9 whenever EITHER dimension is non-positive so a
    // partial dimension like (0, 1080) or (1920, 0) never collapses to 16:1080
    // or 1920:9 and clamps to an extreme portrait/ultrawide ratio.
    if (aspectRatioWidth <= 0 || aspectRatioHeight <= 0) {
      return (16, 9);
    }
    var width = aspectRatioWidth;
    var height = aspectRatioHeight;
    // Clamp to Android PictureInPictureParams valid aspect ratio bounds
    // (~0.42 to ~2.39) to avoid IllegalArgumentException on ultra-wide or
    // ultra-tall video dimensions.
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
        {
          'width': width,
          'height': height,
        },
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
  }) async {
    try {
      final args = <String, dynamic>{'enabled': enabled};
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
