import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/player/viewport_idle_prefetcher.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

import '../../core/player/player_service_test.dart'
    show FakeKtuberPlayerBackend;
import '../../core/player/queue_fixture.dart' show clip;

VideoItem _item(String id) => VideoItem(
  id: id,
  title: 'Video $id',
  author: 'Channel',
  duration: '05:00',
  thumbnailUrl: '',
);

class _FakeClient extends InnertubeClient {
  _FakeClient({required this.respond});
  final Future<WatchNextResponse> Function(String) respond;

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) => respond(videoId);
}

class _PrefetchCall {
  _PrefetchCall({
    required this.videoIds,
    required this.standbyMetadata,
    required this.precacheFirst,
  });

  final List<String> videoIds;
  final Map<String, String>? standbyMetadata;
  final bool precacheFirst;
}

class _RecordingBackend extends FakeKtuberPlayerBackend {
  final prefetchCalls = <_PrefetchCall>[];
  final acceptQueue = <bool>[];
  bool defaultAccept = true;

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    prefetchCalls.add(
      _PrefetchCall(
        videoIds: List<String>.from(videoIds),
        standbyMetadata: standbyMetadata == null
            ? null
            : Map<String, String>.from(standbyMetadata),
        precacheFirst: precacheFirst,
      ),
    );
    await super.prefetchWatchCandidates(
      videoIds,
      precacheFirst: precacheFirst,
      roles: roles,
      standbyMetadata: standbyMetadata,
      preferVietnameseAudio: preferVietnameseAudio,
      preferredQualityHeight: preferredQualityHeight,
    );
    if (acceptQueue.isNotEmpty) return acceptQueue.removeAt(0);
    return defaultAccept;
  }
}

class _DelayedHistoryStore extends WatchHistoryStore {
  _DelayedHistoryStore(this._gate, this._items);
  final Completer<void> _gate;
  final List<HistoryItem> _items;

  @override
  Future<WatchHistory> load() async {
    await _gate.future;
    return (items: _items, isPaused: false);
  }

  @override
  Future<WatchHistory> update(WatchHistory Function(WatchHistory) change) async =>
      change((items: _items, isPaused: false));
}

class _RelatedPlayer extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _RelatedPlayer(super.initial);

  final relatedCalls = <List<String>>[];

  void setExpandedFrame({required bool firstFrame}) {
    state = state.copyWith(isFirstFrameRendered: firstFrame);
  }

  @override
  Future<bool> prefetchRelatedCandidates(List<VideoItem> videos) async {
    relatedCalls.add(videos.map((v) => v.id).toList());
    return true;
  }

  @override
  void warmUpNextStandby({
    bool fromControls = false,
    bool fromEndWindow = false,
  }) {}

  @override
  Future<void> prefetchPointerDown(VideoItem video) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'related viewport prefetch runs only when expanded and first frame is rendered',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final related = [_item('rel_0'), _item('rel_1'), _item('rel_2')];
      final player = _RelatedPlayer(
        KtuberPlayerState(
          status: PlaybackStatus.playing,
          currentVideo: _item('main'),
          textureId: 1,
          isFirstFrameRendered: false,
          duration: const Duration(minutes: 5),
          watchNextData: WatchNextResponse(
            videoId: 'main',
            title: 'Main',
            description: '',
            channelId: '',
            channelTitle: '',
            relatedVideos: related,
          ),
        ),
      );
      final container = ProviderContainer(
        overrides: [playerProvider.overrideWith((_) => player)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
          ),
        ),
      );
      await tester.pump(ViewportIdlePrefetcher.delay);
      expect(player.relatedCalls, isEmpty);

      container.read(playerExpandedProvider.notifier).state = true;
      await tester.pump();
      await tester.pump(ViewportIdlePrefetcher.delay);
      expect(player.relatedCalls, isEmpty);

      player.setExpandedFrame(firstFrame: true);
      await tester.pump();
      await tester.pump(ViewportIdlePrefetcher.delay);
      expect(player.relatedCalls, hasLength(1));
      expect(player.relatedCalls.single, ['rel_0', 'rel_1']);
    },
  );

  testWidgets(
    'prefetchRelatedCandidates filters current video, preserves fresh auto-next, and prepares scrolled target',
    (tester) async {
      final backend = _RecordingBackend()..renderWatchFrameOnPlay = true;
      final service = KtuberPlayerService(backend: backend);
      final client = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'rel_b',
          relatedVideos: [_item('rel_a'), _item('rel_b'), _item('rel_c')],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(client.dispose);
      addTearDown(container.dispose);

      container.read(playerExpandedProvider.notifier).state = true;
      final notifier = container.read(playerProvider.notifier);
      await notifier.playVideo(_item('self'));
      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
      await tester.pump(const Duration(milliseconds: 350));

      expect(backend.prefetchCalls.single.videoIds, ['rel_b', 'rel_a']);
      final initialHint = container.read(watchStandbyCandidatesProvider)!;
      expect(initialHint.ids, {'rel_b'});
      expect(
        initialHint.expires.difference(DateTime.now()),
        greaterThan(const Duration(seconds: 90)),
      );

      final kept = await notifier.prefetchRelatedCandidates([
        _item('self'),
        _item('rel_a'),
        _item('rel_b'),
      ]);
      expect(kept, isTrue);
      expect(backend.prefetchCalls.last.videoIds, ['rel_b', 'rel_a']);
      expect(
        backend.prefetchCalls.last.standbyMetadata?['videoId'],
        'rel_b',
      );

      final scrolled = await notifier.prefetchRelatedCandidates([
        _item('rel_5'),
        _item('rel_6'),
      ]);
      expect(scrolled, isTrue);
      expect(backend.prefetchCalls.last.videoIds, ['rel_5', 'rel_6']);
      expect(
        backend.prefetchCalls.last.standbyMetadata?['videoId'],
        'rel_5',
      );
      expect(container.read(watchStandbyCandidatesProvider)?.ids, {'rel_5'});
    },
  );

  testWidgets(
    'warmUpNextStandby re-arms expired standby on controls, final 20s, and countdown without spamming when fresh',
    (tester) async {
      final backend = _RecordingBackend()..renderWatchFrameOnPlay = true;
      final service = KtuberPlayerService(backend: backend);
      final client = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'next_1',
          relatedVideos: [_item('next_1')],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(client.dispose);
      addTearDown(container.dispose);

      container.read(playerExpandedProvider.notifier).state = true;
      final notifier = container.read(playerProvider.notifier);
      await notifier.playVideo(_item('main'));
      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
      await tester.pump(const Duration(milliseconds: 350));
      expect(backend.prefetchCalls, hasLength(1));

      notifier.warmUpNextStandby(fromControls: true);
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(1));

      container.read(watchStandbyCandidatesProvider.notifier).state = (
        ids: {'next_1'},
        expires: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      notifier.warmUpNextStandby(fromControls: true);
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(2));

      container.read(watchStandbyCandidatesProvider.notifier).state = (
        ids: {'next_1'},
        expires: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      notifier.warmUpNextStandby(fromControls: true);
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(2));

      backend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
        'positionMs': 150000,
        'durationMs': 180000,
        'bufferedPositionMs': 160000,
      });
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(2));

      backend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
        'positionMs': 162000,
        'durationMs': 180000,
        'bufferedPositionMs': 170000,
      });
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(3));

      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {
        'status': 'completed',
      });
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(3));

      backend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
        'positionMs': 30000,
        'durationMs': 180000,
        'bufferedPositionMs': 50000,
      });
      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
      await tester.pump();
      container.read(watchStandbyCandidatesProvider.notifier).state = (
        ids: {'next_1'},
        expires: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {
        'status': 'completed',
      });
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(4));
      notifier.cancelAutoplay();
    },
  );

  testWidgets(
    'auto-next prefetch retries after buffering rejections and awaits history resume position',
    (tester) async {
      final historyGate = Completer<void>();
      final store = _DelayedHistoryStore(historyGate, [
        HistoryItem(
          video: clip('NEXT_RESUME'),
          watchedAt: DateTime(2026),
          positionMs: 35000,
          durationMs: 300000,
        ),
      ]);
      final backend = _RecordingBackend()
        ..renderWatchFrameOnPlay = true
        ..acceptQueue.addAll([false, true]);
      final service = KtuberPlayerService(backend: backend);
      final client = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'NEXT_RESUME',
          relatedVideos: [clip('NEXT_RESUME')],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
          watchHistoryStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(client.dispose);
      addTearDown(container.dispose);

      container.read(playerExpandedProvider.notifier).state = true;
      final notifier = container.read(playerProvider.notifier);
      await notifier.playVideo(clip('CUR'), startPositionMs: 0);
      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
      await tester.pump(const Duration(milliseconds: 350));

      expect(backend.prefetchCalls, isEmpty);
      historyGate.complete();
      await tester.pump();
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(2));
      expect(
        backend.prefetchCalls.first.standbyMetadata?['startPositionMs'],
        '35000',
      );
      expect(
        backend.prefetchCalls.last.standbyMetadata?['startPositionMs'],
        '35000',
      );
      expect(container.read(watchStandbyCandidatesProvider)?.ids, {
        'NEXT_RESUME',
      });
    },
  );

  testWidgets('mid-play buffering rejection retries after bounded delay', (
    tester,
  ) async {
    final backend = _RecordingBackend()
      ..renderWatchFrameOnPlay = true
      ..acceptQueue.addAll([true, false, true]);
    final service = KtuberPlayerService(backend: backend);
    final client = _FakeClient(
      respond: (id) async => WatchNextResponse(
        videoId: id,
        title: 'Current',
        description: '',
        channelId: '',
        channelTitle: '',
        autoplayVideoId: 'NEXT_RETRY',
        relatedVideos: [clip('NEXT_RETRY')],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(service.dispose);
    addTearDown(client.dispose);
    addTearDown(container.dispose);

    container.read(playerExpandedProvider.notifier).state = true;
    final notifier = container.read(playerProvider.notifier);
    await notifier.playVideo(clip('CUR'));
    backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
    await tester.pump(const Duration(milliseconds: 350));
    expect(backend.prefetchCalls, hasLength(1));

    container.read(watchStandbyCandidatesProvider.notifier).state = (
      ids: {'NEXT_RETRY'},
      expires: DateTime.now().subtract(const Duration(seconds: 1)),
    );
    notifier.warmUpNextStandby();
    await tester.pump();
    expect(backend.prefetchCalls, hasLength(2));

    await tester.pump(const Duration(seconds: 1));
    expect(backend.prefetchCalls, hasLength(2));

    await tester.pump(const Duration(seconds: 1));
    expect(backend.prefetchCalls, hasLength(3));
    expect(container.read(watchStandbyCandidatesProvider)?.ids, {'NEXT_RETRY'});
  });

  testWidgets('expanding miniplayer automatically arms auto-next standby', (
    tester,
  ) async {
    final backend = _RecordingBackend()..renderWatchFrameOnPlay = true;
    final service = KtuberPlayerService(backend: backend);
    final client = _FakeClient(
      respond: (id) async => WatchNextResponse(
        videoId: id,
        title: 'Current',
        description: '',
        channelId: '',
        channelTitle: '',
        autoplayVideoId: 'NEXT_A',
        relatedVideos: [clip('NEXT_A')],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(service.dispose);
    addTearDown(client.dispose);
    addTearDown(container.dispose);

    final notifier = container.read(playerProvider.notifier);
    await notifier.playVideo(clip('CUR'));
    backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
    await tester.pump(const Duration(milliseconds: 350));
    expect(backend.prefetchCalls, hasLength(1));
    expect(backend.prefetchCalls.single.standbyMetadata, isNull);

    container.read(playerExpandedProvider.notifier).state = true;
    await tester.pump();
    expect(backend.prefetchCalls, hasLength(2));
    expect(backend.prefetchCalls.last.standbyMetadata?['videoId'], 'NEXT_A');
    expect(container.read(watchStandbyCandidatesProvider)?.ids, {'NEXT_A'});
  });

  testWidgets('PlayerControlsOverlay invokes onControlsShown only when revealing controls', (
    tester,
  ) async {
    var shownCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 225,
            child: PlayerControlsOverlay(
              isPlaying: true,
              isBuffering: false,
              position: const Duration(seconds: 10),
              duration: const Duration(minutes: 5),
              bufferPosition: const Duration(seconds: 30),
              isFullscreen: false,
              onPlayPause: () {},
              onSeek: (_) {},
              onToggleFullscreen: () {},
              onControlsShown: () => shownCalls++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(const Offset(60, 60));
    await tester.pump(const Duration(milliseconds: 300));
    expect(shownCalls, 0);

    await tester.tapAt(const Offset(60, 60));
    await tester.pump(const Duration(milliseconds: 300));
    expect(shownCalls, 1);
  });

  testWidgets(
    'final 20s ticks do not spam in miniplayer, for live up-next, on rejection, or over scrolled standby',
    (tester) async {
      final miniBackend = _RecordingBackend()..renderWatchFrameOnPlay = true;
      final miniService = KtuberPlayerService(backend: miniBackend);
      final miniClient = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'next_mini',
          relatedVideos: [_item('next_mini')],
        ),
      );
      final miniContainer = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(miniService),
          innertubeClientProvider.overrideWithValue(miniClient),
        ],
      );
      addTearDown(miniService.dispose);
      addTearDown(miniClient.dispose);
      addTearDown(miniContainer.dispose);

      await miniContainer.read(playerProvider.notifier).playVideo(_item('m1'));
      miniBackend.emit(KtuberPlayerBackend.mainSlot, 'state', {
        'status': 'playing',
      });
      await tester.pump(const Duration(milliseconds: 350));
      expect(miniBackend.prefetchCalls, hasLength(1));
      miniContainer.read(watchStandbyCandidatesProvider.notifier).state = (
        ids: {'next_mini'},
        expires: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      for (final ms in [162000, 162250, 162500]) {
        miniBackend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
          'positionMs': ms,
          'durationMs': 180000,
          'bufferedPositionMs': 170000,
        });
        await tester.pump();
      }
      expect(miniBackend.prefetchCalls, hasLength(1));

      final liveBackend = _RecordingBackend()..renderWatchFrameOnPlay = true;
      final liveService = KtuberPlayerService(backend: liveBackend);
      final liveClient = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'live_next',
          relatedVideos: [
            const VideoItem(
              id: 'live_next',
              title: 'Live',
              author: 'Ch',
              duration: 'LIVE',
              thumbnailUrl: '',
            ),
          ],
        ),
      );
      final liveContainer = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(liveService),
          innertubeClientProvider.overrideWithValue(liveClient),
        ],
      );
      addTearDown(liveService.dispose);
      addTearDown(liveClient.dispose);
      addTearDown(liveContainer.dispose);

      liveContainer.read(playerExpandedProvider.notifier).state = true;
      await liveContainer.read(playerProvider.notifier).playVideo(_item('l1'));
      liveBackend.emit(KtuberPlayerBackend.mainSlot, 'state', {
        'status': 'playing',
      });
      await tester.pump(const Duration(milliseconds: 350));
      expect(liveBackend.prefetchCalls, hasLength(1));
      for (final ms in [162000, 162250, 162500]) {
        liveBackend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
          'positionMs': ms,
          'durationMs': 180000,
          'bufferedPositionMs': 170000,
        });
        await tester.pump();
      }
      expect(liveBackend.prefetchCalls, hasLength(1));

      final rejBackend = _RecordingBackend()
        ..renderWatchFrameOnPlay = true
        ..acceptQueue.addAll([true, false, false, false]);
      final rejService = KtuberPlayerService(backend: rejBackend);
      final rejClient = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'next_rej',
          relatedVideos: [_item('next_rej')],
        ),
      );
      final rejContainer = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(rejService),
          innertubeClientProvider.overrideWithValue(rejClient),
        ],
      );
      addTearDown(rejService.dispose);
      addTearDown(rejClient.dispose);
      addTearDown(rejContainer.dispose);

      rejContainer.read(playerExpandedProvider.notifier).state = true;
      await rejContainer.read(playerProvider.notifier).playVideo(_item('r1'));
      rejBackend.emit(KtuberPlayerBackend.mainSlot, 'state', {
        'status': 'playing',
      });
      await tester.pump(const Duration(milliseconds: 350));
      expect(rejBackend.prefetchCalls, hasLength(1));
      rejContainer.read(watchStandbyCandidatesProvider.notifier).state = (
        ids: {'next_rej'},
        expires: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      for (final ms in [162000, 162250, 162500, 162750]) {
        rejBackend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
          'positionMs': ms,
          'durationMs': 180000,
          'bufferedPositionMs': 170000,
        });
        await tester.pump();
      }
      expect(rejBackend.prefetchCalls, hasLength(2));
      await tester.pump(const Duration(seconds: 2));
      expect(rejBackend.prefetchCalls, hasLength(3));
      await tester.pump(const Duration(seconds: 2));
      expect(rejBackend.prefetchCalls, hasLength(4));
      await tester.pump(const Duration(seconds: 5));
      for (final ms in [163000, 163250, 163500]) {
        rejBackend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
          'positionMs': ms,
          'durationMs': 180000,
          'bufferedPositionMs': 170000,
        });
        await tester.pump();
      }
      expect(rejBackend.prefetchCalls, hasLength(4));

      final scrBackend = _RecordingBackend()..renderWatchFrameOnPlay = true;
      final scrService = KtuberPlayerService(backend: scrBackend);
      final scrClient = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'next_auto',
          relatedVideos: [_item('next_auto')],
        ),
      );
      final scrContainer = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(scrService),
          innertubeClientProvider.overrideWithValue(scrClient),
        ],
      );
      addTearDown(scrService.dispose);
      addTearDown(scrClient.dispose);
      addTearDown(scrContainer.dispose);

      scrContainer.read(playerExpandedProvider.notifier).state = true;
      final scrNotifier = scrContainer.read(playerProvider.notifier);
      await scrNotifier.playVideo(_item('s1'));
      scrBackend.emit(KtuberPlayerBackend.mainSlot, 'state', {
        'status': 'playing',
      });
      await tester.pump(const Duration(milliseconds: 350));
      expect(scrBackend.prefetchCalls, hasLength(1));
      await scrNotifier.prefetchRelatedCandidates([
        _item('rel_5'),
        _item('rel_6'),
      ]);
      expect(scrBackend.prefetchCalls, hasLength(2));
      expect(scrContainer.read(watchStandbyCandidatesProvider)?.ids, {'rel_5'});
      for (final ms in [162000, 162250, 162500]) {
        scrBackend.emit(KtuberPlayerBackend.mainSlot, 'progress', {
          'positionMs': ms,
          'durationMs': 180000,
          'bufferedPositionMs': 170000,
        });
        await tester.pump();
      }
      expect(scrBackend.prefetchCalls, hasLength(2));
      expect(scrContainer.read(watchStandbyCandidatesProvider)?.ids, {'rel_5'});
    },
  );

  testWidgets(
    'prefetchRelatedCandidates skips error/idle and aborts on collapse, shorts, or privacy change mid-await',
    (tester) async {
      for (final race in ['collapse', 'shorts', 'privacy']) {
        final historyGate = Completer<void>();
        final backend = _RecordingBackend()..renderWatchFrameOnPlay = true;
        final service = KtuberPlayerService(backend: backend);
        final client = _FakeClient(
          respond: (id) async => WatchNextResponse(
            videoId: id,
            title: 'Current',
            description: '',
            channelId: '',
            channelTitle: '',
          ),
        );
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
            watchHistoryStoreProvider.overrideWithValue(
              _DelayedHistoryStore(historyGate, const []),
            ),
          ],
        );
        addTearDown(service.dispose);
        addTearDown(client.dispose);
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);
        container.read(playerExpandedProvider.notifier).state = true;
        expect(
          await notifier.prefetchRelatedCandidates([_item('rel_1')]),
          isFalse,
        );

        await notifier.playVideo(_item('cur'), startPositionMs: 0);
        backend.emit(KtuberPlayerBackend.mainSlot, 'state', {
          'status': 'error',
        });
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          await notifier.prefetchRelatedCandidates([_item('rel_1')]),
          isFalse,
        );
        expect(backend.prefetchCalls, isEmpty);

        backend.emit(KtuberPlayerBackend.mainSlot, 'state', {
          'status': 'playing',
        });
        await tester.pump();
        final pending = notifier.prefetchRelatedCandidates([
          _item('rel_1'),
          _item('rel_2'),
        ]);
        await tester.pump();
        switch (race) {
          case 'collapse':
            container.read(playerExpandedProvider.notifier).state = false;
          case 'shorts':
            container.read(playbackOwnerProvider.notifier).state =
                PlaybackOwner.shorts;
          case 'privacy':
            container.read(incognitoModeProvider.notifier).state = true;
        }
        historyGate.complete();
        expect(await pending, isFalse);
        expect(backend.prefetchCalls, isEmpty);
        expect(container.read(watchStandbyCandidatesProvider), isNull);
      }
    },
  );

  testWidgets(
    'setAudioOnlyMode clears standby hint when enabled and re-arms when disabled within TTL',
    (tester) async {
      final backend = _RecordingBackend()..renderWatchFrameOnPlay = true;
      final service = KtuberPlayerService(backend: backend);
      final client = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'next_ao',
          relatedVideos: [_item('next_ao')],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(client.dispose);
      addTearDown(container.dispose);

      container.read(playerExpandedProvider.notifier).state = true;
      final notifier = container.read(playerProvider.notifier);
      await notifier.playVideo(_item('ao_main'));
      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
      await tester.pump(const Duration(milliseconds: 350));
      expect(backend.prefetchCalls, hasLength(1));
      expect(container.read(watchStandbyCandidatesProvider)?.ids, {'next_ao'});

      expect(await notifier.setAudioOnlyMode(true), isTrue);
      expect(container.read(watchStandbyCandidatesProvider), isNull);

      expect(await notifier.setAudioOnlyMode(false), isTrue);
      await tester.pump();
      expect(backend.prefetchCalls, hasLength(2));
      expect(container.read(watchStandbyCandidatesProvider)?.ids, {'next_ao'});
    },
  );

  testWidgets(
    'prefetchRelatedCandidates does not tear down fresh standby with saved resume position',
    (tester) async {
      final historyGate = Completer<void>()..complete();
      final store = _DelayedHistoryStore(historyGate, [
        HistoryItem(
          video: clip('NEXT_RESUME'),
          watchedAt: DateTime(2026),
          positionMs: 42000,
          durationMs: 300000,
        ),
      ]);
      final backend = _RecordingBackend()..renderWatchFrameOnPlay = true;
      final service = KtuberPlayerService(backend: backend);
      final client = _FakeClient(
        respond: (id) async => WatchNextResponse(
          videoId: id,
          title: 'Current',
          description: '',
          channelId: '',
          channelTitle: '',
          autoplayVideoId: 'NEXT_RESUME',
          relatedVideos: [clip('NEXT_RESUME')],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
          watchHistoryStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(client.dispose);
      addTearDown(container.dispose);

      container.read(playerExpandedProvider.notifier).state = true;
      final notifier = container.read(playerProvider.notifier);
      await notifier.playVideo(clip('CUR'), startPositionMs: 0);
      backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'status': 'playing'});
      await tester.pump(const Duration(milliseconds: 350));
      expect(backend.prefetchCalls, hasLength(1));
      expect(
        backend.prefetchCalls.single.standbyMetadata?['startPositionMs'],
        '42000',
      );

      final result = await notifier.prefetchRelatedCandidates([
        clip('OTHER'),
        clip('NEXT_RESUME'),
      ]);
      expect(result, isTrue);
      expect(backend.prefetchCalls, hasLength(1));
      expect(container.read(watchStandbyCandidatesProvider)?.ids, {
        'NEXT_RESUME',
      });
    },
  );
}
