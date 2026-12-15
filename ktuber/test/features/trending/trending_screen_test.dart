import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

void main() {
  testWidgets('TrendingScreen renders trending tabs and numbered charts', (tester) async {
    final mockTrending = [
      const VideoItem(
        id: 'tv_1',
        title: 'Hit Thịnh Hành Số 1',
        author: 'Ca Sĩ Top',
        duration: '04:10',
        thumbnailUrl: 'https://thumb.jpg',
        viewCount: '5M lượt xem',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          trendingProvider.overrideWith((ref) => MockTrendingNotifier(
            TrendingState(pages: {TrendingTab.now: PagedResult(items: mockTrending)}),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: TrendingScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Thịnh hành'), findsWidgets);
    expect(find.text('Âm nhạc (Charts)'), findsOneWidget);
    expect(find.text('Hit Thịnh Hành Số 1'), findsOneWidget);
  });
}

class MockTrendingNotifier extends StateNotifier<TrendingState> implements TrendingNotifier {
  MockTrendingNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
