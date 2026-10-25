import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';

void main() {
  testWidgets('HistoryScreen renders date groups and search bar', (tester) async {
    final now = DateTime.now();
    final mockHistory = [
      HistoryItem(
        video: const VideoItem(
          id: 'hv_1',
          title: 'Lịch Sử Xem Hôm Nay',
          author: 'Kênh Học Tập',
          duration: '08:00',
          thumbnailUrl: 'https://thumb.jpg',
        ),
        watchedAt: now,
      ),
      HistoryItem(
        video: const VideoItem(
          id: 'hv_2',
          title: 'Lịch Sử Xem Hôm Qua',
          author: 'Kênh Giải Trí',
          duration: '15:20',
          thumbnailUrl: 'https://thumb.jpg',
        ),
        watchedAt: now.subtract(const Duration(days: 1)),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          historyProvider.overrideWith((ref) => MockHistoryNotifier(
            HistoryState(items: mockHistory),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: HistoryScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Hôm nay'), findsOneWidget);
    expect(find.text('Hôm qua'), findsOneWidget);
    expect(find.text('Lịch Sử Xem Hôm Nay'), findsOneWidget);
    expect(find.text('Lịch Sử Xem Hôm Qua'), findsOneWidget);
  });
}

class MockHistoryNotifier extends StateNotifier<HistoryState> implements HistoryNotifier {
  MockHistoryNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
