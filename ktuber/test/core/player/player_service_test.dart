import 'dart:async';
import 'package:flutter/services.dart';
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

class FakeKtuberPlayerBackend implements KtuberPlayerBackend {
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
  }) async {
    calls.add(
      BackendCall('activatePreparedShort', {
        'videoId': videoId,
        'title': title,
        'author': author,
        'thumbnailUrl': thumbnailUrl,
        'preferVietnameseAudio': preferVietnameseAudio,
        'loop': loop,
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
  Future<bool> seekTo(String slot, int positionMs) async {
    calls.add(BackendCall('seekTo', {'slot': slot, 'positionMs': positionMs}));
    return true;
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
  Future<bool> setQuality(String slot, int maxHeight) async {
    calls.add(BackendCall('setQuality', {'slot': slot, 'maxHeight': maxHeight}));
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
    return true;
  }

  @override
  Future<Map<String, dynamic>> setEqualizer(String slot, List<double> gainsDb, {int bassBoostStrength = 0, int virtualizerStrength = 0}) async {
    calls.add(BackendCall('setEqualizer', {'slot': slot, 'gainsDb': gainsDb,
      'bassBoostStrength': bassBoostStrength, 'virtualizerStrength': virtualizerStrength}));
    return {'applied': true};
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

    // Must invoke backend playVideo EXACTLY ONCE (no double open!)
    final playCalls = backend.calls.where((c) => c.method == 'playVideo').toList();
    expect(playCalls, hasLength(1));
    expect(playCalls.first.args['slot'], equals('main'));
    expect(playCalls.first.args['videoId'], equals(sampleVideo.id));

    // Must NOT mutate manifest.videoStreams order
    expect(videoList.first.itag, equals(136));
    expect(videoList.last.itag, equals(248));

    // Must NOT prematurely flip to playing or isFirstFrameRendered = true!
    expect(service.textureId, equals(101));
    expect(service.state.status, equals(PlaybackStatus.loading));
    expect(service.state.isFirstFrameRendered, isFalse);
    expect(service.state.selectedAudioTrack?.id, equals('vi.3'));
    expect(service.state.availableQualities, contains('1080p'));

    // Even when native state becomes 'playing', isFirstFrameRendered stays false until 'firstFrame'!
    backend.emit('main', 'state', {'status': 'playing'});
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, equals(PlaybackStatus.playing));
    expect(service.state.isFirstFrameRendered, isFalse);

    // Stale firstFrame for a different videoId must be ignored
    backend.emit('main', 'firstFrame', {
      'videoId': 'old_video_xyz',
      'width': 640,
      'height': 360,
      'telemetry': {'ttffMs': 999},
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.isFirstFrameRendered, isFalse);

    // Real firstFrame for current videoId turns isFirstFrameRendered = true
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

    // Loading a new video resets isFirstFrameRendered back to false immediately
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

    // Queue equalizer before initialize -> applied on initialize()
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

    await service.seekTo(const Duration(seconds: 30));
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

    // Generation guard: delayed playVideo A must not overwrite B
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
    // Main slot must remain idle and untouched!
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
    // 1. Without a mock handler registered -> gracefully handles MissingPluginException
    final headlessBackend = AndroidMedia3Backend();
    final headlessInit = await headlessBackend.initialize('main');
    expect(headlessInit.textureId, isNull);
    expect(await headlessBackend.pause('main'), isFalse);
    await headlessBackend.dispose();

    // 2. With mock MethodChannel registered -> verifies exact channel & payloads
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

    // Verify PlatformException(code: 'SUPERSEDED') returns null cleanly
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

    // pause() and resume() preserve existing metadata
    backend.emit('main', 'state', {'status': 'playing'});
    await Future<void>.delayed(Duration.zero);
    await service.pause();
    expect(service.state.status, equals(PlaybackStatus.paused));
    expect(service.state.selectedQuality, equals('1080p'));
    expect(service.state.availableAudioTracks, hasLength(2));
    await service.resume();
    expect(service.state.status, equals(PlaybackStatus.playing));
    expect(service.state.selectedQuality, equals('1080p'));

    // error state records errorMessage; subsequent loading clears it
    backend.emit('main', 'state', {
      'status': 'error',
      'errorMessage': 'HTTP 403',
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.state.status, equals(PlaybackStatus.error));
    expect(service.state.errorMessage, equals('HTTP 403'));

    // Verify EventChannel Map<Object?, Object?> deep conversion directly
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

    // dispose() cleans up active slots and ignores subsequent calls safely
    await service.dispose();
    expect(
      backend.calls.any(
        (c) => c.method == 'disposeSlot' && c.args['slot'] == 'main',
      ),
      isTrue,
    );
    await service.pause(); // must be a safe no-op after dispose
  });

  test('KtuberPlayerService resets stale per-video metadata on switch, ignores delayed firstFrame after stop(), and guards NaN/parseMaxHeight', () async {
    final backend = FakeKtuberPlayerBackend();
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);

    // 1. Play Video A with captions, audio tracks, and qualities
    await service.playVideoById(sampleVideo);
    expect(service.state.captionTracks, hasLength(1));
    expect(service.state.availableAudioTracks, hasLength(2));
    expect(service.state.selectedAudioTrack?.id, equals('vi.3'));

    // 2. Switch to Video B with NO captions and NO audio tracks -> must NOT leak Video A's metadata!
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

    // 3. stop() followed by delayed state/firstFrame/progress must NOT flip idle player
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

    // 3b. In-flight pause() superseded by playVideoById(videoB) must NOT pause Video B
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

    // 4. parseMaxHeight & NaN input safety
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
          // Simulate engine detach closing the first event stream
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

    // Simulate a new Flutter engine attaching a fresh EventChannel stream handler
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

    // Calling initialize() after onDone must re-subscribe to EventChannel!
    await backend.initialize('main');
    await Future<void>.delayed(Duration.zero);
    expect(listenCount, equals(2));
    expect(received.map((e) => e.type), equals(['state', 'firstFrame']));

    // Service dispose() must survive PlatformException('ENGINE_DETACHED') cleanly
    final service = KtuberPlayerService(backend: backend);
    await service.initialize();
    await service.dispose(); // must not throw!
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
          'durationMs': isOffline ? 0 : 120000,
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

    // 1. Offline playVideoById forwards localUri over MethodChannel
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

    // 2. Online playVideoById omits localUri
    await service.playVideoById(sampleVideo);
    expect(recordedPlayArgs, hasLength(2));
    expect(recordedPlayArgs.last.containsKey('localUri'), isFalse);
    expect(service.state.selectedQuality, equals('Auto'));

    // 3. playStream with a single file:// progressive manifest also extracts localUri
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

    // 4. setQuality('Offline') preserves 'Offline' label instead of flipping to 'Auto'
    await service.setQuality('Offline');
    expect(service.state.selectedQuality, equals('Offline'));

    // 5. playStream with single-slash RFC 8089 file:/... manifest extracts localUri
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

    // Role detection for livestreams (LIVE / TRỰC TIẾP / explicit role)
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

    // tracksChanged event while idle & currentVideo == null MUST be ignored!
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

    // Delayed initialize returns stale activeSnapshot from before stop()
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

    // Separate cold service restores 'buffering' status as PlaybackStatus.loading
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
