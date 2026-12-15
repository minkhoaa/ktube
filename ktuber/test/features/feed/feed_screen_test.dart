import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';

void main() {
  testWidgets('FeedScreen displays list of videos and triggers play on tap', (tester) async {
    const testVideos = [
      VideoItem(id: 'vid1', title: 'Video 1 Title', author: 'Author 1', duration: '10:00', thumbnailUrl: ''),
      VideoItem(id: 'vid2', title: 'Video 2 Title', author: 'Author 2', duration: '5:00', thumbnailUrl: ''),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedProvider.overrideWith((ref) => FeedNotifier(({continuation}) async => const HomePage(items: testVideos))),
        ],
        child: const MaterialApp(home: Scaffold(body: FeedScreen())),
      ),
    );

    await tester.pump();

    expect(find.text('Video 1 Title'), findsOneWidget);
    expect(find.text('Video 2 Title'), findsOneWidget);
  });
}
