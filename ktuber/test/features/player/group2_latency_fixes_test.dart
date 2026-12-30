import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/shorts_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/playback_history_reporter.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/auth/providers/personalization_sync_provider.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';

class _Group2FakeBackend extends KtuberPlayerBackend {
  final _events = StreamController<BackendPlayerEvent>.broadcast();
  final List<List<String>> watchPrefetchBatches = [];

  void emit(String slot, String type, Map<String, dynamic> data) {
    if (!_events.isClosed) {
      _events.add(BackendPlayerEvent(slot: slot, type: type, data: {'slot': slot, 'type': type, ...data}));
    }
  }

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;
  @override
  Future<BackendInitResult> initialize(String slot) async =>
      BackendInitResult(textureId: slot == KtuberPlayerBackend.shortsSlot ? 20 : 10);
  @override
  Future<bool> prefetchPointerDown(String videoId, {String role = 'watch', bool preferVietnameseAudio = true, int? preferredQualityHeight}) async => true;
  @override
  Future<bool> prefetchWatchCandidates(List<String> videoIds, {bool precacheFirst = true, Map<String, String> roles = const {}, Map<String, String>? standbyMetadata, bool preferVietnameseAudio = true, int? preferredQualityHeight}) async {
    watchPrefetchBatches.add(List.of(videoIds));
    return true;
  }
  @override
  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async => true;
  @override
  Future<PreparedShortResult?> prepareNextShort({required String videoId, String? title, String? author, String? thumbnailUrl, bool preferVietnameseAudio = true}) async =>
      PreparedShortResult(videoId: videoId, textureId: 21, playGeneration: 1);
  @override
  Future<PlayVideoResult?> activatePreparedShort({required String videoId, String? title, String? author, String? thumbnailUrl, bool preferVietnameseAudio = true, bool loop = true, bool forceRefresh = false}) async =>
      PlayVideoResult(videoId: videoId, textureId: 20, playGeneration: 1, firstFrameRendered: true, preDecodedHit: true);
  @override
  Future<BackendPlayResult?> playVideo({required String slot, required String videoId, String role = 'watch', String? title, String? author, String? thumbnailUrl, int? preferredQualityHeight, bool preferVietnameseAudio = true, bool autoPlay = true, bool loop = false, bool forceRefresh = false, int startPositionMs = 0, String? localUri, bool isAudioOnly = false}) async =>
      BackendPlayResult(slot: slot, videoId: videoId, textureId: 10, playGeneration: 1, durationMs: 60000);
  @override
  Future<bool> pause(String slot) async => true;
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
  Future<bool> setQuality(String slot, int maxHeight, {bool fixedMode = false}) async => true;
  @override
  Future<bool> setAudioTrack(String slot, {String? languageCode, String? trackId}) async => true;
  @override
  Future<bool> setAudioOnlyMode(String slot, bool enabled) async => true;
  @override
  Future<Map<String, dynamic>> setEqualizer(String slot, List<double> gainsDb, {int bassBoostStrength = 0, int virtualizerStrength = 0}) async => const {'applied': true};
  @override
  Future<Map<String, dynamic>> getTelemetry(String slot) async => const {};
  @override
  Future<bool> disposeSlot(String slot) async => true;
  @override
  Future<void> dispose() async => _events.close();
}

class _SpyHistoryReporter extends PlaybackHistoryReporter {
  final List<String> started = [];
  _SpyHistoryReporter(InnertubeClient client) : super(client: client, isHistoryPaused: () => false);

  @override
  void onPlaybackStarted(String videoId, {int positionMs = 0, int durationMs = 0}) {
    started.add(videoId);
  }
}

class _HistorySpy extends HistoryNotifier {
  final writes = <String>[];

  @override
  void recordHistory(VideoItem video) => writes.add(video.id);
}

void main() {
  test(
    'private Shorts never record or report after exiting before dwell',
    () async {
      final backend = _Group2FakeBackend();
      final service = KtuberPlayerService(backend: backend);
      final tracking = <String>[];
      final client = InnertubeClient(
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/player') &&
              request.headers['Cookie'] != null) {
            tracking.add(request.body);
          }
          return http.Response('{}', 200);
        }),
      );
      final history = _HistorySpy();
      final reporter = PlaybackHistoryReporter(
        client: client,
        isHistoryPaused: () => false,
      );
      final scope = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
          historyProvider.overrideWith((_) => history),
          playbackHistoryReporterProvider.overrideWithValue(reporter),
        ],
      );
      scope.read(historyProvider);
      final shorts = scope.read(shortsProvider.notifier);
      await pumpEventQueue();
      client.setAuthCredentials(cookie: 'SID=A', sapisid: 'A');
      scope.read(incognitoModeProvider.notifier).state = true;
      shorts.openLinkedShort(
        's1',
        video: const VideoItem(
          id: 's1',
          title: 'S1',
          author: 'A',
          duration: '0:15',
          thumbnailUrl: '',
        ),
      );
      await shorts.setActive(true);
      backend.emit(KtuberPlayerBackend.shortsSlot, 'state', {
        'videoId': 's1',
        'playGeneration': 1,
        'status': 'playing',
      });
      await pumpEventQueue();
      expect(scope.read(shortsProvider).isPlaying, isTrue);
      scope.read(incognitoModeProvider.notifier).state = false;
      expect(client.isAuthenticated, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      expect(history.writes, isEmpty);
      expect(tracking, isEmpty);
      scope.dispose();
      client.dispose();
      await service.dispose();
    },
  );

  test('FLT-L3: queue edit invalidates auto-next standby prefetch and re-prefetches new successor', () async {
    final backend = _Group2FakeBackend();
    final service = KtuberPlayerService(backend: backend);
    final client = InnertubeClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
    final container = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(() async {
      container.dispose();
      client.dispose();
      await service.dispose();
    });

    const v1 = VideoItem(id: 'v1', title: '1', author: 'A', duration: '1:00', thumbnailUrl: '');
    const v2 = VideoItem(id: 'v2', title: '2', author: 'A', duration: '1:00', thumbnailUrl: '');
    const v3 = VideoItem(id: 'v3', title: '3', author: 'A', duration: '1:00', thumbnailUrl: '');

    await container.read(playerProvider.notifier).playPlaylist([v1, v2]);
    backend.emit(KtuberPlayerBackend.mainSlot, 'firstFrame', {'videoId': 'v1', 'playGeneration': 1, 'width': 1280, 'height': 720});
    await pumpEventQueue(times: 20);
    expect(backend.watchPrefetchBatches.last, contains('v2'));

    container.read(playbackQueueProvider.notifier).playNext(v3);
    await pumpEventQueue(times: 20);
    expect(backend.watchPrefetchBatches.last.first, 'v3');
  });

  test('FLT-L6: ShortsEndpoint.enrich caches commentContinuationToken and commentsDisabled', () {
    const raw = ShortsItem(videoId: 's1', title: 'Short 1');
    const watch = WatchNextResponse(
      videoId: 's1',
      title: 'Short 1 Enriched',
      description: '',
      channelId: 'UC1',
      channelTitle: 'Chan',
      commentCount: 42,
      commentContinuationToken: 'cmt_tok_1',
      commentsDisabled: false,
    );
    final enriched = ShortsEndpoint.enrich(raw, const {}, watch);
    expect(enriched.commentContinuationToken, 'cmt_tok_1');
    expect(enriched.commentsDisabled, isFalse);
  });

  test('FLT-L6: terminal VIDEO_UNAVAILABLE stops player waterfall after 1 client attempt', () async {
    var calls = 0;
    final client = InnertubeClient(
      httpClient: MockClient((request) async {
        calls++;
        return http.Response.bytes(
          utf8.encode(jsonEncode({'playabilityStatus': {'status': 'VIDEO_UNAVAILABLE', 'reason': 'Gone'}})),
          200,
        );
      }),
    );
    addTearDown(client.dispose);
    await expectLater(client.getPlayerManifest('gone1234567'), throwsException);
    expect(calls, 1);
  });

  test('FLT-L7: HTTP 403 on /youtubei/v1/player does NOT trigger SessionExpired or cookie refresh', () async {
    var refreshCalls = 0;
    final client = InnertubeClient(
      httpClient: MockClient((_) async => http.Response('forbidden', 403)),
    );
    addTearDown(client.dispose);
    client.setAuthCredentials(cookie: 'SID=1', sapisid: 'SAPISID=1');
    client.setSessionExpiredRefresher(() async {
      refreshCalls++;
      return true;
    });
    await expectLater(
      client.fetchPlaybackTracking('vid12345678', cpn: 'abcdefghijklmnop'),
      throwsA(isA<InnertubeHttpException>()),
    );
    expect(refreshCalls, 0);
  });

  test('FLT-L7: Shorts playback history reporting is debounced on rapid swipe', () async {
    final backend = _Group2FakeBackend();
    final service = KtuberPlayerService(backend: backend);
    final client = InnertubeClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
    final spy = _SpyHistoryReporter(client);
    final container = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
        playbackHistoryReporterProvider.overrideWithValue(spy),
      ],
    );
    addTearDown(() async {
      container.dispose();
      client.dispose();
      await service.dispose();
    });

    final notifier = container.read(shortsProvider.notifier);
    notifier.openLinkedShort('s1', video: const VideoItem(id: 's1', title: 'S1', author: 'A', duration: '0:15', thumbnailUrl: ''));
    await notifier.setActive(true);
    backend.emit(KtuberPlayerBackend.shortsSlot, 'state', {'videoId': 's1', 'playGeneration': 1, 'status': 'playing'});
    await pumpEventQueue(times: 10);
    notifier.openLinkedShort('s2', video: const VideoItem(id: 's2', title: 'S2', author: 'A', duration: '0:15', thumbnailUrl: ''));
    await pumpEventQueue(times: 10);
    expect(spy.started, isEmpty);
  });
}
