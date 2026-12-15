import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/endpoints/discovery_endpoint.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/related_videos_list.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_video_card.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

void main() {
  const sampleVideo = VideoItem(
    id: 'vid_home_1',
    title: 'Home Video 1',
    author: 'Channel 1',
    duration: '10:00',
    thumbnailUrl: '',
    channelId: 'UC_1',
  );

  const mockShorts = [
    ShortsItem(videoId: 's_1', title: 'Short 1'),
    ShortsItem(videoId: 's_2', title: 'Short 2'),
    ShortsItem(videoId: 's_3', title: 'Short 3'),
  ];

  group('PersistentShell lazy-mount & Ghost Shorts elimination', () {
    testWidgets(
      'Home startup does NOT mount ShortsScreen, does NOT fetch Shorts, and keeps Feed alive across tab switches',
      (tester) async {
        final service = _ShellFakePlayerService();
        final client = _ShellFakeInnertubeClient(
          homeVideos: const [sampleVideo],
          shorts: mockShorts,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
            ],
            child: const MaterialApp(
              home: PersistentShell(
                tabs: [
                  FeedScreen(),
                  ShortsScreen(),
                  SizedBox(),
                  SizedBox(key: ValueKey('library_tab')),
                ],
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // 1. Frame 1 at Home: ShortsScreen MUST NOT exist even offstage!
        expect(find.byType(ShortsScreen, skipOffstage: false), findsNothing);
        expect(client.fetchShortsCalls, 0);
        expect(service.initShortsCalls, 0);
        expect(service.playedShorts, isEmpty);
        expect(client.getHomeFeedCalls, 1);

        // 2. Switch to Shorts tab: lazily mounts ShortsScreen, plays s_1, preloads s_2 & s_3
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        expect(find.byType(ShortsScreen), findsOneWidget);
        expect(client.fetchShortsCalls, 1);
        expect(service.initShortsCalls, 1);
        expect(service.playedShorts, ['s_1']);
        expect(service.preloadedShorts, [
          ['s_2', 's_3'],
        ]);

        // 3. Switch back to Home tab: Shorts pauses, Feed is NOT refetched (no autoDispose trap)
        await tester.tap(find.text('Trang chủ'));
        await tester.pump();
        await tester.pump();

        expect(service.pauseShortsCalls, greaterThanOrEqualTo(1));
        expect(client.getHomeFeedCalls, 1);

        // 4. Return to Shorts tab: Shorts resumes without re-fetching Shorts feed
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        expect(client.fetchShortsCalls, 1);
        expect(service.resumeShortsCalls, greaterThanOrEqualTo(1));

        // 5. Expand Watch player while on Shorts tab -> Shorts auto-pauses; collapse -> auto-resumes
        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );
        final pausesBeforeExpand = service.pauseShortsCalls;
        final resumesBeforeCollapse = service.resumeShortsCalls;
        container.read(playerExpandedProvider.notifier).state = true;
        await tester.pump();
        expect(service.pauseShortsCalls, greaterThan(pausesBeforeExpand));

        container.read(playerExpandedProvider.notifier).state = false;
        await tester.pump();
        expect(service.resumeShortsCalls, greaterThan(resumesBeforeCollapse));
      },
    );

    testWidgets(
      'Position ticks do NOT rebuild PersistentShell or MiniplayerView (rebuild storm eliminated)',
      (tester) async {
        final notifier = _LiveTestPlayerNotifier(
          const KtuberPlayerState(
            status: PlaybackStatus.playing,
            currentVideo: sampleVideo,
            position: Duration(seconds: 1),
            duration: Duration(minutes: 5),
            textureId: 11,
            isFirstFrameRendered: true,
          ),
        );
        var tabBuilds = 0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: MaterialApp(
              home: PersistentShell(
                tabs: [
                  Builder(
                    builder: (_) {
                      tabBuilds++;
                      return const SizedBox(key: ValueKey('tab0'));
                    },
                  ),
                  const SizedBox(),
                  const SizedBox(),
                  const SizedBox(),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        final initialTabBuilds = tabBuilds;

        // Emit 5 rapid position / buffer ticks
        for (var sec = 2; sec <= 6; sec++) {
          notifier.setStateForTest(
            notifier.state.copyWith(
              position: Duration(seconds: sec),
              bufferPosition: Duration(seconds: sec + 10),
            ),
          );
          await tester.pump();
        }

        // PersistentShell's home tab subtree must NOT rebuild on position ticks!
        expect(tabBuilds, initialTabBuilds);
      },
    );

    testWidgets(
      'Single-Texture invariant: PersistentShell NEVER mounts more than 1 Texture for main textureId across collapsed/expanded/idle transitions',
      (tester) async {
        final notifier = _LiveTestPlayerNotifier(
          const KtuberPlayerState(
            status: PlaybackStatus.playing,
            currentVideo: sampleVideo,
            position: Duration(seconds: 10),
            duration: Duration(minutes: 5),
            textureId: 11,
            isFirstFrameRendered: true,
            videoWidth: 1920,
            videoHeight: 1080,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: const MaterialApp(
              home: PersistentShell(
                tabs: [
                  SizedBox(key: ValueKey('tab0')),
                  SizedBox(key: ValueKey('tab1')),
                  SizedBox(key: ValueKey('tab2')),
                  SizedBox(key: ValueKey('tab3')),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );

        // 1. Collapsed (isExpanded == false): MiniplayerView mounts Texture(11),
        //    offstage VideoPlayerView mounts ZERO Texture widgets -> strictly 1 total!
        expect(container.read(playerExpandedProvider), isFalse);
        expect(find.byType(MiniplayerView, skipOffstage: false), findsOneWidget);
        expect(find.byType(VideoPlayerView, skipOffstage: false), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(MiniplayerView, skipOffstage: false),
            matching: find.byType(Texture, skipOffstage: false),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(VideoPlayerView, skipOffstage: false),
            matching: find.byType(Texture, skipOffstage: false),
          ),
          findsNothing,
        );
        expect(find.byType(Texture, skipOffstage: false), findsOneWidget);

        // 2. Expanded (isExpanded == true): VideoPlayerView mounts Texture(11),
        //    MiniplayerView is unmounted -> strictly 1 total!
        container.read(playerExpandedProvider.notifier).state = true;
        await tester.pumpAndSettle();

        expect(find.byType(MiniplayerView, skipOffstage: false), findsNothing);
        expect(
          find.descendant(
            of: find.byType(VideoPlayerView, skipOffstage: false),
            matching: find.byType(Texture, skipOffstage: false),
          ),
          findsOneWidget,
        );
        expect(find.byType(Texture, skipOffstage: false), findsOneWidget);

        // 3. Collapse again -> back to MiniplayerView only (still strictly 1 total!)
        container.read(playerExpandedProvider.notifier).state = false;
        await tester.pumpAndSettle();
        expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(VideoPlayerView, skipOffstage: false),
            matching: find.byType(Texture, skipOffstage: false),
          ),
          findsNothing,
        );

        // 4. Stopped / idle (no active video) -> 0 Texture widgets mounted
        notifier.setStateForTest(
          const KtuberPlayerState(
            status: PlaybackStatus.idle,
            currentVideo: null,
            textureId: 11,
          ),
        );
        await tester.pump();
        expect(find.byType(Texture, skipOffstage: false), findsNothing);
      },
    );
  });

  group('VideoPlayerView poster fade, Texture rendering & zero getHomeFeed()', () {
    testWidgets(
      'shows poster (opacity 1.0) before first frame, fades poster (opacity 0.0) on firstFrame, renders Texture, and NEVER calls getHomeFeed',
      (tester) async {
        final service = _ShellFakePlayerService();
        final client = _ShellFakeInnertubeClient(
          homeVideos: const [sampleVideo],
          shorts: mockShorts,
        );
        final notifier = _LiveTestPlayerNotifier(
          const KtuberPlayerState(
            status: PlaybackStatus.loading,
            currentVideo: sampleVideo,
            textureId: 7,
            isFirstFrameRendered: false,
            videoWidth: 1920,
            videoHeight: 1080,
            lastTelemetry: {
              'ttffMs': 245,
              'protocol': 'h3',
              'codec': 'vp9',
            },
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: VideoPlayerView(onCollapse: () {}),
              ),
            ),
          ),
        );
        await tester.pump();

        // VideoPlayerView MUST NOT trigger subscriptionsProvider -> getHomeFeed()
        expect(client.getHomeFeedCalls, 0);

        // Texture(textureId: 7) is mounted
        final texture = tester.widget<Texture>(find.byType(Texture));
        expect(texture.textureId, 7);

        // Before first frame: poster overlay is opaque (1.0)
        final posterBefore = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('video_poster_overlay')),
        );
        expect(posterBefore.opacity, 1.0);

        // First frame arrives -> poster fades out (0.0)
        notifier.setStateForTest(
          notifier.state.copyWith(
            status: PlaybackStatus.playing,
            isFirstFrameRendered: true,
          ),
        );
        await tester.pump();

        final posterAfter = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('video_poster_overlay')),
        );
        expect(posterAfter.opacity, 0.0);

        // Open player settings and verify TTFF telemetry sheet shows ttffMs, protocol, codec
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        expect(find.text('Thống kê tốc độ (TTFF)'), findsOneWidget);
        await tester.tap(find.text('Thống kê tốc độ (TTFF)'));
        await tester.pumpAndSettle();

        expect(find.text('245 ms'), findsOneWidget);
        expect(find.text('h3'), findsOneWidget);
        expect(find.text('vp9'), findsOneWidget);
      },
    );

    testWidgets('MiniplayerView renders live Texture for active video', (tester) async {
      final notifier = _LiveTestPlayerNotifier(
        const KtuberPlayerState(
          status: PlaybackStatus.playing,
          currentVideo: sampleVideo,
          textureId: 42,
          isFirstFrameRendered: true,
          videoWidth: 1280,
          videoHeight: 720,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWith((ref) => notifier),
          ],
          child: const MaterialApp(
            home: Scaffold(body: MiniplayerView()),
          ),
        ),
      );
      await tester.pump();

      final texture = tester.widget<Texture>(find.byType(Texture));
      expect(texture.textureId, 42);
    });
  });

  group('ShortsVideoCard anti-stale-frame guard & pointer-down prefetch hooks', () {
    testWidgets(
      'ShortsVideoCard hides Texture when renderedVideoId != item.videoId and reveals only when matching & firstFrame rendered',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ShortsVideoCard(
                item: const ShortsItem(videoId: 'short_new', title: 'New Short'),
                isPlaying: true,
                isCurrent: true,
                textureId: 9,
                isFirstFrameRendered: true,
                renderedVideoId: 'short_old', // stale frame from previous card!
                onTogglePlay: () {},
                onLike: () {},
                onComments: () {},
                onShare: () {},
              ),
            ),
          ),
        );

        final hiddenLayer = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('shorts_video_layer_short_new')),
        );
        expect(hiddenLayer.opacity, 0.0);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ShortsVideoCard(
                item: const ShortsItem(videoId: 'short_new', title: 'New Short'),
                isPlaying: true,
                isCurrent: true,
                textureId: 9,
                isFirstFrameRendered: true,
                renderedVideoId: 'short_new', // matches current card!
                onTogglePlay: () {},
                onLike: () {},
                onComments: () {},
                onShare: () {},
              ),
            ),
          ),
        );

        final visibleLayer = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('shorts_video_layer_short_new')),
        );
        expect(visibleLayer.opacity, 1.0);
        expect(tester.widget<Texture>(find.byType(Texture)).textureId, 9);
      },
    );

    testWidgets(
      'VideoCard, RelatedVideosList, and PlaylistItemTile trigger pointer-down prefetch callbacks',
      (tester) async {
        final prefetched = <String>[];

        await tester.pumpWidget(
          ProviderScope(child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 240,
                    child: VideoCard(
                      video: sampleVideo,
                      onPointerDown: () =>
                          prefetched.add('card:${sampleVideo.id}'),
                      onTap: () {},
                    ),
                  ),
                  PlaylistItemTile(
                    index: 1,
                    video: sampleVideo,
                    onPointerDown: () => prefetched.add('pl:${sampleVideo.id}'),
                    onTap: () {},
                  ),
                  Expanded(
                    child: RelatedVideosList(
                      videos: const [sampleVideo],
                      onVideoPointerDown: (v) => prefetched.add('rel:${v.id}'),
                      onVideoTap: (_) {},
                    ),
                  ),
                ],
              ),
            ),
          )),
        );

        final g1 = await tester.startGesture(
          tester.getCenter(find.byType(VideoCard)),
        );
        await g1.up();

        final g2 = await tester.startGesture(
          tester.getCenter(find.byType(PlaylistItemTile)),
        );
        await g2.up();

        final g3 = await tester.startGesture(
          tester.getCenter(find.byType(RelatedVideoTile)),
        );
        await g3.up();

        expect(prefetched, [
          'card:vid_home_1',
          'pl:vid_home_1',
          'rel:vid_home_1',
        ]);
      },
    );
  });

  group('Real KtuberPlayerService Shorts kill-switch, rebuild-storm & Watch collapse protection', () {
    test(
      'fast tab-away while playShort is in flight and user pause during loading BOTH silence native Shorts, and 250ms progress ticks emit ZERO ShortsState updates',
      () async {
        final playShortCompleter = Completer<BackendPlayResult?>();
        final backend = _ShortsRealBackend(
          onPlayShort: (_) => playShortCompleter.future,
        );
        final realService = KtuberPlayerService(backend: backend);
        final client = _ShellFakeInnertubeClient(
          homeVideos: const [sampleVideo],
          shorts: mockShorts,
        );
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(realService),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final shortsNotifier = container.read(shortsProvider.notifier);

        // 1. Enter Shorts tab -> playShort('s_1') is in-flight
        final loadFuture = shortsNotifier.activateAndLoad(isActive: true);
        await Future<void>.delayed(Duration.zero);

        // User rapidly leaves Shorts tab BEFORE playShort('s_1') finishes!
        await shortsNotifier.setActive(false);
        final pausesAtTabAway = backend.pauseCallsFor('shorts');

        // Native playShort completes and emits 'playing' (autoPlay: true)
        playShortCompleter.complete(
          const BackendPlayResult(videoId: 's_1', durationMs: 30000),
        );
        backend.emit(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.shortsSlot,
            type: 'state',
            data: {'status': 'playing'},
          ),
        );
        await loadFuture;
        await Future<void>.delayed(Duration.zero);

        // Kill-switch MUST pause native Shorts and keep isPlaying == false!
        expect(container.read(shortsProvider).isActive, isFalse);
        expect(container.read(shortsProvider).isPlaying, isFalse);
        expect(backend.pauseCallsFor('shorts'), greaterThan(pausesAtTabAway));

        // 2. Return to Shorts tab -> tap Pause while loading s_2!
        final playShort2Completer = Completer<BackendPlayResult?>();
        backend.onPlayShort = (_) => playShort2Completer.future;
        await shortsNotifier.setActive(true);
        shortsNotifier.setIndex(1); // swipe to s_2 (loading)
        await Future<void>.delayed(Duration.zero);

        // User taps Pause while s_2 is still loading
        shortsNotifier.togglePlay();
        expect(container.read(shortsProvider).isPlaying, isFalse);
        final pausesAtUserPause = backend.pauseCallsFor('shorts');

        // Native s_2 finishes and emits 'playing'
        playShort2Completer.complete(
          const BackendPlayResult(videoId: 's_2', durationMs: 25000),
        );
        backend.emit(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.shortsSlot,
            type: 'state',
            data: {'status': 'playing'},
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Must remain user-paused and command native pause!
        expect(container.read(shortsProvider).isPlaying, isFalse);
        expect(backend.pauseCallsFor('shorts'), greaterThan(pausesAtUserPause));

        // 3. Resume s_2 and fire 10 progress ticks (250ms cadence) -> ZERO ShortsState emissions!
        shortsNotifier.togglePlay();
        await Future<void>.delayed(Duration.zero);
        backend.emit(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.shortsSlot,
            type: 'firstFrame',
            data: {'videoId': 's_2', 'width': 1080, 'height': 1920},
          ),
        );
        await Future<void>.delayed(Duration.zero);

        var shortsEmissions = 0;
        final sub = container.listen<ShortsState>(
          shortsProvider,
          (_, _) => shortsEmissions++,
        );
        addTearDown(sub.close);

        for (var ms = 250; ms <= 2500; ms += 250) {
          backend.emit(
            BackendPlayerEvent(
              slot: KtuberPlayerBackend.shortsSlot,
              type: 'progress',
              data: {
                'positionMs': ms,
                'durationMs': 25000,
                'bufferedPositionMs': ms + 5000,
              },
            ),
          );
        }
        await Future<void>.delayed(Duration.zero);

        expect(shortsEmissions, 0);
      },
    );

    testWidgets(
      'collapsing an actively playing Watch player onto Shorts tab preserves Watch audio, while explicitly tapping Shorts tab pauses Watch',
      (tester) async {
        final backend = _ShortsRealBackend();
        final realService = KtuberPlayerService(backend: backend);
        final client = _ShellFakeInnertubeClient(
          homeVideos: const [sampleVideo],
          shorts: mockShorts,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(realService),
              innertubeClientProvider.overrideWithValue(client),
            ],
            child: const MaterialApp(
              home: PersistentShell(
                tabs: [
                  SizedBox(key: ValueKey('home_tab')),
                  ShortsScreen(),
                  SizedBox(),
                  SizedBox(key: ValueKey('library_tab')),
                ],
              ),
            ),
          ),
        );

        // Visit Shorts tab first so ShortsScreen is mounted
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );

        // Start playing Watch video & expand player
        await container.read(playerProvider.notifier).playVideo(sampleVideo);
        backend.emit(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.mainSlot,
            type: 'state',
            data: {'status': 'playing'},
          ),
        );
        container.read(playerExpandedProvider.notifier).state = true;
        await tester.pump();
        await tester.pump();

        final mainPausesBeforeCollapse = backend.pauseCallsFor('main');

        // User collapses Watch player ("Phát nền") back onto Shorts tab while Watch is playing
        container.read(playerExpandedProvider.notifier).state = false;
        await tester.pump();
        await tester.pump();

        // Watch MUST NOT be paused and Shorts MUST stay paused!
        expect(backend.pauseCallsFor('main'), mainPausesBeforeCollapse);
        expect(container.read(shortsProvider).isPlaying, isFalse);

        // Explicitly switch away to Home then back to Shorts tab -> Watch pauses & Shorts plays!
        await tester.tap(find.text('Trang chủ'));
        await tester.pump();
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        expect(
          backend.pauseCallsFor('main'),
          greaterThan(mainPausesBeforeCollapse),
        );
      },
    );
  });

  group('VideoPlayerView fullscreen, poster safety, reactive sheet & ChannelScreen subscribe sync', () {
    testWidgets(
      'fullscreen 9:16 vertical video has zero overflow, poster stays opaque when textureId is null, and loop switch updates live in options sheet',
      (tester) async {
        // Start in portrait (360x720), then rotate to landscape (720x360) on fullscreen
        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final notifier = _LiveTestPlayerNotifier(
          const KtuberPlayerState(
            status: PlaybackStatus.playing,
            currentVideo: sampleVideo,
            textureId: null, // No texture yet!
            isFirstFrameRendered: true,
            videoWidth: 720,
            videoHeight: 1280, // Vertical 9:16 video
            isLooping: false,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: MaterialApp(
              home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
            ),
          ),
        );
        await tester.pump();

        // Poster stays opaque (1.0) when textureId is null even if isFirstFrameRendered == true
        final poster = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('video_poster_overlay')),
        );
        expect(poster.opacity, 1.0);

        // Toggle fullscreen on 9:16 video and rotate to landscape 720x360 -> must NOT overflow!
        await tester.tap(find.byIcon(Icons.fullscreen_rounded));
        tester.view.physicalSize = const Size(720, 360);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.fullscreen_exit_rounded), findsOneWidget);

        // Open options sheet and toggle loop switch -> switch updates live!
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        final switchFinder = find.byType(Switch);
        await tester.ensureVisible(switchFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(switchFinder).value, isFalse);
        await tester.tap(switchFinder);
        await tester.pump();
        expect(tester.widget<Switch>(switchFinder).value, isTrue);
      },
    );

    testWidgets(
      'PlayerControlsOverlay double-tap forward with zero duration does NOT seek to 1ms',
      (tester) async {
        Duration? sought;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 225,
                child: PlayerControlsOverlay(
                  isPlaying: true,
                  isBuffering: false,
                  position: const Duration(seconds: 20),
                  duration: Duration.zero,
                  bufferPosition: Duration.zero,
                  isFullscreen: false,
                  onPlayPause: () {},
                  onSeek: (d) => sought = d,
                  onToggleFullscreen: () {},
                ),
              ),
            ),
          ),
        );

        // Double tap on right half
        final rightPoint = tester.getTopLeft(find.byType(PlayerControlsOverlay)) +
            const Offset(320, 110);
        await tester.tapAt(rightPoint);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(rightPoint);
        await tester.pumpAndSettle();

        expect(sought, const Duration(seconds: 30));
      },
    );

    testWidgets(
      'ChannelScreen unsubscribes remotely-subscribed channel cleanly and syncs two-way with subscriptionsProvider without calling getHomeFeed on ChannelScreen open',
      (tester) async {
        final store = _MemorySubsStore();
        final client = _ShellFakeInnertubeClient(
          homeVideos: const [sampleVideo],
          shorts: mockShorts,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localSubscriptionsStoreProvider.overrideWithValue(store),
              innertubeClientProvider.overrideWithValue(client),
            ],
            child: const MaterialApp(
              home: ChannelScreen(
                initialChannel: ChannelDetail(
                  channelId: 'UC_remote_ch',
                  title: 'Remote Subscribed Channel',
                  isSubscribed: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Opening ChannelScreen MUST NOT call getHomeFeed()
        expect(client.getHomeFeedCalls, 0);
        // Shows 'Đã đăng ký' from remoteHint
        expect(find.text('Đã đăng ký'), findsOneWidget);

        // Tapping 'Đã đăng ký' unsubscribes cleanly -> changes to 'Đăng ký'
        await tester.tap(find.text('Đã đăng ký'));
        await tester.pumpAndSettle();
        expect(find.text('Đăng ký'), findsOneWidget);

        // Tapping 'Đăng ký' re-subscribes -> changes back to 'Đã đăng ký' and persists
        await tester.tap(find.text('Đăng ký'));
        await tester.pumpAndSettle();
        expect(find.text('Đã đăng ký'), findsOneWidget);
        expect(await store.isSubscribed('UC_remote_ch'), isTrue);

        // Now initialize subscriptionsProvider (simulating SubscriptionsScreen open)
        // and verify two-way sync when unsubscribing via localSubscribedIdsProvider!
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ChannelScreen)),
        );
        container.read(subscriptionsProvider);
        await tester.pumpAndSettle();
        expect(container.read(subscriptionsProvider).isLoading, isFalse);
        expect(container.read(subscriptionsProvider).errorMessage, isNull);
        expect(
          container
              .read(subscriptionsProvider)
              .channels
              .map((c) => c.channelId),
          contains('UC_remote_ch'),
        );

        await tester.tap(find.text('Đã đăng ký'));
        await tester.pumpAndSettle();
        expect(
          container
              .read(subscriptionsProvider)
              .channels
              .map((c) => c.channelId),
          isNot(contains('UC_remote_ch')),
        );
      },
    );

    testWidgets(
      'VideoPlayerView resets like state when switching videos and suspends seekbar when offstage (isVisible: false)',
      (tester) async {
        const videoB = VideoItem(
          id: 'vid_home_2',
          title: 'Home Video 2',
          author: 'Channel 2',
          duration: '05:00',
          thumbnailUrl: '',
          channelId: 'UC_2',
        );
        final notifier = _LiveTestPlayerNotifier(
          const KtuberPlayerState(
            status: PlaybackStatus.playing,
            currentVideo: sampleVideo,
            textureId: 5,
            isFirstFrameRendered: true,
            position: Duration(seconds: 5),
            duration: Duration(minutes: 5),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: VideoPlayerView(onCollapse: () {}, isVisible: false),
              ),
            ),
          ),
        );
        await tester.pump();

        // When isVisible == false (collapsed offstage in PersistentShell),
        // _LivePlayerSeekBar suspends itself AND _VideoTextureSurface unmounts Texture
        // so MiniplayerView holds the sole Texture(textureId) in the widget tree.
        expect(find.byType(Slider), findsNothing);
        expect(find.byType(Texture, skipOffstage: false), findsNothing);

        // When visible, Slider mounts and like state is scoped per videoId
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: VideoPlayerView(onCollapse: () {}, isVisible: true),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(Slider), findsOneWidget);

        // Like Video A
        await tester.tap(find.byIcon(Icons.thumb_up_outlined));
        await tester.pump();
        expect(find.byIcon(Icons.thumb_up_rounded), findsOneWidget);

        // Switch to Video B -> like button resets to unliked!
        notifier.setStateForTest(
          notifier.state.copyWith(currentVideo: videoB),
        );
        await tester.pump();
        expect(find.byIcon(Icons.thumb_up_rounded), findsNothing);
        expect(find.byIcon(Icons.thumb_up_outlined), findsOneWidget);
      },
    );
  });
}

class _ShortsRealBackend implements KtuberPlayerBackend {
  Future<BackendPlayResult?> Function(String videoId)? onPlayShort;
  final _events = StreamController<BackendPlayerEvent>.broadcast();
  final Map<String, int> _pausesBySlot = {};

  _ShortsRealBackend({this.onPlayShort});

  int pauseCallsFor(String slot) => _pausesBySlot[slot] ?? 0;

  void emit(BackendPlayerEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;

  @override
  Future<BackendInitResult> initialize(String slot) async =>
      BackendInitResult(textureId: slot == 'shorts' ? 22 : 11);

  @override
  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async =>
      true;

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async => true;

  @override
  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async => true;

  @override
  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async => PreparedShortResult(textureId: 33, videoId: videoId);

  @override
  Future<PlayVideoResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
  }) async => playVideo(
    slot: KtuberPlayerBackend.shortsSlot,
    videoId: videoId,
    role: 'shorts',
    title: title,
    author: author,
    thumbnailUrl: thumbnailUrl,
    preferVietnameseAudio: preferVietnameseAudio,
    autoPlay: true,
    loop: loop,
  );

  @override
  Future<BackendPlayResult?> playVideo({
    required String slot,
    required String videoId,
    String role = 'watch',
    String? title,
    String? author,
    String? thumbnailUrl,
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    bool autoPlay = true,
    bool loop = false,
    bool forceRefresh = false,
    int startPositionMs = 0,
    String? localUri,
    bool isAudioOnly = false,
  }) async {
    if (slot == 'shorts' && onPlayShort != null) {
      return onPlayShort!(videoId);
    }
    return BackendPlayResult(videoId: videoId, durationMs: 60000);
  }

  @override
  Future<bool> pause(String slot) async {
    _pausesBySlot[slot] = (_pausesBySlot[slot] ?? 0) + 1;
    return true;
  }

  @override
  Future<bool> resume(String slot) async => true;

  @override
  Future<bool> stop(String slot) async => true;

  @override
  Future<bool> seekTo(String slot, int positionMs) async => true;

  @override
  Future<bool> setPlaybackRate(String slot, double rate) async => true;

  @override
  Future<bool> setLooping(String slot, bool looping) async => true;

  @override
  Future<bool> setVolume(String slot, double volume) async => true;

  @override
  Future<bool> setQuality(String slot, int maxHeight) async => true;

  @override
  Future<bool> setAudioTrack(
    String slot, {
    String? languageCode,
    String? trackId,
  }) async => true;

  @override
  Future<bool> setAudioOnlyMode(String slot, bool enabled) async => true;

  @override
  Future<Map<String, dynamic>> setEqualizer(String slot, List<double> gainsDb, {int bassBoostStrength = 0, int virtualizerStrength = 0}) async => {'applied': true};

  @override
  Future<Map<String, dynamic>> getTelemetry(String slot) async => const {};

  @override
  Future<bool> disposeSlot(String slot) async => true;

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

class _MemorySubsStore implements LocalSubscriptionsStore {
  final List<SubscribedChannel> _items = [];

  @override
  Future<List<SubscribedChannel>> getSubscriptions() async => List.of(_items);

  @override
  Future<void> addSubscription(SubscribedChannel channel) async {
    _items.removeWhere((c) => c.channelId == channel.channelId);
    _items.add(channel);
  }

  @override
  Future<void> removeSubscription(String channelId) async {
    _items.removeWhere((c) => c.channelId == channelId);
  }

  @override
  Future<bool> isSubscribed(String channelId) async =>
      _items.any((c) => c.channelId == channelId);
}

class _LiveTestPlayerNotifier extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _LiveTestPlayerNotifier(super.state);

  void setStateForTest(KtuberPlayerState next) {
    state = next;
  }

  @override
  Future<void> toggleLoop(bool loop) async {
    state = state.copyWith(isLooping: loop);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ShellFakePlayerService extends KtuberPlayerService {
  final _mainController = StreamController<KtuberPlayerState>.broadcast();
  final _shortsController = StreamController<KtuberPlayerState>.broadcast();

  final KtuberPlayerState _mainState = const KtuberPlayerState(
    status: PlaybackStatus.idle,
    textureId: 1,
  );
  KtuberPlayerState _shortsState = const KtuberPlayerState(
    status: PlaybackStatus.idle,
  );

  int initShortsCalls = 0;
  int pauseShortsCalls = 0;
  int resumeShortsCalls = 0;
  final playedShorts = <String>[];
  final preloadedShorts = <List<String>>[];

  @override
  KtuberPlayerState get state => _mainState;

  @override
  Stream<KtuberPlayerState> get stateStream => _mainController.stream;

  @override
  KtuberPlayerState get shortsState => _shortsState;

  @override
  Stream<KtuberPlayerState> get shortsStateStream => _shortsController.stream;

  @override
  int? get textureId => _mainState.textureId;

  @override
  int? get shortsTextureId => _shortsState.textureId;

  @override
  Future<void> initialize() async {}

  @override
  Future<int?> initializeShortsSlot() async {
    initShortsCalls++;
    _shortsState = _shortsState.copyWith(textureId: 2);
    _shortsController.add(_shortsState);
    return 2;
  }

  @override
  Future<void> playShort(
    String videoId, {
    String? title,
    String? author,
    String? thumbnailUrl,
  }) async {
    playedShorts.add(videoId);
    _shortsState = _shortsState.copyWith(
      status: PlaybackStatus.playing,
      currentVideo: VideoItem(
        id: videoId,
        title: title ?? '',
        author: author ?? '',
        duration: '',
        thumbnailUrl: thumbnailUrl ?? '',
      ),
      isFirstFrameRendered: true,
    );
    _shortsController.add(_shortsState);
  }

  @override
  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async => PreparedShortResult(textureId: 3, videoId: videoId);

  @override
  Future<PlayVideoResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
  }) async {
    await playShort(
      videoId,
      title: title,
      author: author,
      thumbnailUrl: thumbnailUrl,
    );
    return PlayVideoResult(
      videoId: videoId,
      textureId: _shortsState.textureId,
      preDecodedHit: false,
    );
  }

  @override
  Future<void> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {}

  @override
  Future<void> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async {
    preloadedShorts.add(List.of(videoIds));
  }

  @override
  Future<void> pauseShorts() async {
    pauseShortsCalls++;
    _shortsState = _shortsState.copyWith(status: PlaybackStatus.paused);
    _shortsController.add(_shortsState);
  }

  @override
  Future<void> resumeShorts() async {
    resumeShortsCalls++;
    _shortsState = _shortsState.copyWith(status: PlaybackStatus.playing);
    _shortsController.add(_shortsState);
  }

  @override
  Future<void> dispose() async {
    await _mainController.close();
    await _shortsController.close();
  }
}

class _ShellFakeInnertubeClient extends InnertubeClient {
  final List<VideoItem> homeVideos;
  final List<ShortsItem> shorts;

  int getHomeFeedCalls = 0;
  int fetchShortsCalls = 0;

  _ShellFakeInnertubeClient({
    required this.homeVideos,
    required this.shorts,
  });

  @override
  Future<DiscoveryPage> getChannelTabPage(String channelId, {ChannelTab tab = ChannelTab.videos, String? params, String? continuation}) async =>
      DiscoveryPage(items: homeVideos.map(SearchResultItem.fromVideo).toList());

  @override
  Future<HomePage> getHomeFeedPage({String? continuation}) async {
    getHomeFeedCalls++;
    return HomePage(items: homeVideos);
  }

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({String? continuation}) async {
    fetchShortsCalls++;
    return PagedResult(items: shorts);
  }

  @override
  void dispose() {}
}
