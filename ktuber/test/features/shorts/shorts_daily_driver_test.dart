// ignore_for_file: library_private_types_in_public_api
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_video_card.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

import '../../core/player/player_service_test.dart'
    show FakeKtuberPlayerBackend, BackendCall;

ShortsItem _s(String id, {String? channel}) => ShortsItem(
  videoId: id,
  title: 'Short $id',
  channelId: channel,
  channelTitle: 'Channel $id',
);

class _Feed extends Fake implements InnertubeClient {
  final pages = <String?, PagedResult<ShortsItem>>{};
  final requests = <String?>[];
  final failing = <String?>{};
  @override
  bool isAuthenticated = false;

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({
    String? continuation,
  }) async {
    requests.add(continuation);
    if (failing.contains(continuation)) throw StateError('offline');
    return pages[continuation] ?? const PagedResult(items: []);
  }
}

class _Backend extends FakeKtuberPlayerBackend {
  void frame(String id, int texture) => emit(
    KtuberPlayerBackend.shortsSlot,
    'firstFrame',
    {'videoId': id, 'textureId': texture, 'width': 720, 'height': 1280},
  );

  Iterable<BackendCall> calling(String method) =>
      calls.where((c) => c.method == method);
}

class _Likes extends Fake implements LocalPlaylistsStore {
  final ids = <String>[];
  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => [
    UserPlaylist(
      id: 'liked_videos',
      title: 'Video đã thích',
      isDefault: true,
      videoIds: [...ids],
    ),
  ];

  @override
  Future<bool> isVideoInPlaylist(String playlistId, String videoId) async =>
      ids.contains(videoId);

  @override
  Future<bool> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) async {
    if (!ids.remove(videoId)) ids.add(videoId);
    return ids.contains(videoId);
  }

  @override
  Future<void> removeVideoFromPlaylist(
    String playlistId,
    String videoId,
  ) async => ids.remove(videoId);
}

class _Subs implements LocalSubscriptionsStore {
  final channels = <SubscribedChannel>[];
  @override
  Future<List<SubscribedChannel>> getSubscriptions() async => [...channels];
  @override
  Future<void> addSubscription(SubscribedChannel c) async => channels.add(c);
  @override
  Future<void> removeSubscription(String id) async =>
      channels.removeWhere((c) => c.channelId == id);
  @override
  Future<bool> isSubscribed(String id) async =>
      channels.any((c) => c.channelId == id);
}

late _Feed feed;
late _Backend backend;
late KtuberPlayerService service;
late _Likes likes;
late _Subs subs;
late ProviderContainer container;

ShortsNotifier get shorts => container.read(shortsProvider.notifier);
ShortsState get state => container.read(shortsProvider);

void main() {
  void init() {
    feed = _Feed();
    backend = _Backend();
    service = KtuberPlayerService(backend: backend);
    likes = _Likes();
    subs = _Subs();
    container = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(feed),
        localPlaylistsStoreProvider.overrideWithValue(likes),
        localSubscriptionsStoreProvider.overrideWithValue(subs),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await service.dispose();
    });
  }

  Future<void> tick() => Future<void>.delayed(Duration.zero);

  group('Shorts feed', () {
    setUp(init);

    test('pagination is infinite, de-duplicated and retryable', () async {
      feed.pages[null] = PagedResult(
        items: [_s('a'), _s('b'), _s('c'), _s('d'), _s('e')],
        continuationToken: 'p2',
      );
      feed.pages['p2'] = PagedResult(
        items: [_s('e'), _s('f')],
        continuationToken: 'p3',
      );
      feed.pages['p3'] = PagedResult(items: [_s('g')]);
      await shorts.activateAndLoad(isActive: true);
      expect(state.items, hasLength(5));

      feed.failing.add('p2');
      await shorts.loadMore();
      expect(state.pageFailed, isTrue);
      expect(state.items, hasLength(5));
      expect(state.continuationToken, 'p2');

      feed.failing.clear();
      await shorts.loadMore();
      expect(state.pageFailed, isFalse);
      expect(state.items.map((s) => s.videoId), [
        'a',
        'b',
        'c',
        'd',
        'e',
        'f',
      ]);
      await shorts.loadMore();
      expect(state.items.last.videoId, 'g');
      expect(state.continuationToken, isNull);

      final requests = feed.requests.length;
      await shorts.loadMore();
      expect(feed.requests, hasLength(requests));
    });

    test('swiping near the end fetches the next page by itself', () async {
      feed.pages[null] = PagedResult(
        items: [_s('a'), _s('b'), _s('c'), _s('d')],
        continuationToken: 'p2',
      );
      feed.pages['p2'] = PagedResult(items: [_s('e')]);
      await shorts.activateAndLoad(isActive: true);
      expect(feed.requests, [null]);
      shorts.setIndex(1);
      await tick();
      await tick();
      expect(feed.requests, [null, 'p2']);
      expect(state.items.last.videoId, 'e');
    });

    test('Shorts skip empty and duplicate-only pages while paging', () async {
      feed.pages[null] = PagedResult(
        items: [_s('a'), _s('b'), _s('c'), _s('d')],
        continuationToken: 'duplicates',
      );
      feed.pages['duplicates'] = PagedResult(
        items: [_s('d')],
        continuationToken: 'empty',
      );
      feed.pages['empty'] = const PagedResult(
        items: [],
        continuationToken: 'new',
      );
      feed.pages['new'] = PagedResult(items: [_s('d'), _s('e'), _s('e')]);
      await shorts.activateAndLoad(isActive: true);
      shorts.setIndex(3);
      await tick();
      expect(feed.requests, [null, 'duplicates', 'empty', 'new']);
      expect(state.items.map((item) => item.videoId), [
        'a',
        'b',
        'c',
        'd',
        'e',
      ]);
      expect(state.continuationToken, isNull);
      expect(state.loadingMore, isFalse);
    });

    test(
      'Shorts continue past an empty first page and stop on a cursor cycle',
      () async {
        feed.pages[null] = const PagedResult(
          items: [],
          continuationToken: 'second',
        );
        feed.pages['second'] = PagedResult(
          items: [_s('a'), _s('b'), _s('c'), _s('d')],
          continuationToken: 'duplicate-a',
        );
        feed.pages['duplicate-a'] = PagedResult(
          items: [_s('a')],
          continuationToken: 'duplicate-b',
        );
        feed.pages['duplicate-b'] = PagedResult(
          items: [_s('b')],
          continuationToken: 'duplicate-a',
        );
        await shorts.activateAndLoad(isActive: true);
        expect(feed.requests, [null, 'second']);
        await shorts.loadMore();
        expect(feed.requests, [null, 'second', 'duplicate-a', 'duplicate-b']);
        expect(state.items.map((item) => item.videoId), ['a', 'b', 'c', 'd']);
        expect(state.continuationToken, isNull);
        expect(state.loadingMore, isFalse);
      },
    );

    test('Shorts stop after five empty pages and keep the next cursor', () async {
      for (var page = 0; page < 5; page++) {
        feed.pages[page == 0 ? null : 'p$page'] = PagedResult(
          items: [],
          continuationToken: 'p${page + 1}',
        );
      }
      feed.pages['p5'] = PagedResult(
        items: [_s('a'), _s('b'), _s('c'), _s('d')],
      );

      await shorts.activateAndLoad(isActive: true);
      expect(feed.requests, [null, 'p1', 'p2', 'p3', 'p4']);
      expect(state.items, isEmpty);
      expect(state.continuationToken, 'p5');
      await shorts.loadFeed();
      expect(feed.requests.last, 'p5');
      expect(state.items, hasLength(4));
      expect(state.continuationToken, isNull);
    });

    test('mute toggles the Shorts player volume and the visible state', () async {
      feed.pages[null] = PagedResult(items: [_s('a')]);
      await shorts.activateAndLoad(isActive: true);
      await shorts.toggleMute();
      expect(state.muted, isTrue);
      expect(backend.calling('setVolume').last.args['volume'], 0);
      expect(backend.calling('setVolume').last.args['slot'], 'shorts');
      await shorts.toggleMute();
      expect(state.muted, isFalse);
      expect(backend.calling('setVolume').last.args['volume'], 1);
    });

    test('comment timestamps seek only the Short they belong to', () async {
      feed.pages[null] = PagedResult(items: [_s('a'), _s('b')]);
      await shorts.activateAndLoad(isActive: true);
      backend.frame('a', 202);
      await tick();
      expect(state.activeVideoId, 'a');

      await shorts.seek('a', const Duration(seconds: 25));
      expect(backend.calling('seekTo').single.args, {
        'slot': 'shorts',
        'positionMs': 25000,
      });

      await shorts.seek('b', const Duration(seconds: 10));
      await shorts.seek('zzz', const Duration(seconds: 10));
      expect(backend.calling('seekTo'), hasLength(1));
    });

    test(
      'each promotion and cold fallback gets the selected speed, including 1x',
      () async {
        feed.pages[null] = PagedResult(
          items: [
            for (final id in ['a', 'b', 'c', 'd', 'e', 'f']) _s(id),
          ],
        );
        backend.onActivatePreparedShort = (id) async => PlayVideoResult(
          videoId: id,
          preDecodedHit: id != 'f',
          firstFrameRendered: true,
          textureId: ['a', 'c', 'e'].contains(id) ? 202 : 303,
        );
        await shorts.activateAndLoad(isActive: true);
        await shorts.setPlaybackSpeed(1.5);
        for (var i = 1; i <= 5; i++) {
          backend.calls.clear();
          shorts.setIndex(i);
          await tick();
          expect(
            backend.calling('setPlaybackRate').single.args['rate'],
            i == 1 ? 1.5 : 1.0,
          );
          if (i == 1) await shorts.setPlaybackSpeed(1.0);
        }
      },
    );

    test('a swipe makes timestamps from the previous Short stale', () async {
      feed.pages[null] = PagedResult(items: [_s('a'), _s('b')]);
      await shorts.activateAndLoad(isActive: true);
      backend.frame('a', 202);
      await tick();
      shorts.setIndex(1);
      await tick();
      await shorts.seek('a', const Duration(seconds: 5));
      expect(backend.calling('seekTo'), isEmpty);
    });
  });

  group('Shorts screen', () {
    setUp(init);

    Future<void> mount(WidgetTester t, List<ShortsItem> items) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(400, 800);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      feed.pages[null] = PagedResult(items: items);
      container.read(activeTabIndexProvider.notifier).state = 1;
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ShortsScreen()),
        ),
      );
      await t.pump();
      await t.pump();
      if (items.isNotEmpty) {
        backend.frame(items.first.videoId, 202);
        await t.pump();
        await t.pump();
      }
    }

    testWidgets('Shorts playback options toggle clean mode and auto-next', (t) async {
      await mount(t, [_s('a'), _s('b')]);
      await t.tap(find.byTooltip('Tùy chọn phát Shorts'));
      await t.pumpAndSettle();
      expect(find.text('Mở trong trình phát đầy đủ'), findsOneWidget);
      await t.tap(find.text('Tự chuyển Short kế tiếp'));
      await t.pumpAndSettle();
      expect(backend.calling('setLooping').last.args['looping'], false);
      await t.tap(find.text('Chế độ xem gọn'));
      await t.pumpAndSettle();
      expect(find.text('Hiện điều khiển'), findsOneWidget);
      await t.tap(find.text('Hiện điều khiển'));
      await t.pumpAndSettle();
      expect(find.byTooltip('Tùy chọn phát Shorts'), findsOneWidget);
      backend.emit('shorts', 'state', {'videoId': 'a', 'status': 'completed'});
      await t.pumpAndSettle();
      expect(container.read(shortsProvider).currentIndex, 1);
      expect(t.widget<PageView>(find.byType(PageView)).controller?.page, 1);
    });

    for (final delay in [100, 400]) {
      testWidgets('pause after ${delay}ms of loading removes the pill', (
        t,
      ) async {
        backend.onActivatePreparedShort = (id) async =>
            PlayVideoResult(videoId: id, playGeneration: 1);
        await mount(t, [_s('a')]);
        backend.emit('shorts', 'state', {
          'videoId': 'a',
          'status': 'loading',
          'playGeneration': 1,
        });
        await t.pump();
        await t.pump(Duration(milliseconds: delay));
        expect(state.buffering, isTrue);
        expect(
          find.text('Đang tải…'),
          delay > 350 ? findsOneWidget : findsNothing,
        );
        shorts.togglePlay();
        expect(state.buffering, isFalse);
        backend.emit('shorts', 'state', {
          'status': 'idle',
          'videoId': null,
          'playGeneration': 2,
        });
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(state.isPlaying, isFalse);
        expect(state.buffering, isFalse);
        expect(find.text('Đang tải…'), findsNothing);
      });
    }

    testWidgets('Shorts hold, buffering delay and scrub preview use the active slot', (t) async {
      await mount(t, [_s('a')]);
      backend.emit('shorts', 'state', {'videoId': 'a', 'status': 'loading'});
      await t.pump();
      await t.pump(const Duration(milliseconds: 340));
      expect(find.text('Đang tải…'), findsNothing);
      await t.pump(const Duration(milliseconds: 15));
      expect(find.text('Đang tải…'), findsOneWidget);
      backend.emit('shorts', 'state', {'videoId': 'a', 'status': 'playing'});
      backend.emit('shorts', 'progress', {'positionMs': 1000, 'durationMs': 20000});
      await t.pump();
      await t.pump();
      expect(find.text('Đang tải…'), findsNothing);
      final finger = await t.startGesture(const Offset(180, 250));
      await t.pump(const Duration(milliseconds: 550));
      await t.pump();
      expect(find.text('2×'), findsOneWidget);
      expect(backend.calling('setPlaybackRate').last.args, {'slot': 'shorts', 'rate': 2.0});
      await finger.up();
      await t.pump();
      expect(backend.calling('setPlaybackRate').last.args['rate'], 1.0);
      final bar = t.getRect(find.byKey(const ValueKey('shorts_scrubber')));
      final scrub = await t.startGesture(bar.center);
      await scrub.moveBy(Offset(bar.width * .25, 0));
      await t.pump();
      expect(find.text('0:15 / 0:20'), findsOneWidget);
      await scrub.cancel();
      await container.read(shortsProvider.notifier).setActive(false);
      await t.pump();
    });

    testWidgets('Like is persisted to liked_videos and toggles off again', (t) async {
      await mount(t, [_s('a', channel: 'UC1')]);
      await t.tap(find.bySemanticsLabel('Thích'));
      await t.pump();
      await t.pump();
      expect(likes.ids, ['a']);
      expect(
        container
            .read(userPlaylistsProvider)
            .singleWhere((p) => p.id == 'liked_videos')
            .videoIds,
        ['a'],
      );
      expect(
        t.widget<ShortsVideoCard>(find.byType(ShortsVideoCard)).item.isLiked,
        isTrue,
      );
      await t.tap(find.bySemanticsLabel('Thích'));
      await t.pump();
      await t.pump();
      expect(likes.ids, isEmpty);
    });

    testWidgets('Subscribe toggles directly without leaving Shorts', (t) async {
      await mount(t, [_s('a', channel: 'UC1')]);
      expect(find.text('Đăng ký'), findsOneWidget);
      await t.tap(find.text('Đăng ký'));
      await t.pump();
      await t.pump();
      expect(subs.channels.map((c) => c.channelId), ['UC1']);
      expect(container.read(localSubscribedIdsProvider), {'UC1'});
      expect(find.text('Đã đăng ký'), findsOneWidget);
      expect(find.byType(ShortsScreen), findsOneWidget);

      await t.tap(find.text('Đã đăng ký'));
      await t.pump();
      await t.pump();
      expect(subs.channels, isEmpty);
      expect(find.text('Đăng ký'), findsOneWidget);
    });

    testWidgets('Mute button flips its label and mutes the player', (t) async {
      await mount(t, [_s('a')]);
      await t.tap(find.byTooltip('Tắt tiếng'));
      await t.pump();
      await t.pump();
      expect(find.byTooltip('Bật tiếng'), findsOneWidget);
      expect(backend.calling('setVolume').last.args['volume'], 0);
      await t.tap(find.byTooltip('Bật tiếng'));
      await t.pump();
      await t.pump();
      expect(find.byTooltip('Tắt tiếng'), findsOneWidget);
    });

    testWidgets('the seekbar is scrubbable by tap and drag', (t) async {
      await mount(t, [_s('a')]);
      backend.emit('shorts', 'progress', {
        'positionMs': 1000,
        'durationMs': 20000,
      });
      await t.pump();
      await t.pump();
      final bar = find.byKey(const ValueKey('shorts_scrubber'));
      expect(bar, findsOneWidget);
      expect(t.getSize(bar).height, greaterThanOrEqualTo(44));

      final box = t.getRect(bar);
      await t.tapAt(Offset(box.left + box.width / 2, box.center.dy));
      await t.pump();
      expect(backend.calling('seekTo').last.args['positionMs'], 10000);

      await t.dragFrom(
        Offset(box.left + 2, box.center.dy),
        Offset(box.width * .75, 0),
      );
      await t.pump();
      expect(
        backend.calling('seekTo').last.args['positionMs'] as int,
        closeTo(15000, 1000),
      );
    });

    testWidgets('overflow menu offers every Shorts action and copies the link', (t) async {
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await mount(t, [_s('a')]);
      await t.tap(find.byTooltip('Tùy chọn Shorts'));
      await t.pumpAndSettle();
      for (final label in [
        'Sao chép liên kết',
        'Lưu vào danh sách phát',
        'Tải xuống',
        'Chia sẻ',
        'Đi tới kênh',
        'Không quan tâm',
      ]) {
        expect(
          find.widgetWithText(PopupMenuItem<String>, label),
          findsOneWidget,
        );
      }
      await t.tap(find.widgetWithText(PopupMenuItem<String>, 'Sao chép liên kết'));
      await t.pumpAndSettle();
      expect(copied, 'https://www.youtube.com/shorts/a');
      expect(find.text('Đã sao chép liên kết Shorts.'), findsOneWidget);
    });

    testWidgets('an empty feed offers Retry, and a failed page offers Retry', (t) async {
      feed.failing.add(null);
      await mount(t, const []);
      expect(find.text('Thử lại'), findsOneWidget);
      feed.failing.clear();
      feed.pages[null] = PagedResult(items: [_s('a')]);
      await t.tap(find.text('Thử lại'));
      await t.pump();
      await t.pump();
      expect(find.byType(ShortsVideoCard), findsOneWidget);
    });
  });
}
