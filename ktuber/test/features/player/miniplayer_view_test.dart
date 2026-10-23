import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

void main() {
  testWidgets('Miniplayer shows collapsed bar with title and play button when video is active', (tester) async {
    const sampleVideo = VideoItem(
      id: 'test_id',
      title: 'Never Gonna Give You Up',
      author: 'Rick Astley',
      duration: '3:32',
      thumbnailUrl: '',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => FakePlayerNotifier(
            const KtuberPlayerState(
              status: PlaybackStatus.playing,
              currentVideo: sampleVideo,
              position: Duration(seconds: 10),
              duration: Duration(minutes: 3),
            ),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(body: MiniplayerView()),
        ),
      ),
    );

    expect(find.text('Never Gonna Give You Up'), findsOneWidget);
    expect(find.byIcon(Icons.pause), findsOneWidget);
  });
}

class FakePlayerNotifier extends StateNotifier<KtuberPlayerState> implements PlayerNotifier {
  FakePlayerNotifier(super.state);
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
