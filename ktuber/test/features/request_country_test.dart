import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/endpoints/discovery_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/history_endpoint.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/features/channel/providers/channel_provider.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/providers/playlist_provider.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/search/providers/search_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'package:ktuber/features/subscriptions/presentation/subscriptions_screen.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

import '../core/player/player_service_test.dart' show FakeKtuberPlayerBackend;
import '../core/player/queue_fixture.dart' show clip;
import 'search/search_history_and_filters_test.dart'
    show MockSearchHistoryStore;

class _Client extends InnertubeClient {
  final latePage = Completer<void>();
  final lateSuggestions = Completer<List<String>>();
  final requests = <(String, String?)>[];

  @override
  bool get isAuthenticated => true;

  @override
  Future<List<SubscribedChannel>> fetchAllSubscribedChannels({
    int maxPages = 5,
  }) async => [];

  @override
  Future<PlaylistDetail> fetchPlaylistPage(
    String playlistId, {
    String? continuation,
  }) async {
    final region = defaultGl;
    requests.add((region, continuation));
    if (continuation != null) await latePage.future;
    return PlaylistDetail(
      id: playlistId,
      title: 'list',
      author: '',
      videos: [clip(continuation == null ? region : 'late')],
      continuationToken: '$region-playlist',
    );
  }

  @override
  Future<ChannelDetail> fetchChannel(String channelId) async => ChannelDetail(
    channelId: channelId,
    title: defaultGl,
    endpoints: {ChannelTab.home: (browseId: channelId, params: null)},
  );

  @override
  Future<DiscoveryPage> getChannelTabPage(
    String channelId, {
    ChannelTab tab = ChannelTab.videos,
    String? params,
    String? continuation,
  }) async {
    final region = defaultGl;
    requests.add((region, continuation));
    if (continuation != null) await latePage.future;
    return DiscoveryPage(
      items: [
        SearchResultItem.fromVideo(
          clip(continuation == null ? region : 'late'),
        ),
      ],
      continuationToken: '$region-channel',
    );
  }

  @override
  Future<HistoryPageResult> getWatchHistoryPage({
    String? continuation,
    String? query,
    int initialOffsetIndex = 0,
  }) async {
    final region = defaultGl;
    requests.add((region, continuation));
    if (continuation != null) await latePage.future;
    return HistoryPageResult(
      items: [
        HistoryItem(
          video: clip(continuation == null ? region : 'late'),
          watchedAt: DateTime(2025),
          isRemote: true,
        ),
      ],
      continuationToken: query == null ? '$region-history' : '$region-query',
    );
  }

  @override
  Future<ShortsItem> enrichShort(ShortsItem item) async => item;

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({
    String? continuation,
  }) async {
    final region = defaultGl;
    requests.add((region, continuation));
    if (continuation != null) await latePage.future;
    return PagedResult(
      items: [
        for (var i = 0; i < 4; i++)
          ShortsItem(
            videoId: continuation == null ? '$region-$i' : 'late-$i',
            title: region,
          ),
      ],
      continuationToken: '$region-shorts',
    );
  }

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async =>
      WatchNextResponse(
        videoId: videoId,
        title: '',
        description: '',
        channelId: '',
        channelTitle: '',
        relatedVideos: [clip(defaultGl)],
        relatedContinuationToken: '$defaultGl-watch',
      );

  @override
  Future<PagedResult<VideoItem>> getRelatedVideosPage(
    String videoId, {
    String? continuation,
  }) async {
    requests.add((defaultGl, continuation));
    await latePage.future;
    return PagedResult(items: [clip('late')], continuationToken: 'stale');
  }

  @override
  Future<HomePage> getHomeFeedPage({String? continuation}) async {
    final region = defaultGl;
    requests.add((region, continuation));
    if (continuation == 'VN-home') await latePage.future;
    return HomePage(
      items: [clip('$region-feed')],
      chips: [(token: '$region-topic', label: region)],
      continuationToken: '$region-home',
    );
  }

  @override
  Future<SubscriptionsPage> getSubscriptionsFeedPage({
    String? continuation,
  }) async {
    final region = defaultGl;
    requests.add((region, continuation));
    if (continuation == 'VN-sub') await latePage.future;
    return SubscriptionsPage(
      items: [clip('$region-subscription')],
      continuationToken: '$region-sub',
    );
  }

  @override
  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    final region = defaultGl;
    requests.add((region, continuation));
    if (continuation == 'VN-search') await latePage.future;
    return PagedResult(
      items: [SearchResultItem.fromVideo(clip('$region-result'))],
      continuationToken: '$region-search',
    );
  }

  @override
  Future<List<String>> getSearchSuggestions(String query) async =>
      defaultGl == 'VN' ? lateSuggestions.future : ['JP suggestion'];
}

class _Backend extends FakeKtuberPlayerBackend {
  final countries = <String>[];
  @override
  Future<bool> setContentCountry(String country) async {
    countries.add(country);
    return true;
  }
}

class _Settings extends SettingsStore {
  @override
  Future<Map<String, Object?>> load() async => SettingsStore.defaults;

  @override
  Future<Map<String, Object?>> save(Map<String, Object?> changes) async => {
    ...SettingsStore.defaults,
    ...changes,
  };
}

class _Subscriptions extends JsonSubscriptionsStore {
  @override
  Future<List<SubscribedChannel>> getSubscriptions() async => [];
}

void main() {
  group('retained continuation owners', () {
    late _Client client;
    late _Backend backend;
    late ProviderContainer scope;

    void start({LocalPlaylistsStore? store}) {
      client = _Client();
      backend = _Backend()..renderWatchFrameOnPlay = true;
      final service = KtuberPlayerService(backend: backend);
      scope = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(_Settings()),
          if (store != null)
            localPlaylistsStoreProvider.overrideWithValue(store),
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(client.dispose);
      addTearDown(service.dispose);
    }

    void verifyNoPlaybackChanges() {
      const changes = {'playVideo', 'activatePreparedShort', 'stop', 'pause'};
      expect(
        backend.calls.map((call) => call.method).where(changes.contains),
        isEmpty,
      );
      scope.dispose();
    }

    test(
      'synchronized playlist drops VN cursor on disk and rejects late response',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'regional-playlists',
        );
        addTearDown(() => directory.delete(recursive: true));
        final store = JsonPlaylistsStore(
          directoryProvider: () async => directory,
        );
        start(store: store);
        final lists = scope.read(userPlaylistsProvider.notifier);
        await lists.loadPlaylists();
        await lists.syncPlaylistVideos('watch_later');
        final disk = JsonPlaylistsStore(
          directoryProvider: () async => directory,
        );
        expect(
          (await disk.getAllPlaylists()).first.continuationToken,
          'VN-playlist',
        );
        final pending = lists.syncPlaylistVideos('watch_later', loadMore: true);
        expect(client.requests.last, ('VN', 'VN-playlist'));
        scope.read(settingsProvider.notifier).setContentCountry('JP');
        expect(
          scope.read(userPlaylistsProvider).first.continuationToken,
          isNull,
        );
        await lists.syncPlaylistVideos('watch_later', loadMore: true);
        expect((await disk.getAllPlaylists()).first.continuationToken, isNull);
        await lists.syncPlaylistVideos('watch_later');
        client.latePage.complete();
        await pending;
        await lists.loadPlaylists();
        for (final list in [
          scope.read(userPlaylistsProvider).first,
          (await disk.getAllPlaylists()).first,
        ]) {
          expect(list.videoIds, ['JP']);
          expect(list.continuationToken, 'JP-playlist');
        }
        expect(client.requests, [
          ('VN', null),
          ('VN', 'VN-playlist'),
          ('JP', null),
        ]);
        verifyNoPlaybackChanges();
      },
    );

    test(
      'JP cold start discards persisted VN and legacy playlist cursors',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'cold-playlists',
        );
        addTearDown(() => directory.delete(recursive: true));
        final store = JsonPlaylistsStore(
          directoryProvider: () async => directory,
        );
        for (final id in ['watch_later', 'liked_videos']) {
          await store.updatePlaylistMetadata(
            id,
            (p) => p.copyWith(
              continuationToken: 'VN-token',
              continuationCountry: id == 'watch_later' ? 'VN' : null,
            ),
          );
        }
        start(store: store);
        scope.read(settingsProvider.notifier).setContentCountry('JP');
        final lists = scope.read(userPlaylistsProvider.notifier);
        await lists.loadPlaylists();
        for (final list in scope.read(userPlaylistsProvider)) {
          expect(list.continuationToken, isNull);
          await lists.syncPlaylistVideos(list.id, loadMore: true);
        }
        expect(client.requests, isEmpty);
        expect(
          (await store.getAllPlaylists()).map((p) => p.continuationToken),
          everyElement(isNull),
        );
        verifyNoPlaybackChanges();
      },
    );

    testWidgets('Channel reloads in JP and rejects the old VN tab page', (
      t,
    ) async {
      start();
      final channel = channelProvider('UC1');
      scope.listen(channel, (_, _) {});
      final notifier = scope.read(channel.notifier);
      await t.pump();
      final pending = notifier.loadMore();
      expect(client.requests.last, ('VN', 'VN-channel'));
      scope.read(settingsProvider.notifier).setContentCountry('JP');
      expect(
        scope.read(channel).channel?.pages[ChannelTab.home]?.continuationToken,
        isNull,
      );
      await notifier.loadMore();
      await t.pump();
      client.latePage.complete();
      await pending;
      final home = scope.read(channel).channel!.pages[ChannelTab.home]!;
      expect(home.items.single.video?.id, 'JP');
      expect(home.continuationToken, 'JP-channel');
      expect(client.requests, [
        ('VN', null),
        ('VN', 'VN-channel'),
        ('JP', null),
      ]);
      verifyNoPlaybackChanges();
    });

    for (final search in [false, true]) {
      testWidgets(
        'History rejects VN pagination on JP switch (search: $search)',
        (t) async {
          start();
          final history = scope.read(historyProvider.notifier);
          await history.syncFromYouTube();
          if (search) {
            history.setSearchQuery('music');
            await t.pump(const Duration(milliseconds: 350));
          }
          final pending = history.loadMoreRemote();
          expect(client.requests.last, (
            'VN',
            search ? 'VN-query' : 'VN-history',
          ));
          scope.read(settingsProvider.notifier).setContentCountry('JP');
          expect(scope.read(historyProvider).continuationToken, isNull);
          expect(scope.read(historyProvider).remoteSearchContinuation, isNull);
          await history.loadMoreRemote();
          client.latePage.complete();
          await pending;
          await history.syncFromYouTube();
          await t.pump(const Duration(milliseconds: 350));
          final result = scope.read(historyProvider);
          expect(result.continuationToken, 'JP-history');
          if (search) expect(result.remoteSearchContinuation, 'JP-query');
          expect(
            result.filteredItems.map((i) => i.video.id),
            isNot(contains('late')),
          );
          expect(
            client.requests.where((r) => r.$1 == 'JP' && r.$2 != null),
            isEmpty,
          );
          verifyNoPlaybackChanges();
        },
      );
    }

    testWidgets('Playlist and Watch reject VN pages without restarting Watch', (
      t,
    ) async {
      start();
      final playlist = playlistProvider('PL');
      final list = scope.read(playlist.notifier);
      final watch = scope.read(playerProvider.notifier);
      await watch.playVideo(clip('playing'));
      backend.emit('main', 'state', {'status': 'playing'});
      await t.pump(const Duration(milliseconds: 350));
      expect(scope.read(playerProvider).isPlaying, isTrue);
      final pending = Future.wait([list.loadMore(), watch.loadMoreRelated()]);
      backend.calls.clear();
      expect(
        client.requests,
        containsAll([('VN', 'VN-playlist'), ('VN', 'VN-watch')]),
      );
      scope.read(settingsProvider.notifier).setContentCountry('JP');
      expect(scope.read(playlist).playlist?.continuationToken, isNull);
      expect(
        scope.read(playerProvider).watchNextData?.relatedContinuationToken,
        isNull,
      );
      await t.pump();
      client.latePage.complete();
      await pending;
      final detail = scope.read(playlist).playlist!;
      expect(detail.videos.single.id, 'JP');
      expect(detail.continuationToken, 'JP-playlist');
      final active = scope.read(playerProvider);
      expect(active.watchNextData!.relatedVideos.single.id, 'JP');
      expect(active.watchNextData!.relatedContinuationToken, 'JP-watch');
      expect(active.currentVideo?.id, 'playing');
      expect(active.isPlaying, isTrue);
      verifyNoPlaybackChanges();
    });

    testWidgets(
      'Shorts discards a late VN page while the active card keeps playing',
      (t) async {
        start();
        final shorts = scope.read(shortsProvider.notifier);
        await shorts.activateAndLoad(isActive: true);
        backend.emit('shorts', 'firstFrame', {
          'videoId': 'VN-0',
          'textureId': 202,
        });
        backend.emit('shorts', 'state', {'status': 'playing'});
        await t.pump();
        final pending = shorts.loadMore();
        backend.calls.clear();
        expect(client.requests.last, ('VN', 'VN-shorts'));
        scope.read(settingsProvider.notifier).setContentCountry('JP');
        expect(scope.read(shortsProvider).continuationToken, isNull);
        await t.pump();
        client.latePage.complete();
        await pending;
        final state = scope.read(shortsProvider);
        expect(client.requests.last, ('JP', null));
        expect(state.continuationToken, 'JP-shorts');
        expect(state.items.map((item) => item.videoId), [
          for (final region in ['VN', 'JP'])
            for (var i = 0; i < 4; i++) '$region-$i',
        ]);
        expect(state.activeVideoId, 'VN-0');
        expect(state.isPlaying, isTrue);
        verifyNoPlaybackChanges();
      },
    );
  });

  testWidgets(
    'VN to JP refreshes mounted Home, Search sessions and Subscriptions before late VN pages',
    (t) async {
      final client = _Client();
      final backend = _Backend();
      final service = KtuberPlayerService(backend: backend);
      addTearDown(client.dispose);
      addTearDown(service.dispose);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            settingsStoreProvider.overrideWithValue(_Settings()),
            localSubscriptionsStoreProvider.overrideWithValue(_Subscriptions()),
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
            searchHistoryStoreProvider.overrideWithValue(
              MockSearchHistoryStore(),
            ),
          ],
          child: MaterialApp(
            home: IndexedStack(
              index: 2,
              children: [
                const FeedScreen(),
                const SubscriptionsScreen(),
                SearchScreen.session(initialQuery: 'music'),
                SearchScreen.session(),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final scope = ProviderScope.containerOf(
        t.element(find.byType(FeedScreen, skipOffstage: false)),
        listen: false,
      );
      final sessions = find
          .byType(SearchScreen, skipOffstage: false)
          .evaluate()
          .map((e) => ProviderScope.containerOf(e, listen: false))
          .toList();
      final search = sessions.first;
      final draft = sessions.last;
      final feed = scope.read(feedProvider.notifier);
      final subs = scope.read(subscriptionsProvider.notifier);
      final results = search.read(searchProvider.notifier);
      expect(scope.read(feedProvider).items.single.id, 'VN-feed');
      expect(
        scope.read(subscriptionsProvider).feedVideos.single.id,
        'VN-subscription',
      );
      expect(search.read(searchProvider).results.single.id, 'VN-result');
      await feed.selectChip('VN-topic');
      draft.read(searchProvider.notifier).onQueryChanged('draft');
      await t.pump(SearchNotifier.suggestionDebounce);
      final pending = Future.wait([
        feed.loadMore(),
        subs.loadMore(),
        results.loadMore(),
      ]);
      expect(
        client.requests,
        containsAll([('VN', 'VN-home'), ('VN', 'VN-sub'), ('VN', 'VN-search')]),
      );
      scope.read(settingsProvider.notifier).setContentCountry('JP');
      await Future.wait([
        feed.selectChip('VN-topic'),
        feed.loadMore(),
        subs.loadMore(),
        results.loadMore(),
      ]);
      await t.pump(SearchNotifier.suggestionDebounce);
      await t.pumpAndSettle();
      client.latePage.complete();
      client.lateSuggestions.complete(['VN suggestion']);
      await pending;
      await t.pumpAndSettle();
      expect(backend.countries, ['VN', 'JP']);
      expect(scope.read(feedProvider).selectedChipToken, isNull);
      expect(scope.read(feedProvider).chips.single.token, 'JP-topic');
      expect(scope.read(feedProvider).items.single.id, 'JP-feed');
      expect(scope.read(feedProvider).continuationToken, 'JP-home');
      expect(
        scope.read(subscriptionsProvider).feedVideos.single.id,
        'JP-subscription',
      );
      expect(scope.read(subscriptionsProvider).continuationToken, 'JP-sub');
      expect(search.read(searchProvider).results.single.id, 'JP-result');
      expect(search.read(searchProvider).continuationToken, 'JP-search');
      expect(draft.read(searchProvider).suggestions, ['JP suggestion']);
      await feed.selectChip('JP-topic');
      await feed.selectChip(null);
      expect(scope.read(feedProvider).items.single.id, 'JP-feed');
      expect(
        client.requests.where(
          (r) => r.$1 == 'JP' && r.$2?.startsWith('VN') == true,
        ),
        isEmpty,
      );
    },
  );
}
