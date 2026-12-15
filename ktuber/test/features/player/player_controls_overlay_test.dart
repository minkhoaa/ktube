import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import '../../core/player/queue_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';

void main() {
  _interactionTests();

  testWidgets(
    'autoplay switch disables countdown; cancel, play now and expiry',
    (t) async {
      final f = QueueFixture();
      await f.player.playVideo(clip('a'));
      f.status('playing');
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: f.scope,
          child: MaterialApp(
            home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
          ),
        ),
      );
      await t.pump();
      await t.tap(find.byTooltip('Tắt tự động phát'));
      await t.pump();
      expect(f.scope.read(settingsProvider).autoplayEnabled, isFalse);
      f.status('completed');
      await t.pump();
      expect(find.text('Phát ngay'), findsNothing);
      await t.tap(find.byTooltip('Bật tự động phát'));
      await t.pump();
      for (final action in ['Hủy', 'Phát ngay', 'timer']) {
        await f.player.playVideo(clip('a'));
        f.status('completed');
        await t.pump();
        await t.pump();
        expect(find.text('Tiếp theo sau 5 giây'), findsOneWidget);
        await t.pump(const Duration(seconds: 4));
        expect(f.current, 'a');
        if (action != 'timer') await t.tap(find.text(action));
        await t.pump(const Duration(seconds: 2));
        expect(f.current, action == 'Hủy' ? 'a' : 'related');
      }
    },
  );
  testWidgets(
    'PlayerControlsOverlay renders play/pause, seekbar, and fullscreen button',
    (tester) async {
      bool playPauseTapped = false;
      bool fullscreenTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerControlsOverlay(
              isPlaying: true,
              isBuffering: false,
              position: const Duration(seconds: 45),
              duration: const Duration(minutes: 3),
              bufferPosition: const Duration(minutes: 1),
              isFullscreen: false,
              onPlayPause: () => playPauseTapped = true,
              onSeek: (_) {},
              onToggleFullscreen: () => fullscreenTapped = true,
              onNext: () {},
              onPrevious: () {},
              onOptionsTap: () {},
            ),
          ),
        ),
      );

      expect(find.byType(PlayerSeekBar), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.pause_rounded));
      await tester.pump();
      expect(playPauseTapped, isTrue);

      await tester.tap(find.byIcon(Icons.fullscreen_rounded));
      expect(fullscreenTapped, isTrue);
    },
  );

  testWidgets('PlayerSeekBar calculates and formats duration times', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerSeekBar(
            position: const Duration(minutes: 1, seconds: 20),
            duration: const Duration(minutes: 4, seconds: 0),
            bufferPosition: const Duration(minutes: 2, seconds: 0),
            onSeek: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('01:20'), findsOneWidget);
    expect(find.text('04:00'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });
}

Widget _stage({
  bool playing = true,
  bool loading = false,
  double width = 320,
  double scale = 1.3,
  ValueChanged<Duration>? onSeek,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: PlayerControlsOverlay(
          isPlaying: playing,
          isBuffering: loading,
          position: const Duration(seconds: 20),
          duration: const Duration(minutes: 4),
          bufferPosition: const Duration(seconds: 110),
          isFullscreen: false,
          onPlayPause: () {},
          onSeek: onSeek ?? (_) {},
          onToggleFullscreen: () {},
          onOptionsTap: () {},
          onCollapse: () {},
          onNext: () {},
          onPrevious: () {},
        ),
      ),
    ),
  ),
);

void _interactionTests() {
  for (final cancel in [false, true]) {
    testWidgets(
      'dismissing during a scrub ignores late pointer cancel=$cancel',
      (tester) async {
        final targets = <Duration>[];
        await tester.pumpWidget(_stage(width: 360, onSeek: targets.add));
        final pointer = await tester.startGesture(
          tester.getCenter(find.byType(Slider)),
        );
        await pointer.moveBy(const Offset(50, 0));
        await tester.pump();
        expect(find.byKey(const ValueKey('seek_preview')), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        if (cancel) {
          await pointer.cancel();
        } else {
          await pointer.up();
        }
        await tester.pump(const Duration(seconds: 4));
        expect(tester.takeException(), isNull);
        expect(targets, isEmpty);
      },
    );
  }

  testWidgets('three rapid taps accumulate; cancelled second tap never seeks', (
    tester,
  ) async {
    final targets = <Duration>[];
    await tester.pumpWidget(_stage(width: 400, onSeek: targets.add));
    const p = Offset(376, 110);
    await tester.tapAt(p);
    await tester.pump(const Duration(milliseconds: 60));
    final cancelled = await tester.startGesture(p);
    await cancelled.cancel();
    await tester.pump(const Duration(milliseconds: 400));
    expect(targets, isEmpty);
    for (var n = 0; n < 4; n++) {
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 65));
    }
    expect(targets.map((d) => d.inSeconds), [30, 40, 50]);
    expect(find.text('+30s'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 850));
    expect(find.text('+30s'), findsNothing);
  });

  testWidgets(
    '3.5 s hide timeout suspends for held scrub and restarts at release',
    (tester) async {
      final targets = <Duration>[];
      await tester.pumpWidget(_stage(width: 360, onSeek: targets.add));
      await tester.pump(const Duration(milliseconds: 3000));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 4200));
      expect(find.byIcon(Icons.pause_rounded).hitTestable(), findsOneWidget);
      expect(targets, isEmpty);
      await gesture.up();
      await tester.pump();
      expect(targets, hasLength(1));
      await tester.pump(const Duration(milliseconds: 3499));
      expect(find.byIcon(Icons.pause_rounded).hitTestable(), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.byIcon(Icons.pause_rounded).hitTestable(), findsNothing);
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pumpWidget(
        _stage(width: 360, playing: false, loading: true),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byIcon(Icons.fullscreen_rounded).hitTestable(),
        findsOneWidget,
      );
      await tester.pumpWidget(_stage(width: 360, playing: false));
      await tester.pump(const Duration(seconds: 5));
      expect(
        find.byIcon(Icons.play_arrow_rounded).hitTestable(),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'narrow portrait top, transport and seek controls never collide',
    (tester) async {
      for (final width in [320.0, 360.0]) {
        for (final scale in [1.0, 1.3, 1.6]) {
          await tester.pumpWidget(_stage(width: width, scale: scale));
          expect(tester.takeException(), isNull);
          final middle = tester.getCenter(find.byIcon(Icons.pause_rounded));
          expect(middle, tester.getCenter(find.byType(PlayerControlsOverlay)));
          final slider = tester.getRect(find.byType(Slider));
          expect(slider.height, greaterThanOrEqualTo(32));
          expect(slider.width, greaterThanOrEqualTo(width - 84));
          expect(
            tester.getRect(find.byIcon(Icons.settings_outlined)).bottom,
            lessThan(middle.dy - 24),
          );
          expect(slider.top, greaterThan(middle.dy + 24));
        }
      }
    },
  );
}
