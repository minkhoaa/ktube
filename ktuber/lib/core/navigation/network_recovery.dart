import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/providers/auth_provider.dart';
import '../../features/player/providers/player_provider.dart';

enum RecoveryReason { online, replacement, foreground, monitoring, reachable }

class RecoveryEvent {
  final int recoveryRevision;
  final int networkGeneration;
  final RecoveryReason reason;
  final bool isForeground;

  const RecoveryEvent({
    required this.recoveryRevision,
    required this.networkGeneration,
    required this.reason,
    required this.isForeground,
  });
}

final networkRecoveryProvider =
    StateNotifierProvider<RecoveryCoordinator, RecoveryEvent?>(
      (ref) => RecoveryCoordinator(ref),
    );

class RecoveryCoordinator extends StateNotifier<RecoveryEvent?> {
  RecoveryCoordinator(this._ref) : super(null);
  final Ref _ref;
  int _revision = 0;
  int get revision => _revision;
  int? _readyGeneration;
  bool isForeground = true;

  bool get hasPendingVerification =>
      _ref.exists(authProvider) && _ref.read(authProvider).verificationPending;

  void suspend() => _readyGeneration = null;
  bool isCurrent(RecoveryEvent event, {bool allowBackground = false}) =>
      (allowBackground || (isForeground && event.isForeground)) &&
      _readyGeneration == event.networkGeneration &&
      event.recoveryRevision == _revision;

  Future<void> recover(RecoveryReason reason, int generation) async {
    _readyGeneration = generation;
    final event = RecoveryEvent(
      recoveryRevision: ++_revision,
      networkGeneration: generation,
      reason: reason,
      isForeground: isForeground,
    );
    if (isForeground && hasPendingVerification) {
      await _ref.read(authProvider.notifier).retryPendingVerification();
    }
    if (!mounted || !isCurrent(event, allowBackground: true)) return;
    state = event;
  }
}

bool isTransportFailure(Object error) {
  if (error is TimeoutException) return true;
  if (error is! SocketException) return false;
  const resolver = {-1, -2, -3, -4, 2, 7, 8};
  const transport = {32, 99, 100, 101, 102, 103, 104, 107, 110, 111, 112, 113};
  final code = error.osError?.errorCode;
  return code == null || resolver.contains(code) || transport.contains(code);
}

class RecoverySlot {
  RecoverySlot(this._ref) {
    _ref.listen(networkRecoveryProvider, (_, event) {
      if (event != null) _current?._attemptRecoveryRetry(event);
    });
    _ref.onCancel(() => _active = false);
    _ref.onResume(() => _active = true);
    _ref.onDispose(() {
      _active = false;
      _current = null;
    });
  }

  final Ref _ref;
  bool _active = true;
  RecoveryAttempt? _current;
  int _nextAttempt = 0;

  Object? _captureOwnerIdentity() {
    final client = _ref.read(innertubeClientProvider);
    final auth = _ref.exists(authProvider) ? _ref.read(authProvider) : null;
    final owner = (auth?.ownerKey, auth?.sessionRevision ?? 0);
    try {
      return (owner, client.identityEpoch, client.regionRevision);
    } catch (_) {
      return owner;
    }
  }

  RecoveryAttempt begin() {
    final count = _nextAttempt;
    _nextAttempt = 0;
    return _current = RecoveryAttempt._(
      this,
      count,
      _captureOwnerIdentity(),
      _ref.read(networkRecoveryProvider.notifier).revision,
    );
  }
}

class RecoveryAttempt {
  RecoveryAttempt._(this._slot, this._count, this._owner, this._revision);

  final RecoverySlot _slot;
  final int _count;
  final Object? _owner;
  final int _revision;
  Future<void> Function()? _retry;
  bool Function()? _eligible;

  void failed(
    Object error,
    Future<void> Function() retry, {
    required bool Function() when,
  }) {
    if (_slot._current != this || _count >= 2 || !isTransportFailure(error)) {
      return;
    }
    _retry = retry;
    _eligible = when;
    final latest = _slot._ref.read(networkRecoveryProvider);
    if (latest != null && latest.recoveryRevision > _revision) {
      scheduleMicrotask(() => _attemptRecoveryRetry(latest));
    }
  }

  void _attemptRecoveryRetry(RecoveryEvent event) {
    final retry = _retry;
    if (retry == null ||
        event.recoveryRevision <= _revision ||
        _slot._current != this ||
        !_slot._active ||
        !_slot._ref.read(networkRecoveryProvider.notifier).isCurrent(event) ||
        !_eligible!() ||
        _slot._captureOwnerIdentity() != _owner) {
      return;
    }
    _retry = null;
    _slot._nextAttempt = _count + 1;
    try {
      unawaited(retry());
    } finally {
      _slot._nextAttempt = 0;
    }
  }
}
