import 'dart:async';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/search/presentation/widgets/search_filter_bottom_sheet.dart';
import 'search_history_and_filters_test.dart' show MockSearchHistoryStore;
import 'package:ktuber/core/theme/ktuber_icons.dart';

class _Client extends InnertubeClient {
  final calls = <SearchFilter>[];
  final pending = Completer<List<VideoItem>>();
  @override
  Future<List<String>> getSearchSuggestions(String query) async => [
    'Flutter tốc độ',
    'flutter tutorial',
  ];
  @override
  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    calls.add(filter!);
    if (query == 'loading') await pending.future;
    if (query == 'error') throw StateError('Không kết nối được');
    return const PagedResult(items: []);
  }
}

void main() {
  late _Client client;
  late MockSearchHistoryStore store;
  Future<void> open(
    WidgetTester t, {
    double scale = 1.3,
    double height = 640,
    bool noMotion = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(320, height);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    client = _Client();
    store = MockSearchHistoryStore();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          searchHistoryStoreProvider.overrideWithValue(store),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: noMotion,
            ),
            child: child!,
          ),
          home: const SearchScreen(),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> search(WidgetTester t, String query) async {
    await t.enterText(find.byType(TextField), query);
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
  }

  testWidgets('search clear has a 48dp target at large text size', (t) async {
    await open(t, scale: 1.6);
    await t.enterText(find.byType(TextField), 'flutter');
    await t.pumpAndSettle();
    final clear = find.byKey(const ValueKey('search_clear_button'));
    expect(t.getSize(clear), const Size.square(48));
    await t.tapAt(t.getTopLeft(clear) + const Offset(2, 2));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('history touch targets and confirmation preserve tap-to-search', (
    t,
  ) async {
    await open(t);
    final insert = find.byTooltip('Điền vào ô tìm kiếm').first;
    expect(t.getSize(insert), const Size.square(48));
    expect(t.getSize(find.byType(ListTile).first).height, 48);
    await t.longPress(find.text('flutter tutorial'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await t.tap(find.text('Hủy'));
    await t.pumpAndSettle();
    expect(await store.getHistory(), contains('flutter tutorial'));
    await t.longPress(find.text('flutter tutorial'));
    await t.pumpAndSettle();
    await t.tap(find.text('Xóa'));
    await t.pumpAndSettle();
    expect(await store.getHistory(), isNot(contains('flutter tutorial')));
    expect(client.calls, isEmpty);
    await t.tap(find.text('nhac chill'));
    await t.pumpAndSettle();
    expect(client.calls, hasLength(1));
  });
  testWidgets(
    '1.6x highlights only the completion and inserts without submit',
    (t) async {
      await open(t, scale: 1.6);
      await t.enterText(find.byType(TextField), 'flu');
      await t.pump(const Duration(milliseconds: 230));
      await t.pump();
      final label = t.widget<Text>(find.text('Flutter tốc độ'));
      final rich = label.textSpan! as TextSpan;
      expect(rich.children!.last.toPlainText(), 'tter tốc độ');
      expect(rich.children!.last.style!.fontWeight, FontWeight.w700);
      expect(
        t.getSize(find.byKey(const ValueKey('search_clear_button'))),
        const Size.square(48),
      );
      await t.tap(find.byTooltip('Điền vào ô tìm kiếm').last);
      await t.pump(const Duration(milliseconds: 230));
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Flutter tốc độ',
      );
      expect(client.calls, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('results-only presets call real provider including Shorts', (
    t,
  ) async {
    await open(t);
    expect(find.text('Tất cả'), findsNothing);
    await search(t, 'test');
    await t.pumpAndSettle();
    for (final label in ['Video', 'Shorts', 'Kênh', 'Mới nhất', 'Tất cả']) {
      await t.ensureVisible(find.text(label));
      await t.pumpAndSettle();
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      switch (label) {
        case 'Video':
          expect(client.calls.last.type, SearchContentType.video);
        case 'Shorts':
          expect(client.calls.last.type, SearchContentType.shorts);
        case 'Kênh':
          expect(client.calls.last.type, SearchContentType.channel);
        case 'Mới nhất':
          expect(client.calls.last.sortBy, SearchSortBy.uploadDate);
        case 'Tất cả':
          expect(client.calls.last.hasActiveFilters, isFalse);
      }
    }
    expect(client.calls, hasLength(6));
    expect(
      find.byKey(const ValueKey('search_filter_active_dot')),
      findsNothing,
    );
    await t.tap(find.byType(TextField));
    await t.pump();
    expect(find.text('Video'), findsNothing);
    await t.pump(const Duration(milliseconds: 230));
  });
  testWidgets('filter sheet fits 320dp × 1.6 and supports reset then apply', (
    t,
  ) async {
    await open(t, scale: 1.6);
    await search(t, 'test');
    await t.pumpAndSettle();
    await t.tap(find.byIcon(KtuberIcons.filter));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final sheet = find.byType(SearchFilterBottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('Thời lượng')),
      findsOneWidget,
    );
    final video = find.descendant(of: sheet, matching: find.text('Video'));
    await t.ensureVisible(video);
    await t.tap(video);
    await t.pumpAndSettle();
    await t.tap(find.text('Đặt lại'));
    await t.pumpAndSettle();
    await t.tap(find.text('Áp dụng'));
    await t.pumpAndSettle();
    expect(client.calls.last.hasActiveFilters, isFalse);
    expect(t.takeException(), isNull);
  });
  testWidgets('short viewport error stays reachable and scrolls to retry', (
    t,
  ) async {
    await open(t, height: 200, scale: 1.6);
    await search(t, 'error');
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final retry = find.text('Thử lại');
    await t.ensureVisible(retry);
    await t.pumpAndSettle();
    await t.tap(retry);
    await t.pumpAndSettle();
    expect(client.calls, hasLength(2));
  });
  testWidgets('reduced motion skeleton remains labelled and cancellable', (
    t,
  ) async {
    await open(t, noMotion: true);
    await search(t, 'loading');
    expect(find.bySemanticsLabel('Đang tìm kiếm'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('search_clear_button')));
    client.pending.complete(const []);
    await t.pumpAndSettle();
    expect(find.byType(ListTile), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('quick filters do not overflow during landscape IME dismissal', (
    t,
  ) async {
    await open(t, scale: 1.6, height: 240);
    t.view.viewInsets = const FakeViewPadding(bottom: 160);
    addTearDown(t.view.resetViewInsets);
    await search(t, 'test');
    await t.pump();
    expect(t.takeException(), isNull);
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    expect(find.text('Video'), findsOneWidget);
  });
  testWidgets('shimmer does not steal focus or survive cancellation', (
    t,
  ) async {
    await open(t);
    await search(t, 'loading');
    expect(find.byType(ShaderMask), findsOneWidget);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('search_clear_button')));
    client.pending.complete(const []);
    await t.pumpAndSettle();
    expect(find.byType(ShaderMask), findsNothing);
    expect(
      t.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    expect(t.takeException(), isNull);
  });
}
