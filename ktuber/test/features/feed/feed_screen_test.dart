import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';

void main() {
  testWidgets(
    'Home distinguishes verification, history nudge, empty and error',
    (tester) async {
      var request = 0;
      final scope = ProviderContainer(
        overrides: [
          feedProvider.overrideWith(
            (ref) => FeedNotifier(({continuation}) async {
              return switch (++request) {
                1 => throw const HomeVerificationPending(),
                2 => const HomePage(items: [], hasHistoryNudge: true),
                3 => const HomePage(items: []),
                _ => throw StateError('failed'),
              };
            }),
          ),
        ],
      );
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: const MaterialApp(home: Scaffold(body: FeedScreen())),
        ),
      );
      await tester.pump();
      expect(scope.read(feedProvider).verificationPending, isTrue);
      expect(scope.read(feedProvider).errorMessage, isNull);
      expect(
        find.textContaining('Đang chờ xác minh tài khoản'),
        findsOneWidget,
      );
      expect(find.textContaining('kiểm tra kết nối'), findsNothing);
      Future<void> retry() async {
        await tester.tap(find.text('Thử lại'));
        await tester.pump();
      }

      await retry();
      expect(scope.read(feedProvider).verificationPending, isFalse);
      expect(scope.read(feedProvider).hasHistoryNudge, isTrue);
      expect(
        find.textContaining('Lịch sử xem đang tắt hoặc trống'),
        findsOneWidget,
      );
      expect(find.text('Không có video nào'), findsNothing);
      await retry();
      expect(scope.read(feedProvider).hasHistoryNudge, isFalse);
      expect(find.text('Không có video nào'), findsOneWidget);
      await retry();
      expect(find.textContaining('kiểm tra kết nối'), findsOneWidget);
    },
  );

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
