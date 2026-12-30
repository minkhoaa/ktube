import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/player_state.dart';

class BackendCall {
  final String method;
  final Map<String, dynamic> args;
  BackendCall(this.method, this.args);
}

class FakeKtuberPlayerBackend extends KtuberPlayerBackend {
  final StreamController<BackendPlayerEvent> eventController =
      StreamController<BackendPlayerEvent>.broadcast();
  final List<BackendCall> calls = [];
  int nextMainTextureId = 101;
  int nextShortsTextureId = 202;
  int nextShortsStandbyTextureId = 303;
  Future<BackendPlayResult?> Function(String slot, String videoId)? onPlayVideo;
  Future<PreparedShortResult?> Function(String videoId)? onPrepareNextShort;
  Future<PlayVideoResult?> Function(String videoId)? onActivatePreparedShort;
  Future<bool> Function(String slot)? onPause;
  Future<bool> Function(String slot)? onStop;
  Future<bool> Function(String slot, int positionMs)? onSeek;
  bool acceptSelection = true;
  bool renderWatchFrameOnPlay = false;

  @override
  Stream<BackendPlayerEvent> get events => eventController.stream;

  void emit(String slot, String type, Map<String, dynamic> data) {
    eventController.add(
      BackendPlayerEvent(
        slot: slot,
        type: type,
        data: {'slot': slot, 'type': type, ...data},
      ),
    );
  }

  @override
  Future<BackendInitResult> initialize(String slot) async {
    calls.add(BackendCall('initialize', {'slot': slot}));
    return BackendInitResult(
      textureId:
          slot == KtuberPlayerBackend.shortsSlot
              ? nextShortsTextureId
              : nextMainTextureId,
      transport: 'http_engine_h3',
      hwAv1: true,
      hwVp9: true,
    );
  }

  @override
  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    calls.add(BackendCall('prefetchPointerDown', {
      'videoId': videoId,
      'role': role,
      'preferVietnameseAudio': preferVietnameseAudio,
      'preferredQualityHeight': preferredQualityHeight,
    }));
    return true;
  }

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    calls.add(
      BackendCall('prefetchWatch', {
        'videoIds': List<String>.from(videoIds),
        'precacheFirst': precacheFirst,
        'roles': roles,
        'preferVietnameseAudio': preferVietnameseAudio,
        'preferredQualityHeight': preferredQualityHeight,
      }),
    );
    return true;
  }

  @override
  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async {
    calls.add(BackendCall('preloadShorts', {'videoIds': videoIds}));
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
    calls.add(
      BackendCall('prepareNextShort', {
        'videoId': videoId,
        'title': title,
        'author': author,
        'thumbnailUrl': thumbnailUrl,
        'preferVietnameseAudio': preferVietnameseAudio,
      }),
    );
    if (onPrepareNextShort != null) {
      return onPrepareNextShort!(videoId);
    }
    return PreparedShortResult(
      textureId: nextShortsStandbyTextureId,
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
    bool forceRefresh = false,
  }) async {
    calls.add(
      BackendCall('activatePreparedShort', {
        'videoId': videoId,
        'title': title,
        'author': author,
        'thumbnailUrl': thumbnailUrl,
        'preferVietnameseAudio': preferVietnameseAudio,
        'loop': loop,
        'forceRefresh': forceRefresh,
      }),
    );
    if (onActivatePreparedShort != null) {
      return onActivatePreparedShort!(videoId);
    }
    return PlayVideoResult(
      videoId: videoId,
      textureId: nextShortsTextureId,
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
  }) async {
    calls.add(
      BackendCall('playVideo', {
        'slot': slot,
        'videoId': videoId,
        'role': role,
        'title': title,
        'author': author,
        'thumbnailUrl': thumbnailUrl,
        'preferredQualityHeight': preferredQualityHeight,
        'preferVietnameseAudio': preferVietnameseAudio,
        'autoPlay': autoPlay,
        'loop': loop,
        'startPositionMs': startPositionMs,
        'localUri': localUri,
      }),
    );
    if (onPlayVideo != null) {
      return onPlayVideo!(slot, videoId);
    }
    if (renderWatchFrameOnPlay && slot == KtuberPlayerBackend.mainSlot) {
      emit(slot, 'firstFrame', {'videoId': videoId, 'textureId': nextMainTextureId});
    }
    return BackendPlayResult(
      videoId: videoId,
      durationMs: 212000,
      selectedQuality: 'Auto',
      selectedAudioTrackId: 'vi.3',
      availableQualities: const ['Auto', '2160p', '1080p', '720p', '480p'],
      availableAudioTracks: const [
        AudioTrack(
          id: 'vi.3',
          displayName: 'Vietnamese',
          languageCode: 'vi',
          isAutoDubbed: true,
        ),
        AudioTrack(
          id: 'en.4',
          displayName: 'English',
          languageCode: 'en',
          isDefault: true,
        ),
      ],
      captionTracks: const [
        CaptionTrack(
          languageCode: 'vi',
          name: 'Vietnamese',
          url: 'https://www.youtube.com/api/timedtext?lang=vi',
        ),
      ],
      clientUsed: 'IOS_20_10_4',
      protocol: 'h3',
    );
  }

  @override
  Future<bool> pause(String slot) async {
    calls.add(BackendCall('pause', {'slot': slot}));
    if (onPause != null) return onPause!(slot);
    return true;
  }

  @override
  Future<bool> resume(String slot) async {
    calls.add(BackendCall('resume', {'slot': slot}));
    return true;
  }

  @override
  Future<bool> stop(String slot) async {
    calls.add(BackendCall('stop', {'slot': slot}));
    return onStop?.call(slot) ?? true;
  }

  @override
  Future<bool> previewSeek(
    String videoId,
    int generation,
    int? positionMs,
  ) async {
    calls.add(
      BackendCall('previewSeek', {
        'videoId': videoId,
        'playGeneration': generation,
        'positionMs': positionMs,
      }),
    );
    return true;
  }

  @override
  Future<bool> seekTo(String slot, int positionMs) async {
    calls.add(BackendCall('seekTo', {'slot': slot, 'positionMs': positionMs}));
    return onSeek?.call(slot, positionMs) ?? true;
  }

  @override
  Future<bool> setPlaybackRate(String slot, double rate) async {
    calls.add(BackendCall('setPlaybackRate', {'slot': slot, 'rate': rate}));
    return true;
  }

  @override
  Future<bool> setLooping(String slot, bool looping) async {
    calls.add(BackendCall('setLooping', {'slot': slot, 'looping': looping}));
    return true;
  }

  @override
  Future<bool> setVolume(String slot, double volume) async {
    calls.add(BackendCall('setVolume', {'slot': slot, 'volume': volume}));
    return true;
  }

  @override
  Future<bool> setQuality(
    String slot,
    int maxHeight, {
    bool fixedMode = false,
  }) async {
    calls.add(
      BackendCall('setQuality', {
        'slot': slot,
        'maxHeight': maxHeight,
        'fixedMode': fixedMode,
      }),
    );
    return acceptSelection;
  }

  @override
  Future<bool> setAudioTrack(
    String slot, {
    String? languageCode,
    String? trackId,
  }) async {
    calls.add(
      BackendCall('setAudioTrack', {
        'slot': slot,
        'languageCode': languageCode,
        'trackId': trackId,
      }),
    );
    return acceptSelection;
  }

  @override
  Future<bool> setAudioOnlyMode(String slot, bool enabled) async {
    calls.add(BackendCall('setAudioOnlyMode', {'slot': slot, 'enabled': enabled}));
    return acceptSelection;
  }

  @override
  Future<Map<String, dynamic>> setEqualizer(
    String slot,
    List<double> gainsDb, {
    int bassBoostStrength = 0,
    int virtualizerStrength = 0,
  }) => setAudioEffects(
    slot,
    gainsDb,
    bassBoostStrength: bassBoostStrength,
    virtualizerStrength: virtualizerStrength,
  );

  @override
  Future<Map<String, dynamic>> setAudioEffects(
    String slot,
    List<double> gainsDb, {
    int bassBoostStrength = 0,
    int virtualizerStrength = 0,
    int loudnessGainMb = 0,
  }) async {
    calls.add(
      BackendCall('setEqualizer', {
        'slot': slot,
        'gainsDb': gainsDb,
        'bassBoostStrength': bassBoostStrength,
        'virtualizerStrength': virtualizerStrength,
        'loudnessGainMb': loudnessGainMb,
      }),
    );
    return {'applied': true};
  }

  @override
  Future<bool> setSkipSilence(String slot, bool enabled) async {
    calls.add(BackendCall('setSkipSilence', {'slot': slot, 'enabled': enabled}));
    return true;
  }

  @override
  Future<Map<String, dynamic>> getTelemetry(String slot) async {
    calls.add(BackendCall('getTelemetry', {'slot': slot}));
    return {'ttffMs': 240, 'protocol': 'h3'};
  }

  @override
  Future<bool> disposeSlot(String slot) async {
    calls.add(BackendCall('disposeSlot', {'slot': slot}));
    return true;
  }

  @override
  Future<void> dispose() async {
    calls.add(BackendCall('dispose', {}));
    if (!eventController.isClosed) {
      await eventController.close();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sampleVideo = VideoItem(
    id: 'vid_main_1',
    title: 'Sample Video',
    author: 'KTuber',
    duration: '3:32',
    thumbnailUrl: 'https://i.ytimg.com/vi/vid_main_1/hqdefault.jpg',
  );

  testWidgets('scrub hints debounce and never seek or cross plays', (t) async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    var generation = 0;
    backend.onPlayVideo = (_, id) async =>
        BackendPlayResult(
          videoId: id,
          playGeneration: ++generation,
          durationMs: 212000,
        );
    await service.playVideoById(sampleVideo);
    backend.emit('main', 'progress', {
      'videoId': sampleVideo.id,
      'playGeneration': 1,
      'positionMs': 12000,
      'bufferedPositionMs': 42000,
      'durationMs': 212000,
    });
    await t.pump();
    final hints = backend.calls.where((call) => call.method == 'previewSeek');
    void preview(int seconds) =>
        service.previewSeek(sampleVideo.id, Duration(seconds: seconds));

    preview(30);
    await t.pump(const Duration(milliseconds: 200));
    preview(60);
    await t.pump(const Duration(milliseconds: 130));
    preview(80);
    await t.pump(const Duration(milliseconds: 149));
    expect(hints, isEmpty);
    await t.pump(const Duration(milliseconds: 1));
    expect(hints.single.args, {
      'videoId': sampleVideo.id,
      'playGeneration': 1,
      'positionMs': 80000,
    });
    expect(service.state.position, const Duration(seconds: 12));
    expect(service.pendingSeekTarget, isNull);
    preview(90);
    expect(hints.last.args['positionMs'], isNull);
    await service.playVideoById(sampleVideo);
    await t.pump(const Duration(milliseconds: 200));
    expect(hints, hasLength(2));
    expect(backend.calls.where((c) => c.method == 'seekTo'), isEmpty);

    preview(150);
    await t.pump(const Duration(milliseconds: 150));
    expect(hints.last.args['playGeneration'], 2);
    await service.seekTo(const Duration(seconds: 150));
    expect(hints.last.args['positionMs'], isNull);
    expect(backend.calls.where((c) => c.method == 'seekTo'), hasLength(1));
  });

  test('latest watch seek wins and native progress beats an older ACK', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    await service.playVideoById(sampleVideo);
    backend.emit('main', 'state', {'status': 'playing'});
    backend.emit('main', 'progress', {
      'positionMs': 12000,
      'durationMs': 120000,
      'confirmedPositionMs': 12000,
    });
    await Future<void>.delayed(Duration.zero);

    final first = Completer<bool>();
    final second = Completer<bool>();
    backend.onSeek = (_, targetMs) => targetMs == 20000
        ? first.future
        : second.future;
    final older = service.seekTo(const Duration(seconds: 20));
    final newer = service.seekTo(const Duration(seconds: 999));
    expect(backend.calls.last.args['positionMs'], 120000);
    expect(service.pendingSeekTarget, const Duration(seconds: 120));

    backend.emit('main', 'progress', {
      'positionMs': 119000,
      'durationMs': 120000,
      'confirmedPositionMs': null,
    });
    await Future<void>.delayed(Duration.zero);
    second.complete(true);
    expect(await newer, isTrue);
    expect(service.state.position, const Duration(seconds: 119));
    first.complete(true);
    expect(await older, isFalse);
    expect(service.state.position, const Duration(seconds: 119));
    expect(service.confirmedPosition, const Duration(seconds: 12));
    expect(service.pendingSeekTarget, const Duration(seconds: 120));

    backend.emit('main', 'progress', {
      'positionMs': 20050,
      'durationMs': 120000,
      'confirmedPositionMs': 20050,
      'confirmedSeekTargetMs': 20000,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.pendingSeekTarget, const Duration(seconds: 120));

    backend.emit('main', 'progress', {
      'positionMs': 119980,
      'durationMs': 120000,
      'confirmedPositionMs': 119980,
      'confirmedSeekTargetMs': 120000,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.confirmedPosition, const Duration(milliseconds: 119980));
    expect(service.pendingSeekTarget, isNull);
  });

  test('confirmed progress pairs position and duration from the same callback', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    await service.playVideoById(sampleVideo);
    expect(service.state.duration, const Duration(seconds: 212));
    expect(service.confirmedPlaybackProgress, isNull);

    backend.emit('main', 'state', {'status': 'playing'});
    backend.emit('main', 'progress', {
      'positionMs': 30000,
      'durationMs': 60000,
      'confirmedPositionMs': 30000,
    });
    await Future<void>.delayed(Duration.zero);
    final sample = service.confirmedPlaybackProgress!;
    expect(sample.videoId, sampleVideo.id);
    expect(sample.position, const Duration(seconds: 30));
    expect(sample.duration, const Duration(seconds: 60));

    backend.emit('main', 'progress', {
      'positionMs': 31000,
      'durationMs': 90000,
      'confirmedPositionMs': null,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.duration, const Duration(seconds: 90));
    expect(service.confirmedPlaybackProgress, same(sample));
    expect(service.confirmedPosition, const Duration(seconds: 30));

    backend.emit('main', 'progress', {
      'positionMs': 30000,
      'durationMs': 70000,
      'confirmedPositionMs': 30000,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.confirmedPlaybackProgress?.duration, const Duration(seconds: 70));

    backend.emit('main', 'progress', {
      'positionMs': 32000,
      'durationKnown': false,
      'resolvedLifecycle': 'LIVE_ACTIVE',
      'isLive': true,
      'confirmedPositionMs': 32000,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.confirmedPlaybackProgress?.duration, Duration.zero);
    expect(service.confirmedPlaybackProgress?.isLive, isTrue);

    await service.playVideoById(sampleVideo);
    expect(service.confirmedPlaybackProgress, isNull);
  });

  test('terminal seek error retains intent but late ACK cannot move playhead', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    await service.playVideoById(sampleVideo);
    backend.emit('main', 'state', {'status': 'playing'});
    backend.emit('main', 'progress', {
      'positionMs': 12050,
      'durationMs': 212000,
      'confirmedPositionMs': 12050,
    });
    await Future<void>.delayed(Duration.zero);

    final reply = Completer<bool>();
    backend.onSeek = (_, _) => reply.future;
    final seek = service.seekTo(const Duration(seconds: 90));
    backend.emit('main', 'state', {
      'status': 'error',
      'errorCode': 'HTTP_403',
      'errorMessage': 'HTTP 403',
      'positionMs': 88000,
    });
    backend.emit('main', 'progress', {
      'positionMs': 90010,
      'confirmedPositionMs': 90010,
      'confirmedSeekTargetMs': 90000,
    });
    await Future<void>.delayed(Duration.zero);
    reply.complete(true);
    expect(await seek, isFalse);
    expect(service.state.status, PlaybackStatus.error);
    expect(service.state.position, const Duration(seconds: 88));
    expect(service.confirmedPosition, const Duration(milliseconds: 12050));
    expect(service.pendingSeekTarget, const Duration(seconds: 90));

    await service.playVideoById(sampleVideo);
    expect(service.confirmedPosition, isNull);
    expect(service.pendingSeekTarget, isNull);
  });

  test('EOF is reversible within the same native generation', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    backend.onPlayVideo = (_, id) async =>
        BackendPlayResult(videoId: id, playGeneration: 77, durationMs: 212000);
    await service.playVideoById(sampleVideo);
    final tag = {'videoId': sampleVideo.id, 'playGeneration': 77};
    backend.emit('main', 'state', {...tag, 'status': 'completed'});
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, PlaybackStatus.completed);

    expect(await service.seekTo(Duration.zero), isTrue);
    expect(await service.resume(), isTrue);
    backend.emit('main', 'state', {...tag, 'status': 'playing'});
    backend.emit('main', 'progress', {
      ...tag,
      'positionMs': 2400,
      'durationMs': 212000,
      'confirmedPositionMs': 2400,
      'confirmedSeekTargetMs': 0,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, PlaybackStatus.playing);
    expect(service.state.position, const Duration(milliseconds: 2400));
    expect(service.pendingSeekTarget, isNull);

    backend.emit('main', 'state', {...tag, 'status': 'completed'});
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, PlaybackStatus.completed);

    backend.emit('main', 'state', {...tag, 'status': 'error'});
    backend.emit('main', 'state', {...tag, 'status': 'playing'});
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, PlaybackStatus.error);
  });

  test('Shorts latest seek wins and clamps the duration and zero bounds', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    await service.playShort('short_seek');
    backend.emit('shorts', 'state', {'status': 'paused'});
    backend.emit('shorts', 'progress', {
      'positionMs': 10000,
      'durationMs': 30000,
    });
    await Future<void>.delayed(Duration.zero);

    final first = Completer<bool>();
    final second = Completer<bool>();
    backend.onSeek = (_, targetMs) => targetMs == 30000
        ? first.future
        : second.future;
    final older = service.seekShort('short_seek', const Duration(seconds: 50));
    expect(backend.calls.last.args['positionMs'], 30000);
    final newer = service.seekShort('short_seek', const Duration(seconds: -5));
    expect(backend.calls.last.args['positionMs'], 0);
    second.complete(true);
    expect(await newer, isTrue);
    first.complete(true);
    expect(await older, isFalse);
    expect(service.shortsState.position, Duration.zero);
    expect(service.state.status, PlaybackStatus.idle);
  });

  test('same-generation stale source callbacks cannot roll back playback', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    backend.onPlayVideo = (_, id) async =>
        BackendPlayResult(videoId: id, playGeneration: 77);
    await service.playVideoById(sampleVideo);
    final tag = {
      'videoId': sampleVideo.id,
      'playGeneration': 77,
      'surfaceEpoch': 1,
    };
    backend.emit('main', 'state', {
      ...tag,
      'status': 'playing',
      'sourceAttemptId': 2,
      'windowRevision': 3,
    });
    backend.emit('main', 'progress', {
      ...tag,
      'sourceAttemptId': 2,
      'windowRevision': 3,
      'positionMs': 10000,
      'confirmedPositionMs': 10000,
    });
    backend.emit('main', 'progress', {
      ...tag,
      'sourceAttemptId': 1,
      'windowRevision': 2,
      'positionMs': 80000,
      'confirmedPositionMs': 80000,
    });
    backend.emit('main', 'state', {
      ...tag,
      'sourceAttemptId': 1,
      'windowRevision': 2,
      'status': 'error',
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.sourceAttemptId, 2);
    expect(service.state.windowRevision, 3);
    expect(service.state.status, PlaybackStatus.playing);
    expect(service.state.position, const Duration(seconds: 10));
    expect(service.confirmedPosition, const Duration(seconds: 10));
  });

  test('standby render hint cannot expose or replace an active texture', () async {
    final backend = FakeKtuberPlayerBackend();
    final hints = <int>[];
    final service = KtuberPlayerService(
      backend: backend,
      onStandbyTexture: (id, texture) => hints.add(texture),
    );
    addTearDown(service.dispose);
    await service.initialize();
    for (final texture in [-1, 101, 202]) {
      backend.emit('watch_next', 'standbyTexture', {'textureId': texture, 'videoId': 'x'});
    }
    await Future<void>.delayed(Duration.zero);
    expect(hints, [202]);
    expect(service.textureId, 101);
    expect(service.state.isFirstFrameRendered, isFalse);
    await service.playVideoById(sampleVideo);
    backend.emit('watch_next', 'standbyTexture', {'textureId': 303, 'videoId': 'y'});
    await Future<void>.delayed(Duration.zero);
    expect(hints, [202]);
  });

  test('Watch promotes the standby texture only on the matching play reply', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    final pending = Completer<BackendPlayResult?>();
    backend.onPlayVideo = (_, _) => pending.future;
    final play = service.playVideoById(sampleVideo);
    await Future<void>.delayed(Duration.zero);
    backend.emit('main', 'firstFrame', {
      'videoId': sampleVideo.id, 'playGeneration': 12, 'textureId': 777,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.textureId, 101);
    expect(service.state.isFirstFrameRendered, isFalse);
    pending.complete(BackendPlayResult(
      videoId: sampleVideo.id, playGeneration: 12, textureId: 777, preDecodedHit: true,
    ));
    await play;
    expect(service.textureId, 777);
    expect(service.state.isFirstFrameRendered, isTrue);
    backend.onPlayVideo = (_, id) async => BackendPlayResult(
      videoId: id, playGeneration: 13, textureId: 778, standbyBufferingHit: true,
    );
    await service.playVideoById(sampleVideo);
    expect(service.textureId, 778);
    expect(service.state.isFirstFrameRendered, isFalse);
  });

  test('Watch publishes a decoded reply atomically without inferring playback from readiness', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    for (final playing in [false, true]) {
      backend.onPlayVideo = (_, id) async => BackendPlayResult(
        videoId: id,
        playGeneration: playing ? 14 : 13,
        textureId: 778,
        preDecodedHit: true,
        firstFrameRendered: true,
        isPlaying: playing,
        width: 1280,
        height: 720,
        telemetry: {'videoId': id, 'hasTouch': true, 'preDecodedHit': true},
      );
      await service.playVideoById(sampleVideo);
      expect(service.textureId, 778);
      expect(service.state.isFirstFrameRendered, isTrue);
      expect(service.state.isPlaying, playing);
      expect(service.state.videoWidth, 1280);
      expect(service.state.videoHeight, 720);
      expect(service.state.lastTelemetry?['preDecodedHit'], isTrue);
      expect(service.state.lastTelemetry?['playGeneration'], playing ? 14 : 13);
    }
  });

  test('cold fallback uses the live texture when a promotion reply was superseded', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    final pending = Completer<BackendPlayResult?>();
    backend.onPlayVideo = (_, _) => pending.future;
    final old = service.playVideoById(sampleVideo);
    await Future<void>.delayed(Duration.zero);
    backend.onPlayVideo = (_, id) async =>
        BackendPlayResult(videoId: id, playGeneration: 9, textureId: 202);
    await service.playVideoById(sampleVideo);
    pending.complete(BackendPlayResult(
      videoId: sampleVideo.id, playGeneration: 8, textureId: 303, preDecodedHit: true,
    ));
    await old;
    expect(service.textureId, 202);
    expect(service.state.isFirstFrameRendered, isFalse);
    backend.emit('main', 'firstFrame', {
      'videoId': sampleVideo.id, 'playGeneration': 8, 'textureId': 303,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.textureId, 202);
    expect(service.state.isFirstFrameRendered, isFalse);
  });

  test(
    'same-ID replay filters every stale event before and after the reply',
    () async {
      final backend = FakeKtuberPlayerBackend();
      final service = KtuberPlayerService(backend: backend);
      addTearDown(service.dispose);
      backend.onPlayVideo = (_, id) async =>
          BackendPlayResult(videoId: id, playGeneration: 7);
      await service.playVideoById(sampleVideo);
      final pending = Completer<BackendPlayResult?>();
      backend.onPlayVideo = (_, _) => pending.future;
      final replay = service.playVideoById(sampleVideo);
      await Future<void>.delayed(Duration.zero);
      void stale(int generation, String id) {
        final tag = {'videoId': id, 'playGeneration': generation};
        backend.emit('main', 'state', {...tag, 'status': 'error'});
        backend.emit('main', 'progress', {...tag, 'positionMs': 9999});
        backend.emit('main', 'videoSize', {...tag, 'width': 666});
        backend.emit('main', 'tracksChanged', {
          ...tag,
          'selectedQuality': '8K',
        });
        backend.emit('main', 'firstFrame', tag);
      }

      stale(7, sampleVideo.id);
      final current = {'videoId': sampleVideo.id, 'playGeneration': 9};
      backend.emit('main', 'state', {...current, 'status': 'playing'});
      backend.emit('main', 'progress', {...current, 'positionMs': 1234});
      await Future<void>.delayed(Duration.zero);
      expect(service.state.status, PlaybackStatus.loading);
      expect(service.state.isFirstFrameRendered, isFalse);
      pending.complete(
        BackendPlayResult(videoId: sampleVideo.id, playGeneration: 9),
      );
      await replay;
      stale(7, sampleVideo.id);
      stale(9, 'different');
      stale(8, sampleVideo.id);
      await Future<void>.delayed(Duration.zero);
      expect(service.state.status, PlaybackStatus.playing);
      expect(service.state.position.inMilliseconds, 1234);
      expect(service.state.videoWidth, 0);
      expect(service.state.selectedQuality, isNull);
      expect(service.state.isFirstFrameRendered, isFalse);
    },
  );

  for (final replacement in ['B', 'A']) {
    test(
      'late idle after pause A cannot cancel unconfirmed $replacement',
      () async {
        final backend = FakeKtuberPlayerBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final first = Completer<PlayVideoResult?>();
        final second = Completer<PlayVideoResult?>();
        backend.onActivatePreparedShort = (_) => first.future;
        final a = service.activatePreparedShort(videoId: 'A');
        await Future<void>.delayed(Duration.zero);
        final pause = service.pauseShorts();
        backend.onActivatePreparedShort = (_) => second.future;
        final b = service.activatePreparedShort(videoId: replacement);
        void oldReset() => backend.emit('shorts', 'state', {
          'status': 'idle',
          'playGeneration': 11,
          'videoId': null,
        });
        oldReset();
        for (final gen in [12, 10]) {
          backend.emit('shorts', 'firstFrame', {
            'videoId': replacement,
            'playGeneration': gen,
            'textureId': gen,
          });
        }
        first.complete(null);
        await pause;
        await a;
        await Future<void>.delayed(Duration.zero);
        expect(service.shortsState.currentVideo?.id, replacement);
        expect(service.shortsState.isFirstFrameRendered, isFalse);
        second.complete(
          PlayVideoResult(
            videoId: replacement,
            playGeneration: 12,
            preDecodedHit: true,
          ),
        );
        expect(await b, isNotNull);
        oldReset();
        await Future<void>.delayed(Duration.zero);
        expect(service.shortsState.currentVideo?.id, replacement);
        expect(service.shortsState.isFirstFrameRendered, isTrue);
        expect(service.shortsState.textureId, 12);
        expect(service.shortsState.isPlaying, isTrue);
      },
    );
  }

  test(
    'tagged cancellation beats a late success or superseded reply',
    () async {
      final backend = FakeKtuberPlayerBackend();
      final service = KtuberPlayerService(backend: backend);
      addTearDown(service.dispose);
      for (final superseded in [false, true]) {
        final gate = Completer<PlayVideoResult?>();
        backend.onActivatePreparedShort = (_) => gate.future;
        final play = service.activatePreparedShort(videoId: 'A');
        await Future<void>.delayed(Duration.zero);
        await service.pauseShorts();
        backend.emit('shorts', 'state', {
          'status': 'idle',
          'playGeneration': 2,
        });
        await Future<void>.delayed(Duration.zero);
        gate.complete(
          superseded
              ? null
              : const PlayVideoResult(videoId: 'A', playGeneration: 1),
        );
        expect(await play, isNull);
        expect(service.shortsState.status, PlaybackStatus.idle);
        expect(await service.resumeShorts(), isFalse);
      }
    },
  );

  test(
    'standby and activated Shorts use distinct native generations',
    () async {
      final backend = FakeKtuberPlayerBackend();
      final service = KtuberPlayerService(backend: backend);
      addTearDown(service.dispose);
      backend.onPrepareNextShort = (id) async =>
          PreparedShortResult(videoId: id, textureId: 303, playGeneration: 4);
      await service.prepareNextShort(videoId: 's');
      backend.emit('shorts_next', 'firstFrame', {
        'videoId': 's',
        'playGeneration': 3,
        'textureId': 123,
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.isPreparedShortReady, isFalse);
      final gate = Completer<PlayVideoResult?>();
      backend.onActivatePreparedShort = (_) => gate.future;
      final activation = service.activatePreparedShort(videoId: 's');
      await Future<void>.delayed(Duration.zero);
      backend.emit('shorts', 'firstFrame', {
        'videoId': 's',
        'playGeneration': 4,
        'textureId': 111,
      });
      backend.emit('shorts', 'state', {
        'videoId': 's',
        'playGeneration': 5,
        'status': 'loading',
      });
      await Future<void>.delayed(Duration.zero);
      gate.complete(
        const PlayVideoResult(
          videoId: 's',
          playGeneration: 5,
          textureId: 303,
          preDecodedHit: true,
        ),
      );
      await activation;
      expect(service.shortsState.status, PlaybackStatus.loading);
      expect(service.shortsState.isFirstFrameRendered, isFalse);
      backend.emit('shorts', 'firstFrame', {
        'videoId': 's',
        'playGeneration': 5,
        'textureId': 303,
      });
      backend.emit('shorts', 'firstFrame', {
        'videoId': 's',
        'playGeneration': 4,
        'textureId': 111,
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.shortsState.isFirstFrameRendered, isTrue);
      expect(service.shortsState.textureId, 303);
    },
  );

  test('late stops cannot reset a newer play in either slot', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    final gate = Completer<bool>();
    backend.onStop = (_) => gate.future;
    await service.playVideoById(sampleVideo);
    await service.playShort('first');
    final stops = [service.stop(), service.stopShorts()];
    backend.onPlayVideo = (_, id) async =>
        BackendPlayResult(videoId: id, playGeneration: 20);
    await service.playVideoById(sampleVideo);
    await service.playShort('next');
    backend.emit('shorts', 'state', {
      'videoId': 'next',
      'playGeneration': 20,
      'status': 'playing',
    });
    backend.emit('shorts', 'state', {
      'videoId': 'next',
      'playGeneration': 18,
      'status': 'error',
    });
    gate.complete(true);
    await Future.wait(stops);
    await Future<void>.delayed(Duration.zero);
    expect(service.state.currentVideo, sampleVideo);
    expect(service.state.status, PlaybackStatus.loading);
    expect(service.shortsState.currentVideo?.id, 'next');
    expect(service.shortsState.status, PlaybackStatus.playing);
  });

  test(
    'prepared options replace provisional lists and rejected selections do not stick',
    () async {
      final backend = FakeKtuberPlayerBackend()..acceptSelection = false;
      final service = KtuberPlayerService(backend: backend);
      addTearDown(service.dispose);
      await service.playVideoById(sampleVideo);
      final audio = service.state.availableAudioTracks.last;
      backend.emit('main', 'tracksChanged', {
        'selectedQuality': 'Auto',
        'availableQualities': ['Auto', '360p'],
        'availableAudioTracks': [],
      });
      await Future<void>.delayed(Duration.zero);
      expect(await service.setQuality('1080p'), isFalse);
      expect(await service.setAudioTrack(audio), isFalse);
      expect(service.state.selectedQuality, 'Auto');
      expect(service.state.availableQualities, ['Auto', '360p']);
      expect(service.state.availableAudioTracks, isEmpty);
      expect(service.state.selectedAudioTrack, isNull);
    },
  );

  test('verification details survive a failed Android play command', () async {
    const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final retryAt = DateTime.now().millisecondsSinceEpoch + 5000;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'initialize') return {'textureId': 101};
      if (call.method != 'playVideo') return true;
      throw PlatformException(
        code: 'VERIFICATION_REQUIRED',
        details: {
          'playabilityStatus': 'LOGIN_REQUIRED',
          'networkEpoch': 2,
          'retryAtMs': retryAt,
        },
      );
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = KtuberPlayerService();
    addTearDown(service.dispose);
    await service.playVideoById(sampleVideo);
    final diagnostic = service.state.lastDiagnostic!;
    expect(diagnostic.category.code, 'VERIFICATION_REQUIRED');
    expect(diagnostic.retryAtMs, retryAt);
    expect(diagnostic.technicalDetails['networkEpoch'], '2');
    expect(diagnostic.canOpenYouTube, isTrue);
  });

  test(
    'PLAY_VIDEO_ERROR surfaces while real supersession stays silent',
    () async {
      const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final delayed = Completer<void>();
      var first = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'initialize') return {'textureId': 101};
        if (call.method != 'playVideo') return true;
        if (first) {
          first = false;
          await delayed.future;
          throw PlatformException(code: 'SUPERSEDED');
        }
        throw PlatformException(code: 'PLAY_VIDEO_ERROR', message: 'timed out');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = KtuberPlayerService();
      addTearDown(service.dispose);
      final errors = <String?>[];
      service.onStateChanged = (s) {
        if (s.status == PlaybackStatus.error) errors.add(s.errorMessage);
      };
      final old = service.playVideoById(sampleVideo);
      await Future<void>.delayed(Duration.zero);
      await service.playVideoById(sampleVideo);
      delayed.complete();
      await old;
      expect(service.state.status, PlaybackStatus.error);
      expect(errors, hasLength(1));
      expect(errors.single, contains('timed out'));
    },
  );

  test('KtuberPlayerState initializes correctly, supports new contract fields and clear flags', () {
    const initialState = KtuberPlayerState(
      status: PlaybackStatus.idle,
      currentVideo: null,
      position: Duration.zero,
      duration: Duration.zero,
    );
    expect(initialState.status, equals(PlaybackStatus.idle));
    expect(initialState.isPlaying, isFalse);
    expect(initialState.isFirstFrameRendered, isFalse);
    expect(initialState.textureId, isNull);
    expect(initialState.availableQualities, isEmpty);
    expect(initialState.videoWidth, equals(0));
    expect(initialState.videoHeight, equals(0));

    final playingState = initialState.copyWith(
      status: PlaybackStatus.playing,
      currentVideo: sampleVideo,
      position: const Duration(seconds: 45),
      duration: const Duration(minutes: 3),
      textureId: 77,
      isFirstFrameRendered: true,
      availableQualities: const ['Auto', '1080p', '720p'],
      videoWidth: 1920,
      videoHeight: 1080,
      errorMessage: 'temp error',
      watchNextData: const WatchNextResponse(
        videoId: 'vid_main_1',
        title: 'Sample',
        description: '',
        channelId: 'UC1',
        channelTitle: 'KTuber',
      ),
      lastTelemetry: const {'ttffMs': 210},
    );
    expect(playingState.isPlaying, isTrue);
    expect(playingState.progress, closeTo(45 / 180, 0.01));
    expect(playingState.textureId, equals(77));
    expect(playingState.isFirstFrameRendered, isTrue);
    expect(playingState.availableQualities, equals(['Auto', '1080p', '720p']));
    expect(playingState.videoWidth, equals(1920));
    expect(playingState.videoHeight, equals(1080));
    expect(playingState.lastTelemetry?['ttffMs'], equals(210));

    final cleared = playingState.copyWith(
      clearWatchNextData: true,
      clearErrorMessage: true,
      clearCurrentVideo: true,
    );
    expect(cleared.watchNextData, isNull);
    expect(cleared.errorMessage, isNull);
    expect(cleared.currentVideo, isNull);
    expect(cleared.textureId, equals(77));
  });

  test('KtuberPlayerService calls playVideo once (no double open), waits for firstFrame event, and never mutates manifest', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    final videoList = <StreamFormat>[
      const StreamFormat(
        itag: 136,
        url: 'https://googlevideo.com/720',
        mimeType: 'video/mp4; codecs="avc1"',
        height: 720,
      ),
      const StreamFormat(
        itag: 248,
        url: 'https://googlevideo.com/1080',
        mimeType: 'video/webm; codecs="vp9"',
        height: 1080,
      ),
    ];
    final manifest = StreamManifest(
      videoId: sampleVideo.id,
      videoStreams: videoList,
      audioStreams: const [],
      progressiveStreams: const [],
    );

    await service.playStream(sampleVideo, manifest);

    final playCalls = backend.calls.where((c) => c.method == 'playVideo').toList();
    expect(playCalls, hasLength(1));
    expect(playCalls.first.args['slot'], equals('main'));
    expect(playCalls.first.args['videoId'], equals(sampleVideo.id));

    expect(videoList.first.itag, equals(136));
    expect(videoList.last.itag, equals(248));

    expect(service.textureId, equals(101));
    expect(service.state.status, equals(PlaybackStatus.loading));
    expect(service.state.isFirstFrameRendered, isFalse);
    expect(service.state.selectedAudioTrack?.id, equals('vi.3'));
    expect(service.state.availableQualities, contains('1080p'));

    backend.emit('main', 'state', {'status': 'playing'});
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, equals(PlaybackStatus.playing));
    expect(service.state.isFirstFrameRendered, isFalse);

    backend.emit('main', 'firstFrame', {
      'videoId': 'old_video_xyz',
      'width': 640,
      'height': 360,
      'telemetry': {'ttffMs': 999},
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.isFirstFrameRendered, isFalse);

    backend.emit('main', 'firstFrame', {
      'videoId': sampleVideo.id,
      'width': 1920,
      'height': 1080,
      'telemetry': {'ttffMs': 285, 'protocol': 'h3'},
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.isFirstFrameRendered, isTrue);
    expect(service.state.videoWidth, equals(1920));
    expect(service.state.videoHeight, equals(1080));
    expect(service.state.lastTelemetry?['ttffMs'], equals(285));

    const nextVideo = VideoItem(
      id: 'vid_main_2',
      title: 'Next Video',
      author: 'KTuber',
      duration: '1:00',
      thumbnailUrl: '',
    );
    await service.playVideoById(nextVideo);
    expect(service.state.currentVideo?.id, equals('vid_main_2'));
    expect(service.state.isFirstFrameRendered, isFalse);
    expect(service.state.status, equals(PlaybackStatus.loading));
  });

  test('KtuberPlayerService handles setQuality, setAudioTrack, setEqualizer, controls, and generation guard', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.setEqualizer([2.0, 1.0, 0.0, -1.0, 3.0]);
    await service.initialize();

    final eqCalls = backend.calls.where((c) => c.method == 'setEqualizer').toList();
    expect(eqCalls, isNotEmpty);
    expect(eqCalls.last.args['gainsDb'], equals([2.0, 1.0, 0.0, -1.0, 3.0]));

    await service.setQuality('Auto');
    expect(backend.calls.last.method, equals('setQuality'));
    expect(backend.calls.last.args['maxHeight'], equals(0));
    expect(service.state.selectedQuality, equals('Auto'));

    await service.setQuality('2160p60');
    expect(backend.calls.last.args['maxHeight'], equals(2160));
    expect(service.state.selectedQuality, equals('2160p60'));

    await service.setQuality('720p');
    expect(backend.calls.last.args['maxHeight'], equals(720));

    const viTrack = AudioTrack(
      id: 'vi.3',
      displayName: 'Vietnamese',
      languageCode: 'vi',
      isAutoDubbed: true,
    );
    await service.setAudioTrack(viTrack);
    expect(backend.calls.last.method, equals('setAudioTrack'));
    expect(backend.calls.last.args['languageCode'], equals('vi'));
    expect(backend.calls.last.args['trackId'], equals('vi.3'));
    expect(service.state.selectedAudioTrack, equals(viTrack));

    expect(await service.seekTo(const Duration(seconds: 30)), isFalse);
    expect(backend.calls.where((c) => c.method == 'seekTo'), isEmpty);
    await service.playVideoById(sampleVideo);
    expect(await service.seekTo(const Duration(seconds: 30)), isTrue);
    expect(backend.calls.last.method, equals('seekTo'));
    expect(backend.calls.last.args['positionMs'], equals(30000));
    expect(service.state.position, equals(const Duration(seconds: 30)));

    await service.setPlaybackRate(1.5);
    expect(backend.calls.last.args['rate'], equals(1.5));
    expect(service.state.playbackRate, equals(1.5));

    await service.setLooping(true);
    expect(backend.calls.last.args['looping'], isTrue);
    expect(service.state.isLooping, isTrue);

    await service.setVolume(0.75);
    expect(backend.calls.last.args['volume'], equals(0.75));

    final gateA = Completer<BackendPlayResult?>();
    backend.onPlayVideo = (slot, videoId) async {
      if (videoId == 'vid_A') return gateA.future;
      return const BackendPlayResult(
        videoId: 'vid_B',
        durationMs: 90000,
        selectedQuality: '1080p',
      );
    };

    final futureA = service.playVideoById(
      const VideoItem(
        id: 'vid_A',
        title: 'A',
        author: 'Author',
        duration: '',
        thumbnailUrl: '',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await service.playVideoById(
      const VideoItem(
        id: 'vid_B',
        title: 'B',
        author: 'Author',
        duration: '',
        thumbnailUrl: '',
      ),
    );
    gateA.complete(
      const BackendPlayResult(
        videoId: 'vid_A',
        durationMs: 500000,
        selectedQuality: '360p',
      ),
    );
    await futureA;

    expect(service.state.currentVideo?.id, equals('vid_B'));
    expect(service.state.duration, equals(const Duration(seconds: 90)));
    expect(service.state.selectedQuality, equals('1080p'));
  });

  test('KtuberPlayerService isolates shorts slot state and events from main slot', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.initialize();
    final shortsTex = await service.initializeShortsSlot();
    expect(service.textureId, equals(101));
    expect(shortsTex, equals(202));
    expect(service.shortsTextureId, equals(202));

    await service.prefetchPointerDown('short_1', role: 'shorts');
    expect(backend.calls.last.method, equals('prefetchPointerDown'));
    expect(backend.calls.last.args['role'], equals('shorts'));

    await service.preloadShorts(['short_2', 'short_3', 'short_2', '']);
    expect(backend.calls.last.method, equals('preloadShorts'));
    expect(backend.calls.last.args['videoIds'], equals(['short_2', 'short_3']));

    await service.playShort(
      'short_1',
      title: 'Fast Short',
      author: 'Creator',
      thumbnailUrl: 'https://thumb.jpg',
    );
    expect(service.shortsState.currentVideo?.id, equals('short_1'));
    expect(service.shortsState.isFirstFrameRendered, isFalse);
    expect(service.shortsState.isLooping, isTrue);
    expect(service.state.status, equals(PlaybackStatus.idle));
    expect(service.state.currentVideo, isNull);

    backend.emit('shorts', 'state', {'status': 'playing'});
    backend.emit('shorts', 'firstFrame', {
      'videoId': 'short_1',
      'width': 1080,
      'height': 1920,
      'telemetry': {'ttffMs': 55},
    });
    await Future<void>.delayed(Duration.zero);

    expect(service.shortsState.status, equals(PlaybackStatus.playing));
    expect(service.shortsState.isFirstFrameRendered, isTrue);
    expect(service.shortsState.videoWidth, equals(1080));
    expect(service.shortsState.videoHeight, equals(1920));
    expect(service.state.isFirstFrameRendered, isFalse);

    await service.pauseShorts();
    expect(service.shortsState.status, equals(PlaybackStatus.paused));

    await service.resumeShorts();
    expect(service.shortsState.status, equals(PlaybackStatus.playing));

    await service.stopShorts();
    expect(service.shortsState.status, equals(PlaybackStatus.idle));
    expect(service.shortsTextureId, equals(202));

    await service.disposeShortsSlot();
    expect(service.shortsTextureId, isNull);
    expect(backend.calls.last.method, equals('disposeSlot'));
    expect(backend.calls.last.args['slot'], equals('shorts'));
  });

  test('AndroidMedia3Backend adheres to frozen MethodChannel contract and handles MissingPluginException gracefully', () async {
    final headlessBackend = AndroidMedia3Backend();
    final headlessInit = await headlessBackend.initialize('main');
    expect(headlessInit.textureId, isNull);
    expect(await headlessBackend.pause('main'), isFalse);
    await headlessBackend.dispose();

    const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
    final recorded = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      recorded.add(call);
      switch (call.method) {
        case 'initialize':
          return {
            'textureId': 42,
            'transport': 'http_engine_h3',
            'hwAv1': true,
            'hwVp9': true,
          };
        case 'playVideo':
          return {
            'videoId': 'abc123',
            'playGeneration': 12345678901,
            'durationMs': 180000,
            'selectedQuality': 'Auto',
            'selectedAudioTrackId': 'vi.3',
            'availableQualities': ['Auto', '1080p', '720p'],
            'availableAudioTracks': [
              {
                'id': 'vi.3',
                'displayName': 'Vietnamese',
                'languageCode': 'vi',
                'isAutoDubbed': true,
              },
            ],
            'captionTracks': [
              {
                'baseUrl': 'https://youtube.com/api/timedtext?lang=vi',
                'languageCode': 'vi',
                'name': 'Vietnamese',
                'isAutoGenerated': false,
              },
            ],
            'clientUsed': 'IOS_20_10_4',
            'protocol': 'h3',
          };
        case 'getTelemetry':
          return {'ttffMs': 310, 'protocol': 'h3'};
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

    final init = await backend.initialize('main');
    expect(init.textureId, equals(42));
    expect(init.transport, equals('http_engine_h3'));
    expect(init.hwAv1, isTrue);

    final playRes = await backend.playVideo(
      slot: 'main',
      videoId: 'abc123',
      title: 'Test',
      author: 'Author',
      preferredQualityHeight: 1080,
      forceRefresh: true,
      startPositionMs: 7200,
    );
    expect(recorded.last.arguments['forceRefresh'], isTrue);
    expect(recorded.last.arguments['startPositionMs'], 7200);
    expect(playRes?.playGeneration, 12345678901);
    expect(playRes, isNotNull);
    expect(playRes!.videoId, equals('abc123'));
    expect(playRes.durationMs, equals(180000));
    expect(playRes.availableAudioTracks.single.id, equals('vi.3'));
    expect(playRes.captionTracks.single.languageCode, equals('vi'));

    await backend.prefetchPointerDown('abc123', role: 'live', preferVietnameseAudio: false, preferredQualityHeight: 360);
    expect(recorded.last.arguments, {
      'videoId': 'abc123',
      'role': 'live',
      'preferVietnameseAudio': false,
      'preferredQualityHeight': 360,
    });
    await backend.preloadShorts(['s1', 's2']);
    await backend.pause('main');
    await backend.resume('main');
    await backend.stop('main');
    await backend.seekTo('main', 12000);
    await backend.setPlaybackRate('main', 1.25);
    await backend.setLooping('main', true);
    await backend.setVolume('main', 0.8);
    await backend.setQuality('main', 1080);
    await backend.setAudioTrack('main', languageCode: 'vi', trackId: 'vi.3');
    await backend.setEqualizer('main', [1.0, 0.0, 2.0, 0.0, -1.0]);
    final telemetry = await backend.getTelemetry('main');
    expect(telemetry['ttffMs'], equals(310));
    await backend.disposeSlot('main');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'playVideo') {
        throw PlatformException(
          code: 'SUPERSEDED',
          message: 'Superseded by newer playVideo request',
        );
      }
      return true;
    });
    final supersededRes = await backend.playVideo(
      slot: 'main',
      videoId: 'superseded_vid',
    );
    expect(supersededRes, isNull);

    expect(
      recorded.map((c) => c.method).toList(),
      equals([
        'initialize',
        'playVideo',
        'prefetchPointerDown',
        'preloadShorts',
        'pause',
        'resume',
        'stop',
        'seekTo',
        'setPlaybackRate',
        'setLooping',
        'setVolume',
        'setQuality',
        'setAudioTrack',
        'setEqualizer',
        'getTelemetry',
        'disposeSlot',
      ]),
    );
  });

  test('AndroidMedia3Backend deep-converts EventChannel Map<Object?, Object?> payloads and KtuberPlayerService handles tracksChanged/progress/error/dispose', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);

    await service.playVideoById(sampleVideo);
    backend.emit('main', 'progress', {
      'positionMs': 15000,
      'durationMs': 212000,
      'bufferedPositionMs': 45000,
    });
    backend.emit('main', 'videoSize', {'width': 1280, 'height': 720});
    backend.emit('main', 'tracksChanged', {
      'selectedQuality': '1080p',
      'selectedAudioTrackId': 'en.4',
      'availableQualities': ['Auto', '1080p', '720p'],
      'availableAudioTracks': [
        {'id': 'en.4', 'displayName': 'English', 'languageCode': 'en'},
        {'id': 'vi.3', 'displayName': 'Vietnamese', 'languageCode': 'vi'},
      ],
    });
    await Future<void>.delayed(Duration.zero);

    expect(service.state.position, equals(const Duration(seconds: 15)));
    expect(service.state.bufferPosition, equals(const Duration(seconds: 45)));
    expect(service.state.videoWidth, equals(1280));
    expect(service.state.videoHeight, equals(720));
    expect(service.state.selectedQuality, equals('1080p'));
    expect(service.state.selectedAudioTrack?.id, equals('en.4'));
    expect(service.state.availableAudioTracks, hasLength(2));

    backend.emit('main', 'state', {'status': 'playing'});
    await Future<void>.delayed(Duration.zero);
    await service.pause();
    expect(service.state.status, equals(PlaybackStatus.paused));
    expect(service.state.selectedQuality, equals('1080p'));
    expect(service.state.availableAudioTracks, hasLength(2));
    await service.resume();
    expect(service.state.status, equals(PlaybackStatus.playing));
    expect(service.state.selectedQuality, equals('1080p'));

    backend.emit('main', 'state', {
      'status': 'error',
      'errorMessage': 'HTTP 403',
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, equals(PlaybackStatus.error));
    expect(service.state.errorMessage, equals('HTTP 403'));

    const eventChannelName = AndroidMedia3Backend.eventChannelName;
    final eventBackend = AndroidMedia3Backend();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      const EventChannel(eventChannelName),
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          events.success(<Object?, Object?>{
            'slot': 'main',
            'type': 'firstFrame',
            'videoId': 'vid_ev_1',
            'width': 1920,
            'height': 1080,
            'telemetry': <Object?, Object?>{'ttffMs': 195, 'protocol': 'h3'},
          });
        },
      ),
    );
    addTearDown(() async {
      await eventBackend.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(const EventChannel(eventChannelName), null);
    });

    final receivedEvent = await eventBackend.events.first;
    expect(receivedEvent.slot, equals('main'));
    expect(receivedEvent.type, equals('firstFrame'));
    expect(receivedEvent.data['telemetry'], isA<Map<String, dynamic>>());
    expect(
      (receivedEvent.data['telemetry'] as Map<String, dynamic>)['ttffMs'],
      equals(195),
    );

    await service.dispose();
    expect(
      backend.calls.any(
        (c) => c.method == 'disposeSlot' && c.args['slot'] == 'main',
      ),
      isTrue,
    );
    await service.pause();
  });

  test('KtuberPlayerService resets stale per-video metadata on switch, ignores delayed firstFrame after stop(), and guards NaN/parseMaxHeight', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.playVideoById(sampleVideo);
    expect(service.state.captionTracks, hasLength(1));
    expect(service.state.availableAudioTracks, hasLength(2));
    expect(service.state.selectedAudioTrack?.id, equals('vi.3'));

    backend.onPlayVideo = (slot, videoId) async => BackendPlayResult(
      videoId: videoId,
      durationMs: 60000,
      selectedQuality: '720p',
      availableQualities: const ['Auto', '720p'],
      availableAudioTracks: const [],
      captionTracks: const [],
    );
    await service.playVideoById(
      const VideoItem(
        id: 'vid_no_caps',
        title: 'No Caps Video',
        author: 'KTuber',
        duration: '1:00',
        thumbnailUrl: '',
      ),
    );
    expect(service.state.captionTracks, isEmpty);
    expect(service.state.availableAudioTracks, isEmpty);
    expect(service.state.selectedAudioTrack, isNull);
    expect(service.state.availableQualities, equals(['Auto', '720p']));

    await service.stop();
    expect(service.state.status, equals(PlaybackStatus.idle));
    expect(service.state.currentVideo, isNull);
    expect(service.state.isFirstFrameRendered, isFalse);

    backend.emit('main', 'state', {'status': 'playing'});
    backend.emit('main', 'firstFrame', {
      'videoId': 'vid_no_caps',
      'width': 1280,
      'height': 720,
      'telemetry': {'ttffMs': 250},
    });
    backend.emit('main', 'progress', {
      'positionMs': 5000,
      'durationMs': 60000,
      'bufferedPositionMs': 10000,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, equals(PlaybackStatus.idle));
    expect(service.state.isFirstFrameRendered, isFalse);
    expect(service.state.videoWidth, equals(0));
    expect(service.state.position, equals(Duration.zero));

    final pauseGate = Completer<bool>();
    await service.playVideoById(sampleVideo);
    backend.onPause = (_) => pauseGate.future;
    final inFlightPause = service.pause();
    backend.onPause = null;
    await service.playVideoById(
      const VideoItem(
        id: 'vid_after_pause',
        title: 'After Pause',
        author: 'KTuber',
        duration: '1:00',
        thumbnailUrl: '',
      ),
    );
    pauseGate.complete(true);
    await inFlightPause;
    expect(service.state.currentVideo?.id, equals('vid_after_pause'));
    expect(service.state.status, equals(PlaybackStatus.loading));

    expect(KtuberPlayerService.parseMaxHeight('Auto (1080p)'), equals(0));
    expect(KtuberPlayerService.parseMaxHeight('8K'), equals(4320));
    expect(KtuberPlayerService.parseMaxHeight('4K (2160p)'), equals(2160));
    expect(KtuberPlayerService.parseMaxHeight('2K HDR'), equals(1440));
    expect(KtuberPlayerService.parseMaxHeight('-720'), equals(0));

    await service.setPlaybackRate(double.nan);
    expect(service.state.playbackRate, equals(1.0));
    await service.setVolume(double.nan);
    expect(backend.calls.last.args['volume'], equals(1.0));
    await service.setEqualizer([double.nan, 25.0, -30.0]);
    expect(backend.calls.last.args['gainsDb'], equals([0.0, 15.0, -15.0]));
  });

  testWidgets('tap is matched to its own pointer-up even before the next frame', (tester) async {
    const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final stamps = <int?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'markWatchTap') stamps.add(call.arguments['upMs'] as int?);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = KtuberPlayerService(backend: AndroidMedia3Backend());
    addTearDown(service.dispose);
    await tester.pumpWidget(Listener(
      onPointerUp: (event) => service.recordPointerRelease(event.timeStamp),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => service.markWatchTap('A'),
      ),
    ));
    for (final up in [50, 85, 100]) {
      final finger = await tester.startGesture(const Offset(20, 20));
      await finger.up(timeStamp: Duration(milliseconds: up));
    }
    service.recordPointerRelease(const Duration(milliseconds: 200));
    await tester.pump();
    service.markWatchTap('autoplay');
    expect(stamps, [50, 85, 100, null]);
  });

  test('AndroidMedia3Backend re-subscribes EventChannel after stream done (engine re-attach) and KtuberPlayerService.dispose() survives disposeSlot errors', () async {
    const eventChannelName = AndroidMedia3Backend.eventChannelName;
    const methodChannelName = AndroidMedia3Backend.methodChannelName;
    var listenCount = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      const EventChannel(eventChannelName),
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          listenCount++;
          events.success(<Object?, Object?>{
            'slot': 'main',
            'type': 'state',
            'status': 'loading',
          });
          events.endOfStream();
        },
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(methodChannelName),
      (call) async {
        if (call.method == 'initialize') {
          return {'textureId': 55, 'transport': 'http_engine_h3', 'hwAv1': true, 'hwVp9': true};
        }
        if (call.method == 'disposeSlot') {
          throw PlatformException(code: 'ENGINE_DETACHED', message: 'detached');
        }
        return true;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(const EventChannel(eventChannelName), null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel(methodChannelName), null);
    });

    final backend = AndroidMedia3Backend();
    final received = <BackendPlayerEvent>[];
    final sub = backend.events.listen(received.add);
    addTearDown(sub.cancel);

    await Future<void>.delayed(Duration.zero);
    expect(listenCount, equals(1));
    expect(received.map((e) => e.type), equals(['state']));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      const EventChannel(eventChannelName),
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          listenCount++;
          events.success(<Object?, Object?>{
            'slot': 'main',
            'type': 'firstFrame',
            'videoId': 'vid_reattached',
            'width': 1920,
            'height': 1080,
          });
        },
      ),
    );

    await backend.initialize('main');
    await Future<void>.delayed(Duration.zero);
    expect(listenCount, equals(2));
    expect(received.map((e) => e.type), equals(['state', 'firstFrame']));

    final service = KtuberPlayerService(backend: backend);
    await service.initialize();
    await service.dispose();
  });

  test('AndroidMedia3Backend and KtuberPlayerService forward optional localUri for offline playback', () async {
    const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
    final recordedPlayArgs = <Map<dynamic, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'initialize') {
        return {
          'textureId': 77,
          'transport': 'http_engine_h3',
          'hwAv1': true,
          'hwVp9': true,
        };
      }
      if (call.method == 'playVideo') {
        final args = Map<dynamic, dynamic>.from(call.arguments as Map);
        recordedPlayArgs.add(args);
        final isOffline = args['localUri'] != null;
        return {
          'videoId': args['videoId'],
          'slot': args['slot'],
          'playGeneration': recordedPlayArgs.length,
          'sourceAttemptId': 1,
          'durationMs': isOffline ? 0 : 120000,
          'durationKnown': !isOffline,
          'selectedQuality': isOffline ? 'Offline' : 'Auto',
          'availableQualities': isOffline ? ['Offline'] : ['Auto', '1080p'],
          'availableAudioTracks': const <Map<String, dynamic>>[],
          'captionTracks': const <Map<String, dynamic>>[],
          'clientUsed': isOffline ? 'LOCAL_FILE' : 'ANDROID_20_10_38',
          'protocol': isOffline ? 'file' : 'h3',
        };
      }
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final backend = AndroidMedia3Backend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.playVideoById(
      sampleVideo,
      localUri: 'file:///data/user/0/com.ktuber.ktuber/files/offline.mp4',
    );
    expect(recordedPlayArgs, hasLength(1));
    expect(
      recordedPlayArgs.last['localUri'],
      equals('file:///data/user/0/com.ktuber.ktuber/files/offline.mp4'),
    );
    expect(service.state.selectedQuality, equals('Offline'));
    expect(service.state.availableQualities, equals(['Offline']));

    await service.playVideoById(sampleVideo);
    expect(recordedPlayArgs, hasLength(2));
    expect(recordedPlayArgs.last.containsKey('localUri'), isFalse);
    expect(service.state.selectedQuality, equals('Auto'));

    const offlineManifest = StreamManifest(
      videoId: 'vid_main_1',
      videoStreams: [],
      audioStreams: [],
      progressiveStreams: [
        StreamFormat(
          itag: 0,
          url: 'file:///storage/emulated/0/Download/cached.mp4',
          mimeType: 'video/mp4',
          qualityLabel: 'Offline',
        ),
      ],
    );
    await service.playStream(sampleVideo, offlineManifest);
    expect(recordedPlayArgs, hasLength(3));
    expect(
      recordedPlayArgs.last['localUri'],
      equals('file:///storage/emulated/0/Download/cached.mp4'),
    );

    await service.setQuality('Offline');
    expect(service.state.selectedQuality, equals('Offline'));

    const singleSlashManifest = StreamManifest(
      videoId: 'vid_main_1',
      videoStreams: [],
      audioStreams: [],
      progressiveStreams: [
        StreamFormat(
          itag: 0,
          url: 'file:/storage/emulated/0/Download/single_slash.mp4',
          mimeType: 'video/mp4',
          qualityLabel: 'Offline',
        ),
      ],
    );
    await service.playStream(sampleVideo, singleSlashManifest);
    expect(recordedPlayArgs, hasLength(4));
    expect(
      recordedPlayArgs.last['localUri'],
      equals('file:/storage/emulated/0/Download/single_slash.mp4'),
    );
  });

  test('P0-4 & P1-16: initialize restores activeSnapshot from background play, sends role=live for livestreams, and ignores tracksChanged while idle', () async {
    const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
    final recordedPlayArgs = <Map<dynamic, dynamic>>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'initialize') {
        return <Object?, Object?>{
          'textureId': 88,
          'transport': 'http_engine_h3',
          'hwAv1': true,
          'hwVp9': true,
          'activeSnapshot': <Object?, Object?>{
            'videoId': 'bg_vid_42',
            'playGeneration': 68,
            'playbackRate': 1.75,
            'isLooping': true,
            'isOffline': true,
            'localUri': 'content://media/42',
            'captionTracks': [
              {'languageCode': 'en', 'baseUrl': 'https://cc/snapshot'},
            ],
            'title': 'Background Music Mix',
            'author': 'LoFi Channel',
            'thumbnailUrl': 'https://i.ytimg.com/vi/bg_vid_42/hqdefault.jpg',
            'status': 'playing',
            'positionMs': 45000,
            'durationMs': 180000,
            'width': 1920,
            'height': 1080,
            'selectedQuality': '1080p',
            'selectedAudioTrackId': 'vi.1',
            'availableQualities': ['Auto', '1080p', '720p'],
            'availableAudioTracks': [
              <Object?, Object?>{
                'id': 'vi.1',
                'displayName': 'Tiếng Việt',
                'languageCode': 'vi',
                'isDefault': true,
              },
            ],
            'isFirstFrameRendered': true,
          },
        };
      }
      if (call.method == 'playVideo') {
        final args = Map<dynamic, dynamic>.from(call.arguments as Map);
        recordedPlayArgs.add(args);
        return {
          'videoId': args['videoId'],
          'durationMs': 0,
          'selectedQuality': 'Auto',
        };
      }
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final backend = AndroidMedia3Backend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.initialize();
    expect(service.state.textureId, 88);
    expect(service.state.status, PlaybackStatus.playing);
    expect(service.state.captionTracks.single.url, 'https://cc/snapshot');
    expect(service.state.currentVideo?.id, 'bg_vid_42');
    expect(service.state.playbackRate, 1.75);
    expect(service.state.isLooping, isTrue);
    expect(service.state.isOffline, isTrue);
    expect(service.state.localUri, 'content://media/42');
    expect(service.state.currentVideo?.title, 'Background Music Mix');
    expect(service.state.currentVideo?.author, 'LoFi Channel');
    expect(service.state.position, const Duration(seconds: 45));
    expect(service.state.duration, const Duration(seconds: 180));
    expect(service.state.videoWidth, 1920);
    expect(service.state.videoHeight, 1080);
    expect(service.state.selectedQuality, '1080p');
    expect(service.state.selectedAudioTrack?.id, 'vi.1');
    expect(service.state.availableQualities, ['Auto', '1080p', '720p']);
    expect(service.state.availableAudioTracks, hasLength(1));
    expect(service.state.isFirstFrameRendered, isTrue);

    await service.playVideoById(
      const VideoItem(
        id: 'live_1',
        title: 'News Live',
        author: 'VTV',
        duration: 'TRỰC TIẾP',
        thumbnailUrl: '',
      ),
    );
    expect(recordedPlayArgs.last['role'], 'live');

    await service.playVideoById(
      const VideoItem(
        id: 'live_2',
        title: 'Gaming Live',
        author: 'Streamer',
        duration: 'LIVE',
        thumbnailUrl: '',
      ),
    );
    expect(recordedPlayArgs.last['role'], 'live');

    await service.playVideoById(
      const VideoItem(
        id: 'vod_explicit_live',
        title: 'Explicit Live',
        author: 'Ch',
        duration: '',
        thumbnailUrl: '',
      ),
      role: 'live',
    );
    expect(recordedPlayArgs.last['role'], 'live');

    await service.playVideoById(sampleVideo);
    expect(recordedPlayArgs.last['role'], 'watch');

    final fakeBackend = FakeKtuberPlayerBackend();
    final idleService = KtuberPlayerService(backend: fakeBackend);
    addTearDown(idleService.dispose);
    await idleService.initialize();
    expect(idleService.state.status, PlaybackStatus.idle);
    expect(idleService.state.currentVideo, isNull);

    fakeBackend.emit('main', 'tracksChanged', {
      'selectedQuality': '1080p',
      'selectedAudioTrackId': 'vi.3',
      'availableQualities': ['Auto', '1080p'],
      'availableAudioTracks': [
        {'id': 'vi.3', 'displayName': 'Vietnamese', 'languageCode': 'vi'},
      ],
    });
    await Future<void>.delayed(Duration.zero);

    expect(idleService.state.selectedQuality, isNull);
    expect(idleService.state.availableQualities, isEmpty);
    expect(idleService.state.availableAudioTracks, isEmpty);
    expect(idleService.state.selectedAudioTrack, isNull);
  });

  test('P0-4 race: in-flight initialize() snapshot does NOT resurrect a stopped video and parses buffering/uppercase status', () async {
    final initCompleter = Completer<BackendInitResult>();
    final delayedBackend = _DelayedInitBackend(initCompleter);
    final service = KtuberPlayerService(backend: delayedBackend);
    addTearDown(service.dispose);

    final initFuture = service.initialize();
    await service.stop();

    initCompleter.complete(
      const BackendInitResult(
        textureId: 77,
        activeSnapshot: BackendActiveSnapshot(
          videoId: 'stale_bg_vid',
          title: 'Stale BG',
          status: 'PLAYING',
        ),
      ),
    );
    await initFuture;

    expect(service.state.status, PlaybackStatus.idle);
    expect(service.state.currentVideo, isNull);
    expect(service.state.textureId, 77);

    final bufferingCompleter = Completer<BackendInitResult>()
      ..complete(
        const BackendInitResult(
          textureId: 91,
          activeSnapshot: BackendActiveSnapshot(
            videoId: 'buf_bg_vid',
            title: 'Buffering BG',
            status: 'buffering',
          ),
        ),
      );
    final bufService = KtuberPlayerService(
      backend: _DelayedInitBackend(bufferingCompleter),
    );
    addTearDown(bufService.dispose);

    await bufService.initialize();
    expect(bufService.state.status, PlaybackStatus.loading);
    expect(bufService.state.currentVideo?.id, 'buf_bg_vid');
  });

  test('W2.1/NB7/L6: authoritative capabilities revoke duration and gate absolute seeking', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.playVideoById(
      const VideoItem(
        id: 'live_dvr',
        title: 'Live',
        author: '',
        duration: 'LIVE',
        thumbnailUrl: '',
      ),
    );
    expect(service.state.duration, const Duration(milliseconds: 212000));

    backend.emit('main', 'progress', {
      'videoId': 'live_dvr',
      'positionMs': 1000,
      'durationMs': 0,
      'requestedRole': 'LIVE',
      'resolvedLifecycle': 'LIVE_ACTIVE',
      'isLive': true,
      'isDynamic': true,
      'isSeekable': false,
      'durationKnown': false,
      'liveOffsetMs': 3500,
      'defaultPositionMs': 120000,
      'windowRevision': 7,
      'sourceAttemptId': 9,
      'surfaceEpoch': 3,
    });
    await Future<void>.delayed(Duration.zero);

    expect(service.state.duration, Duration.zero);
    expect(service.state.durationKnown, isFalse);
    expect(service.state.isSeekable, isFalse);
    expect(service.state.isLive, isTrue);
    expect(service.state.requestedRole, 'live');
    expect(service.state.resolvedLifecycle, 'LIVE_ACTIVE');
    expect(service.state.liveOffsetMs, 3500);
    expect(service.state.defaultPositionMs, 120000);
    expect(service.state.windowRevision, 7);
    expect(service.state.sourceAttemptId, 9);
    expect(service.state.surfaceEpoch, 3);
    expect(await service.seekTo(const Duration(seconds: 10)), isFalse);
    expect(backend.calls.where((c) => c.method == 'seekTo'), isEmpty);

    backend.emit('main', 'progress', {
      'videoId': 'live_dvr',
      'positionMs': 2000,
      'durationMs': 180000,
      'resolvedLifecycle': 'LIVE_ARCHIVED',
      'isLive': false,
      'isSeekable': true,
      'durationKnown': true,
      'liveOffsetMs': null,
      'defaultPositionMs': null,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.resolvedLifecycle, 'LIVE_ARCHIVED');
    expect(service.state.isLive, isFalse);
    expect(service.state.liveOffsetMs, isNull);
    expect(service.state.defaultPositionMs, isNull);
    expect(service.state.duration, const Duration(milliseconds: 180000));
    expect(await service.seekTo(const Duration(seconds: 30)), isTrue);
  });

  test('W2.9: surfaceReadiness revokes frame readiness and stale firstFrame cannot restore it', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.playVideoById(
      const VideoItem(
        id: 'surface_vid',
        title: 'Surface',
        author: '',
        duration: '',
        thumbnailUrl: '',
      ),
    );
    backend.emit('main', 'firstFrame', {
      'videoId': 'surface_vid',
      'textureId': 101,
      'width': 1920,
      'height': 1080,
      'surfaceEpoch': 2,
      'isFirstFrameRendered': true,
      'resolvedLifecycle': 'VOD',
      'isSeekable': true,
      'durationKnown': true,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.isFirstFrameRendered, isTrue);
    expect(service.state.surfaceEpoch, 2);

    backend.emit('main', 'surfaceReadiness', {
      'videoId': 'surface_vid',
      'textureId': 102,
      'surfaceEpoch': 3,
      'isFirstFrameRendered': false,
      'resolvedLifecycle': 'VOD',
      'isSeekable': true,
      'durationKnown': true,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.textureId, 102);
    expect(service.state.surfaceEpoch, 3);
    expect(service.state.isFirstFrameRendered, isFalse);
    expect(service.state.status, isNot(PlaybackStatus.error));

    backend.emit('main', 'firstFrame', {
      'videoId': 'surface_vid',
      'textureId': 101,
      'surfaceEpoch': 2,
      'isFirstFrameRendered': true,
      'resolvedLifecycle': 'VOD',
      'isSeekable': true,
      'durationKnown': true,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.isFirstFrameRendered, isFalse);
    expect(service.state.surfaceEpoch, 3);
    expect(service.state.textureId, 102);

    backend.emit('main', 'firstFrame', {
      'videoId': 'surface_vid',
      'textureId': 102,
      'width': 1280,
      'height': 720,
      'surfaceEpoch': 3,
      'isFirstFrameRendered': true,
      'resolvedLifecycle': 'VOD',
      'isSeekable': true,
      'durationKnown': true,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.isFirstFrameRendered, isTrue);
    expect(service.state.videoWidth, 1280);

    await service.playVideoById(sampleVideo);
    backend.emit('main', 'firstFrame', {
      'videoId': sampleVideo.id,
      'textureId': 103,
      'surfaceEpoch': 1,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.surfaceEpoch, 1);
    expect(service.state.textureId, 103);
    expect(service.state.isFirstFrameRendered, isTrue);
  });

  test('W2.8: typed play outcomes reconcile via snapshot or emit a typed error', () async {
    const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
    const events = EventChannel(AndroidMedia3Backend.eventChannelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var snapshotVideoId = 'null_reply';
    var snapshotGeneration = 77;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'initialize':
          return {'textureId': 55};
        case 'playVideo':
          final id = call.arguments['videoId'] as String;
          if (id == 'null_reply') return null;
          if (id == 'missing_generation') return {'videoId': id};
          if (id == 'disconnected') {
            throw MissingPluginException('No implementation for playVideo');
          }
          if (id == 'mismatch') {
            return {'videoId': 'other_video', 'playGeneration': 77};
          }
          return {
            'videoId': id,
            'playGeneration': 88,
            'durationMs': 90000,
            'resolvedLifecycle': 'LIVE_ACTIVE',
            'isLive': true,
            'isSeekable': false,
            'durationKnown': false,
          };
        case 'getSlotSnapshot':
          expect(call.arguments['slot'], KtuberPlayerBackend.mainSlot);
          return {
            'videoId': snapshotVideoId,
            'playGeneration': snapshotGeneration,
            'textureId': 102,
            'surfaceEpoch': 2,
            'isFirstFrameRendered': true,
            'status': 'PLAYING',
            'positionMs': 4200,
            'durationMs': 90000,
            'resolvedLifecycle': 'LIVE_ACTIVE',
            'isLive': true,
            'isSeekable': false,
            'durationKnown': false,
          };
        default:
          return true;
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockStreamHandler(events, null);
    });
    final service = KtuberPlayerService(backend: AndroidMedia3Backend());
    addTearDown(service.dispose);

    for (final id in ['null_reply', 'missing_generation', 'mismatch']) {
      snapshotVideoId = id;
      snapshotGeneration++;
      calls.clear();
      await service.playVideoById(
        VideoItem(
          id: id,
          title: 'Live',
          author: '',
          duration: 'LIVE',
          thumbnailUrl: '',
        ),
      );
      expect(calls.last.method, 'getSlotSnapshot');
      expect(service.state.currentVideo?.id, id);
      expect(service.state.status, PlaybackStatus.playing);
      expect(service.state.position, const Duration(milliseconds: 4200));
      expect(service.state.textureId, 102);
      expect(service.state.surfaceEpoch, 2);
      expect(service.state.isFirstFrameRendered, isTrue);
      expect(service.state.isLive, isTrue);
      expect(service.state.lastErrorCode, isNull);
    }
    expect(await service.seekToLiveEdge(), isTrue);
    expect(calls.last.method, 'seekToLiveEdge');

    service.supersedeWatch();
    await service.playVideoById(
      const VideoItem(
        id: 'mismatch',
        title: 'Replay',
        author: '',
        duration: 'LIVE',
        thumbnailUrl: '',
      ),
    );
    expect(calls.last.method, 'getSlotSnapshot');
    expect(service.state.status, PlaybackStatus.error);
    expect(service.state.lastErrorCode, 'VIDEO_ID_MISMATCH');
    expect(service.state.isFirstFrameRendered, isFalse);

    await service.playVideoById(
      const VideoItem(
        id: 'disconnected',
        title: 'Broken',
        author: '',
        duration: '',
        thumbnailUrl: '',
      ),
    );
    expect(calls.last.method, 'getSlotSnapshot');
    expect(service.state.status, PlaybackStatus.error);
    expect(service.state.lastErrorCode, 'MISSING_PLUGIN');
    expect(service.state.currentVideo?.id, 'disconnected');

    expect(await service.resetPlaybackIdentityContext(), isTrue);
    expect(calls.last.method, 'resetPlaybackIdentityContext');
  });

  test('timeline event keeps paused live stream DVR window and behind-live offset in sync', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    await service.playVideoById(
      const VideoItem(
        id: 'live_sync',
        title: 'Live Sync',
        author: 'Channel',
        duration: 'LIVE',
        thumbnailUrl: '',
      ),
    );

    backend.emit('main', 'state', {
      'videoId': 'live_sync',
      'status': 'paused',
      'resolvedLifecycle': 'LIVE_ACTIVE',
      'isLive': true,
      'isDynamic': true,
      'isSeekable': true,
      'isLiveDvrEnabled': true,
      'durationKnown': true,
      'durationMs': 600000,
      'defaultPositionMs': 585000,
      'positionMs': 585000,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.liveTimeline.isAtLiveEdge, isTrue);
    expect(service.state.liveTimeline.hasDvr, isTrue);
    expect(service.state.progress, 1.0);

    backend.emit('main', 'timeline', {
      'videoId': 'live_sync',
      'resolvedLifecycle': 'LIVE_ACTIVE',
      'isLive': true,
      'isDynamic': true,
      'isSeekable': true,
      'isLiveDvrEnabled': true,
      'durationKnown': true,
      'durationMs': 660000,
      'defaultPositionMs': 645000,
      'positionMs': 585000,
      'bufferedPositionMs': 600000,
      'windowRevision': 2,
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.duration, const Duration(milliseconds: 660000));
    expect(service.state.defaultPositionMs, 645000);
    expect(service.state.isLiveDvrEnabled, isTrue);
    expect(service.state.liveTimeline.isAtLiveEdge, isFalse);
    expect(service.state.liveTimeline.behindLive, const Duration(seconds: 60));
    expect(service.state.liveTimeline.canJumpToLive, isTrue);
    expect(service.state.progress, lessThan(1.0));
  });
}

class _DelayedInitBackend extends FakeKtuberPlayerBackend {
  final Completer<BackendInitResult> _initCompleter;

  _DelayedInitBackend(this._initCompleter);

  @override
  Future<BackendInitResult> initialize(String slot) {
    if (slot == KtuberPlayerBackend.mainSlot) {
      return _initCompleter.future;
    }
    return super.initialize(slot);
  }
}
