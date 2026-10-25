import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/subscriptions/presentation/subscriptions_screen.dart';
import 'package:ktuber/features/subscriptions/presentation/widgets/subscribed_channels_carousel.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

void main() {
  testWidgets('SubscriptionsScreen renders story carousel and video feed', (tester) async {
    final mockChannels = [
      const SubscribedChannel(
        channelId: 'c_sub_1',
        title: 'Kênh Tin Tức',
        avatarUrl: null,
        hasNewVideos: true,
      ),
    ];
    final mockVideos = [
      const VideoItem(
        id: 'sv_1',
        title: 'Bản Tin Mới Nhất',
        author: 'Kênh Tin Tức',
        duration: '10:15',
        thumbnailUrl: 'https://thumb.jpg',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          subscriptionsProvider.overrideWith((ref) => MockSubscriptionsNotifier(
            SubscriptionsState(channels: mockChannels, feedVideos: mockVideos, isAuthenticated: true),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SubscriptionsScreen(),
          ),
        ),
      ),
    );

    expect(find.byType(SubscriptionsScreen), findsOneWidget);
    expect(find.byType(SubscribedChannelsCarousel), findsOneWidget);
    expect(find.text('Kênh Tin Tức'), findsWidgets);
    expect(find.text('Bản Tin Mới Nhất'), findsOneWidget);
  });
}

class MockSubscriptionsNotifier extends StateNotifier<SubscriptionsState> implements SubscriptionsNotifier {
  MockSubscriptionsNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
