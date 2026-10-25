import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';

void main() {
  testWidgets('PlayerControlsOverlay renders play/pause, seekbar, and fullscreen button', (tester) async {
    bool playPauseTapped = false;
    bool fullscreenTapped = false;
    Duration? seekPosition;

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
            onSeek: (pos) => seekPosition = pos,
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
  });

  testWidgets('PlayerSeekBar calculates and formats duration times', (tester) async {
    Duration? seekTarget;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerSeekBar(
            position: const Duration(minutes: 1, seconds: 20),
            duration: const Duration(minutes: 4, seconds: 0),
            bufferPosition: const Duration(minutes: 2, seconds: 0),
            onSeek: (d) => seekTarget = d,
          ),
        ),
      ),
    );

    expect(find.text('01:20'), findsOneWidget);
    expect(find.text('04:00'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });
}
