import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/player/player_state.dart';
import '../../settings/providers/settings_provider.dart';
import '../../shorts/providers/shorts_provider.dart';
import 'player_provider.dart';

class BreakReminderState {
  final int accumulatedSeconds;
  final bool isDue;
  final int dueMinutes;

  const BreakReminderState({
    this.accumulatedSeconds = 0,
    this.isDue = false,
    this.dueMinutes = 0,
  });

  BreakReminderState copyWith({
    int? accumulatedSeconds,
    bool? isDue,
    int? dueMinutes,
  }) => BreakReminderState(
    accumulatedSeconds: accumulatedSeconds ?? this.accumulatedSeconds,
    isDue: isDue ?? this.isDue,
    dueMinutes: dueMinutes ?? this.dueMinutes,
  );
}

class BreakReminderNotifier extends StateNotifier<BreakReminderState> {
  final Ref _ref;
  Timer? _ticker;
  final Duration Function() _now;
  Duration? _started;
  Duration _elapsed = Duration.zero;
  ({PlaybackOwner owner, String videoId})? _paused;

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  int _intervalMinutes = 0;

  BreakReminderNotifier(this._ref, {Duration Function()? now})
    : _now = now ?? _monotonicClock(),
      super(const BreakReminderState()) {
    _intervalMinutes = _ref.read(settingsProvider).breakReminderMinutes;
    _ref.listen(settingsProvider.select((s) => s.breakReminderMinutes), (
      _,
      minutes,
    ) {
      _intervalMinutes = minutes;
      if (minutes <= 0) {
        _resetReminderState();
      } else {
        _syncTicker();
      }
    });
    _ref.listen(playerProvider.select((s) => s.isPlaying), (_, playing) {
      if (playing) _paused = null;
      _syncTicker();
    });
    _ref.listen(shortsProvider.select((s) => s.isActive && s.isPlaying), (
      _,
      playing,
    ) {
      if (playing) _paused = null;
      _syncTicker();
    });
    _syncTicker();
  }

  bool get _isPlaybackActive {
    final watchPlaying = _ref.read(playerProvider).isPlaying;
    final shorts = _ref.read(shortsProvider);
    final shortsPlaying = shorts.isActive && shorts.isPlaying;
    return watchPlaying || shortsPlaying;
  }

  void _syncTicker() {
    final started = _started;
    _stopTicker();
    final now = _now();
    if (started != null) recordElapsed(now - started);
    if (_intervalMinutes <= 0 || state.isDue || !_isPlaybackActive) return;

    _started = now;
    final remaining = Duration(minutes: _intervalMinutes) - _elapsed;
    const cadence = Duration(seconds: 15);
    _ticker = Timer(remaining < cadence ? remaining : cadence, _syncTicker);
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _started = null;
  }

  void _resetReminderState() {
    _stopTicker();
    _elapsed = Duration.zero;
    _paused = null;
    state = const BreakReminderState();
  }

  void recordElapsed(Duration elapsed) {
    if (!mounted || _intervalMinutes <= 0 || state.isDue) return;
    if (elapsed > Duration.zero) _elapsed += elapsed;
    if (_elapsed < Duration(minutes: _intervalMinutes)) {
      state = state.copyWith(accumulatedSeconds: _elapsed.inSeconds);
      return;
    }
    _stopTicker();
    state = BreakReminderState(
      accumulatedSeconds: _elapsed.inSeconds,
      isDue: true,
      dueMinutes: _intervalMinutes,
    );
    final shorts = _ref.read(shortsProvider);
    final player = _ref.read(playerProvider);
    if (shorts.isActive && shorts.isPlaying) {
      final id = shorts.activeVideoId;
      if (id != null) _paused = (owner: PlaybackOwner.shorts, videoId: id);
      _ref.read(shortsProvider.notifier).togglePlay();
    } else if (player.isPlaying && player.currentVideo != null) {
      _paused = (owner: PlaybackOwner.watch, videoId: player.currentVideo!.id);
      unawaited(_ref.read(playerProvider.notifier).pause());
    }
  }

  void dismiss({bool resumePlayback = false}) {
    final paused = _paused;
    _resetReminderState();
    if (resumePlayback && paused != null) {
      final owner = _ref.read(playbackOwnerProvider);
      if (paused.owner == PlaybackOwner.shorts &&
          owner != PlaybackOwner.watch) {
        final shorts = _ref.read(shortsProvider);
        if (shorts.isActive &&
            !shorts.isPlaying &&
            shorts.activeVideoId == paused.videoId) {
          _ref.read(shortsProvider.notifier).togglePlay();
        }
      } else if (paused.owner == PlaybackOwner.watch &&
          owner != PlaybackOwner.shorts) {
        final player = _ref.read(playerProvider);
        if (player.currentVideo?.id == paused.videoId &&
            player.status == PlaybackStatus.paused) {
          unawaited(_ref.read(playerProvider.notifier).resume());
        }
      }
    }
    _syncTicker();
  }

  @override
  void dispose() {
    _stopTicker();
    super.dispose();
  }
}

final breakReminderProvider =
    StateNotifierProvider<BreakReminderNotifier, BreakReminderState>(
      (ref) => BreakReminderNotifier(ref),
    );
