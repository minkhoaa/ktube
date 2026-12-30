import 'dart:async';
import 'package:flutter/services.dart';
import '../innertube/models/audio_track.dart';
import '../innertube/models/caption_track.dart';
import '../innertube/models/stream_manifest.dart';
import 'ktuber_player_backend.dart';

class AndroidMedia3Backend implements KtuberPlayerBackend {
  static const String methodChannelName = 'com.ktuber.ktuber/media_engine';
  static const String eventChannelName =
      'com.ktuber.ktuber/media_engine_events';

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final StreamController<BackendPlayerEvent> _eventController =
      StreamController<BackendPlayerEvent>.broadcast();

  StreamSubscription<dynamic>? _nativeEventSub;
  bool _disposed = false;

  AndroidMedia3Backend({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  }) : _methodChannel = methodChannel ?? const MethodChannel(methodChannelName),
       _eventChannel = eventChannel ?? const EventChannel(eventChannelName);

  @override
  Stream<BackendPlayerEvent> get events {
    _ensureEventStreamSubscribed();
    return _eventController.stream;
  }

  void _ensureEventStreamSubscribed() {
    if (_nativeEventSub != null || _disposed) return;
    try {
      StreamSubscription<dynamic>? sub;
      sub = _eventChannel.receiveBroadcastStream().listen(
        (dynamic raw) {
          if (_disposed || _eventController.isClosed) return;
          if (raw is Map) {
            final map = _deepConvertMap(raw);
            final slot = map['slot'] as String? ?? KtuberPlayerBackend.mainSlot;
            final type = map['type'] as String? ?? '';
            if (type.isNotEmpty) {
              _eventController.add(
                BackendPlayerEvent(slot: slot, type: type, data: map),
              );
            }
          }
        },
        onError: (Object error) {
          if (error is MissingPluginException) {
            final current = _nativeEventSub;
            if (identical(current, sub)) {
              _nativeEventSub = null;
              unawaited(current?.cancel());
            }
          }
        },
        onDone: () {
          if (identical(_nativeEventSub, sub)) {
            _nativeEventSub = null;
          }
        },
      );
      _nativeEventSub = sub;
    } on MissingPluginException {
      _nativeEventSub = null;
    } catch (_) {
      _nativeEventSub = null;
    }
  }

  Future<T?> _invokeSafe<T>(String method, [Map<String, dynamic>? args]) async {
    if (_disposed) return null;
    try {
      return await _methodChannel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> _invokeBool(
    String method, [
    Map<String, dynamic>? args,
    Duration? timeout,
  ]) async {
    final outcome = await _invokeOutcomeWithTimeout(
      method,
      args,
      timeout: timeout,
    );
    return outcome.isAccepted;
  }

  Future<PlaybackCommandOutcome> _invokeOutcome(
    String method, [
    Map<String, dynamic>? args,
  ]) => _invokeOutcomeWithTimeout(method, args);

  Future<PlaybackCommandOutcome> _invokeOutcomeWithTimeout(
    String method,
    Map<String, dynamic>? args, {
    Duration? timeout,
  }) async {
    if (_disposed) {
      return const PlaybackCommandOutcome(
        PlaybackOutcomeKind.unavailable,
        code: 'DISPOSED',
        message: 'Backend already disposed',
      );
    }
    try {
      final invocation = _methodChannel.invokeMethod<dynamic>(method, args);
      final raw = timeout != null
          ? await invocation.timeout(timeout)
          : await invocation;
      return _parseOutcome(raw, method: method);
    } on TimeoutException catch (e) {
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.timedOut,
        code: 'TIMED_OUT',
        message: e.message ?? 'Native command timed out: $method',
      );
    } on MissingPluginException catch (e) {
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.disconnected,
        code: 'MISSING_PLUGIN',
        message: e.message,
      );
    } on PlatformException catch (e) {
      return PlaybackCommandOutcome(
        _mapPlatformErrorCode(e.code),
        code: e.code,
        message: e.message,
        payload: method == 'playVideo' && e.details is Map
            ? {'diagnostic': e.details}
            : null,
      );
    } catch (e) {
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.failed,
        code: 'CHANNEL_FAILURE',
        message: e.toString(),
      );
    }
  }

  static PlaybackOutcomeKind _mapPlatformErrorCode(String? code) {
    switch (code?.trim().toUpperCase()) {
      case 'SUPERSEDED':
        return PlaybackOutcomeKind.superseded;
      case 'REJECTED':
      case 'INVALID_ARGUMENT':
      case 'INVALID_ARGS':
        return PlaybackOutcomeKind.rejected;
      case 'UNAVAILABLE':
      case 'NOT_PREPARED':
      case 'IDLE':
        return PlaybackOutcomeKind.unavailable;
      case 'TIMED_OUT':
      case 'TIMEOUT':
      case 'SOCKET_TIMEOUT':
        return PlaybackOutcomeKind.timedOut;
      case 'MISSING_PLUGIN':
      case 'DISCONNECTED':
      case 'ENGINE_DETACHED':
        return PlaybackOutcomeKind.disconnected;
      default:
        return PlaybackOutcomeKind.failed;
    }
  }

  static PlaybackCommandOutcome _parseOutcome(
    dynamic raw, {
    String? method,
    String? expectedVideoId,
  }) {
    if (raw == null) {
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.unavailable,
        code: 'NULL_REPLY',
        message: 'Unexpected null native reply for $method',
        videoId: expectedVideoId,
      );
    }
    if (raw == true) {
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.accepted,
        videoId: expectedVideoId,
      );
    }
    if (raw == false) {
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.rejected,
        code: 'REJECTED',
        message: 'Native command rejected',
        videoId: expectedVideoId,
      );
    }
    if (raw is Map) {
      final map = _deepConvertMap(raw);
      final code = (map['errorCode'] ?? map['code']) as String?;
      final message = (map['errorMessage'] ?? map['message']) as String?;
      final isError =
          code != null &&
          _mapPlatformErrorCode(code) != PlaybackOutcomeKind.accepted &&
          code.trim().toUpperCase() != 'OK';
      final kind = isError
          ? _mapPlatformErrorCode(code)
          : PlaybackOutcomeKind.accepted;
      return PlaybackCommandOutcome(
        kind,
        code: isError ? code : null,
        message: message,
        videoId: (map['videoId'] as String?) ?? expectedVideoId,
        playGeneration: (map['playGeneration'] as num?)?.toInt(),
        sourceAttemptId: (map['sourceAttemptId'] as num?)?.toInt(),
        payload: map,
        authoritativeCapabilities: true,
      );
    }
    return PlaybackCommandOutcome(
      PlaybackOutcomeKind.failed,
      code: 'BAD_REPLY',
      message: 'Unexpected native reply type for $method',
      videoId: expectedVideoId,
    );
  }

  static int? _parseTextureId(dynamic raw) {
    final parsed = (raw as num?)?.toInt();
    return (parsed != null && parsed >= 0) ? parsed : null;
  }

  Future<StreamManifest?> getCachedManifestFormats(String videoId) async {
    final data = await _invokeSafe<Map<Object?, Object?>>(
      'getCachedManifestFormats',
      {'videoId': videoId},
    );
    if (data == null || data['videoId'] != videoId) return null;
    List<StreamFormat> formats(String key) => ((data[key] as List?) ?? const [])
        .whereType<Map>()
        .map((format) => StreamFormat.fromJson(_deepConvertMap(format)))
        .where((format) => format.hasDirectUrl)
        .toList();
    return StreamManifest(
      videoId: videoId,
      isLive: data['isLive'] == true,
      approxDurationMs: data['approxDurationMs'] as int?,
      videoStreams: formats('videoStreams'),
      audioStreams: formats('audioStreams'),
      progressiveStreams: formats('progressiveStreams'),
    );
  }

  @override
  Future<BackendInitResult> initialize(String slot) async {
    _ensureEventStreamSubscribed();
    final raw = await _invokeSafe<dynamic>('initialize', {'slot': slot});
    if (raw is Map) {
      final map = _deepConvertMap(raw);
      return BackendInitResult(
        textureId: _parseTextureId(map['textureId']),
        transport: map['transport'] as String? ?? 'unknown',
        hwAv1: map['hwAv1'] == true,
        hwVp9: map['hwVp9'] == true,
        activeSnapshot: _parseActiveSnapshot(map['activeSnapshot']),
      );
    }
    return const BackendInitResult();
  }

  static BackendActiveSnapshot? _parseActiveSnapshot(dynamic rawSnapshot) {
    if (rawSnapshot is! Map) return null;
    final snap = _deepConvertMap(rawSnapshot);
    final videoId = (snap['videoId'] as String?)?.trim() ?? '';
    if (videoId.isEmpty) return null;

    final availableQualities =
        (snap['availableQualities'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];

    final availableAudioTracks =
        (snap['availableAudioTracks'] as List?)
            ?.whereType<Map>()
            .map((e) => AudioTrack.fromJson(_deepConvertMap(e)))
            .toList() ??
        const <AudioTrack>[];

    return BackendActiveSnapshot(
      privatePlayback: snap['privatePlayback'] == true,
      networkRetries: (snap['networkRetries'] as num?)?.toInt() ?? 0,
      videoId: videoId,
      playGeneration: (snap['playGeneration'] as num?)?.toInt(),
      textureId: _parseTextureId(snap['textureId']),
      playbackRate: (snap['playbackRate'] as num?)?.toDouble() ?? 1.0,
      isLooping: snap['isLooping'] == true,
      isOffline: snap['isOffline'] == true,
      isAudioOnly: snap['isAudioOnly'] == true,
      localUri: snap['localUri'] as String?,
      isLive: snap['isLive'] == true,
      errorMessage: snap['errorMessage'] as String?,
      title: snap['title'] as String? ?? '',
      author: snap['author'] as String? ?? '',
      thumbnailUrl: snap['thumbnailUrl'] as String? ?? '',
      status: (snap['status'] as String?)?.trim() ?? 'idle',
      playWhenReady: snap['playWhenReady'] as bool?,
      positionMs: (snap['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (snap['durationMs'] as num?)?.toInt() ?? 0,
      width: (snap['width'] as num?)?.toInt() ?? 0,
      height: (snap['height'] as num?)?.toInt() ?? 0,
      selectedQuality: snap['selectedQuality'] as String?,
      selectedAudioTrackId: snap['selectedAudioTrackId'] as String?,
      availableQualities: availableQualities,
      availableAudioTracks: availableAudioTracks,
      isFirstFrameRendered: snap['isFirstFrameRendered'] == true,
      requestedRole:
          (snap['requestedRole'] as String?)?.toLowerCase() ?? 'watch',
      resolvedLifecycle:
          (snap['resolvedLifecycle'] as String?)?.toUpperCase() ?? 'UNKNOWN',
      isDynamic: snap['isDynamic'] == true,
      isSeekable: snap.containsKey('isSeekable')
          ? snap['isSeekable'] == true
          : true,
      isLiveDvrEnabled: snap['isLiveDvrEnabled'] == true,
      durationKnown: snap.containsKey('durationKnown')
          ? snap['durationKnown'] == true
          : ((snap['durationMs'] as num?)?.toInt() ?? 0) > 0,
      liveOffsetMs: (snap['liveOffsetMs'] as num?)?.toInt(),
      defaultPositionMs: (snap['defaultPositionMs'] as num?)?.toInt(),
      windowRevision: (snap['windowRevision'] as num?)?.toInt() ?? 0,
      sourceAttemptId: (snap['sourceAttemptId'] as num?)?.toInt() ?? 0,
      surfaceEpoch: (snap['surfaceEpoch'] as num?)?.toInt() ?? 0,
      errorCode:
          snap['lastErrorCode'] as String? ?? snap['errorCode'] as String?,
      diagnostic: snap['diagnostic'] is Map
          ? _deepConvertMap(snap['diagnostic'] as Map)
          : null,
      captionTracks: CaptionTrack.parseList(snap['captionTracks']),
      storyboardSpec: snap['storyboardSpec'] as String?,
    );
  }

  Future<void> markWatchTap(String videoId, {int? upMs}) async {
    try {
      await _invokeBool('markWatchTap', {'videoId': videoId, 'upMs': upMs});
    } on PlatformException {
      return;
    }
  }

  @override
  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) {
    return _invokeBool('prefetchPointerDown', {
      'videoId': videoId,
      'role': role,
      'preferVietnameseAudio': preferVietnameseAudio,
      'preferredQualityHeight': preferredQualityHeight,
    });
  }

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) {
    final limited = videoIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(2)
        .toList(growable: false);
    if (limited.isEmpty) {
      return Future<bool>.value(false);
    }
    return _invokeBool('prefetchWatch', {
      'videoIds': limited,
      'precacheFirst': precacheFirst,
      'roles': {for (final id in limited) id: roles[id] ?? 'watch'},
      if (standbyMetadata?['videoId'] == limited.first)
        'standbyMetadata': standbyMetadata,
      'preferVietnameseAudio': preferVietnameseAudio,
      'preferredQualityHeight': preferredQualityHeight,
    });
  }

  @override
  Future<bool> preloadShorts(
    List<String> videoIds, {
    bool preferVietnameseAudio = true,
  }) {
    return _invokeBool('preloadShorts', {
      'videoIds': videoIds,
      'preferVietnameseAudio': preferVietnameseAudio,
    });
  }

  @override
  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async {
    _ensureEventStreamSubscribed();
    dynamic raw;
    try {
      raw = await _invokeSafe<dynamic>('prepareNextShort', {
        'videoId': videoId,
        'title': title,
        'author': author,
        'thumbnailUrl': thumbnailUrl,
        'preferVietnameseAudio': preferVietnameseAudio,
      });
    } on PlatformException catch (e) {
      if (e.code == 'SUPERSEDED') return null;
      rethrow;
    }

    if (raw is! Map) return null;
    final map = _deepConvertMap(raw);
    return PreparedShortResult(
      textureId: _parseTextureId(map['textureId']),
      playGeneration: (map['playGeneration'] as num?)?.toInt(),
      videoId: map['videoId'] as String? ?? videoId,
      alreadyReady: map['alreadyReady'] == true,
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
    _ensureEventStreamSubscribed();
    dynamic raw;
    try {
      raw = await _invokeSafe<dynamic>('activatePreparedShort', {
        'videoId': videoId,
        'title': title,
        'author': author,
        'thumbnailUrl': thumbnailUrl,
        'preferVietnameseAudio': preferVietnameseAudio,
        'loop': loop,
        'forceRefresh': forceRefresh,
      });
    } on PlatformException catch (e) {
      if (e.code == 'SUPERSEDED') return null;
      rethrow;
    }

    if (raw is! Map) return null;
    return _parsePlayResult(_deepConvertMap(raw), fallbackVideoId: videoId);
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
    _ensureEventStreamSubscribed();
    dynamic raw;
    try {
      raw = await _invokeSafe<dynamic>('playVideo', {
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
        'localUri': ?localUri,
        if (isAudioOnly) 'isAudioOnly': true,
        'forceRefresh': forceRefresh,
        'startPositionMs': startPositionMs,
      });
    } on PlatformException catch (e) {
      if (e.code == 'SUPERSEDED') return null;
      rethrow;
    }

    if (raw is! Map) return null;
    return _parsePlayResult(_deepConvertMap(raw), fallbackVideoId: videoId);
  }

  @override
  Future<PlaybackCommandOutcome> playVideoWithOutcome({
    WatchAttemptOptions? options,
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
    _ensureEventStreamSubscribed();
    final outcome = await _invokeOutcomeWithTimeout('playVideo', {
      if (options != null) ...{
        'privatePlayback': options.privatePlayback,
        'networkRetries': options.networkRetries,
        'preferredAudioLanguage': ?options.audioLanguage,
        'fixedQuality': options.fixedQuality,
      },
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
      'localUri': ?localUri,
      if (isAudioOnly) 'isAudioOnly': true,
      'forceRefresh': forceRefresh,
      'startPositionMs': startPositionMs,
    }, timeout: const Duration(seconds: 45));
    if (outcome.payload case final Map<String, dynamic> map) {
      if (outcome.isAccepted && map['playGeneration'] == null) {
        return PlaybackCommandOutcome(
          PlaybackOutcomeKind.unavailable,
          code: 'MISSING_GENERATION',
          message: 'Native play reply omitted playGeneration',
          videoId: videoId,
          payload: map,
        );
      }
      final replyId = map['videoId'] as String?;
      if (outcome.isAccepted && replyId != null && replyId != videoId) {
        return PlaybackCommandOutcome(
          PlaybackOutcomeKind.rejected,
          code: 'VIDEO_ID_MISMATCH',
          message: 'Native play reply belongs to another video',
          videoId: replyId,
          playGeneration: outcome.playGeneration,
          payload: map,
        );
      }
      if (outcome.isAccepted) {
        return PlaybackCommandOutcome(
          PlaybackOutcomeKind.accepted,
          code: outcome.code,
          message: outcome.message,
          videoId: outcome.videoId,
          playGeneration: outcome.playGeneration,
          sourceAttemptId: outcome.sourceAttemptId,
          payload: map,
          playResult: _parsePlayResult(map, fallbackVideoId: videoId),
          authoritativeCapabilities: true,
        );
      }
    }
    return outcome;
  }

  static BackendPlayResult _parsePlayResult(
    Map<String, dynamic> map, {
    required String fallbackVideoId,
  }) {
    final availableQualities =
        (map['availableQualities'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];

    final availableAudioTracks =
        (map['availableAudioTracks'] as List?)
            ?.whereType<Map>()
            .map((e) => AudioTrack.fromJson(_deepConvertMap(e)))
            .toList() ??
        const <AudioTrack>[];

    final captionTracks = CaptionTrack.parseList(map['captionTracks']);
    return BackendPlayResult(
      playGeneration: (map['playGeneration'] as num?)?.toInt(),
      videoId: map['videoId'] as String? ?? fallbackVideoId,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      selectedQuality: map['selectedQuality'] as String?,
      selectedAudioTrackId: map['selectedAudioTrackId'] as String?,
      availableQualities: availableQualities,
      availableAudioTracks: availableAudioTracks,
      captionTracks: captionTracks,
      storyboardSpec: map['storyboardSpec'] as String?,
      clientUsed: map['clientUsed'] as String?,
      protocol: map['protocol'] as String?,
      textureId: _parseTextureId(map['textureId']),
      preDecodedHit: map['preDecodedHit'] == true,
      standbyBufferingHit: map['standbyBufferingHit'] == true,
      firstFrameRendered: map['firstFrameRendered'] == true,
      isPlaying: map['isPlaying'] == true,
      telemetry: map['telemetry'] as Map<String, dynamic>?,
      playbackState: (map['playbackState'] as num?)?.toInt(),
      width: (map['width'] as num?)?.toInt() ?? 0,
      height: (map['height'] as num?)?.toInt() ?? 0,
      slot: (map['slot'] as String?) ?? 'main',
      requestedRole:
          (map['requestedRole'] as String?)?.toLowerCase() ?? 'watch',
      resolvedLifecycle:
          (map['resolvedLifecycle'] as String?)?.toUpperCase() ?? 'UNKNOWN',
      isLive: map['isLive'] == true,
      isDynamic: map['isDynamic'] == true,
      isSeekable: map.containsKey('isSeekable')
          ? map['isSeekable'] == true
          : true,
      isLiveDvrEnabled: map['isLiveDvrEnabled'] == true,
      durationKnown: map.containsKey('durationKnown')
          ? map['durationKnown'] == true
          : ((map['durationMs'] as num?)?.toInt() ?? 0) > 0,
      liveOffsetMs: (map['liveOffsetMs'] as num?)?.toInt(),
      defaultPositionMs: (map['defaultPositionMs'] as num?)?.toInt(),
      windowRevision: (map['windowRevision'] as num?)?.toInt() ?? 0,
      sourceAttemptId: (map['sourceAttemptId'] as num?)?.toInt() ?? 0,
      surfaceEpoch: (map['surfaceEpoch'] as num?)?.toInt() ?? 0,
      errorCode: map['lastErrorCode'] as String? ?? map['errorCode'] as String?,
    );
  }

  @override
  Future<bool> pause(String slot) => _invokeBool('pause', {'slot': slot});

  @override
  Future<bool> resume(String slot) => _invokeBool('resume', {'slot': slot});

  @override
  Future<bool> stop(String slot) => _invokeBool('stop', {'slot': slot});

  @override
  Future<bool> seekTo(String slot, int positionMs) =>
      _invokeBool('seekTo', {'slot': slot, 'positionMs': positionMs});

  @override
  Future<bool> previewSeek(String videoId, int generation, int? positionMs) =>
      _invokeBool('previewSeek', {
        'videoId': videoId,
        'playGeneration': generation,
        'positionMs': positionMs,
      });

  @override
  Future<bool> seekToLiveEdge(String slot) =>
      _invokeBool('seekToLiveEdge', {'slot': slot});

  @override
  Future<bool> setContentCountry(String country) =>
      _invokeBool('setContentCountry', {'gl': country});

  @override
  Future<bool> applyRemoteClientConfig(String rawJson) =>
      _invokeBool('applyRemoteClientConfig', {'json': rawJson});

  @override
  Future<bool> resetRemoteClientConfig() =>
      _invokeBool('resetRemoteClientConfig', {});

  @override
  Future<bool> resetPlaybackIdentityContext() =>
      _invokeBool('resetPlaybackIdentityContext', {});

  @override
  Future<BackendActiveSnapshot?> getSlotSnapshot(String slot) async {
    final outcome = await _invokeOutcome('getSlotSnapshot', {'slot': slot});
    final payload = outcome.payload;
    if (payload is! Map<String, dynamic>) return null;
    final snapshot = _parseActiveSnapshot(payload);
    if (snapshot == null || snapshot.videoId.isEmpty) return null;
    return snapshot;
  }

  @override
  Future<bool> setPlaybackRate(String slot, double rate) =>
      _invokeBool('setPlaybackRate', {'slot': slot, 'rate': rate});

  @override
  Future<void> markWatchPrivate(String videoId, int? playGeneration) async {
    await _invokeBool('markWatchPrivate', {
      'videoId': videoId,
      'playGeneration': ?playGeneration,
    });
  }

  @override
  Future<bool> setLooping(String slot, bool looping) =>
      _invokeBool('setLooping', {'slot': slot, 'looping': looping});

  @override
  Future<bool> setVolume(String slot, double volume) =>
      _invokeBool('setVolume', {'slot': slot, 'volume': volume});

  @override
  Future<bool> setQuality(
    String slot,
    int maxHeight, {
    bool fixedMode = false,
  }) => _invokeBool('setQuality', {
    'slot': slot,
    'maxHeight': maxHeight,
    'fixedMode': fixedMode,
  });

  @override
  Future<bool> setAudioTrack(
    String slot, {
    String? languageCode,
    String? trackId,
  }) => _invokeBool('setAudioTrack', {
    'slot': slot,
    'languageCode': languageCode,
    'trackId': trackId,
  });

  @override
  Future<bool> setAudioOnlyMode(String slot, bool enabled) =>
      _invokeBool('setAudioOnlyMode', {'slot': slot, 'enabled': enabled});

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
    final raw = await _invokeSafe<dynamic>('setEqualizer', {
      'slot': slot,
      'gainsDb': gainsDb,
      'bassBoostStrength': bassBoostStrength,
      'virtualizerStrength': virtualizerStrength,
      'loudnessGainMb': loudnessGainMb,
    });
    return raw is Map
        ? _deepConvertMap(raw)
        : {'applied': false, 'error': 'Media3'};
  }

  @override
  Future<bool> setSkipSilence(String slot, bool enabled) =>
      _invokeBool('setSkipSilence', {'slot': slot, 'enabled': enabled});

  static const _cacheChannel = MethodChannel(methodChannelName);

  static Future<int> getCacheSizeBytes() async =>
      await _cacheChannel.invokeMethod<int>('getCacheSizeBytes') ?? 0;

  static Future<bool> clearMediaCache() async =>
      await _cacheChannel.invokeMethod<bool>('clearMediaCache') ?? false;

  @override
  Future<Map<String, dynamic>> getTelemetry(String slot) async {
    final raw = await _invokeSafe<dynamic>('getTelemetry', {'slot': slot});
    if (raw is Map) {
      return _deepConvertMap(raw);
    }
    return const <String, dynamic>{};
  }

  @override
  Future<bool> disposeSlot(String slot) =>
      _invokeBool('disposeSlot', {'slot': slot});

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _nativeEventSub?.cancel();
    _nativeEventSub = null;
    if (!_eventController.isClosed) {
      await _eventController.close();
    }
  }

  static Map<String, dynamic> _deepConvertMap(Map<dynamic, dynamic> raw) {
    final result = <String, dynamic>{};
    raw.forEach((key, value) {
      result[key.toString()] = _deepConvertValue(value);
    });
    return result;
  }

  static dynamic _deepConvertValue(dynamic value) {
    if (value is Map) {
      return _deepConvertMap(value);
    }
    if (value is List) {
      return value.map(_deepConvertValue).toList();
    }
    return value;
  }
}
