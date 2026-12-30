import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../navigation/network_recovery.dart';

class PlaybackRecovery {
  PlaybackRecovery(this.ref, {this.attempts = 0})
    : _revision = ref.read(networkRecoveryProvider.notifier).revision;

  final Ref ref;
  int attempts;
  int _revision;
  int command = 0;
  bool _busy = false;
  bool _stallUsed = false;
  Duration? _progressBaseline;

  void markDispatched() {
    _revision = ref.read(networkRecoveryProvider.notifier).revision;
  }

  bool canCatchUp(RecoveryEvent event) => event.recoveryRevision > _revision;

  void cancel() {
    command++;
    _progressBaseline = null;
    markDispatched();
  }

  void progress(Duration? position) {
    if (position == null || attempts == 0 || _busy) return;
    _progressBaseline ??= position;
    if (position - _progressBaseline! >= const Duration(seconds: 5)) {
      attempts = 0;
      _stallUsed = false;
      _progressBaseline = null;
    }
  }

  void schedule(
    RecoveryEvent event, {
    required bool Function() eligible,
    required Future<void> Function() retry,
    bool stall = false,
  }) {
    final ticket = command;
    scheduleMicrotask(() async {
      if (ticket != command ||
          _busy ||
          attempts >= 2 ||
          (stall && _stallUsed) ||
          !canCatchUp(event) ||
          !eligible() ||
          !ref
              .read(networkRecoveryProvider.notifier)
              .isCurrent(event, allowBackground: true)) {
        return;
      }
      _revision = event.recoveryRevision;
      _busy = true;
      attempts++;
      _stallUsed |= stall;
      _progressBaseline = null;
      try {
        await retry();
      } finally {
        _busy = false;
      }
    });
  }
}
