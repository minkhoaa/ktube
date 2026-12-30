import 'dart:ui' as ui;

import 'package:ktuber/core/player/storyboard_spec.dart';
import 'package:flutter/material.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';

class _SheetStream extends ImageStream {
  ImageStreamListener? listener;

  @override
  void addListener(ImageStreamListener listener) => this.listener = listener;

  @override
  void removeListener(ImageStreamListener listener) => this.listener = null;
}

class _SheetProvider extends Fake implements ImageProvider<Object> {
  final stream = _SheetStream();

  @override
  ImageStream resolve(ImageConfiguration configuration) => stream;
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    List<Duration> targets, {
    Duration duration = const Duration(hours: 2, minutes: 4, seconds: 1),
    bool live = false,
    bool isSeekable = true,
    bool durationKnown = true,
    VoidCallback? onSeekToLiveEdge,
    ValueChanged<Duration?>? onSeekPreview,
    List<VideoChapter> chapters = const [],
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: PlayerSeekBar(
                position: const Duration(hours: 1, minutes: 2, seconds: 3),
                duration: duration,
                isLive: live,
                isSeekable: isSeekable,
                durationKnown: durationKnown,
                chapters: chapters,
                bufferPosition: const Duration(days: 1),
                onSeek: targets.add,
                onSeekPreview: onSeekPreview,
                onSeekToLiveEdge: onSeekToLiveEdge,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'storyboard owns each delivered handle until replacement, error or disposal',
    (t) async {
      final provider = _SheetProvider();
      Future<void> show(String url) => t.pumpWidget(
        MaterialApp(
          home: Center(
            child: StoryboardPreviewTile(
              imageProviderOverride: provider,
              frame: StoryboardFrame(
                sheetUrl: url,
                col: 0,
                row: 0,
                cols: 1,
                rows: 1,
                frameWidth: 16,
                frameHeight: 9,
              ),
            ),
          ),
        ),
      );
      ui.Image deliver(ImageStreamListener listener) {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(const Color(0xff336699), BlendMode.src);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(16, 9);
        picture.dispose();
        listener.onImage(ImageInfo(image: image), false);
        return image;
      }

      await show('a');
      final old = provider.stream.listener!;
      final a = deliver(old);
      await t.pump();
      final tile = find.byKey(const ValueKey('storyboard_preview_tile'));
      expect(tile, findsOneWidget);
      final next = deliver(old);
      expect(a.debugDisposed, isTrue);
      await t.pump();
      await show('b');
      expect(next.debugDisposed, isTrue);
      expect(tile, findsNothing);
      expect(deliver(old).debugDisposed, isTrue);
      final current = provider.stream.listener!;
      final b = deliver(current);
      await t.pump();
      current.onError!(StateError('decode error'), null);
      await t.pump();
      expect(b.debugDisposed, isTrue);
      expect(tile, findsNothing);
      final last = deliver(current);
      await t.pump();
      expect(last.debugDisposed, isFalse);
      await t.pumpWidget(const SizedBox.shrink());
      expect(last.debugDisposed, isTrue);
      expect(deliver(current).debugDisposed, isTrue);
    },
  );

  testWidgets('scrub preview cancels on disposal without a seek', (t) async {
    final targets = <Duration>[];
    final hints = <Duration?>[];
    await mount(t, targets, onSeekPreview: hints.add);
    final bar = find.byType(Slider);
    final finger = await t.startGesture(t.getCenter(bar));
    await finger.moveBy(const Offset(64, 0));
    await t.pump();
    expect(hints.last?.inMilliseconds, t.widget<Slider>(bar).value.round());
    expect(targets, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
    expect(hints.last, isNull);
    await finger.up();
    expect(targets, isEmpty);
  });

  testWidgets('extended hit target commits the exact fine scrub preview', (t) async {
    final targets = <Duration>[];
    await mount(t, targets, duration: const Duration(seconds: 216));
    final bar = t.getRect(find.byType(Slider));
    final finger = await t.startGesture(Offset(bar.left + 50, bar.bottom + 5));
    await finger.moveBy(const Offset(40, 0));
    await t.pump();
    final before = t.widget<Slider>(find.byType(Slider)).value;
    await finger.moveBy(const Offset(0, -48));
    await finger.moveBy(const Offset(40, 0));
    await t.pump();
    expect(find.text('Tua chi tiết 0.25×'), findsOneWidget);
    final adjusted = t.widget<Slider>(find.byType(Slider)).value;
    expect(adjusted - before, closeTo(10000, 1));
    await finger.up();
    expect(targets.single.inMilliseconds, adjusted.round());
  });

  testWidgets('chapter tick, scrub title and direct chapter jump', (t) async {
    final targets = <Duration>[];
    const start = Duration(minutes: 40);
    await mount(
      t,
      targets,
      chapters: const [
        VideoChapter(title: 'Intro', start: Duration.zero),
        VideoChapter(title: 'Topic', start: start),
      ],
    );
    expect(find.byKey(const ValueKey(start)), findsOneWidget);
    await t.tap(find.text('Topic'));
    await t.pumpAndSettle();
    await t.tap(find.text('Intro'));
    await t.pumpAndSettle();
    expect(targets, [Duration.zero]);
    final finger = await t.startGesture(t.getCenter(find.byType(Slider)));
    await finger.moveBy(const Offset(-78, 0));
    await t.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('seek_preview')),
        matching: find.text('Intro'),
      ),
      findsOneWidget,
    );
    await finger.cancel();
  });

  testWidgets('live badge replaces times, seeking only when DVR is available', (
    t,
  ) async {
    final targets = <Duration>[];
    var liveEdgeCalls = 0;
    await mount(
      t,
      targets,
      live: true,
      duration: Duration.zero,
    );
    expect(find.text('00:00'), findsNothing);
    await t.tap(find.text('Trực tiếp'));
    expect(targets, isEmpty);
    expect(liveEdgeCalls, 0);

    await mount(
      t,
      targets,
      live: true,
      duration: const Duration(hours: 2),
      isSeekable: false,
      durationKnown: true,
      onSeekToLiveEdge: () => liveEdgeCalls++,
    );
    await t.tap(find.text('Trực tiếp'));
    expect(targets, isEmpty);
    expect(liveEdgeCalls, 1);
    expect(t.widget<Slider>(find.byType(Slider)).onChanged, isNull);
  });

  testWidgets(
    'non-DVR short HLS sliding window pins slider to live edge instead of 0%',
    (t) async {
      final targets = <Duration>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: PlayerSeekBar(
                  position: const Duration(seconds: 2),
                  duration: const Duration(seconds: 20),
                  bufferPosition: const Duration(seconds: 15),
                  isLive: true,
                  isSeekable: true,
                  durationKnown: true,
                  isLiveDvrEnabled: false,
                  defaultPositionMs: 0,
                  viewerCountText: '1,5 N đang xem',
                  onSeek: targets.add,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();

      final slider = t.widget<Slider>(find.byType(Slider));
      expect(slider.value, slider.max);
      expect(slider.onChanged, isNull);
      expect(find.text('Trực tiếp'), findsOneWidget);
      expect(find.text('• 1,5 N đang xem'), findsOneWidget);
      expect(find.byKey(const ValueKey('live_behind_offset')), findsNothing);
    },
  );

  testWidgets(
    'DVR livestream shows -MM:SS behind live, snaps to live edge on drag or tap',
    (t) async {
      final targets = <Duration>[];
      var liveEdgeCalls = 0;

      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: PlayerSeekBar(
                  position: const Duration(minutes: 59, seconds: 42),
                  duration: const Duration(hours: 1),
                  bufferPosition: const Duration(minutes: 59, seconds: 55),
                  isLive: true,
                  isSeekable: true,
                  durationKnown: true,
                  isLiveDvrEnabled: true,
                  defaultPositionMs:
                      const Duration(minutes: 59, seconds: 45).inMilliseconds,
                  onSeek: targets.add,
                  onSeekToLiveEdge: () => liveEdgeCalls++,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      var slider = t.widget<Slider>(find.byType(Slider));
      expect(slider.value, slider.max);
      expect(slider.onChanged, isNotNull);
      expect(find.byKey(const ValueKey('live_behind_offset')), findsNothing);

      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: PlayerSeekBar(
                  position: const Duration(minutes: 54, seconds: 45),
                  duration: const Duration(hours: 1),
                  bufferPosition: const Duration(minutes: 56),
                  isLive: true,
                  isSeekable: true,
                  durationKnown: true,
                  isLiveDvrEnabled: true,
                  defaultPositionMs:
                      const Duration(minutes: 59, seconds: 45).inMilliseconds,
                  onSeek: targets.add,
                  onSeekToLiveEdge: () => liveEdgeCalls++,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      slider = t.widget<Slider>(find.byType(Slider));
      expect(slider.value, lessThan(slider.max));
      expect(find.text('-05:00'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('live_status_badge')));
      await t.pump();
      expect(liveEdgeCalls, 1);

      final bar = t.getRect(find.byType(Slider));
      final drag = await t.startGesture(bar.center);
      await drag.moveBy(const Offset(220, 0));
      await t.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('seek_preview')),
          matching: find.text('Trực tiếp'),
        ),
        findsOneWidget,
      );
      await drag.up();
      await t.pump();
      expect(liveEdgeCalls, 2);
      expect(targets, isEmpty);
    },
  );

  testWidgets('unknown duration revokes scrub and chapter seek (NB7)', (t) async {
    final targets = <Duration>[];
    await mount(
      t,
      targets,
      duration: const Duration(hours: 1),
      durationKnown: false,
      chapters: const [VideoChapter(title: 'Intro', start: Duration.zero)],
    );
    expect(t.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    expect(find.text('Intro'), findsNothing);
    await t.tap(find.byType(Slider));
    expect(targets, isEmpty);
  });

  testWidgets('two-hour DVR snaps only within six seconds of the live edge', (
    t,
  ) async {
    final targets = <Duration>[];
    var liveJumps = 0;
    const edge = Duration(hours: 2);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerSeekBar(
            position: const Duration(hours: 1),
            duration: edge + const Duration(seconds: 20),
            bufferPosition: edge,
            isLive: true,
            isLiveDvrEnabled: true,
            defaultPositionMs: edge.inMilliseconds,
            onSeek: targets.add,
            onSeekToLiveEdge: () => liveJumps++,
          ),
        ),
      ),
    );
    final slider = t.widget<Slider>(find.byType(Slider));
    void finishScrub(int secondsBehind) {
      final target = slider.max - secondsBehind * 1000;
      slider.onChangeStart!(target);
      slider.onChanged!(target);
      slider.onChangeEnd!(target);
    }

    finishScrub(90);
    finishScrub(7);
    expect(targets, [
      edge - const Duration(seconds: 90),
      edge - const Duration(seconds: 7),
    ]);
    expect(liveJumps, 0);
    finishScrub(6);
    expect(liveJumps, 1);
    await t.tap(find.byKey(const ValueKey('live_status_badge')));
    await t.pump();
    expect(liveJumps, 2);
  });

  testWidgets(
    'scrub previews stay in the track at both ends and cancel never commits',
    (tester) async {
      final targets = <Duration>[];
      await mount(tester, targets);
      expect(find.text('1:02:03'), findsOneWidget);
      expect(find.text('2:04:01'), findsOneWidget);
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.secondaryTrackValue, slider.max);
      final bar = tester.getRect(find.byType(Slider));
      expect(bar.height, 32);
      const key = ValueKey('seek_preview');
      for (final side in [-1, 1]) {
        final pointer = await tester.startGesture(bar.center);
        await pointer.moveBy(Offset(31.0 * side, 0));
        await tester.pump();
        await pointer.moveBy(Offset(250.0 * side, 0));
        await tester.pump(const Duration(milliseconds: 160));
        final preview = tester.getRect(find.byKey(key));
        expect(preview.left, greaterThanOrEqualTo(bar.left));
        expect(preview.right, lessThanOrEqualTo(bar.right));
        expect(preview.bottom, lessThan(bar.top));
        expect(
          find.descendant(
            of: find.byKey(key),
            matching: find.text(side < 0 ? '00:00' : '2:04:01'),
          ),
          findsOneWidget,
        );
        final shape =
            SliderTheme.of(tester.element(find.byType(Slider))).thumbShape!
                as RoundSliderThumbShape;
        expect(shape.enabledThumbRadius, 8);
        expect(targets, isEmpty);
        await pointer.cancel();
        await tester.pump();
        expect(find.byKey(key), findsNothing);
        expect(targets, isEmpty);
      }
      await tester.tapAt(bar.center);
      await tester.pump();
      expect(targets, [const Duration(minutes: 62, milliseconds: 500)]);
    },
  );

  for (final seconds in [30, 90]) {
    testWidgets(
      'scrub preview matches release when duration becomes ${seconds}s',
      (tester) async {
        final targets = <Duration>[];
        await mount(tester, targets, duration: const Duration(seconds: 60));
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(Slider)),
        );
        await gesture.moveBy(const Offset(38, 0));
        await tester.pump();
        await mount(tester, targets, duration: Duration(seconds: seconds));
        final slider = tester.widget<Slider>(find.byType(Slider));
        final preview = tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const ValueKey('seek_preview')),
                matching: find.byType(Text),
              ),
            )
            .data!;
        await gesture.up();
        await tester.pump();
        expect(slider.value.round(), targets.single.inMilliseconds);
        final shown = preview.split(':').map(int.parse).toList();
        expect(shown.first * 60 + shown.last, targets.single.inSeconds);
      },
    );
  }

  testWidgets(
    'track is disabled when duration unknown, no accidental 1ms seek',
    (tester) async {
      final targets = <Duration>[];
      await mount(tester, targets, duration: Duration.zero);
      await tester.tap(find.byType(Slider));
      await tester.pump();
      expect(targets, isEmpty);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    },
  );

  testWidgets('tapping VOD timestamp toggles between elapsed and remaining time', (
    tester,
  ) async {
    final targets = <Duration>[];
    await mount(
      tester,
      targets,
      duration: const Duration(hours: 2, minutes: 4, seconds: 1),
    );
    expect(find.text('1:02:03'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('vod_time_toggle')));
    await tester.pump();
    expect(find.text('-1:01:58'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('vod_time_toggle')));
    await tester.pump();
    expect(find.text('1:02:03'), findsOneWidget);
  });
}
