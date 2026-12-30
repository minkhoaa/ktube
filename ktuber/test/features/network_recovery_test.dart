import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/discovery_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/navigation/offline_provider.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/channel/providers/channel_provider.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/search/providers/search_provider.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

import '../core/player/player_service_test.dart' show FakeKtuberPlayerBackend;
import '../core/player/queue_fixture.dart' show clip;
import 'search/search_history_and_filters_test.dart'
    show MockSearchHistoryStore;

const _dns = SocketException('DNS');

class _History extends MockSearchHistoryStore {
  int writes = 0;
  @override
  Future<void> addQuery(String query) async {
    writes++;
    await super.addQuery(query);
  }
}

class _Subscriptions extends JsonSubscriptionsStore {
  @override
  Future<List<SubscribedChannel>> getSubscriptions() async => [];
}

class _Client extends InnertubeClient {
  Object? failure;
  Completer<void>? gate;
  final calls = <String>[];
  final searches = <(String, SearchFilter?)>[];

  Future<void> read(String key) async {
    calls.add(key);
    final error = failure;
    if (gate != null) await gate!.future;
    if (error != null) throw error;
  }

  @override
  Future<HomePage> getHomeFeedPage({String? continuation}) async {
    await read('feed:$continuation');
    return HomePage(
      items: [clip(continuation ?? 'one')],
      continuationToken: 'two',
    );
  }

  @override
  Future<ChannelDetail> fetchChannel(String channelId) async {
    await read('detail:$channelId');
    return ChannelDetail(
      channelId: channelId,
      title: 'Title',
      endpoints: {ChannelTab.videos: (browseId: channelId, params: null)},
    );
  }

  @override
  Future<DiscoveryPage> getChannelTabPage(
    String channelId, {
    ChannelTab tab = ChannelTab.videos,
    String? params,
    String? continuation,
  }) async {
    await read('${tab.name}:$continuation');
    return DiscoveryPage(
      items: [SearchResultItem.fromVideo(clip(continuation ?? 'one'))],
      continuationToken: 'two',
    );
  }

  @override
  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    searches.add((query, filter));
    await read('search:$continuation');
    return PagedResult(items: [SearchResultItem.fromVideo(clip(query))]);
  }

  @override
  Future<PagedResult<VideoItem>> getTrendingPage({
    String country = 'VN',
    TrendingTab tab = TrendingTab.now,
    String? continuation,
  }) async {
    await read('$country:${tab.name}:$continuation');
    return PagedResult(
      items: [clip(continuation ?? 'one')],
      continuationToken: 'two',
    );
  }

  @override
  bool get isAuthenticated => true;

  @override
  Future<List<SubscribedChannel>> fetchAllSubscribedChannels({
    int maxPages = 5,
  }) async => [];

  @override
  Future<SubscriptionsPage> getSubscriptionsFeedPage({
    String? continuation,
  }) async {
    await read('subscriptions:$continuation');
    return SubscriptionsPage(
      items: [clip(continuation ?? 'one')],
      channels: const [
        SubscribedChannel(channelId: 'removed', title: 'Remote'),
      ],
      continuationToken: 'two',
    );
  }

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async {
    await read('next:$videoId');
    return WatchNextResponse(
      videoId: videoId,
      title: 'Recovered',
      description: '',
      channelId: '',
      channelTitle: '',
      relatedVideos: [clip('one')],
      relatedContinuationToken: 'two',
    );
  }

  @override
  Future<PagedResult<VideoItem>> getRelatedVideosPage(
    String videoId, {
    String? continuation,
  }) async {
    await read('related:$continuation');
    return PagedResult(items: [clip('two')]);
  }

  @override
  Future<ShortsItem> enrichShort(ShortsItem item) async => item;

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({
    String? continuation,
  }) async {
    await read('shorts:$continuation');
    return PagedResult(
      items: [
        for (var i = 0; i < 5; i++)
          ShortsItem(videoId: '$continuation-$i', title: 'Short'),
      ],
      continuationToken: 'more',
    );
  }
}

void main() {
  late _Client client;
  late ProviderContainer scope;
  late _History history;
  late FakeKtuberPlayerBackend backend;

  void start() {
    client = _Client();
    history = _History();
    backend = FakeKtuberPlayerBackend()..renderWatchFrameOnPlay = true;
    final service = KtuberPlayerService(backend: backend);
    scope = ProviderContainer(
      overrides: [
        innertubeClientProvider.overrideWithValue(client),
        playerServiceProvider.overrideWithValue(service),
        searchHistoryStoreProvider.overrideWithValue(history),
        localSubscriptionsStoreProvider.overrideWithValue(_Subscriptions()),
      ],
    );
    addTearDown(service.dispose);
    addTearDown(client.dispose);
    addTearDown(scope.dispose);
  }

  Future<void> recover({Object? failure}) async {
    client.failure = failure;
    await scope
        .read(networkRecoveryProvider.notifier)
        .recover(RecoveryReason.online, 2);
  }

  test(
    'feed initial, refresh with retained rows, then original page cursor',
    () async {
      start();
      client.failure = _dns;
      final feed = scope.read(feedProvider.notifier);
      await pumpEventQueue();
      expect(scope.read(feedProvider).errorMessage, isNotNull);
      await recover();
      await pumpEventQueue();
      expect(scope.read(feedProvider).items.single.id, 'one');
      client.failure = TimeoutException('transport');
      await feed.reload();
      expect(scope.read(feedProvider).refreshError, isNotNull);
      client.gate = Completer();
      await recover();
      expect(scope.read(feedProvider).items.single.id, 'one');
      client.gate!.complete();
      await pumpEventQueue();
      expect(scope.read(feedProvider).refreshError, isNull);
      client.failure = _dns;
      await feed.loadMore();
      await recover();
      await pumpEventQueue();
      expect(scope.read(feedProvider).items.map((v) => v.id), ['one', 'two']);
      expect(client.calls, [
        ...List.filled(4, 'feed:null'),
        'feed:two',
        'feed:two',
      ]);
      expect(scope.exists(shortsProvider), isFalse);
      expect(scope.exists(playerProvider), isFalse);
      expect(scope.exists(subscriptionsProvider), isFalse);
    },
  );

  test(
    'late socket failure catches up once; flapping cannot replenish the budget',
    () async {
      start();
      client.failure = _dns;
      client.gate = Completer();
      final feed = scope.read(feedProvider.notifier);
      await recover(failure: _dns);
      expect(client.calls, hasLength(1));
      client.gate!.complete();
      await pumpEventQueue();
      expect(client.calls, hasLength(2));
      client.gate = Completer();
      for (var i = 0; i < 6; i++) {
        await recover(failure: _dns);
      }
      expect(client.calls, hasLength(3));
      client.gate!.complete();
      await pumpEventQueue();
      await recover();
      expect(client.calls, hasLength(3));
      await feed.reload();
      expect(client.calls, hasLength(4));
      expect(scope.read(feedProvider).errorMessage, isNull);
    },
  );

  test(
    'non-transport errors and obsolete privacy owners are not retried',
    () async {
      start();
      scope.listen(searchProvider, (_, _) {});
      final search = scope.read(searchProvider.notifier);
      for (final error in [
        const InnertubeHttpException('search', 429),
        const InnertubeHttpException('search', 401),
        const FormatException(),
        StateError('unavailable'),
        const SocketException('denied', osError: OSError('', 13)),
      ]) {
        client.failure = error;
        await search.performSearch('test');
        final count = client.calls.length;
        await recover();
        expect(client.calls, hasLength(count));
      }
      client.failure = _dns;
      await search.performSearch('private');
      scope.read(incognitoModeProvider.notifier).state = true;
      await recover();
      expect(client.calls, hasLength(6));
    },
  );

  test(
    'search retries submitted filter without writing history again',
    () async {
      start();
      scope.listen(searchProvider, (_, _) {});
      final search = scope.read(searchProvider.notifier);
      client.failure = _dns;
      const filter = SearchFilter(liveOnly: true);
      await search.performSearch('  cats  ', filter: filter);
      await recover();
      await pumpEventQueue();
      expect(client.searches, [('cats', filter), ('cats', filter)]);
      expect(history.writes, 1);
      expect(scope.read(searchProvider).error, isNull);
      client.failure = _dns;
      await search.performSearch('other');
      search.enterEditingMode('');
      await recover();
      expect(client.searches, hasLength(3));
    },
  );

  test(
    'a released route and a replaced account do not retry failed requests',
    () async {
      start();
      client.failure = _dns;
      final subscription = scope.listen(channelProvider('closed'), (_, _) {});
      scope.listen(trendingProvider, (_, _) {});
      await pumpEventQueue();
      final failed = client.calls.toList();
      expect(failed, hasLength(2));
      subscription.close();
      client.setAuthCredentials(cookie: 'SID=other', sapisid: 'new');
      await recover();
      await pumpEventQueue();
      expect(client.calls, failed);
    },
  );

  testWidgets('Feed and Search defer background recovery until resume', (
    t,
  ) async {
    const control = MethodChannel('ktuber/connectivity_control');
    const events = EventChannel('ktuber/connectivity');
    final messenger = t.binding.defaultBinaryMessenger;
    var revision = 0;
    messenger.setMockMethodCallHandler(
      control,
      (_) async => {
        'revision': ++revision,
        'hasDefaultNetwork': true,
        'networkHandle': 1,
        'validated': true,
        'monitoringActive': true,
      },
    );
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(control, null);
      messenger.setMockStreamHandler(events, null);
    });
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    start();
    scope.read(offlineProvider);
    await t.pump();
    client.failure = _dns;
    scope.listen(feedProvider, (_, _) {});
    scope.listen(searchProvider, (_, _) {});
    await scope.read(searchProvider.notifier).performSearch('cats');
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await recover();
    await t.pump();
    expect(scope.read(networkRecoveryProvider)?.isForeground, false);
    expect(client.calls, ['feed:null', 'search:null']);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump(Duration.zero);
    expect(scope.read(networkRecoveryProvider)?.isForeground, true);
    expect(client.calls, [
      'feed:null',
      'search:null',
      'feed:null',
      'search:null',
    ]);
    expect(scope.read(feedProvider).items.single.id, 'one');
    expect(scope.read(searchProvider).error, isNull);
  });

  testWidgets('inactive Shorts does not restart a failed session', (t) async {
    start();
    client.failure = _dns;
    final shorts = scope.read(shortsProvider.notifier);
    await shorts.activateAndLoad(isActive: true);
    await shorts.setActive(false);
    await recover();
    await t.pump(const Duration(seconds: 1));
    expect(client.calls, ['shorts:null']);
    expect(scope.read(shortsProvider).isActive, isFalse);
  });

  test(
    'channel distinguishes missing detail, failed tab, and failed continuation',
    () async {
      start();
      client.failure = _dns;
      final provider = channelProvider('UC1');
      scope.listen(provider, (_, _) {});
      final channel = scope.read(provider.notifier);
      await pumpEventQueue();
      await recover();
      await pumpEventQueue();
      expect(scope.read(provider).channel?.channelId, 'UC1');
      client.failure = _dns;
      await channel.selectTab(ChannelTab.videos);
      await recover();
      await pumpEventQueue();
      client.failure = _dns;
      await channel.loadMore();
      await recover();
      await pumpEventQueue();
      expect(client.calls, [
        'detail:UC1',
        'detail:UC1',
        'videos:null',
        'videos:null',
        'videos:two',
        'videos:two',
      ]);
      expect(
        scope.read(provider).channel!.pages[ChannelTab.videos]!.items,
        hasLength(2),
      );
    },
  );

  test(
    'trending bypasses cached tab on failed refresh, retaining route country and cursor',
    () async {
      start();
      scope.listen(trendingProvider, (_, _) {});
      final trending = scope.read(trendingProvider.notifier);
      await pumpEventQueue();
      trending.setCountry('JP');
      await pumpEventQueue();
      await trending.loadTrending(tab: TrendingTab.music);
      client.failure = _dns;
      await trending.loadTrending();
      await recover();
      await pumpEventQueue();
      client.failure = _dns;
      await trending.loadMore();
      await recover();
      await pumpEventQueue();
      expect(client.calls.skip(2), [
        'JP:music:null',
        'JP:music:null',
        'JP:music:null',
        'JP:music:two',
        'JP:music:two',
      ]);
      expect(scope.read(trendingProvider).musicChartsVideos, hasLength(2));
    },
  );

  test(
    'subscription recovery respects explicit local unsubscribe and cursor',
    () async {
      start();
      client.failure = _dns;
      final subs = scope.read(subscriptionsProvider.notifier);
      await pumpEventQueue();
      scope
          .read(localSubscribedIdsProvider.notifier)
          .setSubscribedIdLocal('removed', false);
      await recover();
      await pumpEventQueue();
      client.failure = _dns;
      await subs.loadMore();
      await recover();
      await pumpEventQueue();
      expect(scope.read(subscriptionsProvider).feedVideos, hasLength(2));
      expect(
        scope.read(localSubscribedIdsProvider),
        isNot(contains('removed')),
      );
      expect(
        scope.read(subscriptionsProvider).channels.map((c) => c.channelId),
        isNot(contains('removed')),
      );
      expect(client.calls, [
        'subscriptions:null',
        'subscriptions:null',
        'subscriptions:two',
        'subscriptions:two',
      ]);
    },
  );

  testWidgets('WatchNext and related recovery never restart healthy playback', (
    t,
  ) async {
    start();
    client.failure = _dns;
    final player = scope.read(playerProvider.notifier);
    await player.playVideo(clip('SELF'));
    backend.emit('main', 'state', {'status': 'playing'});
    await t.pump(const Duration(milliseconds: 350));
    expect(player.watchNextFailed, isTrue);
    await recover();
    await t.pump();
    expect(scope.read(playerProvider).watchNextData?.title, 'Recovered');
    client.failure = _dns;
    await player.loadMoreRelated();
    expect(scope.read(playerProvider).watchNextData?.relatedError, isNotNull);
    await recover();
    await t.pump(const Duration(seconds: 1));
    expect(
      scope.read(playerProvider).watchNextData?.relatedVideos,
      hasLength(2),
    );
    expect(scope.read(playerProvider).isPlaying, isTrue);
    expect(
      backend.calls.where((call) => call.method == 'playVideo'),
      hasLength(1),
    );
    expect(client.calls, [
      'next:SELF',
      'next:SELF',
      'related:two',
      'related:two',
    ]);
  });

  testWidgets(
    'Shorts recovers active feed then page without resetting current card',
    (t) async {
      start();
      client.failure = _dns;
      final shorts = scope.read(shortsProvider.notifier);
      await shorts.activateAndLoad(isActive: true);
      expect(scope.read(shortsProvider).feedErrorMessage, isNotNull);
      await recover();
      await t.pump(const Duration(seconds: 1));
      expect(scope.read(shortsProvider).items, hasLength(5));
      client.failure = _dns;
      await shorts.loadMore();
      final current = scope.read(shortsProvider).currentIndex;
      await recover();
      await t.pump(const Duration(seconds: 1));
      expect(scope.read(shortsProvider).items, hasLength(10));
      expect(scope.read(shortsProvider).currentIndex, current);
      expect(client.calls, [
        'shorts:null',
        'shorts:null',
        'shorts:more',
        'shorts:more',
      ]);
      await shorts.setActive(false);
      await t.pump(const Duration(seconds: 5));
    },
  );
}
