import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/feed/presentation/widgets/shorts_shelf.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

import 'package:ktuber/core/theme/ktuber_icons.dart';
import '../../core/player/queue_fixture.dart' show clip;
import '../../core/player/player_service_test.dart'
    show FakeKtuberPlayerBackend;

const _items = [
  ShortsItem(videoId: 'a', title: 'A'),
  ShortsItem(videoId: 'b', title: 'B'),
  ShortsItem(videoId: 'c', title: 'C'),
  ShortsItem(videoId: 'd', title: 'D'),
];

class _Feed extends Fake implements InnertubeClient {
  final pending = Completer<List<ShortsItem>>();
  final requests = <String, Completer<WatchNextResponse>>{};
  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) =>
      (requests[videoId] = Completer<WatchNextResponse>()).future;

  int calls = 0;
  final continuations = <String?>[];
  final enriched = <String>[];
  String? nextPage;

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({String? continuation}) {
    calls++;
    continuations.add(continuation);
    return pending.future.then(
      (items) => PagedResult(items: items, continuationToken: nextPage),
    );
  }

  @override
  Future<ShortsItem> enrichShort(ShortsItem item) async {
    enriched.add(item.videoId);
    return item;
  }
}

class _Backend extends FakeKtuberPlayerBackend {
  Completer<BackendInitResult>? initGate;

  @override
  Future<BackendInitResult> initialize(String slot) {
    if (slot == KtuberPlayerBackend.shortsSlot && initGate != null) {
      return initGate!.future;
    }
    return super.initialize(slot);
  }

  Iterable<String> get activations => calls
      .where((c) => c.method == 'activatePreparedShort')
      .map((c) => c.args['videoId'] as String);

  void frame(String id, int texture, {bool standby = false}) {
    emit(
      standby
          ? KtuberPlayerBackend.shortsNextSlot
          : KtuberPlayerBackend.shortsSlot,
      'firstFrame',
      {'videoId': id, 'textureId': texture, 'width': 720, 'height': 1280},
    );
  }
}

void main() {
  late _Feed feed;
  late _Backend backend;
  late KtuberPlayerService service;
  late ProviderContainer container;
  late ShortsNotifier shorts;
  void init() {
    feed = _Feed();
    backend = _Backend();
    service = KtuberPlayerService(backend: backend);
    container = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(feed),
      ],
    );
    shorts = container.read(shortsProvider.notifier);
  }

  void initWidgetTest() {
    init();
    addTearDown(service.dispose);
    addTearDown(container.dispose);
  }

  for (final delayed in [false, true]) {
    testWidgets(
      'Shorts takeover blocks Watch autoplay (late /next: $delayed)',
      (t) async {
        initWidgetTest();
        final player = container.read(playerProvider.notifier);
        await player.playVideo(clip('watch'));
        await t.pump(const Duration(milliseconds: 400));
        void related() => feed.requests['watch']!.complete(
          WatchNextResponse(
            videoId: 'watch',
            title: 'Watch',
            description: '',
            channelId: '',
            channelTitle: '',
            relatedVideos: [clip('next')],
          ),
        );
        if (!delayed) related();
        backend.emit('main', 'state', {'status': 'completed'});
        await t.pump();
        await t.pump(const Duration(seconds: 2));
        expect(container.read(autoplayCountdownProvider) != null, !delayed);
        feed.pending.complete(_items);
        if (delayed) {
          await shorts.setActive(true);
        } else {
          await shorts.activateAndLoad(isActive: true);
        }
        await t.pump();
        expect(container.read(playbackOwnerProvider), PlaybackOwner.shorts);
        expect(container.read(autoplayCountdownProvider), isNull);
        if (delayed) related();
        backend.calls.clear();
        await t.pump();
        expect(container.read(autoplayCountdownProvider), isNull);
        await t.pump(const Duration(seconds: 6));
        expect(
          backend.calls.where(
            (c) => c.method == 'playVideo' || c.method == 'stop',
          ),
          isEmpty,
        );
        expect(container.read(shortsProvider).isPlaying, isTrue);
      },
    );
  }

  testWidgets('screen-on combines both slots, foreground and disposal', (
    t,
  ) async {
    initWidgetTest();
    final screen = <bool>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.ktuber/system_player'),
      (call) async {
        if (call.method == 'setKeepScreenOn') {
          screen.add(call.arguments['enabled'] as bool);
        }
        return false;
      },
    );
    feed.pending.complete(_items);
    await shorts.activateAndLoad(isActive: true);
    await t.pump();
    expect(screen, [true]);
    shorts.togglePlay();
    await t.pump();
    expect(screen.last, isFalse);
    shorts.togglePlay();
    await t.pump();
    expect(screen.last, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(screen.last, isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(screen.last, isTrue);

    final watch = container.read(playerProvider.notifier);
    await watch.playVideo(clip('watch'));
    backend.emit('main', 'state', {'status': 'playing'});
    await t.pump();
    expect(screen.last, isTrue);
    await shorts.setActive(false);
    await t.pump();
    expect(screen.last, isTrue);
    await watch.setAudioOnlyMode(true);
    await t.pump();
    expect(screen.last, isFalse);
    await shorts.setActive(true);
    await t.pump();
    expect(screen.last, isTrue);
    container.invalidate(playerProvider);
    await t.pump();
    expect(screen.last, isTrue);
    container.invalidate(shortsProvider);
    await t.pump(Duration.zero);
    expect(screen.last, isFalse);
  });

  group("Shorts startup", () {
    setUp(init);
    tearDown(() async {
      container.dispose();
      await service.dispose();
    });

    test(
      'cold load starts feed and texture together, joins both before playback',
      () async {
        final gate = backend.initGate = Completer<BackendInitResult>();
        final load = shorts.activateAndLoad(isActive: true);
        await shorts.loadFeed();
        final pendingFetchCount = feed.calls;
        feed.pending.complete(_items);
        await Future<void>.delayed(Duration.zero);
        expect(backend.activations, isEmpty);
        gate.complete(const BackendInitResult(textureId: 202));
        await load;
        expect(pendingFetchCount, 1);
        expect(feed.calls, 1);
        expect(backend.activations, ['a']);
        expect(container.read(shortsProvider).isFirstFrameRendered, isFalse);
      },
    );

    test(
      'leaving before cold startup finishes never auto-plays or preloads',
      () async {
        final gate = backend.initGate = Completer<BackendInitResult>();
        final load = shorts.activateAndLoad(isActive: true);
        await shorts.setActive(false);
        gate.completeError(StateError('no surface'));
        feed.pending.complete(_items);
        await load;
        expect(backend.activations, isEmpty);
        expect(container.read(shortsProvider).items, _items);
        expect(service.preparedShortVideoId, isNull);
        backend.initGate = null;
        await shorts.setActive(true);
        expect(backend.activations, ['a']);
      },
    );

    test('late feed after collapsing Watch never pauses its audio', () async {
      final load = shorts.activateAndLoad(isActive: true);
      await Future<void>.delayed(Duration.zero);
      await shorts.setActive(false);
      await service.playVideoById(
        const VideoItem(
          id: 'watch',
          title: 'Watch',
          author: 'x',
          duration: '1:00',
          thumbnailUrl: '',
        ),
      );
      backend.emit('main', 'state', {'status': 'playing'});
      await Future<void>.delayed(Duration.zero);
      expect(service.state.isPlaying, isTrue);
      await shorts.setActive(true, fromWatchCollapse: true);
      feed.pending.complete(_items);
      await load;
      await Future<void>.delayed(Duration.zero);
      expect(backend.activations, isEmpty);
      expect(service.state.isPlaying, isTrue);
      expect(container.read(shortsProvider).isPlaying, isFalse);
      shorts.togglePlay();
      await Future<void>.delayed(Duration.zero);
      expect(backend.activations, ['a']);
      expect(service.state.isPlaying, isFalse);
    });

    test(
      'queued old progress never rebinds a prepared card to the wrong texture',
      () async {
        feed.pending.complete(_items);
        await shorts.activateAndLoad(isActive: true);
        backend.frame('a', 202);
        await Future<void>.delayed(Duration.zero);
        backend.frame('b', 303, standby: true);
        await Future<void>.delayed(Duration.zero);
        expect(service.isPreparedShortReady, isTrue);
        final gate = Completer<PlayVideoResult?>();
        backend.onActivatePreparedShort = (_) => gate.future;
        final textures = <int?>[];
        final sub = container.listen<ShortsState>(shortsProvider, (_, s) {
          if (s.activeVideoId == 'b' && s.isFirstFrameRendered) {
            textures.add(s.shortsTextureId);
          }
        });
        backend.emit('shorts', 'progress', {'positionMs': 250});
        scheduleMicrotask(() => shorts.setIndex(1));
        await Future<void>.delayed(Duration.zero);
        gate.complete(
          const PlayVideoResult(
            videoId: 'b',
            textureId: 303,
            preDecodedHit: true,
            firstFrameRendered: true,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        sub.close();
        expect(textures, isNotEmpty);
        expect(textures, everyElement(303));
        expect(service.preparedShortVideoId, 'c');
      },
    );

    test(
      'fast A/B/C swipe ignores superseded reply and prepares D once after C frame',
      () async {
        feed.pending.complete(_items);
        await shorts.activateAndLoad(isActive: true);
        backend.frame('a', 202);
        await Future<void>.delayed(Duration.zero);
        final gate = Completer<PlayVideoResult?>();
        backend.onActivatePreparedShort = (id) => id == 'b'
            ? gate.future
            : Future.value(PlayVideoResult(videoId: id, textureId: 202));
        shorts.setIndex(1);
        shorts.setIndex(2);
        gate.complete(
          const PlayVideoResult(
            videoId: 'b',
            textureId: 303,
            preDecodedHit: true,
          ),
        );
        backend.frame('b', 303);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(shortsProvider).isFirstFrameRendered, isFalse);
        expect(service.preparedShortVideoId, isNull);
        backend.frame('c', 202);
        backend.frame('c', 202);
        await Future<void>.delayed(Duration.zero);
        final ready = container.read(shortsProvider);
        expect(ready.activeVideoId, 'c');
        expect(ready.shortsTextureId, 202);
        expect(ready.isFirstFrameRendered, isTrue);
        expect(
          backend.calls
              .where((c) => c.method == 'prepareNextShort')
              .map((c) => c.args['videoId']),
          ['b', 'd'],
        );
      },
    );
  });

  testWidgets('Home Shorts shelf activates first, then connects the swipe feed', (
    tester,
  ) async {
    init();
    addTearDown(() async {
      container.dispose();
      await service.dispose();
    });
    const shelfVideo = VideoItem(
      id: 'shelf',
      title: 'Home shelf clip',
      author: 'Creator',
      duration: '0:30',
      thumbnailUrl: 'https://example.invalid/shelf.jpg',
      isShort: true,
    );
    final activation = Completer<PlayVideoResult?>();
    backend.onActivatePreparedShort = (_) => activation.future;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: PersistentShell(
            tabs: [ShortsShelf(videos: [shelfVideo]), ShortsScreen(), SizedBox(), SizedBox()],
          ),
        ),
      ),
    );
    await tester.tap(find.descendant(
      of: find.byType(ShortsShelf), matching: find.byType(InkWell),
    ));
    await tester.pump();
    await tester.pump();
    expect(backend.activations, ['shelf']);
    expect(feed.calls, 0);
    expect(feed.enriched, isEmpty);
    expect(container.read(shortsProvider).items.single.thumbnailUrl, shelfVideo.thumbnailUrl);

    activation.complete(const PlayVideoResult(videoId: 'shelf', textureId: 202));
    await tester.pump();
    expect(feed.continuations, [null]);
    expect(feed.enriched, isEmpty);
    feed.nextPage = 'next-shorts';
    feed.pending.complete([
      const ShortsItem(videoId: 'shelf', title: 'Duplicate'),
      ..._items,
    ]);
    await tester.pump();
    expect(container.read(shortsProvider).items.map((item) => item.videoId), ['shelf', 'a', 'b', 'c', 'd']);
    expect(container.read(shortsProvider).continuationToken, 'next-shorts');
    expect(service.preparedShortVideoId, isNull);

    backend.frame('shelf', 202);
    await tester.pump();
    expect(feed.enriched, ['shelf']);
    expect(service.preparedShortVideoId, 'a');
    backend.onActivatePreparedShort = null;
    await tester.drag(find.byType(PageView), const Offset(0, -500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(backend.activations, ['shelf', 'a']);
  });

  Future<void> mountShorts(WidgetTester t) async {
    addTearDown(() async {
      container.dispose();
      await service.dispose();
    });
    container.read(activeTabIndexProvider.notifier).state = 1;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ShortsScreen()),
      ),
    );
    await t.pump();
    await t.pump();
  }

  testWidgets('background pauses Shorts and resume keeps the poster until a real frame', (t) async {
    init();
    feed.pending.complete(_items);
    container.read(settingsProvider.notifier).toggleVietnameseDub(false);
    backend.onActivatePreparedShort = (id) async => PlayVideoResult(
      videoId: id, textureId: 303, preDecodedHit: true, playbackState: 3,
    );
    await mountShorts(t);
    expect(container.read(shortsProvider).isFirstFrameRendered, isFalse);
    expect(backend.calls.lastWhere((c) => c.method == 'activatePreparedShort').args['preferVietnameseAudio'], isFalse);
    expect(service.shortsState.isFirstFrameRendered, isFalse);
    backend.frame('a', 303);
    await t.pump();
    expect(container.read(shortsProvider).isFirstFrameRendered, isTrue);
    expect(backend.calls.lastWhere((c) => c.method == 'prepareNextShort').args['preferVietnameseAudio'], isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(container.read(isShortsActiveProvider), isFalse);
    expect(backend.calls.last.method, 'pause');
    expect(backend.calls.last.args['slot'], 'shorts');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(container.read(isShortsActiveProvider), isTrue);
    expect(backend.calls.any((c) => c.method == 'resume' && c.args['slot'] == 'shorts'), isTrue);
    container.read(activeTabIndexProvider.notifier).state = 0;
    await t.pump();
  });

  testWidgets('a delayed pause cannot push Search after leaving Shorts', (
    t,
  ) async {
    init();
    feed.pending.complete(_items);
    await mountShorts(t);
    final paused = Completer<bool>();
    backend.onPause = (_) => paused.future;
    await t.tap(find.byKey(const ValueKey('shorts_search_button')));
    await t.pump();
    expect(container.read(shortsProvider).isActive, isFalse);
    container.read(activeTabIndexProvider.notifier).state = 0;
    await t.pump();
    paused.complete(true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 550));
    await t.pump();
    expect(find.byType(SearchScreen), findsNothing);
    expect(container.read(shortsProvider).isActive, isFalse);
  });

  testWidgets(
    'Search round trip while Shorts still loads after collapse leaves Watch audio alone',
    (t) async {
      init();
      await mountShorts(t);
      expect(container.read(shortsProvider).isLoading, isTrue);
      await container
          .read(playerProvider.notifier)
          .playVideo(
            const VideoItem(
              id: 'watch',
              title: 'Watch',
              author: 'x',
              duration: '1:00',
              thumbnailUrl: '',
            ),
          );
      backend.emit('main', 'state', {'status': 'playing'});
      container.read(playerExpandedProvider.notifier).state = true;
      await t.pump();
      container.read(playerExpandedProvider.notifier).state = false;
      await t.pump();
      await t.pump();
      expect(container.read(playerProvider).isPlaying, isTrue);
      expect(container.read(shortsProvider).isActive, isTrue);
      expect(container.read(shortsProvider).isLoading, isTrue);
      await t.tap(find.byKey(const ValueKey('shorts_search_button')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(SearchScreen), findsOneWidget);
      feed.pending.complete(_items);
      await t.pump();
      await t.pump(const Duration(milliseconds: 550));
      await t.pump();
      expect(backend.activations, isEmpty);
      expect(container.read(shortsProvider).items, _items);
      await t.tap(find.byIcon(KtuberIcons.back));
      await t.pump();
      await t.pump(const Duration(milliseconds: 550));
      await t.pump();
      expect(find.byType(SearchScreen), findsNothing);
      expect(container.read(shortsProvider).isActive, isTrue);
      expect(backend.activations, isEmpty);
      expect(service.state.isPlaying, isTrue);
      expect(container.read(shortsProvider).isPlaying, isFalse);
    },
  );

  testWidgets(
    'leaving then returning before pause completes cancels obsolete Search and resumes Shorts',
    (t) async {
      init();
      feed.pending.complete(_items);
      await mountShorts(t);
      final paused = Completer<bool>();
      backend.onPause = (_) => paused.future;
      await t.tap(find.byKey(const ValueKey('shorts_search_button')));
      await t.pump();
      container.read(activeTabIndexProvider.notifier).state = 0;
      await t.pump();
      container.read(activeTabIndexProvider.notifier).state = 1;
      await t.pump();
      paused.complete(true);
      await t.pumpAndSettle();
      expect(find.byType(SearchScreen), findsNothing);
      expect(container.read(shortsProvider).isActive, isTrue);
      expect(container.read(shortsProvider).isPlaying, isTrue);
      container.read(activeTabIndexProvider.notifier).state = 0;
      await t.pump();
    },
  );

  const failedA = WatchNextResponse(
    videoId: 'a',
    title: '',
    description: '',
    channelId: '',
    channelTitle: '',
  );
  testWidgets('A to B to A cannot revive an old channel request', (t) async {
    init();
    feed.pending.complete(_items);
    await mountShorts(t);
    await t.tap(find.text('Đăng ký'));
    await t.pump();
    await t.dragFrom(const Offset(124, 460), const Offset(0, -395));
    await t.pumpAndSettle();
    expect(container.read(shortsProvider).currentIndex, 1);
    await t.dragFrom(const Offset(124, 105), const Offset(0, 395));
    await t.pumpAndSettle();
    expect(container.read(shortsProvider).currentIndex, 0);
    feed.requests['a']!.complete(failedA);
    await t.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'opening the actions menu during a pending Search pause does not strand Shorts inactive',
    (t) async {
      init();
      feed.pending.complete(_items);
      await mountShorts(t);
      final paused = Completer<bool>();
      backend.onPause = (_) => paused.future;
      await t.tap(find.byKey(const ValueKey('shorts_search_button')));
      await t.pump();
      await t.tap(find.byIcon(KtuberIcons.moreVert));
      await t.pumpAndSettle();
      expect(find.text('Sao chép liên kết'), findsOneWidget);
      paused.complete(true);
      await t.pump();
      await t.tapAt(const Offset(16, 440));
      await t.pumpAndSettle();
      expect(find.text('Sao chép liên kết'), findsNothing);
      expect(find.byType(SearchScreen), findsNothing);
      expect(container.read(shortsProvider).isActive, isTrue);
      expect(container.read(shortsProvider).isPlaying, isTrue);
      container.read(activeTabIndexProvider.notifier).state = 0;
      await t.pump();
    },
  );
  testWidgets(
    'minimizing Watch while Search pause is outstanding preserves Watch audio',
    (t) async {
      init();
      feed.pending.complete(_items);
      await mountShorts(t);
      final paused = Completer<bool>();
      backend.onPause = (_) => paused.future;
      await t.tap(find.byKey(const ValueKey('shorts_search_button')));
      await t.pump();
      container.read(playerExpandedProvider.notifier).state = true;
      await t.pump();
      await container
          .read(playerProvider.notifier)
          .playVideo(
            const VideoItem(
              id: 'watch',
              title: 'Watch',
              author: 'x',
              duration: '1:00',
              thumbnailUrl: '',
            ),
          );
      backend.emit('main', 'state', {'status': 'playing'});
      await t.pump();
      container.read(playerExpandedProvider.notifier).state = false;
      await t.pump();
      paused.complete(true);
      await t.pumpAndSettle();
      expect(find.byType(SearchScreen), findsNothing);
      expect(container.read(shortsProvider).isActive, isTrue);
      expect(container.read(shortsProvider).isPlaying, isFalse);
      expect(service.state.isPlaying, isTrue);
      expect(backend.activations, ['a']);
    },
  );

  for (final comments in [true, false]) {
    testWidgets(
      'swiping A to B while ${comments ? "comments" : "channel"} is pending allows B to open without waiting for A',
      (t) async {
        init();
        feed.pending.complete(_items);
        await mountShorts(t);
        final action = comments
            ? find.byIcon(KtuberIcons.commentActive)
            : find.text('Đăng ký');
        await t.tap(action);
        await t.pump();
        expect(feed.requests.keys, ['a']);
        await t.dragFrom(const Offset(124, 460), const Offset(0, -395));
        await t.pumpAndSettle();
        expect(container.read(shortsProvider).currentIndex, 1);
        await t.tap(action);
        await t.pump();
        expect(feed.requests.keys, ['a', 'b']);
        feed.requests['a']!.complete(failedA);
        await t.pump();
        final pendingB = feed.requests['b'];
        await t.tap(action);
        await t.pump();
        expect(feed.requests['b'], same(pendingB));
        pendingB!.complete(
          const WatchNextResponse(
            videoId: 'b',
            title: 'B',
            description: '',
            channelId: '',
            channelTitle: '',
            commentsDisabled: true,
          ),
        );
        await t.pumpAndSettle();
        expect(
          find.text(
            comments
                ? 'Video này đã tắt bình luận.'
                : 'Không tìm thấy kênh của video này.',
          ),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'an error before first frame stays actionable until retry even after a late frame, and swiping away clears it',
    (t) async {
      init();
      feed.pending.complete(_items);
      await mountShorts(t);
      backend.emit('shorts', 'state', {
        'status': 'error',
        'errorMessage': 'fixture error',
      });
      await t.pump();
      await t.pump();
      backend.frame('a', 202);
      await t.pump();
      await t.pump();
      expect(find.text('Thử lại').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('shorts_progress')), findsNothing);
      await t.dragFrom(const Offset(90, 465), const Offset(0, -418));
      await t.pumpAndSettle();
      expect(container.read(shortsProvider).currentIndex, 1);
      expect(find.text('Thử lại'), findsNothing);
      backend.frame('a', 202);
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('shorts_progress')), findsNothing);
      backend.frame('b', 303);
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('shorts_progress')), findsOneWidget);
    },
  );
  testWidgets(
    'Shorts controls meet the 44dp minimum at 320dp width and 1.0 text scale',
    (t) async {
      init();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 560);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      feed.pending.complete(_items);
      await mountShorts(t);
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
    },
  );

  testWidgets('rapid retry before repaint only relaunches one activation', (
    t,
  ) async {
    init();
    feed.pending.complete(_items);
    await mountShorts(t);
    backend.emit('shorts', 'state', {
      'status': 'error',
      'errorMessage': 'fixture error',
    });
    await t.pump();
    await t.pump();
    final gate = Completer<PlayVideoResult?>();
    backend.onActivatePreparedShort = (_) => gate.future;
    final retry = find.text('Thử lại');
    await t.tap(retry);
    await t.tap(retry);
    await t.pump();
    gate.complete(const PlayVideoResult(videoId: 'a', textureId: 202));
    await t.pump();
    expect(backend.activations, ['a', 'a']);

    backend.onActivatePreparedShort = null;
    backend.emit('shorts', 'state', {
      'status': 'error',
      'errorMessage': 'second failure',
    });
    await t.pump();
    await t.pump();
    await t.tap(retry);
    await t.pump();
    expect(backend.activations, ['a', 'a', 'a']);
  });
}
