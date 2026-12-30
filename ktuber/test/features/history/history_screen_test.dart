import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';

void main() {
  testWidgets(
    'History search and results scroll within a docked landscape viewport',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(720, 360);
      t.view.padding = const FakeViewPadding(top: 24);
      t.view.viewPadding = const FakeViewPadding(top: 24);
      addTearDown(t.view.reset);
      const video = VideoItem(
        id: 'history-match',
        title: 'Matching video',
        author: 'KT',
        duration: '1:00',
        thumbnailUrl: '',
      );
      final history = MockHistoryNotifier(
        HistoryState(
          items: [HistoryItem(video: video, watchedAt: DateTime.now())],
        ),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [historyProvider.overrideWith((_) => history)],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const Padding(
              padding: EdgeInsets.only(bottom: 56),
              child: HistoryScreen(),
            ),
          ),
        ),
      );
      final input = find.byType(TextFormField);
      await t.tap(input);
      t.view.viewInsets = const FakeViewPadding(bottom: 200);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(
        find.descendant(of: find.byType(CustomScrollView), matching: input),
        findsOneWidget,
      );
      final scrollable = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = t.state<ScrollableState>(scrollable).position;
      expect(position.viewportDimension, 24);
      position.jumpTo(20);
      await t.pump();
      expect(input.hitTestable(), findsOneWidget);
      await t.enterText(input, 'Matching');
      await t.pump();
      expect(history.query, 'Matching');
      expect(history.visibleTitles, [video.title]);
      for (double offset = 0; offset <= position.maxScrollExtent; offset += 8) {
        position.jumpTo(offset);
        await t.pump();
        if (find.text(video.title).hitTestable().evaluate().isNotEmpty) break;
      }
      expect(find.text(video.title).hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('HistoryScreen renders date groups and search bar', (
    tester,
  ) async {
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
          historyProvider.overrideWith(
            (ref) => MockHistoryNotifier(HistoryState(items: mockHistory)),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: HistoryScreen())),
      ),
    );

    expect(find.text('Hôm nay'), findsOneWidget);
    expect(find.text('Hôm qua'), findsOneWidget);
    expect(find.text('Lịch Sử Xem Hôm Nay'), findsOneWidget);
    expect(find.text('Lịch Sử Xem Hôm Qua'), findsOneWidget);
  });
}

class MockHistoryNotifier extends StateNotifier<HistoryState>
    implements HistoryNotifier {
  MockHistoryNotifier(super.state);

  String get query => state.searchQuery;
  List<String> get visibleTitles =>
      state.filteredItems.map((i) => i.video.title).toList();

  @override
  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
