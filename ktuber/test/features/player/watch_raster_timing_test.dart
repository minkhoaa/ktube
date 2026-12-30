import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/watch_raster_timing.dart';

void main() {
  testWidgets(
    'matches batched frames and does not remeasure PiP or resumed playback',
    (tester) async {
      final recorder = WatchRasterTiming();
      final logs = <String>[];
      final previous = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message != null && message.startsWith('KTUBER_')) logs.add(message);
      };
      try {
        final frame = tester.platformDispatcher.frameData.frameNumber;
        final sample = {
          'hasTouch': true,
          'videoId': 'A',
          'playGeneration': 1,
          'T0_PointerDown': 4,
          'T1_Tap': 10,
        };
        FrameTiming timing(int number) => FrameTiming(
          vsyncStart: 10000,
          buildStart: 11000,
          buildFinish: 13000,
          rasterStart: 13500,
          rasterFinish: 16500,
          rasterFinishWallTime: 20000,
          frameNumber: number,
        );
        recorder.observe(sample, textureId: 11, playing: false);
        recorder.observe(sample, textureId: 11, playing: false);
        recorder.observe(sample, textureId: 11, playing: true);
        recorder.observe(sample, textureId: 11, playing: true);
        final next = {...sample, 'playGeneration': 2};
        recorder.observe(next, textureId: 22, playing: true);
        tester.platformDispatcher.onReportTimings!([
          timing(frame - 1),
          timing(frame),
        ]);
        expect(logs, hasLength(4));
        expect(
          logs.where((line) => line.contains('phase=posterFree')),
          hasLength(2),
        );
        expect(
          logs.where((line) => line.contains('phase=playing')),
          hasLength(2),
        );
        expect(logs.first, contains('downToRasterUs=12500 tapToRasterUs=6500'));
        expect(logs.last, contains('queueUs=500'));
        recorder.observe(next, textureId: 22, playing: false);
        recorder.observe(next, textureId: 22, playing: true);
        recorder.observe(
          {...next, 'hasTouch': false},
          textureId: 22,
          playing: true,
        );
        recorder.observe(
          {...sample, 'playGeneration': 3},
          textureId: 33,
          playing: true,
        );
        tester.platformDispatcher.onReportTimings!([timing(frame + 1)]);
        expect(logs, hasLength(5));
        expect(logs.last, contains('RASTER_MISS'));
        expect(logs.last, contains('generation=3'));

        final mini = WatchRasterTiming(mini: true);
        try {
          mini.observe(next, textureId: 22, playing: true);
          tester.platformDispatcher.onReportTimings!([timing(frame)]);
          expect(logs, hasLength(7));
          expect(logs.last, startsWith('KTUBER_MINI_RASTER: phase=playing '));
          expect(logs.last, contains('generation=2'));
        } finally {
          mini.dispose();
        }
      } finally {
        recorder.dispose();
        debugPrint = previous;
      }
    },
  );
}
