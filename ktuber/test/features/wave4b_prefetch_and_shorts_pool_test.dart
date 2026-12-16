import 'dart:async';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_video_card.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final feedVideos = List<VideoItem>.generate(
    12,
    (i) => VideoItem(
      id: 'vid_$i',
      title: 'Feed Video $i',
      author: 'Channel $i',
      duration: '05:00',
      thumbnailUrl: '',
    ),
  );

  const shortItems = [
    ShortsItem(videoId: 's_1', title: 'Short 1', channelTitle: 'Creator 1'),
    ShortsItem(videoId: 's_2', title: 'Short 2', channelTitle: 'Creator 2'),
    ShortsItem(videoId: 's_3', title: 'Short 3', channelTitle: 'Creator 3'),
    ShortsItem(videoId: 's_4', title: 'Short 4', channelTitle: 'Creator 4'),
  ];

  group('Wave 4B Backend & KtuberPlayerService Contract', () {
    test(
      'AndroidMedia3Backend invokes frozen Wave 4 MethodChannel contracts and parses results',
      () async {
        const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              switch (call.method) {
                case 'prefetchWatch':
                  return true;
                case 'prepareNextShort':
                  return {
                    'textureId': 303,
                    'videoId': 's_2',
                    'alreadyReady': true,
                  };
                case 'activatePreparedShort':
                  return {
                    'textureId': 303,
                    'preDecodedHit': true,
                    'firstFrameRendered': true,
                    'playbackState': 3,
                    'videoId': 's_2',
                    'durationMs': 42000,
                    'width': 1080,
                    'height': 1920,
                    'selectedQuality': '1080p',
                    'selectedAudioTrackId': 'vi.3',
                    'availableQualities': ['Auto', '1080p', '720p'],
                    'availableAudioTracks': [
                      {
                        'id': 'vi.3',
                        'displayName': 'Vietnamese',
                        'languageCode': 'vi',
                      },
                    ],
                    'captionTracks': [
                      {
                        'baseUrl': 'https://youtube.com/api/timedtext?lang=vi',
                        'languageCode': 'vi',
                        'name': 'Vietnamese',
                      },
                    ],
                    'clientUsed': 'IOS_20_10_4',
                    'protocol': 'h3',
                  };
                default:
                  return true;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final backend = AndroidMedia3Backend();
        addTearDown(backend.dispose);

        // Empty list must be a no-op
        expect(
          await backend.prefetchWatchCandidates(['', '   ']),
          isFalse,
        );
        expect(calls, isEmpty);

        // Max 2 deduped IDs sent to "prefetchWatch"
        final prefetched = await backend.prefetchWatchCandidates(
          [' v1 ', 'v1', 'v2', 'v3'],
          precacheFirst: true,
          roles: {'v1': 'live'},
          preferVietnameseAudio: false,
          preferredQualityHeight: 1080,
        );
        expect(prefetched, isTrue);
        expect(calls.last.method, 'prefetchWatch');
        expect(calls.last.arguments, {
          'videoIds': ['v1', 'v2'],
          'precacheFirst': true,
          'roles': {'v1': 'live', 'v2': 'watch'},
          'preferVietnameseAudio': false,
          'preferredQualityHeight': 1080,
        });

        // "prepareNextShort"
        final prepared = await backend.prepareNextShort(
          videoId: 's_2',
          title: 'Short 2',
          author: 'Creator 2',
          thumbnailUrl: 'https://thumb/s2.jpg',
          preferVietnameseAudio: true,
        );
        expect(prepared, isNotNull);
        expect(prepared!.textureId, 303);
        expect(prepared.videoId, 's_2');
        expect(prepared.alreadyReady, isTrue);
        expect(calls.last.method, 'prepareNextShort');
        expect(calls.last.arguments, {
          'videoId': 's_2',
          'title': 'Short 2',
          'author': 'Creator 2',
          'thumbnailUrl': 'https://thumb/s2.jpg',
          'preferVietnameseAudio': true,
        });

        // "activatePreparedShort"
        final activated = await backend.activatePreparedShort(
          videoId: 's_2',
          title: 'Short 2',
          author: 'Creator 2',
          thumbnailUrl: 'https://thumb/s2.jpg',
          preferVietnameseAudio: true,
          loop: true,
        );
        expect(activated, isNotNull);
        expect(activated!.textureId, 303);
        expect(activated.preDecodedHit, isTrue);
        expect(activated.firstFrameRendered, isTrue);
        expect(activated.playbackState, 3);
        expect(activated.videoId, 's_2');
        expect(activated.durationMs, 42000);
        expect(activated.width, 1080);
        expect(activated.height, 1920);
        expect(activated.selectedQuality, '1080p');
        expect(activated.availableAudioTracks.single.id, 'vi.3');
        expect(activated.captionTracks.single.languageCode, 'vi');
        expect(activated.protocol, 'h3');
        expect(calls.last.method, 'activatePreparedShort');
        expect(calls.last.arguments, {
          'videoId': 's_2',
          'title': 'Short 2',
          'author': 'Creator 2',
          'thumbnailUrl': 'https://thumb/s2.jpg',
          'preferVietnameseAudio': true,
          'loop': true,
        });

        // SUPERSEDED returns null cleanly
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              throw PlatformException(
                code: 'SUPERSEDED',
                message: 'Superseded request',
              );
            });
        expect(await backend.prepareNextShort(videoId: 's_9'), isNull);
        expect(await backend.activatePreparedShort(videoId: 's_9'), isNull);

        // Negative textureId (-1 sentinel from Kotlin) is sanitized to null
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'initialize':
                  return {'textureId': -1, 'transport': 'h3'};
                case 'prepareNextShort':
                  return {
                    'textureId': -1,
                    'videoId': 's_neg',
                    'alreadyReady': false,
                  };
                case 'activatePreparedShort':
                  return {
                    'textureId': -1,
                    'preDecodedHit': false,
                    'videoId': 's_neg',
                    'durationMs': 15000,
                  };
                default:
                  return true;
              }
            });
        expect((await backend.initialize('shorts')).textureId, isNull);
        expect(
          (await backend.prepareNextShort(videoId: 's_neg'))?.textureId,
          isNull,
        );
        expect(
          (await backend.activatePreparedShort(videoId: 's_neg'))?.textureId,
          isNull,
        );
      },
    );

    test(
      'KtuberPlayerService deduplicates identical prefetchWatchCandidates within 30s and rolls back on failure',
      () async {
        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(
          backend: backend,
          clock: () => now,
        );
        addTearDown(service.dispose);

        // 1. First call trims, dedupes, takes max 2
        await service.prefetchWatchCandidates(['v1', 'v1', 'v2', 'v3']);
        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(backend.watchPrefetchCalls.last.videoIds, ['v1', 'v2']);
        expect(backend.watchPrefetchCalls.last.precacheFirst, isTrue);

        // 2. Same set within 10s -> skipped
        now = now.add(const Duration(seconds: 10));
        await service.prefetchWatchCandidates(['v1', 'v2', 'v9']);
        expect(backend.watchPrefetchCalls, hasLength(1));

        // 3. Same set with precacheFirst: false within 20s -> still skipped
        now = now.add(const Duration(seconds: 10));
        await service.prefetchWatchCandidates(
          ['v1', 'v2'],
          precacheFirst: false,
        );
        expect(backend.watchPrefetchCalls, hasLength(1));

        // 4. After 30s window expires -> allowed again
        now = now.add(const Duration(seconds: 11));
        await service.prefetchWatchCandidates(['v1', 'v2']);
        expect(backend.watchPrefetchCalls, hasLength(2));

        // 5. Different set with precacheFirst: false -> sent; upgrade to precacheFirst: true within 5s -> allowed
        now = now.add(const Duration(seconds: 2));
        await service.prefetchWatchCandidates(
          ['v3', 'v4'],
          precacheFirst: false,
        );
        expect(backend.watchPrefetchCalls, hasLength(3));
        expect(backend.watchPrefetchCalls.last.precacheFirst, isFalse);

        now = now.add(const Duration(seconds: 2));
        await service.prefetchWatchCandidates(
          ['v3', 'v4'],
          precacheFirst: true,
        );
        expect(backend.watchPrefetchCalls, hasLength(4));
        expect(backend.watchPrefetchCalls.last.precacheFirst, isTrue);

        // 6. Reversed order changes which video is byte-precached -> allowed
        await service.prefetchWatchCandidates(['v4', 'v3']);
        expect(backend.watchPrefetchCalls, hasLength(5));

        // 7. Backend failure does not poison dedupe cache
        backend.throwOnWatchPrefetch = true;
        await expectLater(
          service.prefetchWatchCandidates(['v8', 'v9']),
          throwsA(isA<StateError>()),
        );
        expect(service.lastWatchPrefetchAccepted, isFalse);
        backend.throwOnWatchPrefetch = false;
        await service.prefetchWatchCandidates(['v8', 'v9']);
        expect(service.lastWatchPrefetchAccepted, isTrue);
        expect(backend.watchPrefetchCalls.last.videoIds, ['v8', 'v9']);

        // 8. Native rejection (returning false when main slot is loading) rolls back dedupe cache!
        backend.watchPrefetchReturnValue = false;
        final callsBeforeReject = backend.watchPrefetchCalls.length;
        await service.prefetchWatchCandidates(['v10', 'v11']);
        expect(service.lastWatchPrefetchAccepted, isFalse);
        expect(backend.watchPrefetchCalls.length, callsBeforeReject + 1);

        // Retrying 1s later MUST NOT be blocked by the 30s dedupe window!
        now = now.add(const Duration(seconds: 1));
        backend.watchPrefetchReturnValue = true;
        await service.prefetchWatchCandidates(['v10', 'v11']);
        expect(service.lastWatchPrefetchAccepted, isTrue);
        expect(backend.watchPrefetchCalls.length, callsBeforeReject + 2);
      },
    );

    test(
      'KtuberPlayerService handles shorts_next firstFrame isolation and syncs textureId from firstFrame events',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);

        await service.initialize();
        await service.initializeShortsSlot();
        expect(service.textureId, 101);
        expect(service.shortsTextureId, 202);

        // Prepare standby s_2 on texture 303
        final prepared = await service.prepareNextShort(videoId: 's_2');
        expect(prepared?.textureId, 303);
        expect(service.preparedShortVideoId, 's_2');
        expect(service.isPreparedShortReady, isFalse);

        // Emit firstFrame on slot "shorts_next": marks standby ready WITHOUT
        // touching main Watch state or active Shorts state!
        backend.emit(KtuberPlayerBackend.shortsNextSlot, 'firstFrame', {
          'videoId': 's_2',
          'textureId': 303,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);

        expect(service.isPreparedShortReady, isTrue);
        expect(service.preparedShortTextureId, 303);
        expect(service.preparedShortWidth, 1080);
        expect(service.preparedShortHeight, 1920);
        expect(service.state.isFirstFrameRendered, isFalse);
        expect(service.shortsState.isFirstFrameRendered, isFalse);

        // Activate s_2 with preDecodedHit: true -> immediately swaps texture & Frame 0 ready!
        final hitResult = await service.activatePreparedShort(videoId: 's_2');
        expect(hitResult?.preDecodedHit, isTrue);
        expect(service.shortsTextureId, 303);
        expect(service.shortsState.textureId, 303);
        expect(service.shortsState.status, PlaybackStatus.playing);
        expect(service.shortsState.isFirstFrameRendered, isTrue);
        expect(service.shortsState.videoWidth, 1080);
        expect(service.shortsState.videoHeight, 1920);
        expect(service.preparedShortVideoId, isNull);
        expect(service.isPreparedShortReady, isFalse);

        // Fallback play (preDecodedHit: false) + EventChannel "firstFrame" carrying textureId
        final missResult = await service.activatePreparedShort(videoId: 's_9');
        expect(missResult?.preDecodedHit, isFalse);
        expect(service.shortsState.status, PlaybackStatus.loading);
        expect(service.shortsState.isFirstFrameRendered, isFalse);

        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_9',
          'textureId': 404,
          'width': 720,
          'height': 1280,
        });
        await Future<void>.delayed(Duration.zero);

        expect(service.shortsTextureId, 404);
        expect(service.shortsState.isFirstFrameRendered, isTrue);
        expect(service.shortsState.videoWidth, 720);
        expect(service.shortsState.videoHeight, 1280);

        // Negative textureId (-1) in events or results MUST NEVER overwrite valid textureId 404
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_9',
          'textureId': -1,
          'width': 720,
          'height': 1280,
        });
        await Future<void>.delayed(Duration.zero);
        expect(service.shortsTextureId, 404);

        // Delayed shorts_next firstFrame arriving AFTER stopShorts() MUST NOT resurrect standby state!
        await service.prepareNextShort(videoId: 's_orphan');
        await service.stopShorts();
        expect(service.preparedShortVideoId, isNull);
        backend.emit(KtuberPlayerBackend.shortsNextSlot, 'firstFrame', {
          'videoId': 's_orphan',
          'textureId': 303,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(service.preparedShortVideoId, isNull);
        expect(service.preparedShortTextureId, isNull);
        expect(service.isPreparedShortReady, isFalse);
      },
    );

    test(
      'KtuberPlayerService generation guard discards superseded activatePreparedShort completions',
      () async {
        final slowGate = Completer<PlayVideoResult?>();
        final backend = _TwoPlayerFakeBackend(
          onActivateOverride: (videoId) {
            if (videoId == 's_slow') return slowGate.future;
            return Future.value(
              PlayVideoResult(
                videoId: videoId,
                textureId: 303,
                preDecodedHit: true,
                width: 1080,
                height: 1920,
              ),
            );
          },
        );
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);

        final slowFuture = service.activatePreparedShort(videoId: 's_slow');
        await Future<void>.delayed(Duration.zero);

        final fastResult = await service.activatePreparedShort(videoId: 's_fast');
        expect(fastResult?.videoId, 's_fast');
        expect(service.shortsTextureId, 303);
        expect(service.shortsState.currentVideo?.id, 's_fast');

        slowGate.complete(
          const PlayVideoResult(
            videoId: 's_slow',
            textureId: 999,
            preDecodedHit: true,
            width: 640,
            height: 360,
          ),
        );
        expect(await slowFuture, isNull);
        expect(service.shortsTextureId, 303);
        expect(service.shortsState.currentVideo?.id, 's_fast');
      },
    );
  });

  group('Wave 4B Lever #1 — FeedScreen 450ms Viewport-Idle Prefetch', () {
    test(
      'FeedScreen.computeViewportCandidateIds handles boundary offsets and empty/single lists',
      () {
        expect(
          FeedScreen.computeViewportCandidateIds(
            const [],
            offset: 0,
            viewportHeight: 600,
          ),
          isEmpty,
        );
        expect(
          FeedScreen.computeViewportCandidateIds(
            [feedVideos.first],
            offset: 0,
            viewportHeight: 600,
          ),
          ['vid_0'],
        );
        // Offset 0 on 600px viewport -> centered on items 0 & 1
        expect(
          FeedScreen.computeViewportCandidateIds(
            feedVideos,
            offset: 0,
            viewportHeight: 600,
          ),
          ['vid_0', 'vid_1'],
        );
        // Negative overscroll clamps cleanly to 0
        expect(
          FeedScreen.computeViewportCandidateIds(
            feedVideos,
            offset: -120,
            viewportHeight: 600,
          ),
          ['vid_0', 'vid_1'],
        );
        // Offset 900 on 600px viewport (centerY = 1200 -> index 3.5 -> [3, 4])
        expect(
          FeedScreen.computeViewportCandidateIds(
            feedVideos,
            offset: 900,
            viewportHeight: 600,
          ),
          ['vid_3', 'vid_4'],
        );
        // Huge offset clamps cleanly to last item
        expect(
          FeedScreen.computeViewportCandidateIds(
            feedVideos,
            offset: 99999,
            viewportHeight: 600,
          ),
          ['vid_11'],
        );
      },
    );

    testWidgets(
      'FeedScreen waits 450ms after load & scroll end, cancels when scrolling resumes, and skips when player expanded or on another tab',
      (tester) async {
        tester.view.physicalSize = const Size(400, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              feedProvider.overrideWith((ref) => FeedNotifier(({continuation}) async => HomePage(items: feedVideos))),
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(
                _Wave4BFakeClient(shorts: shortItems),
              ),
            ],
            child: const MaterialApp(home: FeedScreen()),
          ),
        );
        await tester.pump();

        // 1. Before 450ms -> NOT prefetched yet
        await tester.pump(const Duration(milliseconds: 400));
        expect(backend.watchPrefetchCalls, isEmpty);

        // 2. Crossing 450ms -> prefetches top 2 centered videos at offset 0
        await tester.pump(const Duration(milliseconds: 60));
        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(backend.watchPrefetchCalls.last.videoIds, ['vid_0', 'vid_1']);

        // 3. Scroll down -> pause 300ms (< 450ms) -> scroll again! First timer MUST be cancelled!
        await tester.drag(find.byType(ListView), const Offset(0, -600));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(backend.watchPrefetchCalls, hasLength(1));

        await tester.drag(find.byType(ListView), const Offset(0, -600));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(backend.watchPrefetchCalls, hasLength(1));

        // 4. Stay idle for >= 450ms after second scroll -> prefetches NEW centered videos!
        await tester.pump(const Duration(milliseconds: 200));
        expect(backend.watchPrefetchCalls, hasLength(2));
        final scrolledIds = backend.watchPrefetchCalls.last.videoIds;
        expect(scrolledIds, hasLength(2));
        expect(scrolledIds.first, isNot('vid_0'));

        // 5. While playerExpandedProvider == true -> MUST NOT prefetch!
        final container = ProviderScope.containerOf(
          tester.element(find.byType(FeedScreen)),
        );
        container.read(playerExpandedProvider.notifier).state = true;
        await tester.pump();
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(backend.watchPrefetchCalls, hasLength(2));

        // 6. Switching away from Home tab (activeTabIndexProvider = 1) cancels pending timer!
        container.read(playerExpandedProvider.notifier).state = false;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        container.read(activeTabIndexProvider.notifier).state = 1;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(backend.watchPrefetchCalls, hasLength(2));

        // 7. Returning to Home tab while collapsed -> prefetches after 450ms idle!
        container.read(activeTabIndexProvider.notifier).state = 0;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 460));
        expect(backend.watchPrefetchCalls, hasLength(3));
      },
    );

    testWidgets(
      'FeedScreen cancels pending 450ms idle timer cleanly on dispose',
      (tester) async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              feedProvider.overrideWith((ref) => FeedNotifier(({continuation}) async => HomePage(items: feedVideos))),
              playerServiceProvider.overrideWithValue(service),
            ],
            child: const MaterialApp(home: FeedScreen()),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Unmount before 450ms timer fires -> no pending timer error & no call
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 600));
        expect(backend.watchPrefetchCalls, isEmpty);
      },
    );

    testWidgets(
      'FeedScreen suppresses prefetch during PiP & loading/error states and detects middle-list feed refreshes',
      (tester) async {
        tester.view.physicalSize = const Size(400, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);

        final feedState = StateProvider<AsyncValue<List<VideoItem>>>(
          (ref) => AsyncValue.data(feedVideos),
        );
        final pipState = StateProvider<bool>((ref) => false);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isInPipModeProvider.overrideWith((ref) => ref.watch(pipState)),
              feedProvider.overrideWith((ref) {
                final asyncVal = ref.watch(feedState);
                return FeedNotifier(({continuation}) async => HomePage(items: await asyncVal.when<Future<List<VideoItem>>> (
                  data: (d) async => d,
                  loading: () => Completer<List<VideoItem>>().future,
                  error: (e, st) => Future<List<VideoItem>>.error(e, st),
                )));
              }),
              playerServiceProvider.overrideWithValue(service),
            ],
            child: const MaterialApp(home: FeedScreen()),
          ),
        );
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(FeedScreen)),
        );

        // 1. Enter PiP before 450ms -> timer cancelled, ZERO prefetch calls
        await tester.pump(const Duration(milliseconds: 200));
        container.read(pipState.notifier).state = true;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(backend.watchPrefetchCalls, isEmpty);

        // 2. Exit PiP -> schedules 450ms idle prefetch cleanly
        container.read(pipState.notifier).state = false;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 460));
        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(backend.watchPrefetchCalls.last.videoIds, ['vid_0', 'vid_1']);

        // 3. Feed refreshes with SAME length & SAME first video ID, but different 2nd video!
        final updatedVideos = [
          feedVideos[0],
          const VideoItem(
            id: 'vid_99',
            title: 'Updated Second Video',
            author: 'Channel 99',
            duration: '04:00',
            thumbnailUrl: '',
          ),
          ...feedVideos.skip(2),
        ];
        container.read(feedState.notifier).state = AsyncValue.data(
          updatedVideos,
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 460));
        expect(backend.watchPrefetchCalls, hasLength(2));
        expect(backend.watchPrefetchCalls.last.videoIds, ['vid_0', 'vid_99']);

        // 4. Transition to loading while timer is pending -> cancels timer, zero stale prefetch
        final updatedVideos2 = [
          feedVideos[0],
          const VideoItem(
            id: 'vid_100',
            title: 'Should Not Prefetch While Loading',
            author: 'Channel 100',
            duration: '04:00',
            thumbnailUrl: '',
          ),
          ...feedVideos.skip(2),
        ];
        container.read(feedState.notifier).state = AsyncValue.data(
          updatedVideos2,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        container.read(feedState.notifier).state = const AsyncValue.loading();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(backend.watchPrefetchCalls, hasLength(2));
      },
    );
  });

  group('Wave 4B Lever #1 — PlayerNotifier Auto-Next Preload After Frame 1', () {
    testWidgets('preloads the playlist successor first without advancing the queue', (tester) async {
      final backend = _TwoPlayerFakeBackend();
      final related = Completer<WatchNextResponse>();
      final client = _Wave4BFakeClient(
        watchNextHandler: (id) => id == 'vid_0'
            ? related.future
            : Future.value(WatchNextResponse(
                videoId: id,
                title: '',
                description: '',
                channelId: '',
                channelTitle: '',
              )),
      );
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(
            KtuberPlayerService(backend: backend),
          ),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist([feedVideos[0], feedVideos[4]]);
      related.complete(WatchNextResponse(
        videoId: 'vid_0',
        title: '',
        description: '',
        channelId: '',
        channelTitle: '',
        relatedVideos: [feedVideos[1], feedVideos[4], feedVideos[2]],
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(backend.watchPrefetchCalls, isEmpty);
      backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {
        'videoId': 'vid_0',
        'width': 1920,
        'height': 1080,
      });
      await tester.pump();

      expect(backend.watchPrefetchCalls.single.videoIds, ['vid_4', 'vid_1']);
      expect(backend.watchPrefetchCalls.single.precacheFirst, isTrue);
      expect(container.read(playbackQueueProvider).currentIndex, 0);
      notifier.handlePlaybackCompleted();
      await tester.pump();
      expect(container.read(playerProvider).currentVideo?.id, 'vid_4');
      expect(container.read(playbackQueueProvider).currentIndex, 1);
      await tester.pump(const Duration(milliseconds: 300));
    });

    test(
      'prefetches the first two distinct related videos after the first frame',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(
          watchNextByVideoId: {
            'vid_0': WatchNextResponse(
              videoId: 'vid_0',
              title: 'Feed Video 0',
              description: '',
              channelId: 'UC_0',
              channelTitle: 'Channel 0',
              relatedVideos: [
                feedVideos[0],
                feedVideos[1],
                feedVideos[1],
                feedVideos[2],
                feedVideos[3],
              ],
            ),
          },
        );
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);
        await notifier.playVideo(feedVideos[0]);
        await Future<void>.delayed(Duration.zero);

        expect(container.read(playerProvider).watchNextData, isNull);
        expect(container.read(playerProvider).isFirstFrameRendered, isFalse);
        expect(backend.watchPrefetchCalls, isEmpty);

        // Native 'playing' before 'firstFrame' -> STILL zero prefetch calls!
        backend.emit(KtuberPlayerBackend.mainSlot, 'state', {
          'status': 'playing',
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, isEmpty);

        // The first frame enables prefetch for the top two distinct candidates.
        backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {
          'videoId': 'vid_0',
          'width': 1920,
          'height': 1080,
        });
        await Future<void>.delayed(Duration.zero);

        expect(container.read(playerProvider).watchNextData, isNotNull);
        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(backend.watchPrefetchCalls.single.videoIds, ['vid_1', 'vid_2']);
        expect(backend.watchPrefetchCalls.single.precacheFirst, isTrue);

        // Subsequent progress ticks & pause/resume MUST NOT re-trigger prefetch!
        backend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
          'positionMs': 5000,
          'durationMs': 60000,
          'bufferedPositionMs': 20000,
        });
        await notifier.pause();
        await notifier.resume();
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, hasLength(1));
      },
    );

    test(
      'prefetches related videos when Watch Next arrives after the first frame',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final watchNextGate = Completer<WatchNextResponse>();
        final client = _Wave4BFakeClient(
          watchNextHandler: (_) => watchNextGate.future,
        );
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);
        await notifier.playVideo(feedVideos[0]);

        // Frame 1 arrives while /next is still in flight -> nothing to prefetch yet
        backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {
          'videoId': 'vid_0',
          'width': 1920,
          'height': 1080,
        });
        await Future<void>.delayed(Duration.zero);
        expect(container.read(playerProvider).isFirstFrameRendered, isTrue);
        expect(backend.watchPrefetchCalls, isEmpty);

        // /next returns with self video first, followed by vid_2 -> skips vid_0, prefetches vid_2!
        watchNextGate.complete(
          WatchNextResponse(
            videoId: 'vid_0',
            title: 'Feed Video 0',
            description: '',
            channelId: 'UC_0',
            channelTitle: 'Channel 0',
            relatedVideos: [feedVideos[0], feedVideos[2], feedVideos[3]],
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(backend.watchPrefetchCalls.single.videoIds, ['vid_2', 'vid_3']);
        expect(backend.watchPrefetchCalls.single.precacheFirst, isTrue);
      },
    );

    test(
      'offline playback does not trigger network watch prefetch',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(_Wave4BFakeClient()),
          ],
        );
        addTearDown(container.dispose);

        await container.read(playerProvider.notifier).playOfflineVideo(
          video: feedVideos[0],
          localPath: '/tmp/offline_demo.mp4',
        );
        backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {
          'videoId': 'vid_0',
          'width': 1280,
          'height': 720,
        });
        await Future<void>.delayed(Duration.zero);

        expect(backend.watchPrefetchCalls, isEmpty);
      },
    );

    test(
      'rapid video switch before Frame 1 does not prefetch stale related video of aborted video',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(
          watchNextByVideoId: {
            'vid_0': WatchNextResponse(
              videoId: 'vid_0',
              title: 'Feed Video 0',
              description: '',
              channelId: 'UC_0',
              channelTitle: 'Channel 0',
              relatedVideos: [feedVideos[1]],
            ),
            'vid_5': WatchNextResponse(
              videoId: 'vid_5',
              title: 'Feed Video 5',
              description: '',
              channelId: 'UC_5',
              channelTitle: 'Channel 5',
              relatedVideos: [feedVideos[6]],
            ),
          },
        );
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);
        await notifier.playVideo(feedVideos[0]);
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, isEmpty);

        // Switch rapidly to vid_5 BEFORE vid_0 renders Frame 1
        await notifier.playVideo(feedVideos[5]);
        await Future<void>.delayed(Duration.zero);

        // Delayed firstFrame from aborted vid_0 must be ignored
        backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {
          'videoId': 'vid_0',
          'width': 1920,
          'height': 1080,
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, isEmpty);

        // Real firstFrame for vid_5 prefetches ONLY vid_6
        backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {
          'videoId': 'vid_5',
          'width': 1920,
          'height': 1080,
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(backend.watchPrefetchCalls.single.videoIds, ['vid_6']);
      },
    );

    test(
      'retries auto-next prefetch once on playing when native rejects prefetchWatch during loading->firstFrame transition',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(
          watchNextByVideoId: {
            'vid_0': WatchNextResponse(
              videoId: 'vid_0',
              title: 'Feed Video 0',
              description: '',
              channelId: 'UC_0',
              channelTitle: 'Channel 0',
              relatedVideos: [feedVideos[1]],
            ),
          },
        );
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);
        await notifier.playVideo(feedVideos[0]);
        await Future<void>.delayed(Duration.zero);

        // Native main slot still reports loading when Frame 1 fires -> rejects with false
        backend.watchPrefetchReturnValue = false;
        backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {
          'videoId': 'vid_0',
          'width': 1920,
          'height': 1080,
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(service.lastWatchPrefetchAccepted, isFalse);

        // Native finishes transitioning to playing -> auto-next retries cleanly and succeeds!
        backend.watchPrefetchReturnValue = true;
        backend.emit(KtuberPlayerBackend.mainSlot, 'state', {
          'status': 'playing',
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, hasLength(2));
        expect(backend.watchPrefetchCalls.last.videoIds, ['vid_1']);
        expect(service.lastWatchPrefetchAccepted, isTrue);

        // Further progress updates do NOT re-trigger
        backend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
          'positionMs': 2000,
          'durationMs': 60000,
          'bufferedPositionMs': 15000,
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.watchPrefetchCalls, hasLength(2));
      },
    );
  });

  group('Wave 4B Lever #3 — Shorts 2-Player Instant Swipe Pool', () {
    test('pagination prepares standby at the end and can retry a failure', () async {
      final nextPage = Completer<PagedResult<ShortsItem>>();
      final backend = _TwoPlayerFakeBackend()..failNextPrepare = true;
      final client = _Wave4BFakeClient(
        shortsPageHandler: (token) async => switch (token) {
          null => PagedResult(items: [shortItems[0]], continuationToken: 'next'),
          'next' => nextPage.future,
          _ => PagedResult(items: [shortItems[3]]),
        },
      );
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(
            KtuberPlayerService(backend: backend),
          ),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(shortsProvider.notifier);
      await notifier.activateAndLoad(isActive: true);
      backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
        'videoId': 's_1',
        'textureId': 202,
      });
      await Future<void>.delayed(Duration.zero);
      expect(container.read(shortsProvider).isFirstFrameRendered, isTrue);
      expect(backend.preparedShorts, isEmpty);

      nextPage.complete(
        PagedResult(items: shortItems.sublist(1, 3), continuationToken: 'more'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(backend.preparedShorts, ['s_2']);
      expect(backend.preloadedShorts, [
        ['s_2', 's_3'],
      ]);

      await notifier.loadMore();
      expect(backend.preparedShorts, ['s_2', 's_2']);
      expect(backend.standbyVideoId, 's_2');
    });

    test(
      'ShortsNotifier prepares next Short only after Frame 1, swaps textureId & Frame 0 immediately on preDecodedHit, and falls back smoothly on miss',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(shorts: shortItems);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final shortsNotifier = container.read(shortsProvider.notifier);

        // 1. Initial load plays s_1 via activatePreparedShort (cold miss -> preDecodedHit: false)
        await shortsNotifier.activateAndLoad(isActive: true);
        await Future<void>.delayed(Duration.zero);

        expect(backend.activatedShorts, ['s_1']);
        expect(container.read(shortsProvider).shortsTextureId, 202);
        expect(container.read(shortsProvider).textureId, 202);
        expect(container.read(shortsProvider).isFirstFrameRendered, isFalse);
        // MUST NOT prepare or preload before Frame 1 of current Short!
        expect(backend.preparedShorts, isEmpty);
        expect(backend.preloadedShorts, isEmpty);

        // 2. Frame 1 of s_1 renders -> triggers prepareNextShort(s_2) + preloadShorts([s_2, s_3])!
        backend.emit(KtuberPlayerBackend.shortsSlot, 'state', {
          'status': 'playing',
        });
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);

        expect(container.read(shortsProvider).isFirstFrameRendered, isTrue);
        expect(backend.preparedShorts, ['s_2']);
        expect(backend.preloadedShorts, [
          ['s_2', 's_3'],
        ]);
        expect(service.preparedShortVideoId, 's_2');
        expect(service.preparedShortTextureId, 303);

        // 3. Swipe to index 1 (s_2): atomic swap preDecodedHit == true!
        shortsNotifier.setIndex(1);
        await Future<void>.delayed(Duration.zero);

        final s2State = container.read(shortsProvider);
        expect(backend.activatedShorts, ['s_1', 's_2']);
        expect(s2State.currentIndex, 1);
        expect(s2State.shortsTextureId, 303);
        expect(s2State.textureId, 303);
        expect(s2State.activeVideoId, 's_2');
        expect(s2State.isFirstFrameRendered, isTrue);
        expect(s2State.isPreDecodedHit, isTrue);
        expect(s2State.isPlaying, isTrue);
        expect(s2State.videoWidth, 1080);
        expect(s2State.videoHeight, 1920);
        // Immediately schedules next standby s_3 (on ping-pong texture 202!) + preload [s_3, s_4]!
        expect(backend.preparedShorts, ['s_2', 's_3']);
        expect(backend.preloadedShorts.last, ['s_3', 's_4']);

        // 4. Swipe to index 2 (s_3): ping-pong atomic swap back to texture 202!
        shortsNotifier.setIndex(2);
        await Future<void>.delayed(Duration.zero);

        final s3State = container.read(shortsProvider);
        expect(s3State.currentIndex, 2);
        expect(s3State.shortsTextureId, 202);
        expect(s3State.activeVideoId, 's_3');
        expect(s3State.isFirstFrameRendered, isTrue);
        expect(s3State.isPreDecodedHit, isTrue);
        expect(backend.preparedShorts, ['s_2', 's_3', 's_4']);
        expect(backend.preloadedShorts.last, ['s_4']);

        // 5. Fallback when preDecodedHit == false: swipe backward to index 0 (standby holds s_4, NOT s_1!)
        shortsNotifier.setIndex(0);
        await Future<void>.delayed(Duration.zero);

        final fallbackState = container.read(shortsProvider);
        expect(fallbackState.currentIndex, 0);
        expect(fallbackState.isFirstFrameRendered, isFalse);
        expect(fallbackState.isPreDecodedHit, isFalse);
        final preparedCountBeforeFallbackFrame = backend.preparedShorts.length;

        // Once fallback s_1 renders Frame 1 -> prepares s_2 again cleanly!
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);

        expect(container.read(shortsProvider).isFirstFrameRendered, isTrue);
        expect(
          backend.preparedShorts.length,
          preparedCountBeforeFallbackFrame + 1,
        );
        expect(backend.preparedShorts.last, 's_2');

        // 6. Swipe to last item (index 3, s_4): does not crash or prepare out-of-bounds
        shortsNotifier.setIndex(3);
        await Future<void>.delayed(Duration.zero);
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_4',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(container.read(shortsProvider).currentIndex, 3);
        expect(container.read(shortsProvider).isFirstFrameRendered, isTrue);
      },
    );

    test(
      'leaving Shorts (setActive(false)) or opening Watch (stopShorts) clears prepared standby state and recovers cleanly on return',
      () async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(shorts: shortItems);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final shortsNotifier = container.read(shortsProvider.notifier);
        await shortsNotifier.activateAndLoad(isActive: true);
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(service.preparedShortVideoId, 's_2');

        // A. Leave Shorts tab while Watch is idle -> clears standby tracking
        await shortsNotifier.setActive(false);
        expect(service.preparedShortVideoId, isNull);
        expect(service.isPreparedShortReady, isFalse);

        // Return to Shorts tab -> resumes s_1 and re-prepares s_2 cleanly
        final preparedBeforeReturn = backend.preparedShorts.length;
        await shortsNotifier.setActive(true);
        await Future<void>.delayed(Duration.zero);
        expect(backend.preparedShorts.length, greaterThan(preparedBeforeReturn));
        expect(backend.preparedShorts.last, 's_2');

        // B. Open Watch player -> stopShorts stops BOTH active & standby on native and clears state
        await container.read(playerProvider.notifier).playVideo(feedVideos[0]);
        await Future<void>.delayed(Duration.zero);

        expect(backend.stopCallsFor(KtuberPlayerBackend.shortsSlot), greaterThanOrEqualTo(1));
        expect(service.preparedShortVideoId, isNull);
        expect(backend.standbyVideoId, isNull);

        // Leave Shorts, stop Watch, return to Shorts -> cold-plays s_1 cleanly (miss) and re-prepares s_2 after Frame 1!
        await shortsNotifier.setActive(false);
        await container.read(playerProvider.notifier).stop();
        await shortsNotifier.setActive(true);
        await Future<void>.delayed(Duration.zero);

        expect(container.read(shortsProvider).isFirstFrameRendered, isFalse);
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': backend.activeShortsTextureId,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(container.read(shortsProvider).isFirstFrameRendered, isTrue);
        expect(service.preparedShortVideoId, 's_2');
      },
    );

    testWidgets(
      'ShortsScreen renders swapped Texture with zero fade delay (Duration.zero) on preDecodedHit swipe',
      (tester) async {
        final backend = _TwoPlayerFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(shorts: shortItems);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeTabIndexProvider.overrideWith((ref) => 1),
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
            ],
            child: const MaterialApp(home: ShortsScreen()),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Emit Frame 1 for s_1 -> prepares s_2 on standby texture 303
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await tester.pump();
        await tester.pump();

        final s1Layer = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('shorts_video_layer_s_1')),
        );
        expect(s1Layer.opacity, 1.0);
        expect(s1Layer.duration, const Duration(milliseconds: 100));
        expect(tester.widget<Texture>(find.byType(Texture)).textureId, 202);

        // Swipe vertically to Short 2 (s_2)
        await tester.fling(find.byType(PageView), const Offset(0, -500), 1500);
        await tester.pumpAndSettle();

        // Card s_2 immediately renders swapped Texture(303) at opacity 1.0 with Duration.zero!
        expect(find.byType(ShortsVideoCard), findsOneWidget);
        final s2Layer = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('shorts_video_layer_s_2')),
        );
        expect(s2Layer.opacity, 1.0);
        expect(s2Layer.duration, Duration.zero);
        expect(tester.widget<Texture>(find.byType(Texture)).textureId, 303);
      },
    );

    test(
      'swiping while standby is still STATE_BUFFERING swaps textureId without black-screen premature reveal or premature s_3 contention',
      () async {
        late _TwoPlayerFakeBackend backend;
        backend = _TwoPlayerFakeBackend(
          onActivateOverride: (videoId) async {
            if (videoId == 's_2') {
              // The standby texture swaps before the buffering player renders Frame 0.
              backend.activeShortsTextureId = 303;
              backend.standbyShortsTextureId = 202;
              backend.standbyVideoId = null;
              backend.emit(KtuberPlayerBackend.shortsSlot, 'state', {
                'status': 'loading',
              });
              await Future<void>.delayed(Duration.zero);
              return const PlayVideoResult(
                videoId: 's_2',
                textureId: 303,
                standbyBufferingHit: true,
                width: 0,
                height: 0,
              );
            }
            return PlayVideoResult(
              videoId: videoId,
              textureId: backend.activeShortsTextureId,
              preDecodedHit: false,
            );
          },
        );
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(shorts: shortItems);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final shortsNotifier = container.read(shortsProvider.notifier);
        await shortsNotifier.activateAndLoad(isActive: true);
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.preparedShorts, ['s_2']);

        // Swipe to s_2 BEFORE shorts_next firstFrame arrives (standby still buffering!)
        shortsNotifier.setIndex(1);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final bufferingState = container.read(shortsProvider);
        expect(bufferingState.shortsTextureId, 303);
        expect(bufferingState.isFirstFrameRendered, isFalse);
        expect(bufferingState.isPreDecodedHit, isFalse);
        expect(service.shortsState.status, PlaybackStatus.loading);
        // MUST NOT prepare s_3 while s_2 is still buffering!
        expect(backend.preparedShorts, ['s_2']);

        // Real Frame 0 decodes on swapped texture 303 -> reveals & prepares s_3!
        backend.emit(KtuberPlayerBackend.shortsSlot, 'state', {
          'status': 'playing',
        });
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_2',
          'textureId': 303,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);

        final readyState = container.read(shortsProvider);
        expect(readyState.isFirstFrameRendered, isTrue);
        expect(readyState.shortsTextureId, 303);
        expect(backend.preparedShorts, ['s_2', 's_3']);
      },
    );

    test(
      'pre-decoded standby renders immediately on setIndex (zero intermediate flash), defers s_3 until swap completes, and rolls back cleanly on eviction miss',
      () async {
        final activateGate = Completer<PlayVideoResult?>();
        final backend = _TwoPlayerFakeBackend(
          onActivateOverride: (videoId) {
            if (videoId == 's_2') return activateGate.future;
            return Future.value(
              PlayVideoResult(
                videoId: videoId,
                textureId: 202,
                preDecodedHit: false,
              ),
            );
          },
        );
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(shorts: shortItems);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final shortsNotifier = container.read(shortsProvider.notifier);
        await shortsNotifier.activateAndLoad(isActive: true);
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);

        // Standby s_2 finishes Frame 0 on texture 303
        backend.emit(KtuberPlayerBackend.shortsNextSlot, 'firstFrame', {
          'videoId': 's_2',
          'textureId': 303,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(service.isPreparedShortReady, isTrue);

        // Swipe to s_2 while activatePreparedShort is STILL in flight!
        shortsNotifier.setIndex(1);
        final immediateState = container.read(shortsProvider);
        expect(immediateState.shortsTextureId, 303);
        expect(immediateState.activeVideoId, 's_2');
        expect(immediateState.isFirstFrameRendered, isTrue);
        expect(immediateState.isPreDecodedHit, isTrue);
        expect(immediateState.videoWidth, 1080);
        expect(immediateState.videoHeight, 1920);
        // MUST NOT launch prepareNextShort('s_3') before activatePreparedShort('s_2') finishes!
        expect(backend.preparedShorts, ['s_2']);

        // Resolve activatePreparedShort as eviction miss (preDecodedHit: false) -> clean rollback!
        activateGate.complete(
          const PlayVideoResult(
            videoId: 's_2',
            textureId: 202,
            preDecodedHit: false,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final rolledBack = container.read(shortsProvider);
        expect(rolledBack.shortsTextureId, 202);
        expect(rolledBack.isFirstFrameRendered, isFalse);
        expect(rolledBack.isPreDecodedHit, isFalse);
        expect(rolledBack.videoWidth, 0);
        expect(rolledBack.videoHeight, 0);
        expect(backend.preparedShorts, ['s_2']);

        // Cold fallback renders Frame 1 on texture 202 -> reveals & prepares s_3!
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_2',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(container.read(shortsProvider).isFirstFrameRendered, isTrue);
        expect(container.read(shortsProvider).shortsTextureId, 202);
        expect(backend.preparedShorts, ['s_2', 's_3']);
      },
    );

    test(
      'firstFrame arriving before activatePreparedShort reply preserves isPreDecodedHit == true immediately (no 100ms fade regression)',
      () async {
        final activateGate = Completer<PlayVideoResult?>();
        final backend = _TwoPlayerFakeBackend(
          onActivateOverride: (videoId) {
            if (videoId == 's_2') return activateGate.future;
            return Future.value(
              PlayVideoResult(
                videoId: videoId,
                textureId: 202,
                preDecodedHit: false,
              ),
            );
          },
        );
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(shorts: shortItems);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final shortsNotifier = container.read(shortsProvider.notifier);
        await shortsNotifier.activateAndLoad(isActive: true);
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(service.preparedShortVideoId, 's_2');
        expect(service.preparedShortTextureId, 303);

        // Swipe to s_2 BEFORE shorts_next firstFrame arrived; Kotlin emits shorts firstFrame
        // with swapped texture 303 BEFORE MethodChannel reply returns!
        shortsNotifier.setIndex(1);
        await Future<void>.delayed(Duration.zero);

        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_2',
          'textureId': 303,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);

        // On the VERY firstFrame update, isPreDecodedHit is ALREADY true (Duration.zero)!
        final onFirstFrame = container.read(shortsProvider);
        expect(onFirstFrame.isFirstFrameRendered, isTrue);
        expect(onFirstFrame.isPreDecodedHit, isTrue);
        expect(onFirstFrame.shortsTextureId, 303);
        // Deferred until activatePreparedShort resolves
        expect(backend.preparedShorts, ['s_2']);

        activateGate.complete(
          const PlayVideoResult(
            videoId: 's_2',
            textureId: 303,
            preDecodedHit: true,
            width: 1080,
            height: 1920,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(backend.preparedShorts, ['s_2', 's_3']);
      },
    );

    test(
      'ShortsNotifier prepares next Short after unpausing via togglePlay and reloads cleanly if superseded while leaving Shorts tab',
      () async {
        final firstLoadGate = Completer<PlayVideoResult?>();
        var activateCount = 0;
        final backend = _TwoPlayerFakeBackend(
          onActivateOverride: (videoId) {
            activateCount++;
            if (activateCount == 1) return firstLoadGate.future;
            return Future.value(
              PlayVideoResult(
                videoId: videoId,
                textureId: 202,
                preDecodedHit: false,
              ),
            );
          },
        );
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave4BFakeClient(shorts: shortItems);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final shortsNotifier = container.read(shortsProvider.notifier);

        // 1. Enter Shorts -> leave tab while activatePreparedShort is in flight -> returns null (SUPERSEDED)
        final loadFuture = shortsNotifier.activateAndLoad(isActive: true);
        await Future<void>.delayed(Duration.zero);
        await shortsNotifier.setActive(false);
        firstLoadGate.complete(null);
        await loadFuture;
        await Future<void>.delayed(Duration.zero);

        // Returning to Shorts MUST call activatePreparedShort('s_1') again (NOT resumeShorts on empty player!)
        await shortsNotifier.setActive(true);
        await Future<void>.delayed(Duration.zero);
        expect(activateCount, 2);

        // 2. User pauses while s_1 is loading -> Frame 1 arrives while paused -> unpause via togglePlay()
        shortsNotifier.togglePlay();
        backend.emit(KtuberPlayerBackend.shortsSlot, 'firstFrame', {
          'videoId': 's_1',
          'textureId': 202,
          'width': 1080,
          'height': 1920,
        });
        await Future<void>.delayed(Duration.zero);
        expect(backend.preparedShorts, isEmpty);

        // Unpause -> MUST immediately prepare s_2 & preload [s_2, s_3]!
        shortsNotifier.togglePlay();
        await Future<void>.delayed(Duration.zero);
        expect(backend.preparedShorts, ['s_2']);
        expect(backend.preloadedShorts, [
          ['s_2', 's_3'],
        ]);
      },
    );
  });
}

class _WatchPrefetchCall {
  final List<String> videoIds;
  final bool precacheFirst;

  const _WatchPrefetchCall(this.videoIds, this.precacheFirst);
}

class _TwoPlayerFakeBackend implements KtuberPlayerBackend {
  final _events = StreamController<BackendPlayerEvent>.broadcast();

  final List<_WatchPrefetchCall> watchPrefetchCalls = [];
  final List<String> preparedShorts = [];
  final List<String> activatedShorts = [];
  final List<List<String>> preloadedShorts = [];
  final Map<String, int> _stopsBySlot = {};

  bool throwOnWatchPrefetch = false;
  bool watchPrefetchReturnValue = true;
  bool failNextPrepare = false;
  final Future<PlayVideoResult?> Function(String videoId)? onActivateOverride;

  int activeShortsTextureId = 202;
  int standbyShortsTextureId = 303;
  String? standbyVideoId;

  _TwoPlayerFakeBackend({this.onActivateOverride});

  int stopCallsFor(String slot) => _stopsBySlot[slot] ?? 0;

  void emit(String slot, String type, Map<String, dynamic> data) {
    if (!_events.isClosed) {
      _events.add(
        BackendPlayerEvent(
          slot: slot,
          type: type,
          data: {'slot': slot, 'type': type, ...data},
        ),
      );
    }
  }

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;

  @override
  Future<BackendInitResult> initialize(String slot) async => BackendInitResult(
    textureId:
        slot == KtuberPlayerBackend.shortsSlot ? activeShortsTextureId : 101,
    transport: 'http_engine_h3',
    hwAv1: true,
    hwVp9: true,
  );

  @override
  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async => true;

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    if (throwOnWatchPrefetch) {
      throw StateError('Simulated prefetch failure');
    }
    watchPrefetchCalls.add(
      _WatchPrefetchCall(List<String>.from(videoIds), precacheFirst),
    );
    return watchPrefetchReturnValue;
  }

  @override
  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async {
    preloadedShorts.add(List<String>.from(videoIds));
    return true;
  }

  @override
  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async {
    preparedShorts.add(videoId);
    if (failNextPrepare) {
      failNextPrepare = false;
      return null;
    }
    standbyVideoId = videoId;
    return PreparedShortResult(
      textureId: standbyShortsTextureId,
      videoId: videoId,
      alreadyReady: false,
    );
  }

  @override
  Future<PlayVideoResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
  }) async {
    activatedShorts.add(videoId);
    if (onActivateOverride != null) {
      return onActivateOverride!(videoId);
    }
    if (standbyVideoId == videoId) {
      // Atomic active <-> standby swap!
      final oldActiveTex = activeShortsTextureId;
      activeShortsTextureId = standbyShortsTextureId;
      standbyShortsTextureId = oldActiveTex;
      standbyVideoId = null;
      return PlayVideoResult(
        videoId: videoId,
        textureId: activeShortsTextureId,
        firstFrameRendered: true,
        preDecodedHit: true,
        durationMs: 30000,
        width: 1080,
        height: 1920,
        selectedQuality: '1080p',
        protocol: 'h3',
      );
    }
    return PlayVideoResult(
      videoId: videoId,
      textureId: activeShortsTextureId,
      preDecodedHit: false,
      durationMs: 30000,
    );
  }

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
  }) async => BackendPlayResult(videoId: videoId, durationMs: 60000);

  @override
  Future<bool> pause(String slot) async => true;

  @override
  Future<bool> resume(String slot) async => true;

  @override
  Future<bool> stop(String slot) async {
    _stopsBySlot[slot] = (_stopsBySlot[slot] ?? 0) + 1;
    if (slot == KtuberPlayerBackend.shortsSlot) {
      standbyVideoId = null;
    }
    return true;
  }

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
  Future<bool> disposeSlot(String slot) async {
    if (slot == KtuberPlayerBackend.shortsSlot) {
      standbyVideoId = null;
    }
    return true;
  }

  @override
  Future<void> dispose() async {
    if (!_events.isClosed) {
      await _events.close();
    }
  }
}

class _Wave4BFakeClient extends InnertubeClient {
  final List<ShortsItem> shorts;
  final Map<String, WatchNextResponse> watchNextByVideoId;
  final Future<WatchNextResponse> Function(String videoId)? watchNextHandler;
  final Future<PagedResult<ShortsItem>> Function(String? token)? shortsPageHandler;

  _Wave4BFakeClient({
    this.shorts = const [],
    this.watchNextByVideoId = const {},
    this.watchNextHandler,
    this.shortsPageHandler,
  });

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({String? continuation}) async {
    final handler = shortsPageHandler;
    return handler == null ? PagedResult(items: shorts) : handler(continuation);
  }

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async {
    if (watchNextHandler != null) {
      return watchNextHandler!(videoId);
    }
    final preset = watchNextByVideoId[videoId];
    if (preset != null) return preset;
    return WatchNextResponse(
      videoId: videoId,
      title: 'Title $videoId',
      description: '',
      channelId: 'UC_$videoId',
      channelTitle: 'Channel $videoId',
    );
  }

  @override
  void dispose() {}
}
