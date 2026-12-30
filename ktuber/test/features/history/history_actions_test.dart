import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/endpoints/history_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

class _Pages extends Fake implements InnertubeClient {
  final pending = <String, Completer<HistoryPageResult>>{};
  @override
  bool get isAuthenticated => true;

  @override
  Future<HistoryPageResult> getWatchHistoryPage({
    String? query,
    String? continuation,
    int initialOffsetIndex = 0,
  }) async {
    if (continuation == null) {
      return HistoryPageResult(continuationToken: query ?? 'normal');
    }
    return (pending[continuation] = Completer<HistoryPageResult>()).future;
  }
}

class _Player extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _Player() : super(const KtuberPlayerState(status: PlaybackStatus.idle));

  final warmed = <String>[];
  final played = <String>[];

  @override
  Future<void> prefetchPointerDown(VideoItem video) async {
    warmed.add(video.id);
  }

  @override
  Future<void> playVideo(
    VideoItem video, {
    String? localUri,
    int? startPositionMs,
  }) async {
    played.add(video.id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

VideoItem _video(String id) => VideoItem(
  id: id,
  title: 'Video $id',
  author: 'Kênh $id',
  duration: '01:00',
  thumbnailUrl: '',
);

void main() {
  late ProviderContainer scope;
  late HistoryNotifier history;
  late _Player player;

  setUp(() {
    player = _Player();
    scope = ProviderContainer(
      overrides: [playerProvider.overrideWith((_) => player)],
    );
    history = scope.read(historyProvider.notifier)..recordHistory(_video('A'));
  });
  tearDown(() => scope.dispose());

  testWidgets('account reset revokes the active search continuation', (
    t,
  ) async {
    final pages = _Pages();
    final h = HistoryNotifier(null, pages);
    addTearDown(h.dispose);
    await h.ready;
    h.setSearchQuery('A');
    await t.pump(const Duration(milliseconds: 400));
    final pending = h.loadMoreRemote();
    expect(h.state.isLoadingMore, isTrue);
    await h.clearRemoteHistory();
    pages.pending['A']!.complete(
      const HistoryPageResult(continuationToken: 'old'),
    );
    await pending;
    expect(h.state.isLoadingMore, isFalse);
    expect(h.state.searchQuery, isEmpty);
    expect(h.state.remoteSearchContinuation, isNull);
  });

  for (final first in ['A', 'normal']) {
    for (final fail in [true, false]) {
      testWidgets(
        '$first late page (failure: $fail) cannot release B or block clear',
        (t) async {
          final pages = _Pages();
          final h = HistoryNotifier(null, pages);
          addTearDown(h.dispose);
          await h.syncFromYouTube();
          Future<void> search(String q) async {
            h.setSearchQuery(q);
            expect(h.state.isLoadingMore, isFalse);
            await t.pump(const Duration(milliseconds: 400));
          }

          if (first != 'normal') await search(first);
          final a = h.loadMoreRemote();
          expect(h.state.isLoadingMore, isTrue);
          await search('B');
          final b = h.loadMoreRemote();
          expect(h.state.isLoadingMore, isTrue);
          if (fail) {
            pages.pending[first]!.completeError(StateError('old'));
          } else {
            pages.pending[first]!.complete(const HistoryPageResult());
          }
          await a;
          expect(h.state.isLoadingMore, isTrue);
          expect(h.state.syncError, isNull);
          await search('');
          final normal = h.loadMoreRemote();
          pages.pending['B']!.completeError(StateError('late'));
          await b;
          expect(h.state.isLoadingMore, isTrue);
          pages.pending['normal']!.completeError(StateError('current'));
          await normal;
          expect(h.state.isLoadingMore, isFalse);
          expect(h.state.syncError, contains('current'));
        },
      );
    }
  }

  Future<void> mount(WidgetTester t, Widget page) async {
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(home: page),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> insertWhilePressed(WidgetTester t, Finder target) async {
    final press = await t.startGesture(t.getCenter(target));
    history.recordHistory(_video('B'));
    await t.pump();
    await press.up();
    await t.pumpAndSettle();
  }

  testWidgets('clear history requires explicit confirmation', (t) async {
    await mount(t, const HistoryScreen());
    for (final confirm in [false, true]) {
      await t.tap(find.byTooltip('Xóa toàn bộ lịch sử'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(scope.read(historyProvider).items, hasLength(1));
      await t.tap(find.text(confirm ? 'Xóa' : 'Hủy'));
      await t.pumpAndSettle();
      expect(scope.read(historyProvider).items.isEmpty, confirm);
    }
  });

  testWidgets('an account reset clears the visible history query', (t) async {
    await mount(t, const HistoryScreen());
    final field = find.byType(TextFormField);
    await t.enterText(field, 'query');
    expect(scope.read(historyProvider).searchQuery, 'query');
    unawaited(history.clearRemoteHistory());
    await t.pump();
    expect(
      t.widget<EditableText>(find.byType(EditableText)).controller.text,
      isEmpty,
    );
    expect(find.text('Video A'), findsOneWidget);
  });

  testWidgets('history delete never transfers to an inserted row', (t) async {
    await mount(t, const HistoryScreen());
    await insertWhilePressed(t, find.byTooltip('Xóa khỏi lịch sử'));
    expect(scope.read(historyProvider).items.map((e) => e.video.id), [
      'B',
      'A',
    ]);
    await t.tap(find.byTooltip('Xóa khỏi lịch sử').last);
    await t.pumpAndSettle();
    expect(scope.read(historyProvider).items.single.video.id, 'B');
  });

  for (final page in const [HistoryScreen(), LibraryScreen()]) {
    testWidgets(
      '${page.runtimeType}: tap cannot start a different video after reorder',
      (t) async {
        await mount(t, page);
        await insertWhilePressed(t, find.text('Video A'));
        expect(player.warmed, ['A']);
        expect(player.played, isEmpty);
        expect(scope.read(playerExpandedProvider), isFalse);
        await t.tap(find.text('Video A'));
        await t.pumpAndSettle();
        expect(player.played, ['A']);
        expect(scope.read(playerExpandedProvider), isTrue);
      },
    );
  }

  testWidgets(
    'history matches pasted title or channel without surrounding whitespace',
    (t) async {
      await mount(t, const HistoryScreen());
      for (final query in [' video a ', ' KÊNH A  ']) {
        await t.enterText(find.byType(TextField), query);
        await t.pumpAndSettle();
        expect(find.text('Video A'), findsOneWidget);
      }
    },
  );

  testWidgets('no history matches does not claim watch history was erased', (
    t,
  ) async {
    await mount(t, const HistoryScreen());
    await t.enterText(find.byType(TextField), 'Missing');
    await t.pumpAndSettle();
    expect(find.text('Không có video nào trong lịch sử'), findsNothing);
    expect(find.text('Không tìm thấy video phù hợp'), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await t.pumpAndSettle();
    expect(find.text('Video A'), findsOneWidget);
  });
}
