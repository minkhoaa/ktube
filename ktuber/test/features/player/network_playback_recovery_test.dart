import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/playback_history_reporter.dart';
import 'package:ktuber/core/navigation/offline_provider.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/playback_diagnostics.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

const video = VideoItem(
  id: 'A',
  title: 'A',
  author: 'a',
  duration: '05:00',
  thumbnailUrl: '',
);
const other = VideoItem(
  id: 'B',
  title: 'B',
  author: 'b',
  duration: '05:00',
  thumbnailUrl: '',
);
const network = {
  'stage': 'playback',
  'terminalFailureKind': 'NETWORK',
  'errorCategory': 'NETWORK_UNAVAILABLE',
  'recoverableNetwork': true,
  'terminalHttpStatus': null,
};

class _Client extends InnertubeClient {
  int authenticatedNext = 0;
  int anonymousNext = 0;
  int tracking = 0;
  Completer<PagedResult<VideoItem>>? related;
  final cursors = <String?>[];

  @override
  InnertubeClient anonymousSession() {
    anonymousNext++;
    final client = _Client();
    addTearDown(client.dispose);
    return client;
  }

  @override
  Future<PlaybackTrackingInfo?> fetchPlaybackTracking(
    String videoId, {
    required String cpn,
  }) async {
    tracking++;
    return null;
  }

  @override
  Future<PagedResult<VideoItem>> getRelatedVideosPage(
    String videoId, {
    String? continuation,
  }) async {
    cursors.add(continuation);
    return related!.future;
  }

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async {
    if (isAuthenticated) authenticatedNext++;
    return WatchNextResponse(
      videoId: videoId,
      title: videoId,
      description: '',
      channelId: 'c',
      channelTitle: 'channel',
      relatedVideos: related == null ? const [] : const [other],
      relatedContinuationToken: related == null ? null : 'page2',
    );
  }

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({
    String? continuation,
  }) async => PagedResult(
    items: [ShortsItem(videoId: 'S', title: 'short')],
  );

  @override
  Future<ShortsItem> enrichShort(ShortsItem item) async => item;
}

class _Events extends EventChannel {
  _Events() : super('test.events');
  final stream = StreamController<dynamic>.broadcast();
  @override
  Stream<dynamic> receiveBroadcastStream([dynamic arguments]) => stream.stream;
}

class _Native extends MethodChannel {
  _Native() : super('test.methods');
  final plays = <Map<Object?, Object?>>[];
  bool failSetup = false;
  bool timeout = false;
  Completer<void>? gate;
  Map<String, dynamic>? snapshot;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'initialize') {
      return {'textureId': 1, 'activeSnapshot': snapshot} as T;
    }
    if (method == 'markWatchPrivate') {
      if (arguments['videoId'] == plays.last['videoId'] &&
          arguments['playGeneration'] == plays.length) {
        snapshot = {
          'videoId': arguments['videoId'],
          'playGeneration': plays.length,
          'privatePlayback': true,
          'status': 'playing',
        };
      }
      return true as T;
    }
    if (method == 'playVideo' || method == 'activatePreparedShort') {
      plays.add(arguments as Map<Object?, Object?>);
      final generation = plays.length;
      if (gate != null) await gate!.future;
      if (failSetup) {
        throw PlatformException(
          code: method == 'playVideo'
              ? 'PLAY_VIDEO_ERROR'
              : 'ACTIVATE_SHORT_ERROR',
          message: 'setup failed',
          details: {
            ...network,
            if (timeout) ...{
              'terminalFailureKind': 'TIMEOUT',
              'errorCategory': 'REQUEST_TIMEOUT',
            },
            'stage': 'extraction',
            'playGeneration': generation,
          },
        );
      }
      return {
            'videoId': arguments['videoId'],
            'playGeneration': generation,
            'sourceAttemptId': 1,
            'durationMs': 300000,
            'isSeekable': true,
            'availableQualities': ['360p', '720p'],
            'selectedQuality': '360p',
            'availableAudioTracks': [
              {'id': 'en', 'displayName': 'English'},
              {'id': 'ja', 'displayName': 'Japanese'},
            ],
            'selectedAudioTrackId': 'en',
          }
          as T;
    }
    return true as T;
  }
}

class _Rig {
  final _Events events = _Events();
  final _Native native = _Native();
  final client = _Client();
  late final service = KtuberPlayerService(
    backend: AndroidMedia3Backend(methodChannel: native, eventChannel: events),
  );
  late final ref = ProviderContainer(
    overrides: [
      playerServiceProvider.overrideWithValue(service),
      innertubeClientProvider.overrideWithValue(client),
    ],
  );
  PlayerNotifier get player => ref.read(playerProvider.notifier);
  KtuberPlayerState get state => ref.read(playerProvider);
  int revision = 0;

  void emit(String type, Map<String, dynamic> data, {int? generation}) {
    events.stream.add({
      'slot': 'main',
      'videoId': 'A',
      'type': type,
      'playGeneration': generation ?? native.plays.length,
      'sourceAttemptId': 1,
      ...data,
    });
  }

  void fail([Map<String, dynamic> diagnostic = network]) => emit('state', {
    'status': 'error',
    'diagnostic': diagnostic,
    'positionMs': 1000,
  });

  Future<void> reconnect() => ref
      .read(networkRecoveryProvider.notifier)
      .recover(RecoveryReason.replacement, ++revision);

  Future<void> playing(WidgetTester tester) async {
    await player.playVideo(video);

    emit('state', {'status': 'playing'});
    emit('firstFrame', {});
    emit('progress', {
      'positionMs': 75000,
      'confirmedPositionMs': 75000,
      'startupConfirmed': true,
    });
    await tester.pump();
  }

  void close() {
    ref.dispose();
    unawaited(events.stream.close());
    unawaited(service.dispose());
    client.dispose();
  }
}

void main() {
  void scenario(String name, Future<void> Function(_Rig, WidgetTester) body) {
    testWidgets(name, (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final rig = _Rig();
      try {
        rig.player;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
        await body(rig, tester);
      } finally {
        rig.close();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
      }
    });
  }

  scenario(
    'confirmed VOD clock, tracks, audio-only and queue survive a fresh slot',
    (r, t) async {
      await r.playing(t);
      await r.player.setQuality('720p', fixedMode: true);
      await r.player.setAudioTrack(r.state.availableAudioTracks.last);
      await r.player.setAudioOnlyMode(true);

      await r.player.toggleLoop(true);
      await t.pump();
      final queue = r.ref.read(playbackQueueProvider);
      r.fail();
      await t.pump();
      expect(r.state.status, PlaybackStatus.error);
      await r.reconnect();
      await t.pump();
      expect(r.native.plays, hasLength(2));
      final call = r.native.plays.last;
      expect(call['startPositionMs'], 75000);
      expect(call['preferredQualityHeight'], 720);
      expect(call['preferredAudioLanguage'], 'ja');
      expect(call['fixedQuality'], true);
      expect(call['isAudioOnly'], true);
      expect(call['loop'], true);
      expect(r.ref.read(playbackQueueProvider), same(queue));
      r.emit('state', {'status': 'playing'});
      r.emit('firstFrame', {});
      r.emit('progress', {'positionMs': 77000, 'confirmedPositionMs': 77000});
      r.emit('state', {'status': 'error'}, generation: 1);
      await t.pump();
      expect(r.state.isPlaying, true);
      expect(r.state.lastDiagnostic, isNull);
      expect(r.state.position.inSeconds, 77);
      expect(r.state.selectedAudioTrack?.id, 'ja');
      expect(r.state.selectedQuality, '720p');
      expect(r.state.isFirstFrameRendered, true);
    },
  );

  scenario(
    'reattachment adopts retained generation and rejects old terminal events',
    (r, t) async {
      final events = _Events();
      final native = _Native()
        ..snapshot = {
          'playGeneration': 23,
          'videoId': 'A',
          'status': 'playing',
          'positionMs': 75000,
          'networkRetries': 1,
          'privatePlayback': true,
        };
      final service = KtuberPlayerService(
        backend: AndroidMedia3Backend(
          methodChannel: native,
          eventChannel: events,
        ),
      );
      await service.initialize();
      expect(service.restoredPrivatePlayback, true);
      expect(service.restoredNetworkRetries, 1);
      events.stream.add({
        'type': 'state',
        'videoId': 'A',
        'status': 'error',
        'playGeneration': 22,
      });
      events.stream.add({
        'type': 'progress',
        'videoId': 'A',
        'positionMs': 78000,
        'playGeneration': 23,
      });
      await t.pump();
      expect(service.state.isPlaying, true);
      expect(service.state.position.inSeconds, 78);
      expect(native.plays, isEmpty);
      unawaited(events.stream.close());
      unawaited(service.dispose());
    },
  );

  for (final code in [
    'HTTP_429',
    'VERIFICATION_REQUIRED',
    'UNAVAILABLE',
    'UNSUPPORTED_PRESENTATION',
    'LOGIN_REQUIRED',
    'DECODER_UNAVAILABLE',
  ]) {
    scenario('no reconnect for $code', (r, t) async {
      await r.playing(t);
      r.fail({
        'errorCategory': code,
        'stage': 'extraction',
        'recoverableNetwork': false,
      });
      await t.pump();
      await r.reconnect();
      await t.pump();
      expect(r.native.plays, hasLength(1));
      expect(r.state.status, PlaybackStatus.error);
    });
  }

  scenario('pending seek wins over the terminal position and confirmed clock', (
    r,
    t,
  ) async {
    await r.playing(t);
    await r.player.seek(const Duration(seconds: 125));
    r.fail();
    await t.pump();
    await r.reconnect();
    await t.pump();
    expect(r.native.plays.last['startPositionMs'], 125000);
  });

  scenario('mid-play privacy survives a new authenticated Flutter scope', (
    r,
    t,
  ) async {
    r.client.setAuthCredentials(cookie: 'test', sapisid: 'test');
    await r.playing(t);
    expect(r.client.authenticatedNext, 1);
    expect(r.native.plays.single['privatePlayback'], false);
    r.ref.read(incognitoModeProvider.notifier).state = true;
    await t.pump();
    expect(r.native.snapshot?['privatePlayback'], true);

    final restored = _Rig();
    try {
      restored.native.snapshot = r.native.snapshot;
      restored.client.setAuthCredentials(cookie: 'test', sapisid: 'test');
      restored.player;
      await t.pump();
      expect(restored.ref.read(incognitoModeProvider), isFalse);
      expect(restored.service.restoredPrivatePlayback, isTrue);
      expect(restored.player.privatePlayback, isTrue);
      expect(restored.client.isAuthenticated, isTrue);
      restored.emit('firstFrame', {}, generation: 1);
      restored.emit('progress', {
        'positionMs': 75000,
        'confirmedPositionMs': 75000,
      }, generation: 1);
      await t.pump();
      expect(restored.state.watchNextData?.videoId, 'A');
      expect(restored.client.anonymousNext, greaterThan(0));
      expect(restored.client.authenticatedNext, 0);
      expect(restored.client.tracking, 0);
    } finally {
      restored.close();
    }
  });

  scenario('in-flight related page keeps its cursor across playback retry', (
    r,
    t,
  ) async {
    r.client.related = Completer();
    await r.playing(t);
    final pending = r.player.loadMoreRelated();
    expect(r.state.watchNextData?.loadingRelated, true);
    r.fail();
    await t.pump();
    await r.reconnect();
    await t.pump();
    expect(r.native.plays, hasLength(2));
    r.client.related!.complete(
      const PagedResult(items: [video], continuationToken: 'page3'),
    );
    await pending;
    expect(r.state.watchNextData?.loadingRelated, false);
    expect(r.state.watchNextData?.relatedVideos.map((v) => v.id), ['B', 'A']);
    r.client.related = Completer()..complete(const PagedResult(items: []));
    await r.player.loadMoreRelated();
    expect(r.client.cursors, ['page2', 'page3']);
    expect(r.state.watchNextData?.loadingRelated, false);
    expect(r.state.watchNextData?.relatedContinuationToken, isNull);
  });

  for (final shorts in [false, true]) {
    scenario('late extraction timeout catches up once, shorts=$shorts', (
      r,
      t,
    ) async {
      await r.reconnect();
      r.native
        ..failSetup = true
        ..timeout = true
        ..gate = Completer();
      if (shorts) r.ref.read(activeTabIndexProvider.notifier).state = 1;
      final play = shorts
          ? r.ref.read(shortsProvider.notifier).setActive(true)
          : r.player.playVideo(video);
      await t.pump();
      expect(r.native.plays, hasLength(1));
      await r.reconnect();
      await t.pump(const Duration(seconds: 5));
      expect(r.native.plays, hasLength(1));
      final first = r.native.gate!;
      r.native.gate = Completer();
      first.complete();
      await play;
      await t.pump();
      expect(r.native.plays, hasLength(2));
      expect(r.native.plays.last['forceRefresh'], true);
      await r.reconnect();
      await t.pump(const Duration(seconds: 5));
      expect(r.native.plays, hasLength(2));
      r.native.gate!.complete();
      await t.pump();
      expect(r.native.plays, hasLength(3));
      await r.reconnect();
      await t.pump();
      expect(r.native.plays, hasLength(3));
    });
  }

  for (final mode in ['always', 'off', 'PiP']) {
    scenario('attached background reconnect honors mode=$mode', (r, t) async {
      const control = MethodChannel('ktuber/connectivity_control');
      const events = EventChannel('ktuber/connectivity');
      final messenger = t.binding.defaultBinaryMessenger;
      late MockStreamHandlerEventSink sink;
      var revision = 0;
      Map<String, Object?> snapshot(int? handle) => {
        'revision': ++revision,
        'hasDefaultNetwork': handle != null,
        'networkHandle': handle,
        'validated': handle != null,
        'monitoringActive': true,
      };
      messenger.setMockMethodCallHandler(control, (_) async => snapshot(2));
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, stream) {
            sink = stream;
          },
        ),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(control, null);
        messenger.setMockStreamHandler(events, null);
      });
      r.ref.read(offlineProvider);
      r.ref
          .read(settingsProvider.notifier)
          .setBackgroundPlayMode(mode == 'PiP' ? 'off' : mode);
      await r.playing(t);
      if (mode == 'PiP') {
        await messenger.handlePlatformMessage(
          'com.ktuber/system_player',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onPipModeChanged', true),
          ),
          (_) {},
        );
        await t.pump();
      }
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      sink.success(snapshot(null));
      r.fail();
      await t.pump(const Duration(seconds: 1));
      expect(r.native.plays, hasLength(1));
      sink.success(snapshot(2));
      await t.pump();
      expect(r.ref.read(networkRecoveryProvider)?.isForeground, false);
      expect(r.native.plays, hasLength(mode == 'off' ? 1 : 2));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(r.native.plays, hasLength(mode == 'off' ? 1 : 2));
    });
  }

  scenario('private occurrence stays private after incognito is disabled', (
    r,
    t,
  ) async {
    r.ref.read(incognitoModeProvider.notifier).state = true;
    await r.playing(t);
    r.ref.read(incognitoModeProvider.notifier).state = false;
    r.fail();
    await t.pump();
    await r.reconnect();
    await t.pump();
    expect(r.native.plays, hasLength(2));
    expect(r.player.privatePlayback, true);
    expect(r.native.plays.last['privatePlayback'], true);
  });

  scenario('live retry resolves the edge, never an expired timestamp', (
    r,
    t,
  ) async {
    await r.playing(t);
    r.emit('timeline', {'isLive': true, 'resolvedLifecycle': 'LIVE_ACTIVE'});
    r.fail();
    await t.pump();
    await r.reconnect();
    await t.pump();
    expect(r.native.plays.last['startPositionMs'], 0);
    expect(r.native.plays.last['role'], 'live');
  });

  for (final command in [
    'pause',
    'stop',
    'B',
    'ABA',
    'offline',
    'shorts',
    'sleep',
    'native pause',
    'session pause after error',
    'background disabled',
  ]) {
    scenario('no automatic replay after $command', (r, t) async {
      await r.player.playVideo(
        video,
        localUri: command == 'offline' ? 'file:///a.mp4' : null,
      );
      if (command == 'native pause') r.emit('state', {'status': 'paused'});
      r.fail();
      await t.pump();
      switch (command) {
        case 'pause':
          await r.player.pause();
        case 'stop':
          await r.player.stop();
        case 'B':
          await r.player.playVideo(other);
        case 'ABA':
          await r.player.playVideo(other);
          await r.player.playVideo(video);
        case 'shorts':
          r.ref.read(playbackOwnerProvider.notifier).state =
              PlaybackOwner.shorts;
        case 'session pause after error':
          r.emit('recoveryCancelled', {});
          await t.pump();
        case 'background disabled':
          r.ref.read(settingsProvider.notifier).setBackgroundPlayMode('off');
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await t.pump();
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        case 'sleep':
          r.player.setSleepTimer(const Duration(seconds: 1));
          await t.pump(const Duration(seconds: 1));
      }
      final count = r.native.plays.length;
      await r.reconnect();
      await t.pump();
      expect(r.native.plays, hasLength(count));
    });
  }

  scenario('queued recovery is revoked by stop before dispatch', (r, t) async {
    await r.playing(t);
    r.fail();
    await t.pump();
    unawaited(r.reconnect());
    await r.player.stop();
    await t.pump();
    expect(r.native.plays, hasLength(1));
  });

  scenario('pre-dispatch A to B to A fences the first A', (r, t) async {
    await r.playing(t);
    r.fail();
    await t.pump();
    unawaited(r.reconnect());
    final b = r.player.playVideo(other);
    final a = r.player.playVideo(video);
    await Future.wait([a, b]);
    await t.pump();
    expect(
      r.native.plays.where((call) => call['forceRefresh'] == true),
      isEmpty,
    );
    expect(r.state.currentVideo?.id, 'A');
  });

  scenario('method failure and flapping share a two-retry occurrence budget', (
    r,
    t,
  ) async {
    r.native.failSetup = true;
    await r.player.playVideo(video);
    await t.pump();
    expect(r.state.lastDiagnostic?.isAutoRecoverableNetworkFailure, true);
    r.native.gate = Completer<void>();
    await r.reconnect();
    await t.pump();
    await r.reconnect();
    await t.pump();
    expect(r.native.plays, hasLength(2));
    r.native.gate!.complete();
    await t.pump();
    for (int i = 0; i < 5; i++) {
      await r.reconnect();
      await t.pump();
    }
    expect(r.native.plays, hasLength(3));
  });

  for (final active in [true, false]) {
    scenario('Shorts extraction failure: active=$active', (r, t) async {
      r.native.failSetup = true;
      r.ref.read(activeTabIndexProvider.notifier).state = 1;
      final shorts = r.ref.read(shortsProvider.notifier);
      await shorts.setActive(true);
      await t.pump();
      expect(
        r.service.shortsState.lastDiagnostic?.isAutoRecoverableNetworkFailure,
        true,
      );
      if (!active) await shorts.setActive(false);
      r.native.failSetup = false;
      await r.reconnect();
      await t.pump();
      expect(r.native.plays, hasLength(active ? 2 : 1));
      expect(r.native.plays.last['videoId'], 'S');
      expect(r.ref.read(activeTabIndexProvider), 1);
      if (active) {
        expect(r.native.plays.last['forceRefresh'], true);
        expect(r.service.shortsState.lastDiagnostic, isNull);
        expect(r.ref.read(shortsProvider).errorMessage, isNull);
      }
    });
  }

  for (final background in [true, false]) {
    scenario('Shorts runtime event, background=$background', (r, t) async {
      r.ref.read(activeTabIndexProvider.notifier).state = 1;
      await r.ref.read(shortsProvider.notifier).setActive(true);
      const short = {'slot': 'shorts', 'videoId': 'S'};
      r.emit('state', {...short, 'status': 'playing'});
      r.emit('state', {...short, 'status': 'error', 'diagnostic': network});
      await t.pump();
      if (background) {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }
      await r.reconnect();
      await t.pump();
      expect(r.native.plays, hasLength(background ? 1 : 2));
      if (background) {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      } else {
        r.emit('state', {...short, 'status': 'playing'});
        await t.pump();
        expect(r.ref.read(shortsProvider).isPlaying, true);
      }
    });
  }

  for (final mode in [
    'stall',
    'progress',
    'seek',
    'pause',
    'surface',
    'replacement',
    'no network',
  ]) {
    scenario('post-start buffering: $mode', (r, t) async {
      await r.playing(t);
      r.emit('state', {'status': 'loading', 'playWhenReady': true});
      await t.pump();
      if (mode != 'no network') await r.reconnect();
      await t.pump(const Duration(seconds: 7));
      expect(r.native.plays, hasLength(1));
      switch (mode) {
        case 'progress':
          r.emit('progress', {
            'positionMs': 76000,
            'confirmedPositionMs': 76000,
          });
        case 'seek':
          await r.player.seek(const Duration(seconds: 90));
        case 'pause':
          await r.player.pause();
        case 'surface':
          r.emit('surfaceReadiness', {
            'surfaceEpoch': 2,
            'isFirstFrameRendered': false,
          });
        case 'replacement':
          r.emit('state', {'status': 'loading', 'replacingSource': true});
      }
      await t.pump();
      await t.pump(const Duration(seconds: 3));
      expect(r.native.plays, hasLength(mode == 'stall' ? 2 : 1));
      if (mode == 'stall') {
        r.emit('state', {'status': 'playing'});
        r.emit('firstFrame', {});
        r.emit('state', {'status': 'loading', 'startupConfirmed': true});
        await t.pump();
        await r.reconnect();
        await t.pump(const Duration(seconds: 10));
        expect(r.native.plays, hasLength(2));
      }
    });
  }

  test(
    'manual retry, HTTP, access, decoder and timeout labels cannot grant autoplay',
    () {
      for (final code in [
        'HTTP_429',
        'VERIFICATION_REQUIRED',
        'LOGIN_REQUIRED',
        'AUTH_REQUIRED',
        'UNAVAILABLE',
        'UNPLAYABLE',
        'MEDIA_ACCESS_DENIED',
        'UNSUPPORTED_PRESENTATION',
        'DECODER_UNAVAILABLE',
        'STARTUP_STALLED',
        'TIMED_OUT',
      ]) {
        final diag = PlaybackDiagnostic.fromError(
          errorCode: code,
          diagnosticData: network,
        );
        expect(diag.isAutoRecoverableNetworkFailure, false, reason: code);
      }
      for (final status in [401, 403, 404, 410, 429, 500]) {
        final diag = PlaybackDiagnostic.fromError(
          diagnosticData: {...network, 'terminalHttpStatus': status},
        );
        expect(diag.isAutoRecoverableNetworkFailure, false);
      }
      expect(
        PlaybackDiagnostic.fromError(
          errorMessage: 'timed out',
        ).isAutoRecoverableNetworkFailure,
        false,
      );
    },
  );
}
