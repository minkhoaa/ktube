import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/player/viewport_idle_prefetcher.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/subscriptions/presentation/subscriptions_screen.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';

import 'search/search_history_and_filters_test.dart'
    show MockSearchHistoryStore;

VideoItem _video(String id) => VideoItem(
  id: id,
  title: id,
  author: 'KT',
  duration: '01:00',
  thumbnailUrl: '',
);

List<VideoItem> _videos(String prefix) =>
    List.generate(12, (index) => _video('$prefix-$index'));

class _Player extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _Player() : super(const KtuberPlayerState(status: PlaybackStatus.idle));

  final calls = <List<String>>[];

  void mini(VideoItem? video) {
    state = KtuberPlayerState(
      currentVideo: video,
      status: video == null ? PlaybackStatus.idle : PlaybackStatus.playing,
    );
  }

  @override
  Future<void> prefetchPointerDown(VideoItem video) async {}

  @override
  Future<bool> prefetchWatchCandidates(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
  }) async {
    calls.add(videos.map((video) => video.id).toList());
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Discovery extends InnertubeClient {
  @override
  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async => PagedResult(
    items: [
      const SearchResultItem(
        type: SearchResultType.channel,
        id: 'channel',
        title: 'Search channel',
      ),
      ..._videos(query).map(SearchResultItem.fromVideo),
    ],
  );

  @override
  Future<List<String>> getSearchSuggestions(String query) async => const [];

  @override
  Future<PagedResult<VideoItem>> getTrendingPage({
    String country = 'VN',
    TrendingTab tab = TrendingTab.now,
    String? continuation,
  }) async => PagedResult(items: _videos(tab.name));
}

class _Subscriptions extends StateNotifier<SubscriptionsState>
    implements SubscriptionsNotifier {
  _Subscriptions()
    : super(
        SubscriptionsState(
          isAuthenticated: true,
          feedVideos: _videos('subscription'),
        ),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_Player> _mount(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final player = _Player();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerProvider.overrideWith((_) => player),
        innertubeClientProvider.overrideWith((_) => _Discovery()),
        searchHistoryStoreProvider.overrideWithValue(MockSearchHistoryStore()),
        subscriptionsProvider.overrideWith((_) => _Subscriptions()),
        activeTabIndexProvider.overrideWith((_) => 2),
      ],
      child: MaterialApp(home: home),
    ),
  );
  await tester.pump();
  return player;
}

const _idle = ViewportIdlePrefetcher.delay;

void main() {
  testWidgets('idle helper remembers accepted IDs for only 20 seconds', (
    tester,
  ) async {
    var now = DateTime(2026);
    var calls = 0;
    final prefetcher = ViewportIdlePrefetcher(
      clock: () => now,
      visibleVideos: () => [_video('a'), _video('b')],
      prefetch: (_) async => ++calls > 1,
    );
    addTearDown(prefetcher.dispose);

    Future<void> schedule() async {
      prefetcher.schedule();
      await tester.pump(_idle);
    }

    await schedule();
    expect(calls, 1);
    await schedule();
    expect(calls, 2, reason: 'Native rejected the first request');
    now = now.add(const Duration(seconds: 19));
    await schedule();
    expect(calls, 2);
    now = now.add(const Duration(seconds: 1));
    await schedule();
    expect(calls, 3);
  });

  testWidgets('Search and playlists warm only the first visible rows before the scroll debounce', (tester) async {
    for (final page in <Widget>[
      const SearchScreen(initialQuery: 'result'),
      PlaylistScreen(initialPlaylist: PlaylistDetail(
        id: 'PL', title: 'Playlist', author: 'KT', videos: _videos('result'),
      )),
    ]) {
      final player = await _mount(tester, page);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 79));
      expect(player.calls, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(player.calls.single, ['result-0', 'result-1']);
      await tester.pump(_idle);
      expect(player.calls, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('closing the miniplayer rechecks resume for the unchanged playlist viewport', (tester) async {
    final player = await _mount(tester, PlaylistScreen(initialPlaylist: PlaylistDetail(
      id: 'PL', title: 'Playlist', author: 'KT', videos: _videos('row'),
    )));
    player.mini(_video('row-0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(player.calls.single, ['row-0', 'row-1']);
    player.mini(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 79));
    expect(player.calls, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.calls, hasLength(2));
    expect(player.calls.last, player.calls.first);
    await tester.pump(_idle);
    expect(player.calls, hasLength(2));
  });

  testWidgets('Search cancels on pointer down and rewarms after collapse', (
    tester,
  ) async {
    final player = await _mount(
      tester,
      const SearchScreen(initialQuery: 'result'),
    );
    await tester.pump();
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(SearchScreen)),
    );
    final expanded = scope.read(playerExpandedProvider.notifier);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('result-0')),
    );
    await tester.pump(_idle);
    expect(player.calls, isEmpty);
    await gesture.cancel();

    for (var i = 0; i < 2; i++) {
      expanded.state = true;
      await tester.pump(_idle);
      expect(player.calls, hasLength(i));
      expanded.state = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(player.calls, hasLength(i + 1));
      expect(player.calls.last, ['result-0', 'result-1']);
    }
  });

  testWidgets('idle helper debounces, cancels and suppresses duplicate IDs', (
    tester,
  ) async {
    final batches = <List<String>>[];
    var visible = [
      _video(''),
      _video('a'),
      _video('a'),
      _video('b'),
      _video('c'),
    ];
    final prefetcher = ViewportIdlePrefetcher(
      visibleVideos: () => visible,
      prefetch: (videos) async {
        batches.add(videos.map((video) => video.id).toList());
        return true;
      },
    );

    prefetcher.schedule();
    await tester.pump(const Duration(milliseconds: 200));
    prefetcher.schedule();
    await tester.pump(const Duration(milliseconds: 349));
    expect(batches, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(batches, [
      ['a', 'b'],
    ]);

    prefetcher.schedule();
    await tester.pump(_idle);
    expect(batches, hasLength(1));
    prefetcher.schedule(force: true);
    await tester.pump(_idle);
    expect(batches, [
      ['a', 'b'],
      ['a', 'b'],
    ]);

    visible = [_video('b'), _video('c')];
    prefetcher.schedule();
    prefetcher.cancel();
    await tester.pump(_idle);
    expect(batches, hasLength(2));
    prefetcher.schedule();
    await tester.pump(_idle);
    expect(batches.last, ['b', 'c']);

    prefetcher.schedule(force: true);
    prefetcher.dispose();
    await tester.pump(_idle);
    expect(batches, hasLength(3));
  });

  testWidgets(
    'Search cancels a draft and warms visible video results after scroll',
    (tester) async {
      final player = await _mount(
        tester,
        const SearchScreen(initialQuery: 'old'),
      );
      await tester.pump();
      expect(find.text('old-0'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'new');
      await tester.pump(_idle);
      expect(player.calls, isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(_idle);
      expect(player.calls.single, ['new-0', 'new-1']);

      final list = find.byKey(const PageStorageKey<String>('search-results'));
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, -30));
      await gesture.moveBy(const Offset(0, -660));
      await tester.pump(_idle);
      expect(player.calls, hasLength(1));
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(_idle);
      expect(player.calls, hasLength(2));
      expect(player.calls.last, ['new-1', 'new-2']);
    },
  );

  testWidgets('Trending only warms the active category after it settles', (
    tester,
  ) async {
    final player = await _mount(tester, const TrendingScreen());
    await tester.tap(find.text('Âm nhạc (Charts)'));
    await tester.pump();
    expect(player.calls, isEmpty);
    await tester.pumpAndSettle();
    await tester.pump(_idle);
    expect(player.calls.single, ['music-0', 'music-1']);

    final tabs = DefaultTabController.of(tester.element(find.byType(TabBar)));
    for (final tab in [
      TrendingTab.gaming,
      TrendingTab.movies,
      TrendingTab.now,
    ]) {
      final previousCalls = player.calls.length;
      tabs.animateTo(tab.index);
      await tester.pumpAndSettle();
      await tester.pump(_idle);
      expect(player.calls, hasLength(previousCalls + 1));
      expect(player.calls.last, ['${tab.name}-0', '${tab.name}-1']);
    }
  });

  testWidgets('Channel only warms Videos and cancels when a route covers it', (
    tester,
  ) async {
    final player = await _mount(
      tester,
      ChannelScreen(
        initialChannel: ChannelDetail(
          channelId: 'UC_test',
          title: 'Channel',
          homeVideos: _videos('home'),
          uploadVideos: _videos('upload'),
        ),
      ),
    );
    await tester.pump(_idle);
    expect(player.calls, isEmpty);
    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    await tester.pump(_idle);
    expect(player.calls, isEmpty);
    navigator.pop();
    await tester.pumpAndSettle();
    await tester.pump(_idle);
    expect(player.calls.single, ['upload-0', 'upload-1']);
  });

  testWidgets(
    'Subscriptions cancels on a shell tab switch and a root route push',
    (tester) async {
      final player = await _mount(
        tester,
        const PersistentShell(
          tabs: [
            Text('Home route'),
            SizedBox(),
            SubscriptionsScreen(),
            SizedBox(),
          ],
        ),
      );
      await tester.tap(find.text('Trang chủ'));
      await tester.pump();
      await tester.pump(_idle);
      expect(player.calls, isEmpty);
      await tester.tap(find.text('Kênh đăng ký'));
      await tester.pump();
      final root = Navigator.of(
        tester.element(find.byType(SubscriptionsScreen)),
        rootNavigator: true,
      );
      root.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      await tester.pump(_idle);
      expect(player.calls, isEmpty);
      root.pop();
      await tester.pumpAndSettle();
      await tester.pump(_idle);
      expect(player.calls.single, ['subscription-0', 'subscription-1']);
    },
  );
}
