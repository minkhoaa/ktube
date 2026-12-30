import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/playback_history_reporter.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

class _Group3FakeBackend extends KtuberPlayerBackend {
  final _events = StreamController<BackendPlayerEvent>.broadcast();
  bool? lastAutoPlay;
  bool stopShouldAccept = true;
  String? lastRole;
  int? lastStartPositionMs;
  int pauseCalls = 0;

  void emit(String slot, String type, Map<String, dynamic> data) {
    if (!_events.isClosed) {
      _events.add(BackendPlayerEvent(slot: slot, type: type, data: {'slot': slot, 'type': type, ...data}));
    }
  }

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;
  @override
  Future<BackendInitResult> initialize(String slot) async => const BackendInitResult(textureId: 10);
  @override
  Future<bool> prefetchPointerDown(String videoId, {String role = 'watch', bool preferVietnameseAudio = true, int? preferredQualityHeight}) async => true;
  @override
  Future<bool> prefetchWatchCandidates(List<String> videoIds, {bool precacheFirst = true, Map<String, String> roles = const {}, Map<String, String>? standbyMetadata, bool preferVietnameseAudio = true, int? preferredQualityHeight}) async => true;
  @override
  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async => true;
  @override
  Future<PreparedShortResult?> prepareNextShort({required String videoId, String? title, String? author, String? thumbnailUrl, bool preferVietnameseAudio = true}) async => null;
  @override
  Future<PlayVideoResult?> activatePreparedShort({required String videoId, String? title, String? author, String? thumbnailUrl, bool preferVietnameseAudio = true, bool loop = true, bool forceRefresh = false}) async => null;
  @override
  Future<BackendPlayResult?> playVideo({required String slot, required String videoId, String role = 'watch', String? title, String? author, String? thumbnailUrl, int? preferredQualityHeight, bool preferVietnameseAudio = true, bool autoPlay = true, bool loop = false, bool forceRefresh = false, int startPositionMs = 0, String? localUri, bool isAudioOnly = false}) async {
    lastAutoPlay = autoPlay;
    lastRole = role;
    lastStartPositionMs = startPositionMs;
    return BackendPlayResult(slot: slot, videoId: videoId, textureId: 10, playGeneration: 1, durationMs: 60000);
  }
  @override
  Future<bool> pause(String slot) async {
    pauseCalls++;
    return true;
  }
  @override
  Future<bool> resume(String slot) async => true;
  @override
  Future<bool> stop(String slot) async => stopShouldAccept;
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

class _TrackingFakeClient extends InnertubeClient {
  final List<({String state, bool isFinal, double end})> watchtimeCalls = [];
  Completer<PlaybackTrackingInfo?>? trackingGate;
  _TrackingFakeClient() : super(httpClient: MockClient((_) async => http.Response('{}', 200)));

  @override
  bool get isAuthenticated => true;

  @override
  Future<PlaybackTrackingInfo?> fetchPlaybackTracking(String videoId, {required String cpn}) async {
    if (trackingGate != null) return trackingGate!.future;
    return PlaybackTrackingInfo(
      videoId: videoId,
      cpn: cpn,
      playbackUrl: 'https://www.youtube.com/api/stats/playback',
      watchtimeUrl: 'https://www.youtube.com/api/stats/watchtime',
      lengthSeconds: 120,
    );
  }

  @override
  Future<void> reportPlaybackStart({required String playbackUrl, required String cpn, required String videoId, double? lengthSeconds, double currentTimeSeconds = 0}) async {}

  @override
  Future<void> reportWatchtime({required String watchtimeUrl, required String cpn, required String videoId, required double startSeconds, required double endSeconds, double? lengthSeconds, String state = 'playing', bool isFinal = false}) async {
    watchtimeCalls.add((state: state, isFinal: isFinal, end: endSeconds));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('FLT-B3: pausing Watch during pre-play await dispatches autoPlay=false', () async {
    final backend = _Group3FakeBackend();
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

    final notifier = container.read(playerProvider.notifier);
    final playFuture = notifier.playVideo(
      const VideoItem(id: 'v1', title: '1', author: 'A', duration: '1:00', thumbnailUrl: ''),
    );
    await notifier.pause();
    await playFuture;
    expect(backend.lastAutoPlay, isFalse);
  });

  test('FLT-B5: dismissing PiP while not resumed pauses Watch when backgroundPlayMode=off', () async {
    const channel = MethodChannel('com.ktuber/system_player_g3_pip');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isInPipMode') return false;
      if (call.method == 'hasExternalAudio') return false;
      if (call.method == 'isMeteredNetwork') return false;
      return true;
    });
    final pip = PipController(channel: channel);
    final backend = _Group3FakeBackend();
    final service = KtuberPlayerService(backend: backend);
    final client = InnertubeClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
    final container = ProviderContainer(
      overrides: [
        pipControllerProvider.overrideWithValue(pip),
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(() async {
      container.dispose();
      client.dispose();
      await service.dispose();
      pip.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    container.read(settingsProvider.notifier).setBackgroundPlayMode('off');
    container.read(appLifecycleStateProvider.notifier).didChangeAppLifecycleState(AppLifecycleState.paused);
    await container.read(playerProvider.notifier).playVideo(
      const VideoItem(id: 'v1', title: '1', author: 'A', duration: '1:00', thumbnailUrl: ''),
    );
    backend.emit(KtuberPlayerBackend.mainSlot, 'state', {'videoId': 'v1', 'playGeneration': 1, 'status': 'playing'});
    await pumpEventQueue(times: 10);

    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('onPipModeChanged', {'isInPip': true})),
      (_) {},
    );
    await pumpEventQueue(times: 5);
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('onPipModeChanged', {'isInPip': false})),
      (_) {},
    );
    await pumpEventQueue(times: 15);
    expect(backend.pauseCalls, greaterThanOrEqualTo(1));
  });

  test('FLT-B6: PlaybackHistoryReporter deduplicates final ping and flushes pause queued during init', () async {
    final client = _TrackingFakeClient();
    final gate = Completer<PlaybackTrackingInfo?>();
    client.trackingGate = gate;
    final reporter = PlaybackHistoryReporter(client: client, isHistoryPaused: () => false);
    reporter.onPlaybackStarted('vid1', positionMs: 0, durationMs: 120000);
    reporter.onPausedOrCompleted('vid1', positionMs: 5000, durationMs: 120000, completed: true);
    reporter.onPausedOrCompleted('vid1', positionMs: 5000, durationMs: 120000, completed: false);
    gate.complete(const PlaybackTrackingInfo(
      videoId: 'vid1',
      cpn: 'cpn1234567890123',
      playbackUrl: 'https://www.youtube.com/api/stats/playback',
      watchtimeUrl: 'https://www.youtube.com/api/stats/watchtime',
      lengthSeconds: 120,
    ));
    await pumpEventQueue(times: 20);
    expect(client.watchtimeCalls.length, 1);
    expect(client.watchtimeCalls.single.isFinal, isTrue);
    expect(client.watchtimeCalls.single.state, 'ended');
  });

  test('FLT-B7: stop() resets loading state to idle even if native stop returns false during selection', () async {
    final backend = _Group3FakeBackend()..stopShouldAccept = false;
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

    final notifier = container.read(playerProvider.notifier);
    final playFuture = notifier.playVideo(
      const VideoItem(id: 'v1', title: '1', author: 'A', duration: '1:00', thumbnailUrl: ''),
    );
    await notifier.stop();
    await playFuture;
    expect(container.read(playerProvider).status, PlaybackStatus.idle);
    expect(container.read(playerProvider).playbackRate, 1.0);
  });

  test('FLT-B9: bumpConnectivityRevision clears stale cachedMeteredNetwork immediately', () async {
    const channel = MethodChannel('com.ktuber/system_player_g3_net');
    var metered = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isMeteredNetwork') return metered;
      return true;
    });
    final pip = PipController(channel: channel);
    addTearDown(() {
      pip.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    expect(await pip.isMeteredNetwork(), isFalse);
    expect(pip.cachedMeteredNetwork, isFalse);
    metered = true;
    pip.bumpConnectivityRevision();
    expect(pip.cachedMeteredNetwork, isNull);
    expect(await pip.isMeteredNetwork(), isTrue);
  });

  test('FLT-B10: previousEntry preserves playlist at index 0 and wraps on repeatMode.all', () {
    final queue = PlaybackQueueNotifier();
    const a = VideoItem(id: 'a', title: 'A', author: '', duration: '1:00', thumbnailUrl: '');
    const b = VideoItem(id: 'b', title: 'B', author: '', duration: '1:00', thumbnailUrl: '');
    const c = VideoItem(id: 'c', title: 'C', author: '', duration: '1:00', thumbnailUrl: '');
    queue.playSingle(a);
    queue.playList([const QueueEntry(video: b), const QueueEntry(video: c)], sourceType: QueueSourceType.playlist);
    expect(queue.previousEntry(), isNull);
    expect(queue.state.items.length, 2);
    expect(queue.state.items.first.video.id, 'b');

    queue.setRepeatMode(QueueRepeatMode.all);
    expect(queue.previousEntry()?.video.id, 'c');
  });

  test('FLT-B11: retryCurrentVideo retries native-resolved live video at 0ms with role=live', () async {
    final backend = _Group3FakeBackend();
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

    final notifier = container.read(playerProvider.notifier);
    await notifier.playVideo(const VideoItem(id: 'live1', title: 'L', author: 'A', duration: '', thumbnailUrl: ''));
    backend.emit(KtuberPlayerBackend.mainSlot, 'state', {
      'videoId': 'live1',
      'playGeneration': 1,
      'status': 'error',
      'isLive': true,
      'resolvedLifecycle': 'LIVE_ACTIVE',
      'positionMs': 3600000,
      'errorCode': 'BEHIND_LIVE_WINDOW',
    });
    await pumpEventQueue(times: 10);
    await notifier.retryCurrentVideo();
    expect(backend.lastRole, 'live');
    expect(backend.lastStartPositionMs, 0);
  });

  test('FLT-B13: AndroidMedia3Backend classifies TIMEOUT, ENGINE_DETACHED, and INVALID_ARGS', () async {
    const channel = MethodChannel('com.ktuber.ktuber/media_engine_g3_codes');
    String code = 'TIMEOUT';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: code, message: 'err');
    });
    final backend = AndroidMedia3Backend(methodChannel: channel);
    addTearDown(() async {
      await backend.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    expect((await backend.playVideoWithOutcome(slot: 'main', videoId: 'v1')).kind, PlaybackOutcomeKind.timedOut);
    code = 'ENGINE_DETACHED';
    expect((await backend.playVideoWithOutcome(slot: 'main', videoId: 'v1')).kind, PlaybackOutcomeKind.disconnected);
    code = 'INVALID_ARGS';
    expect((await backend.playVideoWithOutcome(slot: 'main', videoId: 'v1')).kind, PlaybackOutcomeKind.rejected);
  });
}
