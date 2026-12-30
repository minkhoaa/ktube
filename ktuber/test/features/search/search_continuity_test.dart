import 'dart:async';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/search/providers/search_provider.dart';
import 'search_history_and_filters_test.dart' show MockSearchHistoryStore;
import 'package:ktuber/core/theme/ktuber_icons.dart';

class _HeldHistory extends MockSearchHistoryStore {
  final gate = Completer<void>();

  @override
  Future<void> addQuery(String query) async {
    await gate.future;
    await super.addQuery(query);
  }
}

class _Results extends InnertubeClient {
  final requests = <String>[];
  final slow = Completer<List<VideoItem>>();

  @override
  Future<List<String>> getSearchSuggestions(String query) async => const [];

  @override
  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    requests.add(query);
    if (query == 'offline' || (query == 'retry' && requests.length == 1)) {
      throw StateError('network down');
    }
    if (query == 'retry' ||
        query == 'pending' ||
        (query == 'filters' && filter?.type == SearchContentType.video)) {
      return PagedResult(
        items: (await slow.future).map(SearchResultItem.fromVideo).toList(),
      );
    }
    return PagedResult(
      items: List.generate(
        20,
        (i) => VideoItem(
          id: '$query-$i',
          title: '$query $i',
          author: 'KT',
          duration: '0:21',
          thumbnailUrl: '',
        ),
      ).map(SearchResultItem.fromVideo).toList(),
    );
  }
}

void main() {
  late _Results client;
  Future<void> open(WidgetTester t, {SearchHistoryStore? store}) async {
    client = _Results();
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          searchHistoryStoreProvider.overrideWithValue(
            store ?? MockSearchHistoryStore(),
          ),
        ],
        child: const MaterialApp(home: SearchScreen()),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> submit(WidgetTester t, String q) async {
    await t.enterText(find.byType(TextField), q);
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
  }

  testWidgets('nested Back cancels a draft before leaving the Search route', (
    t,
  ) async {
    client = _Results();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          searchHistoryStoreProvider.overrideWithValue(
            MockSearchHistoryStore(),
          ),
        ],
        child: const MaterialApp(
          home: PersistentShell(
            tabs: [Text('home'), SizedBox(), SizedBox(), SizedBox()],
          ),
        ),
      ),
    );
    Navigator.of(
      t.element(find.text('home')),
    ).push(MaterialPageRoute<void>(builder: (_) => SearchScreen.session()));
    await t.pumpAndSettle();
    await submit(t, 'saved');
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'draft');
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('saved 0'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  for (final q in ['ok', 'offline']) {
    testWidgets('Search shows $q while history save is pending', (t) async {
      final store = _HeldHistory();
      await open(t, store: store);
      await submit(t, q);
      final container = ProviderScope.containerOf(
        t.element(find.byType(SearchScreen)),
      );
      final snapshot = container.read(searchProvider);
      final visible = find
          .text(q == 'ok' ? 'ok 0' : 'Thử lại')
          .evaluate()
          .length;
      expect(store.gate.isCompleted, isFalse);
      store.gate.complete();
      await t.pumpAndSettle();
      expect(snapshot.isLoading, isFalse);
      expect(snapshot.history.first, q);
      expect(visible, 1);
      expect((await store.getHistory()).first, q);
      expect(client.requests, [q]);
    });
  }

  testWidgets(
    'Back after a draft restores failed search and Retry, not empty results',
    (t) async {
      await open(t);
      await submit(t, 'offline');
      await t.pumpAndSettle();
      expect(find.text('Thử lại'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'draft');
      await t.pump();
      expect(find.text('Thử lại'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Thử lại'), findsOneWidget);
      expect(find.text('Không tìm thấy kết quả'), findsNothing);
      await t.tap(find.text('Thử lại'));
      await t.pumpAndSettle();
      expect(client.requests, ['offline', 'offline']);
    },
  );

  testWidgets(
    'Back preserves scrolled result position but a new search resets it',
    (t) async {
      await open(t);
      await submit(t, 'first');
      await t.pumpAndSettle();
      final results = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      double offset() => t.state<ScrollableState>(results).position.pixels;
      await t.drag(find.byType(ListView), const Offset(0, -390));
      await t.pumpAndSettle();
      final before = offset();
      expect(before, greaterThan(300));
      await t.enterText(find.byType(TextField), 'draft');
      await t.pump();
      await t.tap(find.byIcon(KtuberIcons.back));
      await t.pumpAndSettle();
      expect(offset(), closeTo(before, 1));
      expect(client.requests, ['first']);
      await submit(t, 'second');
      await t.pumpAndSettle();
      expect(offset(), 0);
      expect(find.text('second 0'), findsOneWidget);
    },
  );

  testWidgets('Hide Undo survives a cancelled draft but not a new submission', (
    t,
  ) async {
    await open(t);
    await submit(t, 'saved');
    await t.pumpAndSettle();
    final container = ProviderScope.containerOf(
      t.element(find.byType(SearchScreen)),
    );
    List<String> titles() =>
        container.read(searchProvider).results.map((r) => r.title).toList();

    Future<void> hideSecond() async {
      await t.tap(find.byTooltip('Thao tác khác').at(1));
      await t.pumpAndSettle();
      await t.tap(find.text('Không quan tâm'));
      await t.pumpAndSettle();
      expect(titles(), isNot(contains('saved 1')));
    }

    final original = titles();
    await hideSecond();
    await t.enterText(find.byType(TextField), 'draft');
    await t.pump();
    await t.tap(find.byIcon(KtuberIcons.back));
    await t.pumpAndSettle();
    await t.tap(find.text('Hoàn tác'));
    await t.pumpAndSettle();
    expect(titles(), original);
    expect(client.requests, ['saved']);

    await hideSecond();
    await submit(t, 'different');
    await t.pumpAndSettle();
    final replacement = titles();
    expect(replacement.first, 'different 0');
    await t.tap(find.text('Hoàn tác'));
    await t.pumpAndSettle();
    expect(titles(), replacement);
  });

  testWidgets('Filter resets old position and ignores a superseded request', (
    t,
  ) async {
    await open(t);
    await submit(t, 'filters');
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView), const Offset(0, -390));
    await t.pumpAndSettle();
    expect(find.text('filters 0').hitTestable(), findsNothing);
    await t.tap(find.widgetWithText(ChoiceChip, 'Video'));
    await t.pump();
    await t.tap(find.widgetWithText(ChoiceChip, 'Tất cả'));
    await t.pumpAndSettle();
    expect(find.text('filters 0').hitTestable(), findsOneWidget);
    client.slow.complete(const []);
    await t.pumpAndSettle();
    expect(find.text('filters 0').hitTestable(), findsOneWidget);
    expect(client.requests, ['filters', 'filters', 'filters']);
    expect(
      find.byKey(const ValueKey('search_filter_active_dot')),
      findsNothing,
    );
  });

  testWidgets('A superseded failure cannot replace the newest results', (
    t,
  ) async {
    await open(t);
    await submit(t, 'pending');
    await submit(t, 'latest');
    client.slow.completeError(StateError('late'));
    await t.pumpAndSettle();
    expect(find.text('latest 0'), findsOneWidget);
    expect(find.text('Thử lại'), findsNothing);
    expect(client.requests, ['pending', 'latest']);
  });

  final filterButton = find.byKey(const ValueKey('search_filter_button'));
  final field = find.byType(TextField);

  Future<void> tabToQuery(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      await t.pump();
      if (t.widget<TextField>(field).focusNode!.hasFocus) return;
    }
    fail('Search field was not reachable by Tab');
  }

  testWidgets('Tab reaches the filter after results; typing still edits', (
    t,
  ) async {
    await open(t);
    await submit(t, 'done');
    await t.pumpAndSettle();
    await tabToQuery(t);
    expect(find.text('done 0'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
    }
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('Áp dụng'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.enterText(field, 'draft');
    await t.pump();
    expect(filterButton, findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('done 0'), findsOneWidget);
    expect(client.requests, ['done']);
  });

  testWidgets('Tab does not cancel a pending video filter', (t) async {
    await open(t);
    await submit(t, 'filters');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ChoiceChip, 'Video'));
    await t.pump();
    await tabToQuery(t);
    client.slow.complete(const []);
    await t.pumpAndSettle();
    expect(find.text('Không tìm thấy kết quả'), findsOneWidget);
    expect(find.text('Đặt lại bộ lọc'), findsOneWidget);
    expect(client.requests, ['filters', 'filters']);
  });

  testWidgets('Apply unchanged filter keeps scroll and avoids a refetch', (
    t,
  ) async {
    await open(t);
    await submit(t, 'first');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ChoiceChip, 'Video'));
    await t.pumpAndSettle();
    final results = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    double offset() => t.state<ScrollableState>(results).position.pixels;
    await t.drag(find.byType(ListView), const Offset(0, -390));
    await t.pumpAndSettle();
    final before = offset();
    expect(before, greaterThan(300));
    await t.tap(filterButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Đặt lại'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ChoiceChip, 'Video').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Áp dụng'));
    await t.pumpAndSettle();
    expect(offset(), closeTo(before, 1));
    expect(client.requests, ['first', 'first']);
  });

  testWidgets('Filter button announces the active dot and clears it on reset', (
    t,
  ) async {
    await open(t);
    await submit(t, 'first');
    await t.pumpAndSettle();
    final initial = t.getSemantics(filterButton).tooltip;
    await t.tap(find.widgetWithText(ChoiceChip, 'Video'));
    await t.pumpAndSettle();
    expect(t.getSemantics(filterButton).tooltip, contains('đang áp dụng'));
    await t.tap(find.widgetWithText(ChoiceChip, 'Tất cả'));
    await t.pumpAndSettle();
    expect(t.getSemantics(filterButton).tooltip, initial);
  });

  testWidgets(
    'Rapid Retry runs once; Clear ignores a late error while paused',
    (t) async {
      await open(t);
      await submit(t, 'retry');
      await t.pumpAndSettle();
      await t.tap(find.text('Thử lại'));
      await t.tap(find.text('Thử lại'));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('search_clear_button')));
      await t.pumpAndSettle();
      final lifecycle = t.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.paused);
      client.slow.completeError(StateError('late'));
      await t.pump();
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('Thử lại'), findsNothing);
      expect(find.text('Lịch sử tìm kiếm'), findsOneWidget);
      expect(t.widget<TextField>(field).controller!.text, isEmpty);
      expect(client.requests, ['retry', 'retry']);
    },
  );

  testWidgets('Rapid filter taps use the latest selection before rebuild', (
    t,
  ) async {
    await open(t);
    await submit(t, 'filters');
    await t.pumpAndSettle();
    final video = find.widgetWithText(ChoiceChip, 'Video');
    await t.tap(video);
    await t.tap(video);
    await t.tap(find.widgetWithText(ChoiceChip, 'Tất cả'));
    client.slow.complete(const []);
    await t.pumpAndSettle();
    expect(find.text('filters 0'), findsOneWidget);
    expect(client.requests, ['filters', 'filters', 'filters']);
    expect(
      find.byKey(const ValueKey('search_filter_active_dot')),
      findsNothing,
    );
  });

  testWidgets('Stale filter tap after Clear cannot leak into the next query', (
    t,
  ) async {
    await open(t);
    await submit(t, 'first');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('search_clear_button')));
    await t.tap(find.widgetWithText(ChoiceChip, 'Video'));
    await t.pumpAndSettle();
    await submit(t, 'next');
    await t.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('search_filter_active_dot')),
      findsNothing,
    );
    expect(client.requests, ['first', 'next']);
  });
}
