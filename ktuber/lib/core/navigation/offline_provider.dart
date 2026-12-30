import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../features/player/providers/player_provider.dart'
    show appLifecycleStateProvider;
import 'network_recovery.dart';

export 'network_recovery.dart'
    show RecoveryEvent, RecoveryReason, networkRecoveryProvider;

enum ConnectivityStatus { unknown, checking, offline, online }

final offlineProvider = Provider<bool>(
  (ref) =>
      ref.watch(connectivityControllerProvider) == ConnectivityStatus.offline,
);

final connectivityControllerProvider =
    StateNotifierProvider<ConnectivityController, ConnectivityStatus>((ref) {
      final controller = ConnectivityController(
        ref.read(networkRecoveryProvider.notifier),
        ref.read(reachabilityClientProvider),
      );
      ref.listen(appLifecycleStateProvider, (_, next) {
        controller.setForeground(next == AppLifecycleState.resumed);
      }, fireImmediately: true);
      return controller;
    });

final reachabilityClientProvider = Provider<http.Client Function()>(
  (_) => http.Client.new,
);

class ConnectivityController extends StateNotifier<ConnectivityStatus> {
  ConnectivityController(this._recovery, this._client)
    : super(ConnectivityStatus.unknown);

  static const _control = OptionalMethodChannel('ktuber/connectivity_control');
  static const _events = EventChannel('ktuber/connectivity');
  static const _backoff = [
    Duration(seconds: 2),
    Duration(seconds: 6),
    Duration(seconds: 20),
  ];
  final RecoveryCoordinator _recovery;
  final http.Client Function() _client;

  StreamSubscription<dynamic>? _subscription;
  Timer? _negative;
  Timer? _recheck;
  http.Client? _probe;
  int _checks = 0;
  int _probes = 0;
  int _revision = -1;
  int _generation = 0;
  int? _handle;
  bool? _foreground;
  bool? _monitoring;
  bool _unvalidated = false;
  bool _needsRecovery = false;
  bool _resumePending = false;
  bool _reconciling = false;
  bool _reconcileRequested = false;
  Timer? _reconcileCooldown;
  DateTime? _evidence;

  void setForeground(bool value) {
    if (_foreground == value) return;
    final initial = _foreground == null;
    _foreground = value;
    _recovery.isForeground = value;
    if (!value) {
      _cancelPendingChecks();
      if (initial) unawaited(_refreshConnectivitySnapshot());
      return;
    }
    _resumePending = !initial;
    _checks = _probes = 0;
    unawaited(_refreshConnectivitySnapshot());
  }

  Future<void> _refreshConnectivitySnapshot() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final before = _revision;
    try {
      final snapshot = await _control.invokeMapMethod<String, dynamic>(
        _subscription == null ? 'getSnapshot' : 'refresh',
      );
      if (!mounted || snapshot == null) return;
      _applyConnectivitySnapshot(snapshot);
      _subscription ??= _events.receiveBroadcastStream().listen(
        (value) {
          if (mounted && value is Map) _applyConnectivitySnapshot(value);
        },
        onError: (Object _) => _markConnectivityUnknown(),
        onDone: () {
          _subscription = null;
          _markConnectivityUnknown();
        },
      );
    } on MissingPluginException {
      return;
    } on PlatformException {
      if (mounted && before == _revision) _markConnectivityUnknown();
    }
  }

  void _markConnectivityUnknown() {
    if (!mounted) return;
    _negative?.cancel();
    _negative = null;
    _recovery.suspend();
    _monitoring = false;
    _unvalidated = false;
    _evidence = null;
    _closeProbe();
    state = ConnectivityStatus.unknown;
    _scheduleConnectivityRecheck();
  }

  void _applyConnectivitySnapshot(Map<dynamic, dynamic> snapshot) {
    final revision = snapshot['revision'];
    if (revision is! int || revision <= _revision) return;
    _revision = revision;
    if (snapshot['observationValid'] == false) {
      return _markConnectivityUnknown();
    }
    final active = snapshot['monitoringActive'] == true;
    final restored = _monitoring == false && active;
    if (_monitoring == null && _recovery.hasPendingVerification) {
      _needsRecovery = true;
    }
    _monitoring = active;
    final handle = snapshot['networkHandle'] as int?;
    final replaced = _handle != null && handle != null && handle != _handle;
    if (_handle != handle) {
      _generation++;
      _reconcileCooldown?.cancel();
      _handle = handle;
      _evidence = null;
      _cancelPendingChecks();
      _checks = _probes = 0;
    }

    final available =
        handle != null &&
        snapshot['hasDefaultNetwork'] == true &&
        snapshot['captivePortal'] != true;
    final validated = available && snapshot['validated'] == true;
    _unvalidated =
        available && !validated && snapshot['hasInternetCapability'] == true;
    final recent =
        _evidence != null &&
        DateTime.now().difference(_evidence!) < const Duration(seconds: 30);
    if (validated || (_unvalidated && recent)) {
      if (validated) _evidence = null;
      _markConnectivityOnline(
        replaced
            ? RecoveryReason.replacement
            : restored
            ? RecoveryReason.monitoring
            : null,
      );
    } else {
      _evidence = null;
      _needsRecovery = true;
      _recovery.suspend();
      if (state != ConnectivityStatus.offline) {
        state = ConnectivityStatus.checking;
        _negative ??= Timer(const Duration(milliseconds: 750), () {
          _negative = null;
          if (mounted) state = ConnectivityStatus.offline;
        });
      }
      if (_unvalidated &&
          _foreground == true &&
          _probe == null &&
          _recheck == null &&
          _probes < 1 + _backoff.length) {
        _probes++;
        unawaited(_checkReachability(_generation));
      }
    }
    if (!active) _scheduleConnectivityRecheck();
  }

  void _markConnectivityOnline(RecoveryReason? reason) {
    _negative?.cancel();
    _negative = null;
    _probes = 0;
    if (_monitoring == true) {
      _cancelPendingChecks();
      _checks = 0;
    } else {
      _closeProbe();
    }
    state = ConnectivityStatus.online;
    reason ??= _needsRecovery
        ? RecoveryReason.online
        : _resumePending
        ? RecoveryReason.foreground
        : null;
    _resumePending = false;
    _needsRecovery = false;
    if (reason != null) unawaited(_recovery.recover(reason, _generation));
    if (_monitoring == false) _scheduleConnectivityRecheck();
  }

  VoidCallback? captureNetworkSuccess() {
    if (!mounted) return null;
    final generation = _generation;
    if (_handle == null && _needsRecovery) {
      return () => _reconcileMissingNetwork(generation);
    }
    return _unvalidated ? () => _recordNetworkReachable(generation) : null;
  }

  void _reconcileMissingNetwork(int generation) {
    if (!mounted ||
        generation != _generation ||
        !_needsRecovery ||
        _reconciling) {
      return;
    }
    if (_reconcileCooldown?.isActive == true) {
      _reconcileRequested = true;
      return;
    }
    _reconciling = true;
    _reconcileRequested = false;
    _reconcileCooldown = Timer(_backoff.first, () {
      if (_reconcileRequested) _reconcileMissingNetwork(generation);
    });
    unawaited(
      _refreshConnectivitySnapshot().whenComplete(() => _reconciling = false),
    );
  }

  void _recordNetworkReachable(int generation) {
    if (!mounted || generation != _generation || !_unvalidated) return;
    _evidence = DateTime.now();
    if (state != ConnectivityStatus.online) {
      _markConnectivityOnline(RecoveryReason.reachable);
    }
  }

  Future<void> _checkReachability(int generation) async {
    final client = _probe = _client();
    try {
      final request =
          http.Request('GET', Uri.https('www.youtube.com', '/generate_204'))
            ..followRedirects = false
            ..headers['Cache-Control'] = 'no-store';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 4));
      if (_probe == client &&
          response.statusCode == 204 &&
          !response.isRedirect) {
        _recordNetworkReachable(generation);
      }
    } catch (_) {
    } finally {
      if (_probe == client) {
        _probe = null;
        client.close();
        _scheduleConnectivityRecheck();
      }
    }
  }

  void _scheduleConnectivityRecheck() {
    if (_foreground != true || _recheck != null || _checks >= _backoff.length) {
      return;
    }
    _recheck = Timer(_backoff[_checks++], () {
      _recheck = null;
      if (mounted) unawaited(_refreshConnectivitySnapshot());
    });
  }

  void _cancelPendingChecks() {
    _recheck?.cancel();
    _recheck = null;
    _closeProbe();
  }

  void _closeProbe() {
    _probe?.close();
    _probe = null;
  }

  @override
  void dispose() {
    _cancelPendingChecks();
    _negative?.cancel();
    _reconcileCooldown?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
