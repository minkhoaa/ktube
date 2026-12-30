import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final watchRasterTimingProvider = Provider((ref) {
  final recorder = WatchRasterTiming();
  ref.onDispose(recorder.dispose);
  return recorder;
});

final miniRasterTimingProvider = Provider((ref) {
  final recorder = WatchRasterTiming(mini: true);
  ref.onDispose(recorder.dispose);
  return recorder;
});

class WatchRasterTiming {
  WatchRasterTiming({bool mini = false})
    : _tag = mini ? 'KTUBER_MINI_RASTER' : 'KTUBER_WATCH_RASTER';

  final String _tag;
  (int, int)? _session;
  bool _playingSeen = false;
  final _pending = <int, List<void Function(FrameTiming?)>>{};

  void observe(
    Map<String, dynamic> telemetry, {
    required int textureId,
    required bool playing,
  }) {
    final down = telemetry['T0_PointerDown'];
    final tap = telemetry['T1_Tap'];
    final generation = telemetry['playGeneration'];
    if (telemetry['hasTouch'] != true ||
        down is! int ||
        tap is! int ||
        generation is! int) {
      return;
    }
    final session = (generation, tap);
    final first = _session != session;
    if (!first && (!playing || _playingSeen)) return;
    _session = session;
    _playingSeen = playing;

    final scheduler = SchedulerBinding.instance;
    final frame = scheduler.platformDispatcher.frameData.frameNumber;
    if (_pending.isEmpty) scheduler.addTimingsCallback(_onTimings);
    final sourceAttemptId = telemetry['sourceAttemptId'];
    final attemptSuffix =
        sourceAttemptId is int && sourceAttemptId > 0
            ? ' sourceAttemptId=$sourceAttemptId'
            : '';
    (_pending[frame] ??= []).add((timing) {
      final tag =
          'videoId=${telemetry['videoId']} generation=$generation$attemptSuffix tapMs=$tap '
          'preDecodedHit=${telemetry['preDecodedHit']} texture=$textureId frame=$frame';
      final end = timing?.timestampInMicroseconds(FramePhase.rasterFinish);
      if (timing == null || end == null || end < tap * 1000) {
        debugPrint(
          '${_tag}_MISS: $tag posterFree=$first playing=$playing',
        );
        return;
      }
      final build = timing.timestampInMicroseconds(FramePhase.buildStart);
      final queue =
          timing.timestampInMicroseconds(FramePhase.rasterStart) -
          timing.timestampInMicroseconds(FramePhase.buildFinish);
      final result =
          '$tag downToRasterUs=${end - down * 1000} '
          'tapToRasterUs=${end - tap * 1000} tapToBuildUs=${build - tap * 1000} '
          'buildUs=${timing.buildDuration.inMicroseconds} queueUs=$queue '
          'rasterUs=${timing.rasterDuration.inMicroseconds}';
      if (first) debugPrint('$_tag: phase=posterFree $result');
      if (playing) debugPrint('$_tag: phase=playing $result');
    });
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      while (_pending.isNotEmpty && _pending.keys.first <= timing.frameNumber) {
        final frame = _pending.keys.first;
        for (final report in _pending.remove(frame)!) {
          report(timing.frameNumber == frame ? timing : null);
        }
      }
    }
    if (_pending.isEmpty) {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    }
  }

  void dispose() {
    if (_pending.isEmpty) return;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _pending.clear();
  }
}
