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
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/presentation/watch_navigation.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/quality_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/sleep_timer_sheet.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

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

  group('Native caption metadata', () {
    const en = CaptionTrack(
      languageCode: 'en',
      name: 'English',
      url: 'https://cc/old?lang=en',
    );
    const lines = [
      CaptionLine(
        start: Duration.zero,
        duration: Duration(seconds: 2),
        text: 'cue',
      ),
    ];
    late _FakeMedia3Backend backend;
    late ProviderContainer scope;
    late List<String> requests;
    late Completer<List<CaptionLine>> pending;
    PlayerNotifier player() => scope.read(playerProvider.notifier);
    KtuberPlayerState current() => scope.read(playerProvider);
    Future<void> event(
      String type,
      int attempt,
      Map<String, dynamic> data,
    ) async {
      backend.emitEvent(
        BackendPlayerEvent(
          slot: 'main',
          type: type,
          data: {'sourceAttemptId': attempt, ...data},
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }

    setUp(() {
      requests = [];
      pending = Completer<List<CaptionLine>>();
      backend = _FakeMedia3Backend(
        onPlayVideo: (_, id) async => BackendPlayResult(
          videoId: id,
          sourceAttemptId: 1,
          captionTracks: const [en],
          storyboardSpec: 'sheet1',
        ),
      );
      final service = KtuberPlayerService(backend: backend);
      scope = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(
            _ControllableInnertubeClient(
              captionsHandler: (url) async {
                requests.add(url);
                if (url.contains('pending')) return pending.future;
                return lines;
              },
            ),
          ),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(scope.dispose);
    });

    test('reattach loads preferred snapshot captions without a play', () async {
      backend.snapshot = const BackendActiveSnapshot(
        videoId: 'restored',
        status: 'playing',
        playGeneration: 4,
        captionTracks: [
          CaptionTrack(languageCode: 'ja', name: 'Japanese', url: 'ja'),
          en,
        ],
      );
      await scope.read(settingsProvider.notifier).ready;
      scope
          .read(settingsProvider.notifier)
          .setCaptions(true, languageCode: 'en');
      player();
      await Future<void>.delayed(Duration.zero);
      expect(current().captionTracks, hasLength(2));
      expect(current().selectedCaptionTrack, en);
      expect(current().captionLines, lines);
      expect(requests, [en.url]);
    });

    test(
      'timeline revokes old metadata; sparse events retain, explicit removals clear',
      () async {
        await player().playVideo(videoA);
        await player().selectCaptionTrack(en);
        await player().selectSecondaryCaption(
          en.translatedTo('vi', 'Tiếng Việt'),
        );
        await event('state', 1, {'status': 'loading'});
        await event('captionsChanged', 1, {});
        expect(current().captionLines, lines);
        expect(current().secondaryCaptionLines, lines);
        expect(current().storyboardSpec, 'sheet1');
        await event('timeline', 2, {});
        expect(current().captionTracks, isEmpty);
        expect(current().storyboardSpec, isNull);
        await event('captionsChanged', 2, {'captionTracks': []});
        expect(current().selectedCaptionTrack, isNull);
        expect(current().secondaryCaptionTrack, isNull);
        expect(current().captionLines, isEmpty);
        expect(current().secondaryCaptionLines, isEmpty);
        await event('captionsChanged', 1, {
          'captionTracks': [en.toJson()],
          'storyboardSpec': 'stale',
        });
        expect(current().captionTracks, isEmpty);
        expect(current().storyboardSpec, isNull);
        await event('captionsChanged', 2, {
          'captionTracks': [en.toJson()],
          'storyboardSpec': 'sheet2',
        });
        expect(current().captionLines, lines);
        expect(current().storyboardSpec, 'sheet2');
        await event('captionsChanged', 2, {
          'captionTracks': [],
          'storyboardSpec': null,
        });
        expect(current().selectedCaptionTrack, isNull);
        expect(current().captionLines, isEmpty);
        expect(current().storyboardSpec, isNull);
      },
    );

    for (final primary in [false, true]) {
      test(
        'rotated source renews translated track (primary: $primary)',
        () async {
          await player().playVideo(videoA);
          final vi = en.translatedTo('vi', 'Tiếng Việt');
          await player().selectCaptionTrack(primary ? vi : en);
          await player().selectSecondaryCaption(primary ? en : vi);
          requests.clear();
          await event('timeline', 2, {});
          await event('state', 2, {'status': 'loading'});
          await event('captionsChanged', 2, {
            'captionTracks': [
              {...en.toJson(), 'baseUrl': 'https://cc/new?lang=en'},
            ],
          });
          expect(
            requests,
            unorderedEquals([
              'https://cc/new?lang=en',
              'https://cc/new?lang=en&tlang=vi',
            ]),
          );
          expect(current().selectedCaptionTrack?.isTranslated, primary);
          expect(current().secondaryCaptionTrack?.isTranslated, !primary);
          expect(current().captionLines, lines);
          expect(current().secondaryCaptionLines, lines);
        },
      );
    }

    test(
      'only missing recovery metadata may be filled from an attempt-matched snapshot',
      () async {
        await player().playVideo(videoA);
        await player().selectCaptionTrack(en);
        for (final attempt in [2, 3]) {
          final gate = backend.recovery = Completer<BackendActiveSnapshot?>();
          await event('timeline', attempt, {});
          expect(current().storyboardSpec, isNull);
          if (attempt == 3) {
            await event('captionsChanged', attempt, {
              'captionTracks': [],
              'storyboardSpec': null,
            });
          }
          gate.complete(
            BackendActiveSnapshot(
              videoId: videoA.id,
              sourceAttemptId: attempt,
              captionTracks: const [en],
              storyboardSpec: 'sheet$attempt',
            ),
          );
          await Future<void>.delayed(Duration.zero);
          expect(current().storyboardSpec, attempt == 2 ? 'sheet2' : isNull);
          expect(current().captionLines, attempt == 2 ? lines : isEmpty);
        }
      },
    );

    test('a stale download cannot publish cues after removal', () async {
      await player().playVideo(videoA);
      await event('captionsChanged', 1, {
        'captionTracks': [
          {...en.toJson(), 'baseUrl': 'https://cc/pending'},
        ],
      });
      final download = player().selectCaptionTrack(
        current().captionTracks.single,
      );
      await event('timeline', 2, {});
      await event('captionsChanged', 2, {'captionTracks': []});
      pending.complete(lines);
      await download;
      expect(current().selectedCaptionTrack, isNull);
      expect(current().captionLines, isEmpty);
    });
  });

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

    test('speed rejection preserves confirmed rate and reports feedback', () async {
      final player = container.read(playerProvider.notifier);
      await player.playVideo(videoA);
      await player.setSpeed(1.5);
      expect(container.read(playerProvider).playbackRate, 1.5);
      backend.acceptSpeed = false;
      await player.setSpeed(2);
      expect(container.read(playerProvider).playbackRate, 1.5);
      expect(container.read(playerFeedbackProvider)?.message, 'Không thể đổi tốc độ phát.');
    });

    test('Repeat-One clears an end-of-video timer with feedback', () async {
      final player = container.read(playerProvider.notifier);
      await player.playVideo(videoA);
      player.sleepAtEndOfVideo();
      await player.toggleLoop(true);
      expect(container.read(sleepTimerProvider), isNull);
      expect(container.read(playerFeedbackProvider)?.message, contains('Đã tắt hẹn giờ'));
    });

    test('failed seek retains confirmed history and explicit retry target', () async {
      final player = container.read(playerProvider.notifier);
      final history = container.read(historyProvider.notifier);
      await history.ready;
      await player.playVideo(videoA, startPositionMs: 0);
      backend.emitEvent(BackendPlayerEvent(
        slot: 'main',
        type: 'state',
        data: {'videoId': videoA.id, 'status': 'playing'},
      ));
      backend.renderFrame(videoA.id);
      backend.emitEvent(BackendPlayerEvent(
        slot: 'main',
        type: 'progress',
        data: {
          'videoId': videoA.id,
          'positionMs': 10000,
          'confirmedPositionMs': 10000,
          'durationMs': 60000,
        },
      ));
      await Future<void>.delayed(Duration.zero);
      expect(history.getResumePosition(videoA.id), const Duration(seconds: 10));

      await player.seek(const Duration(seconds: 42));
      backend.emitEvent(BackendPlayerEvent(
        slot: 'main',
        type: 'progress',
        data: {
          'videoId': videoA.id,
          'positionMs': 42000,
          'confirmedPositionMs': null,
          'durationMs': 60000,
        },
      ));
      await Future<void>.delayed(Duration.zero);
      expect(history.getResumePosition(videoA.id), const Duration(seconds: 10));
      backend.emitEvent(BackendPlayerEvent(
        slot: 'main',
        type: 'state',
        data: {'videoId': videoA.id, 'status': 'error', 'errorMessage': 'HTTP 403'},
      ));
      await Future<void>.delayed(Duration.zero);
      await player.retryCurrentVideo();
      expect(backend.lastStartPositionMs, 42000);
      expect(history.getResumePosition(videoA.id), const Duration(seconds: 10));
    });

    test('watch history stores a coherent confirmed position and duration', () async {
      final player = container.read(playerProvider.notifier);
      final history = container.read(historyProvider.notifier);
      await history.ready;
      await player.playVideo(videoA, startPositionMs: 0);
      backend.emitEvent(BackendPlayerEvent(
        slot: 'main',
        type: 'state',
        data: {'videoId': videoA.id, 'status': 'playing'},
      ));
      backend.renderFrame(videoA.id);
      void progress(int position, int duration, {bool confirmed = true}) {
        backend.emitEvent(BackendPlayerEvent(
          slot: 'main',
          type: 'progress',
          data: {
            'videoId': videoA.id,
            'positionMs': position,
            'confirmedPositionMs': confirmed ? position : null,
            'durationMs': duration,
          },
        ));
      }
      progress(15000, 212000);
      progress(30000, 60000);
      await Future<void>.delayed(Duration.zero);
      currentHistory() => history.state.items.singleWhere(
        (item) => item.video.id == videoA.id,
      );
      expect(currentHistory().positionMs, 30000);
      expect(currentHistory().durationMs, 60000);
      expect(currentHistory().watchProgress, .5);
      progress(30000, 120000);
      await Future<void>.delayed(Duration.zero);
      expect(currentHistory().positionMs, 30000);
      expect(currentHistory().durationMs, 120000);
      progress(45000, 212000, confirmed: false);
      await Future<void>.delayed(Duration.zero);
      await player.stop();
      expect(currentHistory().positionMs, 30000);
      expect(currentHistory().durationMs, 120000);
    });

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

    test('W2.8: a rejected stop leaves playback and the queue active', () async {
      final player = container.read(playerProvider.notifier);
      await player.playPlaylist([videoA, videoB]);
      backend.emitEvent(
        BackendPlayerEvent(
          slot: 'main',
          type: 'state',
          data: {'videoId': videoA.id, 'status': 'playing'},
        ),
      );
      await Future<void>.delayed(Duration.zero);

      backend.stopGate = Completer<bool>()..complete(false);
      await player.stop();
      backend.emitEvent(
        BackendPlayerEvent(
          slot: 'main',
          type: 'progress',
          data: {'videoId': videoA.id, 'positionMs': 2000},
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final current = container.read(playerProvider);
      expect(current.currentVideo, videoA);
      expect(current.status, PlaybackStatus.playing);
      expect(current.position, const Duration(seconds: 2));
      await player.skipNext();
      expect(container.read(playerProvider).currentVideo, videoB);
    });

    test('W2.1/F2: provisional live hint never writes VOD progress until LIVE_ARCHIVED', () async {
      final player = container.read(playerProvider.notifier);
      final history = container.read(historyProvider.notifier);
      await history.ready;
      await player.playLinkedVideo('live_x', Duration.zero, liveHint: true);
      await Future<void>.delayed(const Duration(milliseconds: 360));
      expect(container.read(playerProvider).showsLiveBadge, isTrue);
      expect(container.read(playerProvider).resolvedLifecycle, 'UNKNOWN');

      backend.emitEvent(
        const BackendPlayerEvent(
          slot: 'main',
          type: 'state',
          data: {'videoId': 'live_x', 'status': 'playing'},
        ),
      );
      backend.emitEvent(
        const BackendPlayerEvent(
          slot: 'main',
          type: 'firstFrame',
          data: {'videoId': 'live_x', 'width': 1280, 'height': 720},
        ),
      );
      backend.emitEvent(
        const BackendPlayerEvent(
          slot: 'main',
          type: 'progress',
          data: {
            'videoId': 'live_x',
            'positionMs': 45000,
            'durationMs': 120000,
            'requestedRole': 'LIVE',
            'resolvedLifecycle': 'LIVE_ACTIVE',
            'isLive': true,
            'isSeekable': true,
            'durationKnown': true,
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await player.seek(const Duration(seconds: 60));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(playerProvider).status, PlaybackStatus.playing);
      expect(container.read(playerProvider).position, const Duration(minutes: 1));
      expect(
        history.state.items.firstWhere((i) => i.video.id == 'live_x').positionMs,
        0,
      );

      backend.emitEvent(
        const BackendPlayerEvent(
          slot: 'main',
          type: 'progress',
          data: {
            'videoId': 'live_x',
            'positionMs': 60000,
            'durationMs': 120000,
            'requestedRole': 'WATCH',
            'resolvedLifecycle': 'LIVE_ARCHIVED',
            'isLive': false,
            'isSeekable': true,
            'durationKnown': true,
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(playerProvider).showsLiveBadge, isFalse);
      await player.seek(const Duration(seconds: 90));
      backend.emitEvent(const BackendPlayerEvent(
        slot: 'main',
        type: 'progress',
        data: {
          'videoId': 'live_x',
          'positionMs': 90500,
          'confirmedPositionMs': 90500,
          'confirmedSeekTargetMs': 90000,
          'durationMs': 120000,
        },
      ));
      await Future<void>.delayed(Duration.zero);
      expect(
        history.state.items.firstWhere((i) => i.video.id == 'live_x').positionMs,
        90500,
      );
    });
  });

  group('PlayerNotifier Option B+ critical-path & safety guarantees', () {
    test('queue controls tag each manual target synchronously, not automatic advance', () async {
      final service = _ControllablePlayerService();
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(_ControllableInnertubeClient()),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(container.dispose);
      final player = container.read(playerProvider.notifier);
      await player.playPlaylist([videoA, videoB]);
      final next = player.skipNext();
      final back = player.skipPrevious();
      final jump = player.jumpToQueueItem(1);
      expect(service.tapTargets, [videoA.id, videoB.id, videoA.id, videoB.id]);
      await Future.wait([next, back, jump]);
      expect(service.playedVideoIds, [videoA.id, videoB.id]);
      await player.jumpToQueueItem(0);
      service.tapTargets.clear();
      player.handlePlaybackCompleted();
      await Future<void>.delayed(Duration.zero);
      expect(service.tapTargets, isEmpty);
      expect(service.playedVideoIds.last, videoB.id);
    });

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

      await container.read(playerProvider.notifier).playVideo(videoA);

      expect(service.playedVideoIds, ['vid_A']);
      expect(service.pauseShortsCalls, greaterThanOrEqualTo(1));
      expect(container.read(playerProvider).currentVideo?.id, 'vid_A');
      expect(container.read(playerProvider).watchNextData, isNull);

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

      final futureA = notifier.playVideo(videoA);
      final futureB = notifier.playVideo(videoB);

      await futureB;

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

      expect(container.read(playerProvider).watchNextData?.videoId, 'vid_A');
      expect(container.read(playerProvider).captionTracks, hasLength(1));
      expect(container.read(playerProvider).selectedCaptionTrack, track);
      expect(container.read(playerProvider).captionLines, captionLines);

      await notifier.pause();
      await Future<void>.delayed(Duration.zero);
      var state = container.read(playerProvider);
      expect(state.status, PlaybackStatus.paused);
      expect(state.watchNextData?.videoId, 'vid_A');
      expect(state.captionTracks, hasLength(1));
      expect(state.selectedCaptionTrack, track);
      expect(state.captionLines, captionLines);
      expect(state.isFirstFrameRendered, isTrue);

      await notifier.resume();
      await Future<void>.delayed(Duration.zero);
      state = container.read(playerProvider);
      expect(state.status, PlaybackStatus.playing);
      expect(state.watchNextData?.videoId, 'vid_A');
      expect(state.captionTracks, hasLength(1));
      expect(state.selectedCaptionTrack, track);
      expect(state.captionLines, captionLines);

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
      await notifier.prefetchPointerDown(candidate('vid_1'));
      await notifier.prefetchPointerDown(candidate('vid_2'));
      await notifier.prefetchPointerDown(candidate('short_1', isShort: true));

      expect(service.prefetchedCalls, [
        ('vid_1', false),
        ('vid_2', false),
        ('short_1', true),
      ]);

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
        await tester.tap(find.byIcon(KtuberIcons.settings));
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
          await tester.tap(find.byIcon(KtuberIcons.settings));
          await tester.pumpAndSettle();
          expect(find.text('Còn 10:00'), findsOneWidget);
          await tester.pump(const Duration(seconds: 28));
          expect(find.text('Còn 9:32'), findsOneWidget);
          await tester.tap(find.text('Hẹn giờ tắt nhạc'));
          await tester.pumpAndSettle();
          expect(selected(), const Duration(minutes: 10));
          await tester.tap(find.text('Tắt hẹn giờ'));
          await tester.pumpAndSettle();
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

      testWidgets('300ms releases WatchNext metadata without recording history before a first frame', (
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
        expect(container.read(historyProvider).items, isEmpty);
        playGate.complete(const BackendPlayResult(videoId: 'vid_A'));
        await started;
        backend.renderFrame(videoA.id);
        await tester.pump();
        expect(container.read(historyProvider).items.single.video.id, videoA.id);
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

      testWidgets('reselecting A invalidates A1 before A2 has resolved its defaults', (tester) async {
        init();
        final old = notifier.playVideo(videoA);
        await tester.pump();
        final oldReply = playGate;
        playGate = Completer<BackendPlayResult?>();
        final seen = <int?>[];
        container.listen(playerProvider, (_, value) {
          if (value.isFirstFrameRendered) seen.add(value.textureId);
        });
        final latest = notifier.playVideo(videoA);
        oldReply.complete(const BackendPlayResult(
          videoId: 'vid_A', playGeneration: 1, textureId: 41,
          preDecodedHit: true, firstFrameRendered: true, isPlaying: true,
          telemetry: {'T1_Tap': 10},
        ));
        await tester.pump();
        expect(calls, ['play:vid_A', 'play:vid_A']);
        playGate.complete(const BackendPlayResult(
          videoId: 'vid_A', playGeneration: 2, textureId: 42,
        ));
        await Future.wait([old, latest]);
        await tester.pump();
        expect(seen, isEmpty);
        expect(container.read(playerProvider).textureId, 42);
        expect(container.read(playerProvider).lastTelemetry, isNull);
        expect(container.read(historyProvider).items, isEmpty);
        backend.emitEvent(const BackendPlayerEvent(
          slot: 'main', type: 'firstFrame',
          data: {'videoId': 'vid_A', 'playGeneration': 2, 'textureId': 42},
        ));
        await tester.pump();
        expect(seen, isNotEmpty);
        expect(seen, everyElement(42));
        expect(calls.last, 'next:vid_A');
      });

      for (final order in ['012', '021', '102', '120', '201', '210']) {
        testWidgets('A → B → A: only A2 can win, reply order $order', (tester) async {
          init();
          final requests = <Future<void>>[];
          final gates = <Completer<BackendPlayResult?>>[];
          for (final video in [videoA, videoB, videoA]) {
            playGate = Completer<BackendPlayResult?>();
            gates.add(playGate);
            requests.add(notifier.playVideo(video));
            await tester.pump(const Duration(milliseconds: 10));
          }
          expect(calls, ['play:vid_A', 'play:vid_B', 'play:vid_A']);
          for (final index in order.split('').map(int.parse)) {
            final id = index == 1 ? videoB.id : videoA.id;
            final tag = {'videoId': id, 'playGeneration': index + 1};
            backend.emitEvent(BackendPlayerEvent(
              slot: 'main', type: 'firstFrame',
              data: {...tag, 'textureId': 51 + index, 'telemetry': {'T1_Tap': 10 * index}},
            ));
            await tester.pump();
            if (index == 1) {
              gates[index].completeError(StateError('late B error'));
            } else {
              gates[index].complete(BackendPlayResult(
                videoId: id, playGeneration: index + 1, textureId: 51 + index,
              ));
            }
            await tester.pump();
            backend.emitEvent(BackendPlayerEvent(
              slot: 'main', type: 'state',
              data: {...tag, 'status': index == 2 ? 'playing' : 'error'},
            ));
            await tester.pump();
            final state = container.read(playerProvider);
            expect(state.currentVideo?.id, videoA.id);
            expect(state.isFirstFrameRendered, gates.last.isCompleted);
            expect(state.status, gates.last.isCompleted ? PlaybackStatus.playing : PlaybackStatus.loading);
            expect(state.textureId, gates.last.isCompleted ? 53 : 101);
            expect(state.lastTelemetry?['playGeneration'], gates.last.isCompleted ? 3 : null);
          }
          await Future.wait(requests);
          await tester.pump(const Duration(milliseconds: 400));
          expect(container.read(historyProvider).items.single.video.id, videoA.id);
          expect(calls.where((call) => call.startsWith('next:')), ['next:vid_A']);
        });
      }

      for (final gap in [0, 16, 40, 80, 120, 240]) {
        testWidgets('card A → Back → B → Back → A while loading, ${gap}ms after reveal', (tester) async {
          init();
          tester.view.physicalSize = const Size(390, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(UncontrolledProviderScope(
            container: container,
            child: MaterialApp(home: PersistentShell(tabs: [
              Consumer(builder: (context, ref, _) => ListView(children: [
                for (final video in [videoA, videoB])
                  VideoCard(
                    key: ValueKey(video.id),
                    video: video,
                    onPointerDown: () => notifier.prefetchPointerDown(video),
                    onTap: () => openWatch(context, ref, video),
                  ),
              ])),
              const SizedBox(), const SizedBox(), const SizedBox(),
            ])),
          ));
          final pending = <Completer<BackendPlayResult?>>[];
          for (final video in [videoA, videoB, videoA]) {
            if (pending.isNotEmpty) {
              await tester.binding.handlePopRoute();
              await tester.pump();
              if (gap != 0) await tester.pump(Duration(milliseconds: gap));
            }
            playGate = Completer<BackendPlayResult?>();
            pending.add(playGate);
            final origin = tester.getTopLeft(find.byKey(ValueKey(video.id)));
            await tester.tapAt(origin + const Offset(100, 80));
            await tester.pump();
            expect(container.read(playerExpandedProvider), isTrue);
            expect(container.read(playerProvider).currentVideo?.id, video.id);
            expect(container.read(playerProvider).isFirstFrameRendered, isFalse);
            expect(find.byKey(const ValueKey('video_poster_overlay')), findsOneWidget);
          }
          expect(calls, ['play:vid_A', 'play:vid_B', 'play:vid_A']);
          pending.last.complete(const BackendPlayResult(
            videoId: 'vid_A', playGeneration: 3, textureId: 53,
            firstFrameRendered: true, preDecodedHit: true, isPlaying: true,
          ));
          await tester.pump();
          pending[1].completeError(StateError('cancelled B'));
          pending.first.complete(const BackendPlayResult(
            videoId: 'vid_A', playGeneration: 1, textureId: 51,
            firstFrameRendered: true, preDecodedHit: true, isPlaying: true,
          ));
          await tester.pump(const Duration(milliseconds: 400));
          expect(tester.widget<Texture>(find.byType(Texture, skipOffstage: false)).textureId, 53);
          expect(container.read(playerProvider).isPlaying, isTrue);
          expect(find.byKey(const ValueKey('video_poster_overlay')), findsNothing);
          expect(calls.where((call) => call.startsWith('next:')), ['next:vid_A']);
          await tester.pumpWidget(const SizedBox());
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

        await notifier.playVideo(videoA);
        await Future<void>.delayed(Duration.zero);
        var st = container.read(playerProvider);
        expect(st.selectedQuality, '360p');
        expect(st.captionTracks, [capA]);
        expect(st.availableAudioTracks, [audioA]);
        expect(st.selectedAudioTrack?.id, 'vi.a');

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

        await notifier.playVideo(videoC);
        await Future<void>.delayed(Duration.zero);
        st = container.read(playerProvider);
        expect(st.captionTracks, [capC]);
        expect(st.selectedQuality, '1080p');
      },
    );

    test('a refreshed source needs its own frame but ordinary buffering keeps the current frame', () async {
      final backend = _FakeMedia3Backend(
        onPlayVideo: (_, id) async => BackendPlayResult(videoId: id, playGeneration: 8),
      );
      final service = KtuberPlayerService(backend: backend);
      final container = ProviderContainer(overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(_ControllableInnertubeClient()),
      ]);
      addTearDown(container.dispose);
      await container.read(playerProvider.notifier).playVideo(videoA);
      Future<void> send(String type, Map<String, dynamic> data, bool ready) async {
        backend.emitEvent(BackendPlayerEvent(slot: 'main', type: type, data: {
          'videoId': videoA.id, 'playGeneration': 8, ...data,
        }));
        await Future<void>.delayed(Duration.zero);
        expect(service.state.isFirstFrameRendered, ready);
        expect(container.read(playerProvider).isFirstFrameRendered, ready);
      }

      await send('firstFrame', {'telemetry': {'ttffMs': 90}}, true);
      await send('state', {'status': 'loading'}, true);
      await send('state', {'status': 'loading', 'isFirstFrameRendered': false}, false);
      await send('state', {'status': 'playing'}, false);
      await send('firstFrame', {'playGeneration': 7}, false);
      await send('firstFrame', {}, true);
      expect(container.read(playerProvider).lastTelemetry?['ttffMs'], 90);
    });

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

        await notifier.pause();
        expect(container.read(playerProvider).status, PlaybackStatus.idle);
        await notifier.resume();
        expect(container.read(playerProvider).status, PlaybackStatus.idle);

        await notifier.playVideo(videoA);
        expect(container.read(playerProvider).status, PlaybackStatus.loading);

        await notifier.resume();
        expect(container.read(playerProvider).status, PlaybackStatus.loading);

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

        await notifier.stop();
        expect(container.read(playerProvider).status, PlaybackStatus.idle);
        expect(container.read(playerProvider).currentVideo, isNull);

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

        await notifier.playOfflineVideo(
          video: videoB,
          localUri: 'file:/storage/emulated/0/Download/my clip.mp4',
        );
        expect(
          recordedLocalUris.last,
          'file:/storage/emulated/0/Download/my clip.mp4',
        );
        expect(watchNextCalls, 0);

        await notifier.playVideo(
          videoA,
          localUri: 'content://media/external/video/media/42',
        );
        expect(
          recordedLocalUris.last,
          'content://media/external/video/media/42',
        );
        expect(watchNextCalls, 0);

        final countBeforeEmpty = recordedLocalUris.length;
        await notifier.playOfflineVideo(video: videoA, localPath: '   ');
        expect(recordedLocalUris.length, countBeforeEmpty);
        expect(container.read(playerProvider).status, PlaybackStatus.error);
        expect(watchNextCalls, 0);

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

class _FakeMedia3Backend extends KtuberPlayerBackend {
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
  Completer<BackendActiveSnapshot?>? recovery;

  @override
  Future<BackendActiveSnapshot?> getSlotSnapshot(String slot) async =>
      recovery?.future;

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
    Map<String, String>? standbyMetadata,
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
    bool forceRefresh = false,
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
    forceRefresh: forceRefresh,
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
  Future<bool> setPlaybackRate(String slot, double rate) async => acceptSpeed;

  bool acceptSpeed = true;

  @override
  Future<bool> setLooping(String slot, bool looping) async => true;

  @override
  Future<bool> setVolume(String slot, double volume) async => true;

  @override
  Future<bool> setQuality(
    String slot,
    int maxHeight, {
    bool fixedMode = false,
  }) async => true;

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
  final tapTargets = <String>[];
  @override
  void markWatchTap(String videoId) => tapTargets.add(videoId);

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
    bool autoPlay = true,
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
  Future<bool> pause() async {
    emitMain(
      KtuberPlayerState(
        status: PlaybackStatus.paused,
        currentVideo: _mainState.currentVideo,
        textureId: _mainState.textureId,
      ),
    );
    return true;
  }

  @override
  Future<bool> resume() async {
    emitMain(
      KtuberPlayerState(
        status: PlaybackStatus.playing,
        currentVideo: _mainState.currentVideo,
        textureId: _mainState.textureId,
      ),
    );
    return true;
  }

  @override
  Future<bool> setQuality(
    String qualityLabel, {
    bool fixedMode = false,
  }) async {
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
