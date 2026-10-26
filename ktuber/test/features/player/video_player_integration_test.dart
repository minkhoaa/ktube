import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

void main() {
  testWidgets('VideoPlayerView integrates surface, controls overlay, and metadata section', (tester) async {
    const testVideo = VideoItem(
      id: 'int_vid_1',
      title: 'Integration Test Video',
      author: 'Integration Channel',
      thumbnailUrl: 'https://thumb.jpg',
      duration: '04:20',
      viewCount: '1M views',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => MockPlayerNotifier(
            const KtuberPlayerState(
              status: PlaybackStatus.playing,
              currentVideo: testVideo,
              position: Duration(seconds: 30),
              duration: Duration(minutes: 4),
            ),
          )),
          subscriptionsProvider.overrideWith((ref) => MockSubscriptionsNotifier(
            const SubscriptionsState(channels: [], isAuthenticated: false),
          )),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: VideoPlayerView(
              onCollapse: () {},
            ),
          ),
        ),
      ),
    );

    await tester.pump();

    expect(find.byType(VideoPlayerView), findsOneWidget);
    expect(find.byType(PlayerControlsOverlay), findsOneWidget);
    expect(find.byType(VideoMetadataSection), findsOneWidget);
  });
}

class MockPlayerNotifier extends StateNotifier<KtuberPlayerState> implements PlayerNotifier {
  MockPlayerNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MockSubscriptionsNotifier extends StateNotifier<SubscriptionsState> implements SubscriptionsNotifier {
  MockSubscriptionsNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
