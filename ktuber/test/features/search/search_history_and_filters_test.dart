import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/search/presentation/widgets/search_filter_bottom_sheet.dart';

class MockSearchHistoryStore implements SearchHistoryStore {
  final List<String> _history = ['flutter tutorial', 'son tung mtp', 'nhac chill'];

  @override
  Future<List<String>> getHistory() async => List.unmodifiable(_history);

  @override
  Future<void> addQuery(String query) async {
    _history.remove(query);
    _history.insert(0, query);
  }

  @override
  Future<void> removeQuery(String query) async {
    _history.remove(query);
  }

  @override
  Future<void> clearAll() async {
    _history.clear();
  }
}

void main() {
  group('SearchFilter Model Tests', () {
    test('SearchFilter defaults and toParamString correctly', () {
      const defaultFilter = SearchFilter();
      expect(defaultFilter.type, SearchContentType.all);
      expect(defaultFilter.uploadDate, SearchUploadDate.all);
      expect(defaultFilter.sortBy, SearchSortBy.relevance);
      expect(defaultFilter.hasActiveFilters, isFalse);

      const customFilter = SearchFilter(
        type: SearchContentType.video,
        uploadDate: SearchUploadDate.today,
        sortBy: SearchSortBy.viewCount,
      );
      expect(customFilter.hasActiveFilters, isTrue);
      expect(customFilter.toParamString(), isNotEmpty);
    });
  });

  group('SearchHistoryStore in-memory Tests', () {
    test('addQuery, removeQuery, and clearAll work correctly', () async {
      final store = MockSearchHistoryStore();
      var history = await store.getHistory();
      expect(history.length, 3);

      await store.addQuery('moi nhat');
      history = await store.getHistory();
      expect(history.first, 'moi nhat');

      await store.removeQuery('nhac chill');
      history = await store.getHistory();
      expect(history.contains('nhac chill'), isFalse);

      await store.clearAll();
      history = await store.getHistory();
      expect(history.isEmpty, isTrue);
    });
  });

  group('SearchScreen & Filter Widget Tests', () {
    testWidgets('SearchScreen renders history items when text field is empty', (tester) async {
      final mockStore = MockSearchHistoryStore();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            searchHistoryStoreProvider.overrideWithValue(mockStore),
          ],
          child: const MaterialApp(
            home: SearchScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lịch sử tìm kiếm'), findsOneWidget);
      expect(find.text('flutter tutorial'), findsOneWidget);
      expect(find.text('son tung mtp'), findsOneWidget);
      expect(find.text('nhac chill'), findsOneWidget);
      expect(find.text('Xóa tất cả'), findsOneWidget);
      await tester.tap(find.text('Xóa tất cả'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(await mockStore.getHistory(), isNotEmpty);
      await tester.tap(find.text('Xóa'));
      await tester.pumpAndSettle();
      expect(await mockStore.getHistory(), isEmpty);
    });

    testWidgets('SearchFilterBottomSheet renders options and callbacks', (tester) async {
      SearchFilter selectedFilter = const SearchFilter();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SearchFilterBottomSheet(
              currentFilter: const SearchFilter(),
              onFilterApplied: (newFilter) {
                selectedFilter = newFilter;
              },
            ),
          ),
        ),
      );

      expect(find.text('Bộ lọc tìm kiếm'), findsOneWidget);
      expect(find.text('Loại nội dung'), findsOneWidget);
      expect(find.text('Thời gian đăng'), findsOneWidget);
      expect(find.text('Sắp xếp theo'), findsOneWidget);

      // Tap on 'Video' chip
      await tester.tap(find.text('Video'));
      await tester.pumpAndSettle();

      for (final label in ['Ngày tải lên', 'Hôm nay', '4–20 phút']) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      // Tap 'Áp dụng'
      await tester.tap(find.text('Áp dụng'));
      await tester.pumpAndSettle();

      expect(selectedFilter.type, SearchContentType.video);
      expect(selectedFilter.sortBy, SearchSortBy.uploadDate);
      expect(selectedFilter.uploadDate, SearchUploadDate.today);
      expect(selectedFilter.duration, SearchDuration.medium);
    });
  });
}
