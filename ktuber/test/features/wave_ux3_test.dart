import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/endpoints/history_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/discovery_endpoint.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/playback_history_reporter.dart';
import 'package:ktuber/core/navigation/offline_provider.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/storage/downloads_store.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/auth/providers/personalization_sync_provider.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/presentation/widgets/shorts_shelf.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/library/presentation/downloads_screen.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/library/presentation/widgets/library_media.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/search/providers/search_provider.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

import '../core/player/queue_fixture.dart';
import 'library/downloads_screen_test.dart' show MockDownloadsStore;
import 'search/search_history_and_filters_test.dart'
    show MockSearchHistoryStore;
import 'trending/trending_screen_test.dart' show MockTrendingNotifier;

const _short = VideoItem(
  id: 'short',
  title: 'Short de test',
  author: '',
  duration: '0:15',
  thumbnailUrl: '',
  isShort: true,
);
const _upload = VideoItem(
  id: 'upload',
  title: 'New upload',
  author: 'Test channel',
  duration: '4:00',
  thumbnailUrl: '',
  channelId: 'UC_test',
  publishedTime: 'just now',
);

class _Client extends InnertubeClient {
  _Client({this.signedIn = false});
  final bool signedIn;
  final feedback = <String>[];
  final filters = <SearchFilter>[];
  int trackingRequests = 0;
  int subscriptionsRequests = 0;

  @override
  bool get isAuthenticated => signedIn;

  @override
  Future<HistoryPageResult> getWatchHistoryPage({
    String? continuation,
    String? query,
    int initialOffsetIndex = 0,
  }) async => HistoryPageResult(
    items: [
      HistoryItem(
        video: clip('history'),
        watchedAt: DateTime.now(),
        feedbackToken: 'remove-history',
        isRemote: true,
      ),
    ],
    clearAllFeedbackToken: 'clear-history',
  );

  @override
  Future<void> sendFeedback(List<String> feedbackTokens) async =>
      feedback.addAll(feedbackTokens);

  @override
  Future<PlaybackTrackingInfo?> fetchPlaybackTracking(
    String videoId, {
    required String cpn,
  }) async {
    trackingRequests++;
    return null;
  }

  @override
  Future<List<String>> getSearchSuggestions(String query) async => const [];

  @override
  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    filters.add(filter ?? const SearchFilter());
    return PagedResult(items: [SearchResultItem.fromVideo(_short)]);
  }

  @override
  Future<SubscriptionsPage> getSubscriptionsFeedPage({
    String? continuation,
  }) async {
    subscriptionsRequests++;
    return const SubscriptionsPage(items: [_upload]);
  }

  @override
  Future<List<SubscribedChannel>> fetchAllSubscribedChannels({
    int maxPages = 5,
  }) async => const [];
}

class _ChannelClient extends _Client {
  _ChannelClient() : super(signedIn: true);
  final subscription = Completer<bool>();
  int subscribes = 0;
  final cursors = <String?>[];

  @override
  Future<ChannelDetail> fetchChannel(String channelId) async => ChannelDetail(
    channelId: channelId,
    title: 'Sorting channel',
    endpoints: {ChannelTab.videos: (browseId: channelId, params: null)},
  );

  @override
  Future<DiscoveryPage> getChannelTabPage(
    String channelId, {
    ChannelTab tab = ChannelTab.videos,
    String? params,
    String? continuation,
  }) async {
    cursors.add(continuation);
    return DiscoveryPage(
      items: [SearchResultItem.fromVideo(_upload)],
      chips: const [
        (label: 'Phổ biến', token: 'popular'),
        (label: 'Cũ nhất', token: ''),
      ],
    );
  }

  @override
  Future<bool> subscribeChannel(String channelId) {
    subscribes++;
    return subscription.future;
  }
}

class _Player extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _Player() : super(const KtuberPlayerState(status: PlaybackStatus.idle));
  (String, int?)? resumedVideo;
  List<QueueEntry>? queue;

  @override
  Future<void> playVideo(
    VideoItem video, {
    String? localUri,
    int? startPositionMs,
  }) async {
    resumedVideo = (video.id, startPositionMs);
  }

  @override
  Future<void> playQueue(
    List<QueueEntry> items, {
    required QueueSourceType source,
    int startIndex = 0,
    bool shuffle = false,
    String? title,
  }) async {
    expect(source, QueueSourceType.downloads);
    queue = items;
  }

  @override
  Future<void> prefetchPointerDown(VideoItem video) async {}

  @override
  Future<bool> prefetchWatchCandidates(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
  }) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Downloads extends Fake implements KtuberDownloaderService {
  @override
  bool isActive(String id) => false;
  @override
  Future<void> cancelDownload(String id) async {}
}

ProviderContainer _scope({List<Override> overrides = const []}) {
  final scope = ProviderContainer(overrides: overrides);
  addTearDown(scope.dispose);
  return scope;
}

Future<void> _mount(
  WidgetTester t,
  ProviderContainer scope,
  Widget page,
) async {
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: scope,
      child: MaterialApp(home: page),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'feed keeps content on refresh error and restores separate chip offsets',
    (t) async {
      var fail = false;
      final player = _Player();
      final scope = _scope(
        overrides: [
          playerProvider.overrideWith((_) => player),
          feedProvider.overrideWith(
            (_) => FeedNotifier(({continuation}) async {
              if (fail) throw StateError('Disconnected');
              return HomePage(
                items: List.generate(
                  24,
                  (i) => clip('${continuation ?? 'Home'}-$i'),
                ),
                shortsShelf: const [_short],
                chips: const [(label: 'Tin tức', token: 'news')],
              );
            }),
          ),
        ],
      );
      await _mount(t, scope, const FeedScreen());
      final settings = scope.read(settingsProvider.notifier);
      settings.setHideShorts(true);
      await t.pumpAndSettle();
      expect(find.byType(ShortsShelf), findsNothing);
      fail = true;
      await scope.read(feedProvider.notifier).reload();
      await t.pumpAndSettle();
      expect(find.text('Clip Home-0'), findsOneWidget);
      expect(find.text('Không thể làm mới Trang chủ.'), findsOneWidget);
      fail = false;
      await t.tap(find.text('Thử lại'));
      await t.pumpAndSettle();

      ScrollController controller(String token) => t
          .widget<ListView>(find.byKey(PageStorageKey(('home-feed', token))))
          .controller!;
      controller('').jumpTo(520);
      await t.pumpAndSettle();
      await t.tap(find.text('Tin tức'));
      await t.pumpAndSettle();
      expect(controller('news').offset, 0);
      controller('news').jumpTo(850);
      await t.pumpAndSettle();
      await t.tap(find.text('Tất cả'));
      await t.pumpAndSettle();
      expect(controller('').offset, 520);
      await t.tap(find.text('Tin tức'));
      await t.pumpAndSettle();
      expect(controller('news').offset, 850);
    },
  );

  testWidgets(
    'shell shows offline and private actions while keeping stable tab IDs',
    (t) async {
      final disconnected = StateProvider((_) => false);
      final scope = _scope(
        overrides: [
          offlineProvider.overrideWith((ref) => ref.watch(disconnected)),
        ],
      );
      await _mount(
        t,
        scope,
        const PersistentShell(
          tabs: [
            Text('Home root'),
            Text('Shorts root'),
            Text('Subs root'),
            Text('Library root'),
          ],
        ),
      );
      await t.tap(find.text('Shorts'));
      await t.pumpAndSettle();
      scope.read(settingsProvider.notifier).setHideShorts(true);
      await t.pumpAndSettle();
      expect(find.text('Shorts'), findsNothing);
      expect(find.text('Home root'), findsOneWidget);
      await t.tap(find.text('Thư viện'));
      await t.pumpAndSettle();
      expect(scope.read(activeTabIndexProvider), 3);
      expect(find.text('Library root'), findsOneWidget);
      scope.read(disconnected.notifier).state = true;
      scope.read(incognitoModeProvider.notifier).state = true;
      await t.pumpAndSettle();
      expect(find.text('Đang ngoại tuyến'), findsOneWidget);
      expect(find.text('Đang bật Chế độ ẩn danh'), findsOneWidget);
      await t.tap(find.text('Mở Tải xuống'));
      await t.pumpAndSettle();
      expect(find.byType(DownloadsScreen), findsOneWidget);
      await t.tap(find.text('Tắt'));
      scope.read(disconnected.notifier).state = false;
      await t.pumpAndSettle();
      expect(scope.read(incognitoModeProvider), isFalse);
      expect(find.text('Đang ngoại tuyến'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Library root'), findsOneWidget);
    },
  );

  testWidgets(
    'downloads filter, show storage, play audio queue and batch delete',
    (t) async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = MockDownloadsStore([
        for (final id in ['audio-a', 'audio-b', 'video-c'])
          DownloadTask(
            id: id,
            videoId: id,
            title: id,
            quality: 'test',
            isAudioOnly: id.startsWith('audio'),
            status: DownloadStatus.completed,
            downloadedBytes: 1048576,
            localPath: (File('${dir.path}/$id')..writeAsBytesSync([1])).path,
          ),
      ]);
      final player = _Player();
      final scope = _scope(
        overrides: [
          downloadsStoreProvider.overrideWithValue(store),
          downloaderServiceProvider.overrideWithValue(_Downloads()),
          playerProvider.overrideWith((_) => player),
        ],
      );
      await _mount(t, scope, const DownloadsScreen());
      expect(find.text('3 mục · 3.00 MB'), findsOneWidget);
      await t.tap(find.text('Chỉ âm thanh'));
      await t.pumpAndSettle();
      expect(find.text('video-c'), findsNothing);
      await t.tap(find.text('Phát tất cả âm thanh'));
      expect(
        player.queue!.map((entry) => entry.video.id),
        unorderedEquals(['audio-a', 'audio-b']),
      );
      expect(
        player.queue!.every(
          (entry) => entry.isAudioOnly && entry.localPath != null,
        ),
        isTrue,
      );
      await t.longPress(find.text('audio-a'));
      await t.pumpAndSettle();
      await t.tap(find.text('audio-b'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Xóa mục đã chọn'));
      await t.pumpAndSettle();
      expect(await store.getAllDownloads(), hasLength(3));
      await t.tap(find.text('Xóa'));
      await t.pumpAndSettle();
      expect((await store.getAllDownloads()).single.id, 'video-c');
    },
  );

  testWidgets(
    'Continue Watching resumes the newest partial item at the exact position',
    (t) async {
      final player = _Player();
      final scope = _scope(
        overrides: [playerProvider.overrideWith((_) => player)],
      );
      final history = scope.read(historyProvider.notifier);
      await history.ready;
      for (final id in ['older', 'newer']) {
        history.recordHistory(clip(id));
        history.updateProgress(
          id,
          const Duration(seconds: 4),
          const Duration(seconds: 60),
        );
      }
      history.recordHistory(clip('not-started'));
      await _mount(t, scope, const LibraryScreen());
      expect(find.text('Xem tiếp'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('Clip newer')).dx,
        lessThan(t.getTopLeft(find.text('Clip older')).dx),
      );
      await t.tap(find.text('Clip newer'));
      expect(player.resumedVideo, ('newer', 4000));
    },
  );

  test('history day bands preserve yesterday and older dates', () {
    final now = DateTime(2030, 6, 20, 8);
    String group(int age) => libraryDay(DateTime(2030, 6, 20 - age, 23), now);
    expect(
      [
        for (final age in [0, 1, 2, 7, 8, 30, 31]) group(age),
      ],
      [
        'Hôm nay',
        'Hôm qua',
        'Tuần này',
        'Tuần này',
        'Tháng này',
        'Tháng này',
        '20/05/2030',
      ],
    );
  });

  testWidgets(
    'history swipe hides active search immediately and Undo cancels feedback',
    (t) async {
      final client = _Client(signedIn: true);
      addTearDown(client.dispose);
      final scope = _scope(
        overrides: [innertubeClientProvider.overrideWithValue(client)],
      );
      final history = scope.read(historyProvider.notifier);
      await history.syncFromYouTube();
      await _mount(t, scope, const HistoryScreen());
      await t.enterText(find.byType(TextField), 'history');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(scope.read(historyProvider).remoteSearchItems, hasLength(1));
      Future<void> swipe() async {
        await t.drag(find.byType(Dismissible), const Offset(-680, 0));
        await t.pumpAndSettle();
        expect(scope.read(historyProvider).remoteSearchItems, isEmpty);
        expect(client.feedback, isEmpty);
      }

      await swipe();
      await t.tap(find.text('Hoàn tác'));
      await t.pumpAndSettle();
      expect(scope.read(historyProvider).filteredItems, hasLength(1));
      await swipe();
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(client.feedback, ['remove-history']);
      history.clearAll();
      expect(scope.read(historyProvider).remoteSearchItems, isEmpty);
      expect(client.feedback, ['remove-history', 'clear-history']);
    },
  );

  test(
    'incognito skips watch progress, persisted queries and YouTube tracking',
    () async {
      final client = _Client(signedIn: true);
      addTearDown(client.dispose);
      final store = MockSearchHistoryStore();
      final scope = _scope(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          searchHistoryStoreProvider.overrideWithValue(store),
        ],
      );
      final sub = scope.listen(searchProvider, (_, _) {});
      addTearDown(sub.close);
      final history = scope.read(historyProvider.notifier);
      await history.ready;
      history.recordHistory(clip('existing'));
      final reporter = scope.read(playbackHistoryReporterProvider);
      scope.read(incognitoModeProvider.notifier).state = true;
      history.recordHistory(clip('private'));
      history.updateProgress(
        'existing',
        const Duration(seconds: 20),
        const Duration(seconds: 60),
      );
      reporter.onPlaybackStarted('private');
      await scope.read(searchProvider.notifier).performSearch('private query');
      expect(scope.read(historyProvider).items.single.positionMs, 0);
      expect(await store.getHistory(), isNot(contains('private query')));
      expect(
        scope.read(searchProvider).history,
        isNot(contains('private query')),
      );
      expect(client.trackingRequests, 0);
      scope.read(incognitoModeProvider.notifier).state = false;
      reporter.onPlaybackStarted('public');
      expect(client.trackingRequests, 1);
    },
  );

  testWidgets('settings search accepts English and unaccented Vietnamese', (
    t,
  ) async {
    final scope = _scope();
    await _mount(t, scope, const SettingsScreen());
    final field = find.byType(TextField);
    await t.enterText(field, 'hide comments');
    await t.pump();
    expect(find.text('Ẩn bình luận'), findsOneWidget);
    expect(find.text('Ẩn Shorts'), findsNothing);
    await t.tap(find.text('Ẩn bình luận'));
    await t.pumpAndSettle();
    expect(scope.read(settingsProvider).hideComments, isTrue);
    await t.enterText(field, 'toc do phat');
    await t.pump();
    await t.tap(find.text('Tốc độ phát mặc định'));
    await t.pumpAndSettle();
    await t.tap(find.text('1.75×'));
    await t.pumpAndSettle();
    expect(scope.read(settingsProvider).defaultPlaybackSpeed, 1.75);
  });

  test(
    'playback settings persist safely and VOD applies the configured speed',
    () async {
      final store = SettingsStore();
      final settings = SettingsNotifier(store);
      addTearDown(settings.dispose);
      await settings.ready;
      settings.setGesturesEnabled(false);
      settings.setHideRelatedVideos(true);
      settings.setDefaultPlaybackSpeed(1.25);
      settings.setDefaultPlaybackSpeed(double.nan);
      final restored = SettingsState.fromMap(await store.load());
      expect(restored.gesturesEnabled, isFalse);
      expect(restored.hideRelatedVideos, isTrue);
      expect(restored.defaultPlaybackSpeed, 1.25);

      final f = QueueFixture();
      final playback = f.scope.read(settingsProvider.notifier);
      await playback.ready;
      playback.setDefaultPlaybackSpeed(1.5);
      await f.player.playVideo(clip('speed'));
      await pumpEventQueue();
      expect(
        f.backend.calls
            .lastWhere((call) => call.method == 'setPlaybackRate')
            .args['rate'],
        1.5,
      );
    },
  );

  testWidgets(
    'gesture preference blocks swipes but preserves regular playback controls',
    (t) async {
      final seeks = <Duration>[];
      var toggles = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                height: 360,
                child: PlayerControlsOverlay(
                  isPlaying: true,
                  isBuffering: false,
                  isFullscreen: true,
                  gesturesEnabled: false,
                  position: const Duration(seconds: 25),
                  duration: const Duration(minutes: 4),
                  bufferPosition: const Duration(minutes: 2),
                  onPlayPause: () => toggles++,
                  onSeek: seeks.add,
                  onToggleFullscreen: () {},
                ),
              ),
            ),
          ),
        ),
      );
      final controls = find.byType(PlayerControlsOverlay);
      final start = t.getTopLeft(controls) + const Offset(220, 100);
      await t.dragFrom(start, const Offset(120, 0));
      await t.dragFrom(start, const Offset(0, 85));
      await t.pump();
      expect(seeks, isEmpty);
      expect(find.byKey(const ValueKey('gesture_seek_hud')), findsNothing);
      await t.tap(find.byTooltip('Tạm dừng').hitTestable().first);
      expect(toggles, 1);
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Channel only offers usable sorts and ignores a second Subscribe tap',
    (t) async {
      final client = _ChannelClient();
      addTearDown(client.dispose);
      final scope = _scope(
        overrides: [innertubeClientProvider.overrideWithValue(client)],
      );
      await _mount(t, scope, const ChannelScreen(channelId: 'UC_test'));
      final subscribe = find.widgetWithText(ElevatedButton, 'Đăng ký');
      final button = t.widget<ElevatedButton>(subscribe);
      button.onPressed!();
      button.onPressed!();
      await t.pumpAndSettle();
      expect(client.subscribes, 1);
      expect(
        t
            .widget<ElevatedButton>(
              find.widgetWithText(ElevatedButton, 'Đã đăng ký'),
            )
            .onPressed,
        isNull,
      );
      client.subscription.complete(true);
      await t.pumpAndSettle();
      await t.tap(find.text('Video'));
      await t.pumpAndSettle();
      expect(find.text('Cũ nhất'), findsNothing);
      expect(find.text('Mới nhất'), findsNothing);
      await t.tap(find.text('Phổ biến'));
      await t.pumpAndSettle();
      expect(client.cursors, [null, 'popular']);
    },
  );

  testWidgets(
    'Search exposes Playlist/live filters, direct remove and the Shorts route',
    (t) async {
      final client = _Client();
      addTearDown(client.dispose);
      final store = MockSearchHistoryStore();
      final scope = _scope(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          searchHistoryStoreProvider.overrideWithValue(store),
        ],
      );
      await _mount(
        t,
        scope,
        const PersistentShell(
          tabs: [
            SearchScreen(),
            Text('Selected Shorts tab'),
            Text('Subs'),
            Text('Library'),
          ],
        ),
      );
      final field = find.byType(TextField);
      await t.enterText(field, 'flu');
      await t.pump(const Duration(milliseconds: 250));
      await t.tap(find.byTooltip('Xóa khỏi lịch sử'));
      await t.pumpAndSettle();
      expect(await store.getHistory(), isNot(contains('flutter tutorial')));
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Playlist'));
      await t.tap(find.text('Playlist'));
      await t.pumpAndSettle();
      expect(client.filters.last.type, SearchContentType.playlist);
      await t.ensureVisible(find.text('Trực tiếp'));
      await t.tap(find.text('Trực tiếp'));
      await t.pumpAndSettle();
      expect(client.filters.last.liveOnly, isTrue);
      expect(const SearchFilter(liveOnly: true).toParamString(), 'EgJAAQ==');
      await t.tap(find.text(_short.title));
      await t.pumpAndSettle();
      expect(find.text('Selected Shorts tab'), findsOneWidget);
    },
  );

  testWidgets(
    'Trending shows empty state and shares the one-tap Watch Later action',
    (t) async {
      final scope = _scope(
        overrides: [
          localPlaylistsStoreProvider.overrideWithValue(JsonPlaylistsStore()),
          trendingProvider.overrideWith(
            (_) => MockTrendingNotifier(
              const TrendingState(
                pages: {TrendingTab.now: PagedResult(items: [])},
              ),
            ),
          ),
        ],
      );
      await _mount(t, scope, const TrendingScreen());
      expect(
        find.text('Chưa có video trong bảng xếp hạng này.'),
        findsOneWidget,
      );
      await _mount(
        t,
        scope,
        Scaffold(
          body: VideoCard(video: clip('save'), onTap: () {}),
        ),
      );
      await t.tap(find.byTooltip('Thao tác khác'));
      await t.pumpAndSettle();
      await t.tap(find.text('Lưu vào Xem sau'));
      await t.pumpAndSettle();
      expect(find.text('Đã lưu vào Xem sau'), findsOneWidget);
      expect(
        scope
            .read(userPlaylistsProvider)
            .firstWhere((p) => p.id == 'watch_later')
            .videoIds,
        contains('save'),
      );
    },
  );

  test(
    'subscription unread status follows watch history without a refetch',
    () async {
      final client = _Client(signedIn: true);
      addTearDown(client.dispose);
      final scope = _scope(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          watchHistoryStoreProvider.overrideWithValue(WatchHistoryStore()),
        ],
      );
      final notifier = scope.read(subscriptionsProvider.notifier);
      await notifier.loadSubscriptions();
      final before = client.subscriptionsRequests;
      expect(
        scope.read(subscriptionsProvider).channels.single.hasNewVideos,
        isTrue,
      );
      scope.read(historyProvider.notifier).recordHistory(_upload);
      final subscriptions = scope.read(subscriptionsProvider);
      expect(subscriptions.watchedIds, contains(_upload.id));
      expect(subscriptions.channels.single.hasNewVideos, isFalse);
      expect(client.subscriptionsRequests, before);
    },
  );
}
