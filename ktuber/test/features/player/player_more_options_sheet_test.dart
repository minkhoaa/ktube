import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/features/player/presentation/widgets/player_more_options_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/quality_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/audio_track_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/sleep_timer_sheet.dart';

void main() {
  testWidgets('PlayerMoreOptionsSheet displays quality, audio track, speed, and timer options', (tester) async {
    bool qualityOpened = false;
    bool audioOpened = false;
    double? selectedSpeed;
    bool? loopValue;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerMoreOptionsSheet(
            currentQuality: '1080p',
            currentAudioTrack: const AudioTrack(
              id: 'vi.1',
              languageCode: 'vi',
              displayName: 'Tiếng Việt [Lồng tiếng gốc]',
              isDefault: true,
            ),
            currentSpeed: 1.0,
            isLooping: false,
            sleepTimerRemainingText: null,
            onSelectQuality: () => qualityOpened = true,
            onSelectAudioTrack: () => audioOpened = true,
            onSelectSpeed: (speed) => selectedSpeed = speed,
            onToggleLoop: (loop) => loopValue = loop,
            onSetSleepTimer: () {},
          ),
        ),
      ),
    );

    expect(find.text('Chất lượng'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('Bản lồng tiếng / Âm thanh'), findsOneWidget);
    expect(find.text('Tiếng Việt [Lồng tiếng gốc]'), findsOneWidget);

    await tester.tap(find.text('Chất lượng'));
    expect(qualityOpened, isTrue);

    await tester.tap(find.text('Bản lồng tiếng / Âm thanh'));
    expect(audioOpened, isTrue);
  });

  testWidgets('QualitySelectorSheet lists available video qualities', (tester) async {
    String? pickedQuality;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QualitySelectorSheet(
            availableQualities: const ['1080p', '720p', '480p', 'Auto'],
            selectedQuality: '1080p',
            onQualitySelected: (q) => pickedQuality = q,
          ),
        ),
      ),
    );

    expect(find.text('Chất lượng video'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);

    await tester.tap(find.text('720p'));
    expect(pickedQuality, equals('720p'));
  });

  testWidgets('AudioTrackSelectorSheet lists available audio tracks', (tester) async {
    AudioTrack? pickedTrack;
    final tracks = [
      const AudioTrack(id: 'vi.1', languageCode: 'vi', displayName: 'Tiếng Việt [Lồng tiếng]', isDefault: true),
      const AudioTrack(id: 'en.1', languageCode: 'en', displayName: 'English [Original]', isDefault: false),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioTrackSelectorSheet(
            availableTracks: tracks,
            selectedTrackId: 'vi.1',
            onTrackSelected: (t) => pickedTrack = t,
          ),
        ),
      ),
    );

    expect(find.text('Tiếng Việt [Lồng tiếng]'), findsOneWidget);
    expect(find.text('English [Original]'), findsOneWidget);

    await tester.tap(find.text('English [Original]'));
    expect(pickedTrack?.id, equals('en.1'));
  });

  testWidgets('SleepTimerSheet triggers selected duration', (tester) async {
    Duration? pickedTimer;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SleepTimerSheet(
            currentTimerDuration: null,
            onTimerSelected: (d) => pickedTimer = d,
          ),
        ),
      ),
    );

    expect(find.text('15 phút'), findsOneWidget);
    expect(find.text('30 phút'), findsOneWidget);

    await tester.tap(find.text('30 phút'));
    expect(pickedTimer, equals(const Duration(minutes: 30)));
  });
}
