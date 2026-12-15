import 'package:flutter/material.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';

void main() {
  Future<void> mount(
    WidgetTester tester,
    List<Duration> targets, {
    Duration duration = const Duration(hours: 2, minutes: 4, seconds: 1),
    bool live = false,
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
                chapters: chapters,
                bufferPosition: const Duration(days: 1),
                onSeek: targets.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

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
    await mount(t, targets, live: true, duration: Duration.zero);
    expect(find.text('00:00'), findsNothing);
    await t.tap(find.text('● TRỰC TIẾP'));
    expect(targets, isEmpty);
    await mount(t, targets, live: true, duration: const Duration(hours: 2));
    await t.tap(find.text('● TRỰC TIẾP'));
    expect(targets, [const Duration(hours: 2)]);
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
}
