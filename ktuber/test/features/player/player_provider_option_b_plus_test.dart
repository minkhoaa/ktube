import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/quality_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/sleep_timer_sheet.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

void main() {
  const videoA = VideoItem(
    id: 'vid_A',
    title: 'Video A',
    author: 'Channel A',
    duration: '05:00',
    thumbnailUrl: 'https://thumb/a.jpg',
  );
  const videoB = VideoItem(
    id: 'vid_B',
    title: 'Video B',
    author: 'Channel B',
    duration: '06:00',
    thumbnailUrl: 'https://thumb/b.jpg',
  );

  group('Media3 retry and restoration', () {
    late _FakeMedia3Backend backend;
    late KtuberPlayerService service;
    late ProviderContainer container;
    late List<String> onlineRequests;

    setUp(() {
      backend = _FakeMedia3Backend();
      service = KtuberPlayerService(backend: backend);
      onlineRequests = [];
      final client = _ControllableInnertubeClient(
        watchNextHandler: (id) async {
          onlineRequests.add(id);
          return WatchNextResponse(
            videoId: id,
            title: id,
            description: '',
            channelId: '',
            channelTitle: '',
          );
        },
      );
      container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(container.dispose);
    });

    test(
      'manual retry forces a fresh online manifest at the last VOD position',
      () async {
        final player = container.read(playerProvider.notifier);
        await player.playVideo(videoA);
        expect(backend.lastForceRefresh, isFalse);
        await player.seek(const Duration(milliseconds: 24560));
        backend.emitEvent(
          const BackendPlayerEvent(
            slot: 'main',
            type: 'state',
            data: {'status': 'error', 'errorMessage': 'HTTP 410'},
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(container.read(playerProvider).status, PlaybackStatus.error);
        await player.retryCurrentVideo();
        expect(backend.lastForceRefresh, isTrue);
        expect(backend.lastStartPositionMs, 24560);
        expect(backend.lastLocalUri, isNull);
        expect(container.read(playerProvider).position.inMilliseconds, 24560);
      },
    );

    for (final warm in [false, true]) {
      test(
        'offline snapshot stays local on retry (already initialized $warm)',
        () async {
          backend.snapshot = const BackendActiveSnapshot(
            videoId: 'local',
            playGeneration: 15,
            status: 'paused',
            playbackRate: 1.5,
            isLooping: true,
            isOffline: true,
            localUri: 'content://media/videos/31',
            positionMs: 12000,
            durationMs: 60000,
          );
          if (warm) await service.initialize();
          final player = container.read(playerProvider.notifier);
          await Future<void>.delayed(Duration.zero);
          backend.emitEvent(
            const BackendPlayerEvent(
              slot: 'main',
              type: 'progress',
              data: {'videoId': 'local', 'playGeneration': 14, 'positionMs': 0},
            ),
          );
          await Future<void>.delayed(Duration.zero);
          final restored = container.read(playerProvider);
          expect(restored.isLooping, isTrue);
          expect(restored.playbackRate, 1.5);
          expect(restored.isOffline, isTrue);
          expect(restored.localUri, 'content://media/videos/31');
          await player.retryCurrentVideo();
          expect(backend.lastLocalUri, restored.localUri);
          expect(backend.lastStartPositionMs, 12000);
          expect(backend.lastForceRefresh, isFalse);
          expect(onlineRequests, isEmpty);
          await player.playVideo(videoB);
          backend.renderFrame(videoB.id);
          await Future<void>.delayed(Duration.zero);
          expect(container.read(playerProvider).isOffline, isFalse);
          expect(container.read(playerProvider).localUri, isNull);
          expect(onlineRequests, [videoB.id]);
        },
      );
    }

    test('notifier stop completion cannot clear the next video', () async {
      final player = container.read(playerProvider.notifier);
      await player.playVideo(videoA);
      backend.stopGate = Completer<bool>();
      final stopping = player.stop();
      await player.playVideo(videoB);
      backend.stopGate!.complete(true);
      await stopping;
      expect(container.read(playerProvider).currentVideo, videoB);
      expect(container.read(playerProvider).status, isNot(PlaybackStatus.idle));
    });
  });

  group('PlayerNotifier Option B+ critical-path & safety guarantees', () {
    test('playVideo does NOT block on fetchWatchNext and populates watchNext asynchronously', () async {
      final watchNextCompleter = Completer<WatchNextResponse>();
      final service = _ControllablePlayerService(renderFirstFrameOnPlay: true);
      final client = _ControllableInnertubeClient(
        watchNextHandler: (_) => watchNextCompleter.future,
      );

      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);

      // playVideo must return even while fetchWatchNext has NOT completed yet.
      await container.read(playerProvider.notifier).playVideo(videoA);

      expect(service.playedVideoIds, ['vid_A']);
      expect(service.pauseShortsCalls, greaterThanOrEqualTo(1));
      expect(container.read(playerProvider).currentVideo?.id, 'vid_A');
      expect(container.read(playerProvider).watchNextData, isNull);

      // Now complete background /next response -> watchNextData appears.
      watchNextCompleter.complete(
        const WatchNextResponse(
          videoId: 'vid_A',
          title: 'Video A Full',
          description: 'Desc A',
          channelId: 'UC_A',
          channelTitle: 'Channel A',
          relatedVideos: [videoB],
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(container.read(playerProvider).watchNextData?.videoId, 'vid_A');
      expect(
        container.read(playerProvider).watchNextData?.relatedVideos.single.id,
        'vid_B',
      );
    });

    test('_playGeneration guard prevents rapid tap A -> B race condition', () async {
      final playACompleter = Completer<void>();
      final watchNextACompleter = Completer<WatchNextResponse>();
      final watchNextBCompleter = Completer<WatchNextResponse>();

      final service = _ControllablePlayerService(
        renderFirstFrameOnPlay: true,
        playHandler: (video) async {
          if (video.id == 'vid_A') {
            await playACompleter.future;
          }
        },
      );
      final client = _ControllableInnertubeClient(
        watchNextHandler: (videoId) => videoId == 'vid_A'
            ? watchNextACompleter.future
            : watchNextBCompleter.future,
      );

      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(playerProvider.notifier);

      // User taps A, then rapidly taps B before A finishes.
      final futureA = notifier.playVideo(videoA);
      final futureB = notifier.playVideo(videoB);

      await futureB;

      // B resolves its watchNext first
      watchNextBCompleter.complete(
        const WatchNextResponse(
          videoId: 'vid_B',
          title: 'Video B Full',
          description: '',
          channelId: 'UC_B',
          channelTitle: 'Channel B',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Now stale A resolves both playVideoById and fetchWatchNext!
      playACompleter.complete();
      watchNextACompleter.complete(
        const WatchNextResponse(
          videoId: 'vid_A',
          title: 'Stale Video A',
          description: '',
          channelId: 'UC_A',
          channelTitle: 'Channel A',
        ),
      );
      await futureA;
      await Future<void>.delayed(Duration.zero);

      final state = container.read(playerProvider);
      expect(state.currentVideo?.id, 'vid_B');
      expect(state.watchNextData?.videoId, 'vid_B');
      // History should only record B, never stale A
      expect(
        container.read(historyProvider).items.map((e) => e.video.id),
        ['vid_B'],
      );
    });

    group('Caption selection order', () {
      const vi = CaptionTrack(languageCode: 'vi', name: 'Vi', url: 'vi');
      const en = CaptionTrack(languageCode: 'en', name: 'En', url: 'en');
      const viLines = [
        CaptionLine(start: Duration.zero, duration: Duration(seconds: 2), text: 'Xin chào'),
      ];
      const enLines = [
        CaptionLine(start: Duration.zero, duration: Duration(seconds: 2), text: 'Hello'),
      ];
      late ProviderContainer container;
      late PlayerNotifier notifier;
      late Completer<List<CaptionLine>> viFetch;

      setUp(() async {
        viFetch = Completer<List<CaptionLine>>();
        final service = _ControllablePlayerService();
        container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(
              _ControllableInnertubeClient(
                captionsHandler: (url) async => url == vi.url ? viFetch.future : enLines,
              ),
            ),
          ],
        );
        addTearDown(service.dispose);
        addTearDown(container.dispose);
        notifier = container.read(playerProvider.notifier);
        await notifier.playVideo(videoA);
      });

      test('Pending captions can be toggled off by tapping CC again', () async {
        final pending = notifier.selectCaptionTrack(vi);
        // The CC button chooses its next action from the provider synchronously.
        expect(container.read(playerProvider).selectedCaptionTrack, vi);
        await notifier.selectCaptionTrack(null);
        viFetch.complete(viLines);
        await pending;
        expect(container.read(playerProvider).selectedCaptionTrack, isNull);
        expect(container.read(playerProvider).captionLines, isEmpty);
      });

      test('Turning captions off cancels a pending language switch', () async {
        await notifier.selectCaptionTrack(en);
        final pending = notifier.selectCaptionTrack(vi);
        await notifier.selectCaptionTrack(null);
        viFetch.complete(viLines);
        await pending;
        expect(container.read(playerProvider).selectedCaptionTrack, isNull);
        expect(container.read(playerProvider).captionLines, isEmpty);
      });

      for (final staleError in [true, false]) {
        test('Late caption response cannot override another language (error=$staleError)', () async {
          final pending = notifier.selectCaptionTrack(vi);
          await notifier.selectCaptionTrack(en);
          if (staleError) {
            viFetch.completeError(StateError('stale response'));
          } else {
            viFetch.complete(viLines);
          }
          await pending;
          expect(container.read(playerProvider).selectedCaptionTrack, en);
          expect(container.read(playerProvider).captionLines, enLines);
        });
      }

      test('Latest failed language clears pending selection and stale text', () async {
        await notifier.selectCaptionTrack(en);
        final pending = notifier.selectCaptionTrack(vi);
        expect(container.read(playerProvider).captionLines, isEmpty);
        viFetch.completeError(StateError('unavailable'));
        await pending;
        expect(container.read(playerProvider).selectedCaptionTrack, isNull);
        expect(container.read(playerProvider).captionLines, isEmpty);
      });

      test('A new video never receives a late caption result', () async {
        final pending = notifier.selectCaptionTrack(vi);
        await notifier.playVideo(videoB);
        viFetch.complete(viLines);
        await pending;
        expect(container.read(playerProvider).selectedCaptionTrack, isNull);
        expect(container.read(playerProvider).captionLines, isEmpty);
      });
    });

    test('pause() and resume() preserve watchNextData, captionTracks, selectedCaptionTrack, and captionLines', () async {
      final service = _ControllablePlayerService();
      const track = CaptionTrack(
        languageCode: 'vi',
        name: 'Tiếng Việt',
        url: 'https://captions/vi.vtt',
      );
      const captionLines = [
        CaptionLine(
          start: Duration(seconds: 1),
          duration: Duration(seconds: 2),
          text: 'Xin chào',
        ),
      ];
      final client = _ControllableInnertubeClient(
        watchNextHandler: (videoId) async => WatchNextResponse(
          videoId: videoId,
          title: 'Title $videoId',
          description: 'Description',
          channelId: 'UC_1',
          channelTitle: 'Channel 1',
          relatedVideos: const [videoB],
        ),
        captionsHandler: (_) async => captionLines,
      );

      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(playerProvider.notifier);
      await notifier.playVideo(videoA);
      service.emitMain(
        service.state.copyWith(
          status: PlaybackStatus.playing,
          captionTracks: const [track],
          isFirstFrameRendered: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await notifier.selectCaptionTrack(track);

      // Verify metadata is loaded before pause
      expect(container.read(playerProvider).watchNextData?.videoId, 'vid_A');
      expect(container.read(playerProvider).captionTracks, hasLength(1));
      expect(container.read(playerProvider).selectedCaptionTrack, track);
      expect(container.read(playerProvider).captionLines, captionLines);

      // Pause and emit service paused state (which does NOT have watchNextData/captions)
      await notifier.pause();
      await Future<void>.delayed(Duration.zero);
      var state = container.read(playerProvider);
      expect(state.status, PlaybackStatus.paused);
      expect(state.watchNextData?.videoId, 'vid_A');
      expect(state.captionTracks, hasLength(1));
      expect(state.selectedCaptionTrack, track);
      expect(state.captionLines, captionLines);
      expect(state.isFirstFrameRendered, isTrue);

      // Resume and verify metadata is still intact
      await notifier.resume();
      await Future<void>.delayed(Duration.zero);
      state = container.read(playerProvider);
      expect(state.status, PlaybackStatus.playing);
      expect(state.watchNextData?.videoId, 'vid_A');
      expect(state.captionTracks, hasLength(1));
      expect(state.selectedCaptionTrack, track);
      expect(state.captionLines, captionLines);

      // Switching to video B clears old watchNextData, caption selection, and resets firstFrame
      await notifier.playVideo(videoB);
      state = container.read(playerProvider);
      expect(state.currentVideo?.id, 'vid_B');
      expect(state.selectedCaptionTrack, isNull);
      expect(state.captionLines, isEmpty);
      expect(state.isFirstFrameRendered, isFalse);
    });

    test('setQuality and setAudioTrack forward directly to KtuberPlayerService', () async {
      final service = _ControllablePlayerService();
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(_ControllableInnertubeClient()),
        ],
      );
      addTearDown(container.dispose);

      const viTrack = AudioTrack(
        id: 'vi.3',
        displayName: 'Vietnamese',
        languageCode: 'vi',
      );
      final notifier = container.read(playerProvider.notifier);

      await notifier.setQuality('720p');
      await notifier.setAudioTrack(viTrack);

      expect(service.selectedQualities, ['720p']);
      expect(service.selectedAudioTracks.single.id, 'vi.3');
      expect(container.read(playerProvider).selectedQuality, '720p');
      expect(container.read(playerProvider).selectedAudioTrack?.id, 'vi.3');
    });

    test('prefetchPointerDown forwards to service and deduplicates spam', () async {
      final service = _ControllablePlayerService();
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(_ControllableInnertubeClient()),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(playerProvider.notifier);

      VideoItem candidate(String id, {bool isShort = false}) => VideoItem(
        id: id,
        title: id,
        author: '',
        duration: '',
        thumbnailUrl: '',
        isShort: isShort,
      );
      await notifier.prefetchPointerDown(candidate(''));
      await notifier.prefetchPointerDown(candidate('vid_1'));
      await notifier.prefetchPointerDown(candidate('vid_1')); // duplicate within window
      await notifier.prefetchPointerDown(candidate('vid_2'));
      await notifier.prefetchPointerDown(candidate('short_1', isShort: true));

      expect(service.prefetchedCalls, [
        ('vid_1', false),
        ('vid_2', false),
        ('short_1', true),
      ]);

      // Once vid_A is active, prefetching vid_A is skipped
      await notifier.playVideo(videoA);
      await notifier.prefetchPointerDown(videoA);
      expect(
        service.prefetchedCalls.where((c) => c.$1 == 'vid_A'),
        isEmpty,
      );
    });
  });

  group('PlayerNotifier against REAL KtuberPlayerService (Track 3 integration)', () {
    const videoC = VideoItem(
      id: 'vid_C',
      title: 'Video C',
      author: 'Channel C',
      duration: '04:00',
      thumbnailUrl: 'https://thumb/c.jpg',
    );

    group('Watch option sheets on a live player', () {
      late _FakeMedia3Backend backend;
      late ProviderContainer scope;
      late PlayerNotifier player;
      final pauses = <String>[];

      Future<void> mount(WidgetTester tester) async {
        pauses.clear();
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        backend = _FakeMedia3Backend(
          onPlayVideo: (_, id) async => BackendPlayResult(
            videoId: id,
            durationMs: 60000,
            availableQualities: [id == videoA.id ? '720p' : '360p'],
            availableAudioTracks: [AudioTrack(id: id, displayName: 'Dub $id')],
            captionTracks: [
              CaptionTrack(languageCode: 'vi', name: 'CC $id', url: id),
            ],
          ),
          onPause: (slot) async {
            pauses.add(slot);
            return true;
          },
        );
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final client = _ControllableInnertubeClient(
          captionsHandler: (id) async => [
            CaptionLine(
              start: Duration.zero,
              duration: const Duration(seconds: 1),
              text: id,
            ),
          ],
          watchNextHandler: (id) async => WatchNextResponse(
            videoId: id,
            title: id,
            description: '',
            channelId: '',
            channelTitle: '',
            relatedVideos: id == videoA.id ? [videoB] : [],
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
            ],
            child: MaterialApp(
              home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
            ),
          ),
        );
        scope = ProviderScope.containerOf(
          tester.element(find.byType(VideoPlayerView)),
          listen: false,
        );
        player = scope.read(playerProvider.notifier);
        await player.playVideo(videoA);
        backend.emitEvent(
          const BackendPlayerEvent(
            slot: 'main',
            type: 'state',
            data: {'status': 'playing'},
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> open(WidgetTester tester, String option) async {
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        await tester.tap(find.text(option));
        await tester.pumpAndSettle();
      }

      for (final (label, before, after) in [
        ('Chất lượng', '720p', '360p'),
        ('Bản lồng tiếng / Âm thanh', 'Dub vid_A', 'Dub vid_B'),
        ('Phụ đề (CC)', 'CC vid_A', 'CC vid_B'),
      ]) {
        testWidgets(
          '$label cannot carry a held A selection across autoplay to B',
          (tester) async {
            await mount(tester);
            await open(tester, label);
            final pressed = await tester.startGesture(
              tester.getCenter(find.text(before)),
            );
            backend.emitEvent(
              const BackendPlayerEvent(
                slot: 'main',
                type: 'state',
                data: {'status': 'completed'},
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(seconds: 5));
            await tester.pump(const Duration(milliseconds: 20));
            expect(scope.read(playerProvider).currentVideo?.id, videoB.id);
            await pressed.up();
            await tester.pump();
            final state = scope.read(playerProvider);
            expect(
              [
                state.selectedQuality,
                state.selectedAudioTrack?.id,
                state.selectedCaptionTrack?.url,
              ],
              [null, videoB.id, null],
            );
            expect(find.text(before), findsNothing);
            expect(find.text(after), findsOneWidget);
            await tester.tap(find.text(after));
            await tester.pump();
            final selected = scope.read(playerProvider);
            if (label == 'Chất lượng') {
              expect(selected.selectedQuality, '360p');
            }
            if (label == 'Phụ đề (CC)') {
              expect(selected.selectedCaptionTrack?.url, videoB.id);
            }
          },
        );
      }

      testWidgets(
        'quality picker refreshes metadata without reopening or rebuilding on position',
        (tester) async {
          await mount(tester);
          await open(tester, 'Chất lượng');
          backend.emitEvent(
            const BackendPlayerEvent(
              slot: 'main',
              type: 'tracksChanged',
              data: {
                'availableQualities': ['1080p'],
                'selectedQuality': '1080p',
              },
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(find.text('720p'), findsNothing);
          expect(find.text('1080p'), findsOneWidget);
          final sheet = tester.widget<QualitySelectorSheet>(
            find.byType(QualitySelectorSheet),
          );
          expect(sheet.selectedQuality, '1080p');
          await player.seek(const Duration(seconds: 9));
          await tester.pump();
          expect(
            tester.widget<QualitySelectorSheet>(
              find.byType(QualitySelectorSheet),
            ),
            same(sheet),
          );
        },
      );

      testWidgets(
        'sleep timer reflects selection, cancellation, and actual expiry',
        (tester) async {
          await mount(tester);
          Future<void> showTimer() => open(tester, 'Hẹn giờ tắt nhạc');
          Duration? selected() => tester
              .widget<SleepTimerSheet>(find.byType(SleepTimerSheet))
              .currentTimerDuration;
          await showTimer();
          await tester.tap(find.text('10 phút'));
          await tester.pumpAndSettle();
          await tester.tap(find.byIcon(Icons.settings_outlined));
          await tester.pumpAndSettle();
          expect(find.text('Còn 10:00'), findsOneWidget);
          await tester.pump(const Duration(seconds: 28));
          expect(find.text('Còn 9:32'), findsOneWidget);
          await tester.tap(find.text('Hẹn giờ tắt nhạc'));
          await tester.pumpAndSettle();
          expect(selected(), const Duration(minutes: 10));
          await tester.tap(find.text('Tắt hẹn giờ'));
          await tester.pumpAndSettle();
          // The controls faded behind the countdown sheet.
          await tester.tapAt(const Offset(20, 100));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          await showTimer();
          expect(selected(), isNull);
          await tester.pump(const Duration(minutes: 11));
          expect(pauses.where((slot) => slot == 'main'), isEmpty);
          player.setSleepTimer(const Duration(minutes: 15));
          await tester.pump();
          expect(selected(), const Duration(minutes: 15));
          await tester.pump(const Duration(minutes: 15));
          await tester.pump();
          expect(selected(), isNull);
          expect(pauses.where((slot) => slot == 'main'), hasLength(1));
          await tester.tap(find.text('30 phút'));
          await tester.pumpAndSettle();
          await showTimer();
          expect(selected(), const Duration(minutes: 30));
          await player.stop();
          await tester.pump();
          expect(selected(), isNull);
        },
      );
    });

    group('Watch startup order', () {
      late List<String> calls;
      late KtuberPlayerService service;
      late ProviderContainer container;
      late PlayerNotifier notifier;
      late Completer<BackendPlayResult?> playGate;
      late _FakeMedia3Backend backend;

      void init() {
        calls = [];
        playGate = Completer<BackendPlayResult?>();
        backend = _FakeMedia3Backend(
          onPlayVideo: (_, id) {
            calls.add('play:$id');
            return playGate.future;
          },
        );
        service = KtuberPlayerService(backend: backend);
        final client = _ControllableInnertubeClient(
          watchNextHandler: (id) async {
            calls.add('next:$id');
            return WatchNextResponse(
              videoId: id,
              title: 'Details',
              description: '',
              channelId: '',
              channelTitle: '',
            );
          },
        );
        container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(service.dispose);
        addTearDown(container.dispose);
        notifier = container.read(playerProvider.notifier);
      }

      for (final warm in [false, true]) {
        testWidgets(
          'First frame releases WatchNext and history before the play reply '
          '(${warm ? "warm" : "cold"})',
          (tester) async {
            init();
            if (warm) {
              await service.initialize();
              await tester.pump();
            }
            final statuses = <PlaybackStatus>[];
            container.listen(playerProvider, (_, value) {
              if (value.currentVideo != null) statuses.add(value.status);
            });

            final started = notifier.playVideo(videoA);
            await tester.pump();
            expect(calls, ['play:vid_A']);
            expect(statuses, isNotEmpty);
            expect(statuses, everyElement(PlaybackStatus.loading));
            expect(container.read(historyProvider).items, isEmpty);
            backend.renderFrame(videoA.id);
            await tester.pump();
            expect(calls, ['play:vid_A', 'next:vid_A']);
            expect(container.read(historyProvider).items.single.video.id, videoA.id);
            final state = container.read(playerProvider);
            expect(state.watchNextData?.videoId, 'vid_A');
            expect(state.isFirstFrameRendered, isTrue);
            expect(state.textureId, 101);
            playGate.complete(const BackendPlayResult(videoId: 'vid_A'));
            await started;
            await tester.pump(const Duration(milliseconds: 300));
            expect(calls, hasLength(2));
          },
        );
      }

      testWidgets('300ms releases WatchNext and history without a first frame', (
        tester,
      ) async {
        init();
        final started = notifier.playVideo(videoA);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 299));
        expect(calls, ['play:vid_A']);
        expect(container.read(historyProvider).items, isEmpty);

        await tester.pump(const Duration(milliseconds: 1));
        expect(calls, ['play:vid_A', 'next:vid_A']);
        expect(container.read(playerProvider).isFirstFrameRendered, isFalse);
        expect(container.read(historyProvider).items.single.video.id, videoA.id);
        playGate.complete(const BackendPlayResult(videoId: 'vid_A'));
        await started;
        backend.renderFrame(videoA.id);
        await tester.pump();
        expect(calls, hasLength(2));
      });

      for (final latest in [videoA, videoB]) {
        test('Superseded A only dispatches /next for latest ${latest.id}', () async {
          init();
          final old = notifier.playVideo(videoA);
          final current = notifier.playVideo(latest);
          playGate.complete(BackendPlayResult(videoId: latest.id));
          await Future.wait([old, current]);
          backend.renderFrame(latest.id);
          await Future<void>.delayed(Duration.zero);
          expect(calls, ['play:${latest.id}', 'next:${latest.id}']);
          expect(container.read(playerProvider).watchNextData?.videoId, latest.id);
        });
      }

      testWidgets('Failed newest play and same-ID retry each get metadata', (tester) async {
        init();
        final started = notifier.playVideo(videoB);
        await tester.pump();
        playGate.completeError(StateError('Video failed'));
        await started;
        await tester.pump(const Duration(milliseconds: 300));
        final error = container.read(playerProvider);
        expect(error.status, PlaybackStatus.error);
        expect(error.watchNextData?.videoId, videoB.id);
        expect(container.read(historyProvider).items, isEmpty);

        playGate = Completer<BackendPlayResult?>();
        final retry = notifier.retryCurrentVideo();
        await tester.pump();
        expect(calls, ['play:vid_B', 'next:vid_B', 'play:vid_B']);
        expect(container.read(playerProvider).status, PlaybackStatus.loading);
        playGate.complete(BackendPlayResult(videoId: videoB.id));
        await retry;
        backend.renderFrame(videoB.id);
        await tester.pump();
        expect(calls, hasLength(4));
        expect(container.read(playerProvider).watchNextData?.videoId, videoB.id);
      });

      test('Stop before dispatch never requests metadata', () async {
        init();
        final started = notifier.playVideo(videoA);
        await notifier.stop();
        await started;
        await Future<void>.delayed(Duration.zero);
        expect(calls, isEmpty);
        expect(container.read(playerProvider).status, PlaybackStatus.idle);
      });
    });

    test(
      'switching from Video A (with captions/tracks/360p) to Video B (no captions/audio) NEVER leaks stale tracks or quality',
      () async {
        const capA = CaptionTrack(
          languageCode: 'vi',
          name: 'Tiếng Việt A',
          url: 'https://captions/a_vi.vtt',
        );
        const capC = CaptionTrack(
          languageCode: 'en',
          name: 'English C',
          url: 'https://captions/c_en.vtt',
        );
        const audioA = AudioTrack(
          id: 'vi.a',
          displayName: 'Vietnamese A',
          languageCode: 'vi',
        );

        final playBCompleter = Completer<BackendPlayResult?>();
        final backend = _FakeMedia3Backend(
          onPlayVideo: (slot, videoId) {
            if (videoId == 'vid_A') {
              return Future.value(
                const BackendPlayResult(
                  videoId: 'vid_A',
                  durationMs: 120000,
                  selectedQuality: '360p',
                  selectedAudioTrackId: 'vi.a',
                  availableQualities: ['Auto', '1080p', '360p'],
                  availableAudioTracks: [audioA],
                  captionTracks: [capA],
                ),
              );
            }
            if (videoId == 'vid_B') {
              return playBCompleter.future;
            }
            return Future.value(
              const BackendPlayResult(
                videoId: 'vid_C',
                durationMs: 60000,
                selectedQuality: '1080p',
                availableQualities: ['Auto', '1080p'],
                availableAudioTracks: [],
                captionTracks: [capC],
              ),
            );
          },
        );
        final realService = KtuberPlayerService(backend: backend);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(realService),
            innertubeClientProvider.overrideWithValue(
              _ControllableInnertubeClient(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);

        // 1. Play Video A (populates captions, audio tracks, 360p quality)
        await notifier.playVideo(videoA);
        await Future<void>.delayed(Duration.zero);
        var st = container.read(playerProvider);
        expect(st.selectedQuality, '360p');
        expect(st.captionTracks, [capA]);
        expect(st.availableAudioTracks, [audioA]);
        expect(st.selectedAudioTrack?.id, 'vi.a');

        // 2. Switch to Video B (in-flight loading): real KtuberPlayerService emits
        // loading while retaining Video A's captionTracks/tracks in _state!
        final playBFuture = notifier.playVideo(videoB);
        await Future<void>.delayed(Duration.zero);

        st = container.read(playerProvider);
        expect(st.currentVideo?.id, 'vid_B');
        expect(st.status, PlaybackStatus.loading);
        expect(st.selectedQuality, isNull);
        expect(st.captionTracks, isEmpty);
        expect(st.availableQualities, isEmpty);
        expect(st.availableAudioTracks, isEmpty);
        expect(st.selectedAudioTrack, isNull);

        // 3. Complete Video B with NO captions and NO audio tracks -> Video A's
        // metadata MUST NOT bleed into Video B!
        playBCompleter.complete(
          const BackendPlayResult(
            videoId: 'vid_B',
            durationMs: 90000,
            selectedQuality: 'Auto',
            availableQualities: ['Auto', '720p'],
            availableAudioTracks: [],
            captionTracks: [],
          ),
        );
        await playBFuture;
        await Future<void>.delayed(Duration.zero);

        st = container.read(playerProvider);
        expect(st.currentVideo?.id, 'vid_B');
        expect(st.selectedQuality, 'Auto');
        expect(st.availableQualities, ['Auto', '720p']);
        expect(st.captionTracks, isEmpty);
        expect(st.availableAudioTracks, isEmpty);
        expect(st.selectedAudioTrack, isNull);

        // 4. Switch to Video C (has its own caption track) -> properly updated
        await notifier.playVideo(videoC);
        await Future<void>.delayed(Duration.zero);
        st = container.read(playerProvider);
        expect(st.captionTracks, [capC]);
        expect(st.selectedQuality, '1080p');
      },
    );

    test(
      'delayed backend events after stop() NEVER revive an idle player, and pause/resume respect state & generation guards',
      () async {
        final backend = _FakeMedia3Backend(
          onPlayVideo: (slot, videoId) async => BackendPlayResult(
            videoId: videoId,
            durationMs: 100000,
            selectedQuality: '720p',
          ),
        );
        final realService = KtuberPlayerService(backend: backend);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(realService),
            innertubeClientProvider.overrideWithValue(
              _ControllableInnertubeClient(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);

        // pause()/resume() while idle are safe no-ops
        await notifier.pause();
        expect(container.read(playerProvider).status, PlaybackStatus.idle);
        await notifier.resume();
        expect(container.read(playerProvider).status, PlaybackStatus.idle);

        // Play Video A (remains loading until backend emits playing)
        await notifier.playVideo(videoA);
        expect(container.read(playerProvider).status, PlaybackStatus.loading);

        // resume() while still loading MUST NOT prematurely flip to playing
        await notifier.resume();
        expect(container.read(playerProvider).status, PlaybackStatus.loading);

        // Backend transitions to playing + firstFrame
        backend.emitEvent(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.mainSlot,
            type: 'state',
            data: {'status': 'playing'},
          ),
        );
        backend.emitEvent(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.mainSlot,
            type: 'firstFrame',
            data: {'videoId': 'vid_A', 'width': 1920, 'height': 1080},
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(container.read(playerProvider).status, PlaybackStatus.playing);
        expect(container.read(playerProvider).isFirstFrameRendered, isTrue);

        // Stop playback
        await notifier.stop();
        expect(container.read(playerProvider).status, PlaybackStatus.idle);
        expect(container.read(playerProvider).currentVideo, isNull);

        // Simulate delayed native progress / firstFrame / playing events after stop()
        backend.emitEvent(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.mainSlot,
            type: 'progress',
            data: {'positionMs': 5000, 'durationMs': 100000, 'bufferedPositionMs': 20000},
          ),
        );
        backend.emitEvent(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.mainSlot,
            type: 'state',
            data: {'status': 'playing'},
          ),
        );
        backend.emitEvent(
          const BackendPlayerEvent(
            slot: KtuberPlayerBackend.mainSlot,
            type: 'firstFrame',
            data: {'videoId': 'vid_A', 'width': 1920, 'height': 1080},
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final stopped = container.read(playerProvider);
        expect(stopped.status, PlaybackStatus.idle);
        expect(stopped.currentVideo, isNull);
        expect(stopped.isFirstFrameRendered, isFalse);
      },
    );

    test(
      'in-flight pause() superseded by playVideo(videoB) does NOT pause Video B, and 4K quality setting parses to 2160',
      () async {
        final pauseCompleter = Completer<bool>();
        final requestedHeights = <int?>[];
        final backend = _FakeMedia3Backend(
          onPause: (slot) => pauseCompleter.future,
          onPlayVideoWithArgs: (slot, videoId, preferredHeight) async {
            requestedHeights.add(preferredHeight);
            return BackendPlayResult(videoId: videoId, durationMs: 60000);
          },
        );
        final realService = KtuberPlayerService(backend: backend);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(realService),
            innertubeClientProvider.overrideWithValue(
              _ControllableInnertubeClient(),
            ),
          ],
        );
        addTearDown(container.dispose);

        container.read(settingsProvider.notifier).setDefaultWifiQuality('4K');
        final notifier = container.read(playerProvider.notifier);

        await notifier.playVideo(videoA);
        expect(requestedHeights.last, 2160);

        // Start pause() on A, then immediately switch to B before pause completes
        final pauseFuture = notifier.pause();
        await notifier.playVideo(videoB);
        pauseCompleter.complete(true);
        await pauseFuture;
        await Future<void>.delayed(Duration.zero);

        expect(container.read(playerProvider).currentVideo?.id, 'vid_B');
        expect(container.read(playerProvider).status, PlaybackStatus.loading);
      },
    );

    test(
      'playOfflineVideo passes localUri to backend (handling plain paths, spaces/#, file://, content://) without hitting network, and rejects blank paths',
      () async {
        final recordedLocalUris = <String?>[];
        var watchNextCalls = 0;
        final backend = _FakeMedia3Backend(
          onPlayVideoFull: (slot, videoId, preferredHeight, localUri) async {
            recordedLocalUris.add(localUri);
            return BackendPlayResult(
              videoId: videoId,
              durationMs: 0,
              selectedQuality: localUri != null ? 'Offline' : 'Auto',
              availableQualities: localUri != null ? const ['Offline'] : const ['Auto'],
              clientUsed: localUri != null ? 'LOCAL_FILE' : 'ANDROID_20_10_38',
              protocol: localUri != null ? 'file' : 'h3',
            );
          },
        );
        final realService = KtuberPlayerService(backend: backend);
        final client = _ControllableInnertubeClient(
          watchNextHandler: (videoId) async {
            watchNextCalls++;
            return WatchNextResponse(
              videoId: videoId,
              title: 'Net',
              description: '',
              channelId: 'UC',
              channelTitle: 'Ch',
            );
          },
        );
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(realService),
            innertubeClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);

        // 1. Plain localPath with spaces & '#' is encoded as a valid file:// URI
        await notifier.playOfflineVideo(
          video: videoA,
          localPath: '/data/user/0/com.ktuber/files/my video #1.mp4',
        );
        expect(
          recordedLocalUris.last,
          'file:///data/user/0/com.ktuber/files/my%20video%20%231.mp4',
        );
        expect(container.read(playerProvider).selectedQuality, 'Offline');
        expect(watchNextCalls, 0);

        // 2. Explicit file:// localUri passes through unchanged
        await notifier.playOfflineVideo(
          video: videoB,
          localUri: 'file:///storage/emulated/0/Download/clip.mp4',
        );
        expect(
          recordedLocalUris.last,
          'file:///storage/emulated/0/Download/clip.mp4',
        );
        expect(container.read(playerProvider).currentVideo?.id, 'vid_B');
        expect(container.read(playerProvider).selectedQuality, 'Offline');
        expect(watchNextCalls, 0);

        // 2b. Single-slash RFC 8089 file:/... URI passes through without Uri.file mangling
        await notifier.playOfflineVideo(
          video: videoB,
          localUri: 'file:/storage/emulated/0/Download/my clip.mp4',
        );
        expect(
          recordedLocalUris.last,
          'file:/storage/emulated/0/Download/my clip.mp4',
        );
        expect(watchNextCalls, 0);

        // 3. playVideo(video, localUri: 'content://...') routes offline without watchNext
        await notifier.playVideo(
          videoA,
          localUri: 'content://media/external/video/media/42',
        );
        expect(
          recordedLocalUris.last,
          'content://media/external/video/media/42',
        );
        expect(watchNextCalls, 0);

        // 4. Empty localPath fails cleanly with PlaybackStatus.error and zero backend calls
        final countBeforeEmpty = recordedLocalUris.length;
        await notifier.playOfflineVideo(video: videoA, localPath: '   ');
        expect(recordedLocalUris.length, countBeforeEmpty);
        expect(container.read(playerProvider).status, PlaybackStatus.error);
        expect(watchNextCalls, 0);

        // 5. Remote https:// URL or authority-less content:// passed to playOfflineVideo
        //    is rejected cleanly with PlaybackStatus.error and ZERO backend calls!
        await notifier.playOfflineVideo(
          video: videoA,
          localUri: 'https://example.com/remote.mp4',
        );
        expect(recordedLocalUris.length, countBeforeEmpty);
        expect(container.read(playerProvider).status, PlaybackStatus.error);

        await notifier.playOfflineVideo(
          video: videoA,
          localUri: 'content://',
        );
        expect(recordedLocalUris.length, countBeforeEmpty);
        expect(container.read(playerProvider).status, PlaybackStatus.error);
        expect(watchNextCalls, 0);
      },
    );
  });
}

class _FakeMedia3Backend implements KtuberPlayerBackend {
  final Future<BackendPlayResult?> Function(String slot, String videoId)?
      onPlayVideo;
  final Future<BackendPlayResult?> Function(
    String slot,
    String videoId,
    int? preferredHeight,
  )? onPlayVideoWithArgs;
  final Future<BackendPlayResult?> Function(
    String slot,
    String videoId,
    int? preferredHeight,
    String? localUri,
  )? onPlayVideoFull;
  final Future<bool> Function(String slot)? onPause;

  final _events = StreamController<BackendPlayerEvent>.broadcast();
  BackendActiveSnapshot? snapshot;
  Completer<bool>? stopGate;
  bool? lastForceRefresh;
  int? lastStartPositionMs;
  String? lastLocalUri;

  _FakeMedia3Backend({
    this.onPlayVideo,
    this.onPlayVideoWithArgs,
    this.onPlayVideoFull,
    this.onPause,
  });

  void emitEvent(BackendPlayerEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void renderFrame(String videoId) => emitEvent(
    BackendPlayerEvent(slot: 'main', type: 'firstFrame', data: {'videoId': videoId}),
  );

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;

  @override
  Future<BackendInitResult> initialize(String slot) async =>
      BackendInitResult(
        textureId: slot == 'shorts' ? 202 : 101,
        activeSnapshot: slot == 'main' ? snapshot : null,
      );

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
  }) async => PreparedShortResult(textureId: 303, videoId: videoId);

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
    lastForceRefresh = forceRefresh;
    lastStartPositionMs = startPositionMs;
    lastLocalUri = localUri;
    if (onPlayVideoFull != null) {
      return onPlayVideoFull!(slot, videoId, preferredQualityHeight, localUri);
    }
    if (onPlayVideoWithArgs != null) {
      return onPlayVideoWithArgs!(slot, videoId, preferredQualityHeight);
    }
    if (onPlayVideo != null) {
      return onPlayVideo!(slot, videoId);
    }
    return BackendPlayResult(videoId: videoId, durationMs: 60000);
  }

  @override
  Future<bool> pause(String slot) async {
    if (onPause != null) return onPause!(slot);
    return true;
  }

  @override
  Future<bool> resume(String slot) async => true;

  @override
  Future<bool> stop(String slot) async => stopGate?.future ?? true;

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

class _ControllablePlayerService extends KtuberPlayerService {
  final Future<void> Function(VideoItem video)? playHandler;
  final bool renderFirstFrameOnPlay;
  final _mainController = StreamController<KtuberPlayerState>.broadcast();
  KtuberPlayerState _mainState = const KtuberPlayerState(
    status: PlaybackStatus.idle,
    textureId: 101,
  );

  final playedVideoIds = <String>[];
  final prefetchedCalls = <(String, bool)>[];
  final selectedQualities = <String>[];
  final selectedAudioTracks = <AudioTrack>[];
  int pauseShortsCalls = 0;

  _ControllablePlayerService({
    this.playHandler,
    this.renderFirstFrameOnPlay = false,
  });

  @override
  int? get textureId => _mainState.textureId;

  @override
  KtuberPlayerState get state => _mainState;

  @override
  Stream<KtuberPlayerState> get stateStream => _mainController.stream;

  void emitMain(KtuberPlayerState next) {
    _mainState = next;
    _mainController.add(next);
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<void> pauseShorts() async {
    pauseShortsCalls++;
  }

  @override
  Future<void> prefetchPointerDown(String videoId, {String role = 'watch', bool preferVietnameseAudio = true, int? preferredQualityHeight}) async {
    prefetchedCalls.add((videoId, role == 'shorts'));
  }

  @override
  Future<void> playVideoById(
    VideoItem video, {
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    bool forceRefresh = false,
    int startPositionMs = 0,
    String? localUri,
    bool isAudioOnly = false,
    String? role,
  }) async {
    playedVideoIds.add(video.id);
    emitMain(
      _mainState.copyWith(
        status: PlaybackStatus.loading,
        currentVideo: video,
        isFirstFrameRendered: false,
      ),
    );
    if (playHandler != null) {
      await playHandler!(video);
    }
    emitMain(
      _mainState.copyWith(
        status: PlaybackStatus.playing,
        currentVideo: video,
        isFirstFrameRendered: renderFirstFrameOnPlay,
      ),
    );
  }

  @override
  Future<void> pause() async {
    // Deliberately emit a state with NO watchNextData / captions like real engine
    emitMain(
      KtuberPlayerState(
        status: PlaybackStatus.paused,
        currentVideo: _mainState.currentVideo,
        textureId: _mainState.textureId,
      ),
    );
  }

  @override
  Future<void> resume() async {
    emitMain(
      KtuberPlayerState(
        status: PlaybackStatus.playing,
        currentVideo: _mainState.currentVideo,
        textureId: _mainState.textureId,
      ),
    );
  }

  @override
  Future<bool> setQuality(String qualityLabel) async {
    selectedQualities.add(qualityLabel);
    return true;
  }

  @override
  Future<bool> setAudioTrack(AudioTrack track) async {
    selectedAudioTracks.add(track);
    return true;
  }

  @override
  Future<void> dispose() async {
    await _mainController.close();
  }
}

class _ControllableInnertubeClient extends InnertubeClient {
  final Future<WatchNextResponse> Function(String videoId)? watchNextHandler;
  final Future<List<CaptionLine>> Function(String url)? captionsHandler;

  _ControllableInnertubeClient({
    this.watchNextHandler,
    this.captionsHandler,
  });

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async {
    if (watchNextHandler != null) {
      return watchNextHandler!(videoId);
    }
    return WatchNextResponse(
      videoId: videoId,
      title: 'Title $videoId',
      description: '',
      channelId: 'UC_$videoId',
      channelTitle: 'Channel $videoId',
    );
  }

  @override
  Future<List<CaptionLine>> fetchCaptionLines(String url) async {
    if (captionsHandler != null) {
      return captionsHandler!(url);
    }
    return const [];
  }

  @override
  void dispose() {}
}
