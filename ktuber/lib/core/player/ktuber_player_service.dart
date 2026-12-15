import 'dart:async';
import '../innertube/models/audio_track.dart';
import '../innertube/models/stream_manifest.dart';
import '../innertube/models/video_item.dart';
import 'android_media3_backend.dart';
import 'ktuber_player_backend.dart';
import 'player_state.dart';

export 'ktuber_player_backend.dart'
    show BackendPlayResult, PlayVideoResult, PreparedShortResult;

// MethodChannel replies and EventChannel callbacks can cross. Hold tagged events
// until the reply identifies this play, including replays of the same video.
class _SlotPlayback {
  _SlotPlayback(this.videoId);

  final String videoId;
  int? _generation;
  bool _confirmed = false;
  bool tracksReported = false;
  final _early = <BackendPlayerEvent>[];

  bool accepts(BackendPlayerEvent event) {
    if (event.videoId != null && event.videoId != videoId) return false;
    // Older backends can omit both generations. Once tagged, require an exact match.
    if (event.playGeneration == null) return _generation == null;
    if (event.videoId != videoId) return false;
    if (!_confirmed) {
      _early.add(event);
      return false;
    }
    return event.playGeneration == _generation;
  }

  void confirm(int? generation, void Function(BackendPlayerEvent) replay) {
    _generation = generation;
    _confirmed = true;
    for (final event in _early) {
      replay(event);
    }
    _early.clear();
  }
}

class KtuberPlayerService {
  static final RegExp _qualityHeightRegex = RegExp(r'(\d{3,4})p');
  static const Duration watchPrefetchDedupeWindow = Duration(seconds: 30);

  final KtuberPlayerBackend _backend;
  final DateTime Function() _now;
  final StreamController<KtuberPlayerState> _stateController =
      StreamController<KtuberPlayerState>.broadcast();
  final StreamController<KtuberPlayerState> _shortsStateController =
      StreamController<KtuberPlayerState>.broadcast();

  void Function(KtuberPlayerState)? onStateChanged;

  KtuberPlayerState _state = const KtuberPlayerState(
    status: PlaybackStatus.idle,
  );
  KtuberPlayerState _shortsState = const KtuberPlayerState(
    status: PlaybackStatus.idle,
  );

  final _mediaActions = StreamController<String>.broadcast();
  Stream<String> get mediaActions => _mediaActions.stream;
  StreamSubscription<BackendPlayerEvent>? _eventSub;
  Future<void>? _mainInitFuture;
  Future<int?>? _shortsInitFuture;
  bool _mainInitialized = false;
  bool _shortsInitialized = false;
  bool _disposed = false;

  _SlotPlayback? _mainPlayback;
  _SlotPlayback? _shortsPlayback;
  _SlotPlayback? _standbyPlayback;
  int _mainPlayGeneration = 0;
  int _shortsPlayGeneration = 0;
  List<double>? _equalizerGains;
  int _bass = 0;
  int _virtualizer = 0;
  final _effects = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get effectStatus => _effects.stream;

  String? _lastWatchPrefetchKey;
  bool _lastWatchPrefetchPrecacheFirst = false;
  DateTime? _lastWatchPrefetchAt;
  bool _lastWatchPrefetchAccepted = true;

  String? _preparedShortVideoId;
  int? _preparedShortTextureId;
  int _preparedShortWidth = 0;
  int _preparedShortHeight = 0;
  bool _preparedShortFirstFrameReady = false;

  int _shortsActivatingGeneration = 0;
  bool _receivedShortsFirstFrameDuringActivate = false;

  static int? _validTextureId(int? raw) =>
      (raw != null && raw >= 0) ? raw : null;

  static int? _parseTextureId(dynamic raw) =>
      _validTextureId((raw as num?)?.toInt());

  KtuberPlayerService({
    KtuberPlayerBackend? backend,
    this.onStateChanged,
    DateTime Function()? clock,
  }) : _backend = backend ?? AndroidMedia3Backend(),
       _now = clock ?? DateTime.now;

  KtuberPlayerState get state => _state;
  Stream<KtuberPlayerState> get stateStream => _stateController.stream;

  KtuberPlayerState get shortsState => _shortsState;
  Stream<KtuberPlayerState> get shortsStateStream =>
      _shortsStateController.stream;

  int? get textureId => _state.textureId;
  int? get shortsTextureId => _shortsState.textureId;
  bool get lastWatchPrefetchAccepted => _lastWatchPrefetchAccepted;
  String? get preparedShortVideoId => _preparedShortVideoId;
  int? get preparedShortTextureId => _preparedShortTextureId;
  int get preparedShortWidth => _preparedShortWidth;
  int get preparedShortHeight => _preparedShortHeight;
  bool get isPreparedShortReady => _preparedShortFirstFrameReady;

  void clearPreparedShortState() {
    _standbyPlayback = null;
    _preparedShortVideoId = null;
    _preparedShortTextureId = null;
    _preparedShortWidth = 0;
    _preparedShortHeight = 0;
    _preparedShortFirstFrameReady = false;
  }

  void _clearWatchPrefetchDedupe() {
    _lastWatchPrefetchKey = null;
    _lastWatchPrefetchPrecacheFirst = false;
    _lastWatchPrefetchAt = null;
  }

  void _emitMainState(KtuberPlayerState next) {
    if (_disposed) return;
    _state = next;
    onStateChanged?.call(_state);
    if (!_stateController.isClosed) {
      _stateController.add(_state);
    }
  }

  void _emitShortsState(KtuberPlayerState next) {
    if (_disposed) return;
    _shortsState = next;
    if (!_shortsStateController.isClosed) {
      _shortsStateController.add(_shortsState);
    }
  }

  void _ensureEventSubscription() {
    if (_eventSub != null || _disposed) return;
    _eventSub = _backend.events.listen(_handleBackendEvent);
  }

  @override
  String toString() =>
      'KtuberPlayerService(main: ${_state.status}, shorts: ${_shortsState.status})';

  Future<void> initialize() {
    if (_disposed) return Future.value();
    if (_mainInitialized && _state.textureId != null) {
      return Future.value();
    }
    return _mainInitFuture ??= _doInitializeMain();
  }

  Future<void> _doInitializeMain() async {
    final initGeneration = _mainPlayGeneration;
    try {
      _ensureEventSubscription();
      final result = await _backend.initialize(KtuberPlayerBackend.mainSlot);
      if (_disposed) return;
      _mainInitialized = true;
      final snap = result.activeSnapshot;
      final snapStatus = snap != null ? _parseStatus(snap.status) : null;
      final shouldRestoreSnapshot =
          initGeneration == _mainPlayGeneration &&
          _mainPlayback == null &&
          _state.currentVideo == null &&
          _state.status == PlaybackStatus.idle &&
          snap != null &&
          snap.videoId.isNotEmpty &&
          snapStatus != null &&
          snapStatus != PlaybackStatus.idle;

      final validTexId = _validTextureId(result.textureId);
      if (shouldRestoreSnapshot) {
        _mainPlayback = _SlotPlayback(snap.videoId)
          ..confirm(snap.playGeneration, _handleBackendEvent);
        final matchedAudio = _matchAudioTrack(
          snap.availableAudioTracks,
          snap.selectedAudioTrackId,
          preferVietnamese: false,
        );
        _emitMainState(
          _state.copyWith(
            textureId: validTexId ?? _state.textureId,
            currentVideo: VideoItem(
              id: snap.videoId,
              title: snap.title,
              author: snap.author,
              duration: snap.isLive ? 'LIVE' : '',
              thumbnailUrl: snap.thumbnailUrl,
            ),
            status: snapStatus,
            playbackRate: snap.playbackRate,
            isLooping: snap.isLooping,
            isOffline: snap.isOffline,
            isAudioOnlyMode: snap.isAudioOnly,
            localUri: snap.localUri,
            errorMessage: snap.errorMessage,
            position: Duration(
              milliseconds: snap.positionMs > 0 ? snap.positionMs : 0,
            ),
            duration: Duration(
              milliseconds: snap.durationMs > 0 ? snap.durationMs : 0,
            ),
            videoWidth: snap.width > 0 ? snap.width : 0,
            videoHeight: snap.height > 0 ? snap.height : 0,
            selectedQuality: snap.selectedQuality,
            selectedAudioTrack: matchedAudio,
            availableQualities: snap.availableQualities,
            availableAudioTracks: snap.availableAudioTracks,
            isFirstFrameRendered: snap.isFirstFrameRendered,
            clearErrorMessage: snapStatus != PlaybackStatus.error,
          ),
        );
      } else if (validTexId != null) {
        _emitMainState(_state.copyWith(textureId: validTexId));
      }
      await _applyEffects(KtuberPlayerBackend.mainSlot);
    } finally {
      _mainInitFuture = null;
    }
  }

  Future<int?> initializeShortsSlot() {
    if (_disposed) return Future.value(null);
    if (_shortsInitialized && _shortsState.textureId != null) {
      return Future.value(_shortsState.textureId);
    }
    return _shortsInitFuture ??= _doInitializeShorts();
  }

  Future<int?> _doInitializeShorts() async {
    try {
      _ensureEventSubscription();
      final result = await _backend.initialize(KtuberPlayerBackend.shortsSlot);
      if (_disposed) return null;
      _shortsInitialized = true;
      await _applyEffects(KtuberPlayerBackend.shortsSlot);
      if (_disposed) return null;
      final validTexId = _validTextureId(result.textureId);
      if (validTexId != null) {
        _emitShortsState(_shortsState.copyWith(textureId: validTexId));
      }
      return _shortsState.textureId;
    } finally {
      _shortsInitFuture = null;
    }
  }

  Future<void> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    if (_disposed || videoId.isEmpty) return;
    await _backend.prefetchPointerDown(
      videoId,
      role: role,
      preferVietnameseAudio: preferVietnameseAudio,
      preferredQualityHeight: preferredQualityHeight,
    );
  }

  Future<void> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    if (_disposed) return;
    final limited = videoIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(2)
        .toList(growable: false);
    if (limited.isEmpty) return;

    final targets = limited.map((id) => (id, roles[id] ?? 'watch')).join(',');
    final key = '$preferVietnameseAudio:$preferredQualityHeight:$targets';
    final now = _now();
    final withinWindow =
        _lastWatchPrefetchAt != null &&
        now.difference(_lastWatchPrefetchAt!) < watchPrefetchDedupeWindow;
    final alreadyCovered =
        _lastWatchPrefetchKey == key &&
        withinWindow &&
        (!precacheFirst || _lastWatchPrefetchPrecacheFirst);
    if (alreadyCovered) {
      _lastWatchPrefetchAccepted = true;
      return;
    }

    final prevKey = _lastWatchPrefetchKey;
    final prevPrecacheFirst = _lastWatchPrefetchPrecacheFirst;
    final prevAt = _lastWatchPrefetchAt;

    _lastWatchPrefetchKey = key;
    _lastWatchPrefetchPrecacheFirst = precacheFirst;
    _lastWatchPrefetchAt = now;

    try {
      final accepted = await _backend.prefetchWatchCandidates(
        limited,
        precacheFirst: precacheFirst,
        roles: roles,
        preferVietnameseAudio: preferVietnameseAudio,
        preferredQualityHeight: preferredQualityHeight,
      );
      _lastWatchPrefetchAccepted = accepted;
      if (!accepted &&
          _lastWatchPrefetchKey == key &&
          _lastWatchPrefetchAt == now) {
        _lastWatchPrefetchKey = prevKey;
        _lastWatchPrefetchPrecacheFirst = prevPrecacheFirst;
        _lastWatchPrefetchAt = prevAt;
      }
    } catch (_) {
      _lastWatchPrefetchAccepted = false;
      if (_lastWatchPrefetchKey == key && _lastWatchPrefetchAt == now) {
        _lastWatchPrefetchKey = prevKey;
        _lastWatchPrefetchPrecacheFirst = prevPrecacheFirst;
        _lastWatchPrefetchAt = prevAt;
      }
      rethrow;
    }
  }

  Future<void> preloadShorts(
    List<String> videoIds, {
    bool preferVietnameseAudio = true,
  }) async {
    if (_disposed) return;
    final cleaned = videoIds.where((id) => id.isNotEmpty).toSet().toList();
    if (cleaned.isEmpty) return;
    await _backend.preloadShorts(
      cleaned,
      preferVietnameseAudio: preferVietnameseAudio,
    );
  }

  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async {
    if (_disposed || videoId.isEmpty) return null;
    final generation = _shortsPlayGeneration;
    final playback = _standbyPlayback = _SlotPlayback(videoId);
    _ensureEventSubscription();
    if (_preparedShortVideoId != videoId) {
      _preparedShortVideoId = videoId;
      _preparedShortTextureId = null;
      _preparedShortWidth = 0;
      _preparedShortHeight = 0;
      _preparedShortFirstFrameReady = false;
    }
    try {
      final result = await _backend.prepareNextShort(
        videoId: videoId,
        title: title,
        author: author,
        thumbnailUrl: thumbnailUrl,
        preferVietnameseAudio: preferVietnameseAudio,
      );
      if (_disposed ||
          generation != _shortsPlayGeneration ||
          playback != _standbyPlayback) {
        return null;
      }
      if (result == null) {
        if (_preparedShortVideoId == videoId &&
            !_preparedShortFirstFrameReady) {
          clearPreparedShortState();
        }
        return null;
      }
      final sameVideo = _preparedShortVideoId == result.videoId;
      final validTexId = _validTextureId(result.textureId);
      _preparedShortVideoId = result.videoId;
      _preparedShortTextureId =
          validTexId ?? (sameVideo ? _preparedShortTextureId : null);
      if (!sameVideo) {
        _preparedShortWidth = 0;
        _preparedShortHeight = 0;
      }
      _preparedShortFirstFrameReady =
          result.alreadyReady || (sameVideo && _preparedShortFirstFrameReady);
      playback.confirm(result.playGeneration, _handleBackendEvent);
      return result;
    } catch (_) {
      if (playback != _standbyPlayback) return null;
      if (_preparedShortVideoId == videoId && !_preparedShortFirstFrameReady) {
        clearPreparedShortState();
      }
      return null;
    }
  }

  Future<PlayVideoResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
  }) async {
    if (_disposed || videoId.isEmpty) return null;
    final generation = ++_shortsPlayGeneration;
    final playback = _shortsPlayback = _SlotPlayback(videoId);

    final prevTextureId = _shortsState.textureId;
    final optimisticTextureId =
        (_preparedShortVideoId == videoId && _preparedShortFirstFrameReady)
        ? _validTextureId(_preparedShortTextureId)
        : null;
    final optimisticHit = optimisticTextureId != null;
    final optimisticWidth = optimisticHit ? _preparedShortWidth : 0;
    final optimisticHeight = optimisticHit ? _preparedShortHeight : 0;

    clearPreparedShortState();

    if (!_shortsInitialized || _shortsState.textureId == null) {
      await initializeShortsSlot();
      if (_disposed || generation != _shortsPlayGeneration) return null;
    }

    final shortVideo = VideoItem(
      id: videoId,
      title: title ?? '',
      author: author ?? '',
      duration: '',
      thumbnailUrl: thumbnailUrl ?? '',
    );

    _shortsActivatingGeneration = generation;
    _receivedShortsFirstFrameDuringActivate = false;

    _emitShortsState(
      _shortsState.copyWith(
        textureId: optimisticHit ? optimisticTextureId : _shortsState.textureId,
        status: optimisticHit ? PlaybackStatus.playing : PlaybackStatus.loading,
        currentVideo: shortVideo,
        position: Duration.zero,
        duration: Duration.zero,
        bufferPosition: Duration.zero,
        isLooping: loop,
        isFirstFrameRendered: optimisticHit,
        videoWidth: optimisticWidth,
        videoHeight: optimisticHeight,
        availableQualities: const [],
        availableAudioTracks: const [],
        captionTracks: const [],
        captionLines: const [],
        clearSelectedQuality: true,
        clearSelectedAudioTrack: true,
        clearSelectedCaptionTrack: true,
        clearErrorMessage: true,
        clearLastTelemetry: true,
      ),
    );

    try {
      final result = await _backend.activatePreparedShort(
        videoId: videoId,
        title: title,
        author: author,
        thumbnailUrl: thumbnailUrl,
        preferVietnameseAudio: preferVietnameseAudio,
        loop: loop,
      );

      if (_disposed || generation != _shortsPlayGeneration) return null;
      if (result == null) {
        _shortsPlayback = null;
        if (optimisticHit && !_receivedShortsFirstFrameDuringActivate) {
          _emitShortsState(
            _shortsState.copyWith(
              textureId: prevTextureId ?? _shortsState.textureId,
              status: PlaybackStatus.idle,
              isFirstFrameRendered: false,
              videoWidth: 0,
              videoHeight: 0,
            ),
          );
        }
        return null;
      }

      // A standby hit can still be buffering. Account for its state and first
      // frame callbacks before deciding whether to keep the optimistic frame.
      playback.confirm(result.playGeneration, _handleBackendEvent);
      if (_disposed || generation != _shortsPlayGeneration) return null;
      if (_shortsState.status == PlaybackStatus.error) return result;
      final matchedAudio = _matchAudioTrack(
        result.availableAudioTracks,
        result.selectedAudioTrackId,
        preferVietnamese: preferVietnameseAudio,
      );

      final validResultTexId = _validTextureId(result.textureId);
      final standbyHit = result.preDecodedHit || result.standbyBufferingHit;
      final fallbackTexId = (optimisticHit && !standbyHit)
          ? prevTextureId
          : _shortsState.textureId;
      final nextTextureId = validResultTexId ?? fallbackTexId;

      final frameReady =
          result.firstFrameRendered || _receivedShortsFirstFrameDuringActivate;
      final nextStatus = frameReady && standbyHit
          ? PlaybackStatus.playing
          : !frameReady && (optimisticHit || result.standbyBufferingHit)
          ? PlaybackStatus.loading
          : _shortsState.status;

      final nextWidth = result.width > 0
          ? result.width
          : (frameReady ? _shortsState.videoWidth : 0);
      final nextHeight = result.height > 0
          ? result.height
          : (frameReady ? _shortsState.videoHeight : 0);

      _emitShortsState(
        _shortsState.copyWith(
          textureId: nextTextureId,
          status: nextStatus,
          isFirstFrameRendered: frameReady,
          videoWidth: nextWidth,
          videoHeight: nextHeight,
          duration: result.durationMs > 0
              ? Duration(milliseconds: result.durationMs)
              : _shortsState.duration,
          selectedQuality: playback.tracksReported
              ? null
              : result.selectedQuality,
          availableQualities:
              !playback.tracksReported && result.availableQualities.isNotEmpty
              ? result.availableQualities
              : null,
          availableAudioTracks: playback.tracksReported
              ? null
              : result.availableAudioTracks,
          selectedAudioTrack: playback.tracksReported ? null : matchedAudio,
          captionTracks: result.captionTracks,
        ),
      );

      return result;
    } catch (e) {
      if (_disposed || generation != _shortsPlayGeneration) return null;
      _shortsPlayback = null;
      _emitShortsState(
        _shortsState.copyWith(
          textureId: optimisticHit
              ? (prevTextureId ?? _shortsState.textureId)
              : _shortsState.textureId,
          status: PlaybackStatus.error,
          errorMessage: e.toString(),
          isFirstFrameRendered: false,
          videoWidth: 0,
          videoHeight: 0,
        ),
      );
      return null;
    } finally {
      if (_shortsActivatingGeneration == generation) {
        _shortsActivatingGeneration = 0;
        _receivedShortsFirstFrameDuringActivate = false;
      }
    }
  }

  static String resolvePlaybackRole(VideoItem video, {String? explicitRole}) {
    final normalizedExplicit = explicitRole?.trim().toLowerCase();
    if (normalizedExplicit != null && normalizedExplicit.isNotEmpty) {
      return normalizedExplicit;
    }
    return video.isLive ? 'live' : (video.isShort ? 'shorts' : 'watch');
  }

  Future<StreamManifest?> getCachedManifestFormats(String videoId) async {
    final backend = _backend;
    return backend is AndroidMedia3Backend
        ? backend.getCachedManifestFormats(videoId)
        : null;
  }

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
    if (_disposed) return;
    final generation = ++_mainPlayGeneration;
    final playback = _mainPlayback = _SlotPlayback(video.id);
    _clearWatchPrefetchDedupe();
    await initialize();
    if (_disposed || generation != _mainPlayGeneration) return;

    final trimmedLocalUri = localUri?.trim();
    final effectiveLocalUri =
        (trimmedLocalUri != null && trimmedLocalUri.isNotEmpty)
        ? trimmedLocalUri
        : null;
    final effectiveRole = effectiveLocalUri != null
        ? (role?.trim().isNotEmpty == true
              ? role!.trim().toLowerCase()
              : 'watch')
        : resolvePlaybackRole(video, explicitRole: role);

    final startMs = effectiveRole == 'live' || startPositionMs < 0
        ? 0
        : startPositionMs;

    // Reset first-frame flag, playback progress, and all per-video metadata
    // immediately; NEVER set PlaybackStatus.playing or isFirstFrameRendered: true prematurely.
    _emitMainState(
      _state.copyWith(
        status: PlaybackStatus.loading,
        currentVideo: video,
        position: Duration(milliseconds: startMs),
        isOffline: effectiveLocalUri != null,
        isAudioOnlyMode: effectiveLocalUri != null
            ? isAudioOnly
            : !_state.isOffline && _state.isAudioOnlyMode,
        localUri: effectiveLocalUri,
        duration: Duration.zero,
        bufferPosition: Duration.zero,
        isFirstFrameRendered: false,
        videoWidth: 0,
        videoHeight: 0,
        availableQualities: const [],
        availableAudioTracks: const [],
        captionTracks: const [],
        captionLines: const [],
        clearSelectedQuality: true,
        clearSelectedAudioTrack: true,
        clearSelectedCaptionTrack: true,
        clearWatchNextData: true,
        clearErrorMessage: true,
        clearLastTelemetry: true,
      ),
    );

    try {
      final result = await _backend.playVideo(
        slot: KtuberPlayerBackend.mainSlot,
        videoId: video.id,
        role: effectiveRole,
        title: video.title,
        author: video.author,
        thumbnailUrl: video.thumbnailUrl,
        preferredQualityHeight: preferredQualityHeight,
        preferVietnameseAudio: preferVietnameseAudio,
        autoPlay: true,
        loop: _state.isLooping,
        localUri: effectiveLocalUri,
        isAudioOnly: effectiveLocalUri != null && isAudioOnly,
        forceRefresh: forceRefresh && effectiveLocalUri == null,
        startPositionMs: startMs,
      );

      if (_disposed || generation != _mainPlayGeneration) return;
      if (result == null) {
        _mainPlayback = null;
        return;
      }

      final matchedAudio = _matchAudioTrack(
        result.availableAudioTracks,
        result.selectedAudioTrackId,
        preferVietnamese: preferVietnameseAudio,
      );

      _emitMainState(
        _state.copyWith(
          duration: result.durationMs > 0
              ? Duration(milliseconds: result.durationMs)
              : _state.duration,
          selectedQuality: result.selectedQuality ?? _state.selectedQuality,
          availableQualities: result.availableQualities.isNotEmpty
              ? result.availableQualities
              : _state.availableQualities,
          availableAudioTracks: result.availableAudioTracks.isNotEmpty
              ? result.availableAudioTracks
              : _state.availableAudioTracks,
          selectedAudioTrack: matchedAudio ?? _state.selectedAudioTrack,
          captionTracks: result.captionTracks,
        ),
      );
      playback.confirm(result.playGeneration, _handleBackendEvent);
    } catch (e) {
      if (_disposed || generation != _mainPlayGeneration) return;
      _mainPlayback = null;
      _emitMainState(
        _state.copyWith(
          status: PlaybackStatus.error,
          errorMessage: e.toString(),
          isFirstFrameRendered: false,
        ),
      );
    }
  }

  /// Plays a video with a pre-fetched [StreamManifest] without mutating the
  /// manifest's stream lists and without triggering double native open calls.
  Future<void> playStream(
    VideoItem video,
    StreamManifest manifest, {
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    String? localUri,
    String? role,
  }) async {
    if (_disposed) return;

    final effectiveLocalUri = (localUri != null && localUri.trim().isNotEmpty)
        ? localUri.trim()
        : _extractLocalUriFromManifest(manifest);

    // Extract fallback metadata non-destructively (never mutates manifest lists)
    final manifestQualities = manifest.availableQualities;
    final manifestAudioTracks = manifest.uniqueAudioTracks;
    final preferredAudio = preferVietnameseAudio
        ? (manifest.findVietnameseAudioTrack() ??
              (manifestAudioTracks.isNotEmpty
                  ? manifestAudioTracks.first
                  : null))
        : (manifestAudioTracks.isNotEmpty ? manifestAudioTracks.first : null);

    final generationBefore = _mainPlayGeneration + 1;
    await playVideoById(
      video,
      preferredQualityHeight: preferredQualityHeight,
      preferVietnameseAudio: preferVietnameseAudio,
      localUri: effectiveLocalUri,
      role: role ?? (manifest.isLive ? 'live' : null),
    );

    if (_disposed ||
        _mainPlayGeneration != generationBefore ||
        _state.status == PlaybackStatus.error) {
      return;
    }

    // An empty prepared list is authoritative, even if supplied metadata lists more tracks.
    final useManifestTracks = _mainPlayback?.tracksReported == false;
    final needsEnrichment =
        (useManifestTracks &&
            _state.availableQualities.isEmpty &&
            manifestQualities.isNotEmpty) ||
        (useManifestTracks &&
            _state.availableAudioTracks.isEmpty &&
            manifestAudioTracks.isNotEmpty) ||
        (_state.captionTracks.isEmpty && manifest.captionTracks.isNotEmpty) ||
        (_state.duration == Duration.zero && manifest.duration > Duration.zero);

    if (needsEnrichment) {
      _emitMainState(
        _state.copyWith(
          duration: _state.duration > Duration.zero
              ? _state.duration
              : manifest.duration,
          availableQualities:
              useManifestTracks && _state.availableQualities.isEmpty
              ? manifestQualities
              : null,
          selectedQuality:
              _state.selectedQuality ??
              (preferredQualityHeight != null
                  ? '${preferredQualityHeight}p'
                  : 'Auto'),
          availableAudioTracks:
              useManifestTracks && _state.availableAudioTracks.isEmpty
              ? manifestAudioTracks
              : null,
          selectedAudioTrack:
              useManifestTracks && _state.availableAudioTracks.isEmpty
              ? preferredAudio
              : null,
          captionTracks: _state.captionTracks.isNotEmpty
              ? _state.captionTracks
              : manifest.captionTracks,
        ),
      );
    }
  }

  Future<void> pause() async {
    if (_disposed) return;
    final generation = _mainPlayGeneration;
    await _backend.pause(KtuberPlayerBackend.mainSlot);
    if (_disposed || generation != _mainPlayGeneration) return;
    if (_state.status != PlaybackStatus.idle &&
        _state.status != PlaybackStatus.error) {
      _emitMainState(_state.copyWith(status: PlaybackStatus.paused));
    }
  }

  Future<void> resume() async {
    if (_disposed) return;
    final generation = _mainPlayGeneration;
    await _backend.resume(KtuberPlayerBackend.mainSlot);
    if (_disposed || generation != _mainPlayGeneration) return;
    if (_state.status == PlaybackStatus.paused ||
        _state.status == PlaybackStatus.completed) {
      _emitMainState(_state.copyWith(status: PlaybackStatus.playing));
    }
  }

  Future<void> stop() async {
    if (_disposed) return;
    final generation = ++_mainPlayGeneration;
    _mainPlayback = null;
    _clearWatchPrefetchDedupe();
    await _backend.stop(KtuberPlayerBackend.mainSlot);
    if (_disposed || generation != _mainPlayGeneration) return;
    _emitMainState(
      KtuberPlayerState(
        status: PlaybackStatus.idle,
        textureId: _state.textureId,
      ),
    );
  }

  Future<void> seekTo(Duration position) async {
    if (_disposed) return;
    final generation = _mainPlayGeneration;
    final clamped = position < Duration.zero ? Duration.zero : position;
    await _backend.seekTo(KtuberPlayerBackend.mainSlot, clamped.inMilliseconds);
    if (_disposed || generation != _mainPlayGeneration) return;
    _emitMainState(_state.copyWith(position: clamped));
  }

  Future<void> seekShort(String videoId, Duration position) async {
    if (_disposed || _shortsState.currentVideo?.id != videoId) return;
    final generation = _shortsPlayGeneration;
    final duration = _shortsState.duration;
    final target = position.isNegative
        ? Duration.zero
        : duration > Duration.zero && position > duration
        ? duration
        : position;
    await _backend.seekTo(
      KtuberPlayerBackend.shortsSlot,
      target.inMilliseconds,
    );
    if (_disposed || generation != _shortsPlayGeneration) return;
    _emitShortsState(_shortsState.copyWith(position: target));
  }

  Future<void> muteShorts(bool muted) async {
    if (!_disposed) {
      await _backend.setVolume(KtuberPlayerBackend.shortsSlot, muted ? 0 : 1);
    }
  }

  Future<void> setPlaybackRate(double rate) async {
    if (_disposed) return;
    final clamped = rate.isFinite ? rate.clamp(0.25, 4.0) : 1.0;
    await _backend.setPlaybackRate(KtuberPlayerBackend.mainSlot, clamped);
    if (_disposed) return;
    _emitMainState(_state.copyWith(playbackRate: clamped));
  }

  Future<void> setLooping(bool looping) async {
    if (_disposed) return;
    _emitMainState(_state.copyWith(isLooping: looping));
    await _backend.setLooping(KtuberPlayerBackend.mainSlot, looping);
  }

  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    final clamped = volume.isFinite ? volume.clamp(0.0, 1.0) : 1.0;
    await _backend.setVolume(KtuberPlayerBackend.mainSlot, clamped);
  }

  Future<bool> setQuality(String qualityLabel) async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    final trimmed = qualityLabel.trim();
    final isOfflineLabel = trimmed.toLowerCase() == 'offline';
    final maxHeight = isOfflineLabel ? 0 : parseMaxHeight(trimmed);
    final accepted = await _backend.setQuality(
      KtuberPlayerBackend.mainSlot,
      maxHeight,
    );
    if (!accepted || _disposed || generation != _mainPlayGeneration) {
      return false;
    }
    _emitMainState(
      _state.copyWith(
        selectedQuality: isOfflineLabel
            ? 'Offline'
            : (maxHeight == 0 ? 'Auto' : qualityLabel),
      ),
    );
    return true;
  }

  Future<bool> setAudioTrack(AudioTrack track) async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    final accepted = await _backend.setAudioTrack(
      KtuberPlayerBackend.mainSlot,
      languageCode: track.effectiveLanguageCode,
      trackId: track.id.isNotEmpty ? track.id : null,
    );
    if (!accepted || _disposed || generation != _mainPlayGeneration) {
      return false;
    }
    _emitMainState(_state.copyWith(selectedAudioTrack: track));
    return true;
  }

  Future<bool> setAudioOnlyMode(bool enabled) async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    final accepted = await _backend.setAudioOnlyMode(
      KtuberPlayerBackend.mainSlot,
      enabled,
    );
    if (_disposed || generation != _mainPlayGeneration || !accepted) {
      return false;
    }
    _emitMainState(_state.copyWith(isAudioOnlyMode: enabled));
    return true;
  }

  Future<void> setEqualizer(
    List<double> gainsDb, {
    int bassBoostStrength = 0,
    int virtualizerStrength = 0,
  }) async {
    if (_disposed) return;
    _equalizerGains = gainsDb
        .map((g) => g.isFinite ? g.clamp(-15.0, 15.0) : 0.0)
        .toList(growable: false);
    _bass = bassBoostStrength.clamp(0, 1000);
    _virtualizer = virtualizerStrength.clamp(0, 1000);
    await Future.wait([
      if (_mainInitialized) _applyEffects(KtuberPlayerBackend.mainSlot),
      if (_shortsInitialized) _applyEffects(KtuberPlayerBackend.shortsSlot),
    ]);
  }

  Future<void> _applyEffects(String slot) async {
    final gains = _equalizerGains;
    if (gains == null) return;
    try {
      final status = await _backend.setEqualizer(
        slot,
        gains,
        bassBoostStrength: _bass,
        virtualizerStrength: _virtualizer,
      );
      if (!_disposed && gains == _equalizerGains) _effects.add(status);
    } catch (_) {
      if (!_disposed) _effects.add({'applied': false, 'error': 'Media3'});
    }
  }

  Future<void> playShort(
    String videoId, {
    String? title,
    String? author,
    String? thumbnailUrl,
  }) async {
    if (_disposed || videoId.isEmpty) return;
    final generation = ++_shortsPlayGeneration;
    final playback = _shortsPlayback = _SlotPlayback(videoId);
    await initializeShortsSlot();
    if (_disposed || generation != _shortsPlayGeneration) return;

    final shortVideo = VideoItem(
      id: videoId,
      title: title ?? '',
      author: author ?? '',
      duration: '',
      thumbnailUrl: thumbnailUrl ?? '',
    );

    _emitShortsState(
      _shortsState.copyWith(
        status: PlaybackStatus.loading,
        currentVideo: shortVideo,
        position: Duration.zero,
        duration: Duration.zero,
        bufferPosition: Duration.zero,
        isLooping: true,
        isFirstFrameRendered: false,
        videoWidth: 0,
        videoHeight: 0,
        availableQualities: const [],
        availableAudioTracks: const [],
        captionTracks: const [],
        captionLines: const [],
        clearSelectedQuality: true,
        clearSelectedAudioTrack: true,
        clearSelectedCaptionTrack: true,
        clearErrorMessage: true,
        clearLastTelemetry: true,
      ),
    );

    try {
      final result = await _backend.playVideo(
        slot: KtuberPlayerBackend.shortsSlot,
        videoId: videoId,
        role: 'shorts',
        title: title,
        author: author,
        thumbnailUrl: thumbnailUrl,
        preferVietnameseAudio: true,
        autoPlay: true,
        loop: true,
      );

      if (_disposed || generation != _shortsPlayGeneration) return;
      if (result == null) {
        _shortsPlayback = null;
        return;
      }

      final matchedAudio = _matchAudioTrack(
        result.availableAudioTracks,
        result.selectedAudioTrackId,
        preferVietnamese: true,
      );

      _emitShortsState(
        _shortsState.copyWith(
          textureId:
              _validTextureId(result.textureId) ?? _shortsState.textureId,
          duration: result.durationMs > 0
              ? Duration(milliseconds: result.durationMs)
              : _shortsState.duration,
          selectedQuality:
              result.selectedQuality ?? _shortsState.selectedQuality,
          availableQualities: result.availableQualities.isNotEmpty
              ? result.availableQualities
              : _shortsState.availableQualities,
          availableAudioTracks: result.availableAudioTracks,
          selectedAudioTrack: matchedAudio,
          captionTracks: result.captionTracks,
        ),
      );
      playback.confirm(result.playGeneration, _handleBackendEvent);
    } catch (e) {
      if (_disposed || generation != _shortsPlayGeneration) return;
      _shortsPlayback = null;
      _emitShortsState(
        _shortsState.copyWith(
          status: PlaybackStatus.error,
          errorMessage: e.toString(),
          isFirstFrameRendered: false,
        ),
      );
    }
  }

  Future<void> pauseShorts() async {
    if (_disposed) return;
    final generation = _shortsPlayGeneration;
    await _backend.pause(KtuberPlayerBackend.shortsSlot);
    if (_disposed || generation != _shortsPlayGeneration) return;
    if (_shortsState.status != PlaybackStatus.idle &&
        _shortsState.status != PlaybackStatus.error) {
      _emitShortsState(_shortsState.copyWith(status: PlaybackStatus.paused));
    }
  }

  Future<void> resumeShorts() async {
    if (_disposed) return;
    final generation = _shortsPlayGeneration;
    await _backend.resume(KtuberPlayerBackend.shortsSlot);
    if (_disposed || generation != _shortsPlayGeneration) return;
    if (_shortsState.status == PlaybackStatus.paused ||
        _shortsState.status == PlaybackStatus.completed) {
      _emitShortsState(_shortsState.copyWith(status: PlaybackStatus.playing));
    }
  }

  Future<void> stopShorts() async {
    if (_disposed) return;
    final generation = ++_shortsPlayGeneration;
    _shortsPlayback = null;
    clearPreparedShortState();
    await _backend.stop(KtuberPlayerBackend.shortsSlot);
    if (_disposed || generation != _shortsPlayGeneration) return;
    _emitShortsState(
      KtuberPlayerState(
        status: PlaybackStatus.idle,
        textureId: _shortsState.textureId,
      ),
    );
  }

  Future<void> disposeShortsSlot() async {
    if (_disposed) return;
    final generation = ++_shortsPlayGeneration;
    _shortsPlayback = null;
    _shortsInitialized = false;
    clearPreparedShortState();
    await _backend.disposeSlot(KtuberPlayerBackend.shortsSlot);
    if (_disposed || generation != _shortsPlayGeneration) return;
    _emitShortsState(const KtuberPlayerState(status: PlaybackStatus.idle));
  }

  Future<Map<String, dynamic>> getTelemetry({
    String slot = KtuberPlayerBackend.mainSlot,
  }) async {
    if (_disposed) return const <String, dynamic>{};
    return _backend.getTelemetry(slot);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _mainPlayGeneration++;
    _shortsPlayGeneration++;
    clearPreparedShortState();
    try {
      await _eventSub?.cancel();
    } catch (_) {}
    _eventSub = null;
    if (_shortsInitialized) {
      _shortsInitialized = false;
      try {
        await _backend.disposeSlot(KtuberPlayerBackend.shortsSlot);
      } catch (_) {}
    }
    if (_mainInitialized) {
      _mainInitialized = false;
      try {
        await _backend.disposeSlot(KtuberPlayerBackend.mainSlot);
      } catch (_) {}
    }
    try {
      await _backend.dispose();
    } catch (_) {}
    await _mediaActions.close();
    await _effects.close();
    if (!_stateController.isClosed) {
      await _stateController.close();
    }
    if (!_shortsStateController.isClosed) {
      await _shortsStateController.close();
    }
  }

  void _handleBackendEvent(BackendPlayerEvent event) {
    if (_disposed) return;
    final playback = switch (event.slot) {
      KtuberPlayerBackend.mainSlot => _mainPlayback,
      KtuberPlayerBackend.shortsSlot => _shortsPlayback,
      KtuberPlayerBackend.shortsNextSlot => _standbyPlayback,
      _ => null,
    };
    if (playback == null || !playback.accepts(event)) return;
    if (event.slot == KtuberPlayerBackend.shortsNextSlot) {
      if (event.type == 'firstFrame') {
        final eventVideoId = event.data['videoId'] as String?;
        final eventTextureId = _parseTextureId(event.data['textureId']);
        final eventWidth = (event.data['width'] as num?)?.toInt() ?? 0;
        final eventHeight = (event.data['height'] as num?)?.toInt() ?? 0;
        if (eventVideoId != null &&
            eventVideoId.isNotEmpty &&
            _preparedShortVideoId == eventVideoId) {
          if (eventTextureId != null) {
            _preparedShortTextureId = eventTextureId;
          }
          if (eventWidth > 0) _preparedShortWidth = eventWidth;
          if (eventHeight > 0) _preparedShortHeight = eventHeight;
          _preparedShortFirstFrameReady = true;
        }
      }
      return;
    }
    final isShorts = event.slot == KtuberPlayerBackend.shortsSlot;
    final current = isShorts ? _shortsState : _state;
    final emit = isShorts ? _emitShortsState : _emitMainState;
    final data = event.data;

    switch (event.type) {
      case 'audioEffects':
        _effects.add(data);
        break;
      case 'mediaAction':
        final action = data['action'];
        if (!isShorts && action is String) _mediaActions.add(action);
        break;
      case 'state':
        if (current.status == PlaybackStatus.idle &&
            current.currentVideo == null) {
          return;
        }
        final nextStatus = _parseStatus(data['status'] as String?);
        if (nextStatus == null) return;
        final errMsg = data['errorMessage'] as String?;
        final eventTextureId = _parseTextureId(data['textureId']);

        emit(
          current.copyWith(
            textureId: (isShorts && eventTextureId != null)
                ? eventTextureId
                : current.textureId,
            status: nextStatus,
            isAudioOnlyMode: data['isAudioOnly'] as bool?,
            errorMessage: nextStatus == PlaybackStatus.error ? errMsg : null,
            clearErrorMessage: nextStatus != PlaybackStatus.error,
          ),
        );
        break;

      case 'progress':
        if (current.status == PlaybackStatus.idle &&
            current.currentVideo == null) {
          return;
        }
        final posMs = (data['positionMs'] as num?)?.toInt() ?? 0;
        final durMs = (data['durationMs'] as num?)?.toInt() ?? 0;
        final bufMs = (data['bufferedPositionMs'] as num?)?.toInt() ?? 0;
        emit(
          current.copyWith(
            position: Duration(milliseconds: posMs < 0 ? 0 : posMs),
            duration: durMs > 0
                ? Duration(milliseconds: durMs)
                : current.duration,
            bufferPosition: Duration(milliseconds: bufMs < 0 ? 0 : bufMs),
          ),
        );
        break;

      case 'firstFrame':
        final eventTextureId = _parseTextureId(data['textureId']);
        if (isShorts &&
            _shortsActivatingGeneration > 0 &&
            _shortsActivatingGeneration == _shortsPlayGeneration) {
          _receivedShortsFirstFrameDuringActivate = true;
        }
        final width = (data['width'] as num?)?.toInt() ?? current.videoWidth;
        final height = (data['height'] as num?)?.toInt() ?? current.videoHeight;
        final rawTelemetry = data['telemetry'];
        final telemetry = rawTelemetry is Map
            ? Map<String, dynamic>.from(rawTelemetry)
            : current.lastTelemetry;
        emit(
          current.copyWith(
            textureId: (isShorts && eventTextureId != null)
                ? eventTextureId
                : current.textureId,
            isFirstFrameRendered: true,
            videoWidth: width > 0 ? width : current.videoWidth,
            videoHeight: height > 0 ? height : current.videoHeight,
            lastTelemetry: telemetry,
          ),
        );
        break;

      case 'videoSize':
        if (current.status == PlaybackStatus.idle &&
            current.currentVideo == null) {
          return;
        }
        final width = (data['width'] as num?)?.toInt() ?? 0;
        final height = (data['height'] as num?)?.toInt() ?? 0;
        if (width > 0 || height > 0) {
          emit(
            current.copyWith(
              videoWidth: width > 0 ? width : current.videoWidth,
              videoHeight: height > 0 ? height : current.videoHeight,
            ),
          );
        }
        break;

      case 'tracksChanged':
        if (current.status == PlaybackStatus.idle &&
            current.currentVideo == null) {
          return;
        }
        playback.tracksReported = true;
        final selectedQuality = data['selectedQuality'] as String?;
        final selectedAudioTrackId = data['selectedAudioTrackId'] as String?;
        final rawQualities = data['availableQualities'];
        final parsedQualities = rawQualities is List
            ? rawQualities.map((e) => e.toString()).toList()
            : const <String>[];
        final availableQualities = rawQualities is List
            ? parsedQualities
            : current.availableQualities;
        final rawAudio = data['availableAudioTracks'];
        final parsedAudioTracks = rawAudio is List
            ? rawAudio
                  .whereType<Map>()
                  .map((m) => AudioTrack.fromJson(Map<String, dynamic>.from(m)))
                  .toList()
            : const <AudioTrack>[];
        final availableAudioTracks = rawAudio is List
            ? parsedAudioTracks
            : current.availableAudioTracks;
        AudioTrack? matchedAudio;
        if (selectedAudioTrackId != null && selectedAudioTrackId.isNotEmpty) {
          matchedAudio = _matchAudioTrack(
            availableAudioTracks,
            selectedAudioTrackId,
            preferVietnamese: false,
          );
        } else if (current.selectedAudioTrack != null &&
            availableAudioTracks.any(
              (t) => t.id == current.selectedAudioTrack!.id,
            )) {
          matchedAudio = current.selectedAudioTrack;
        } else {
          matchedAudio = _matchAudioTrack(
            availableAudioTracks,
            null,
            preferVietnamese: false,
          );
        }
        emit(
          current.copyWith(
            isAudioOnlyMode: data['isAudioOnly'] as bool?,
            selectedQuality: selectedQuality ?? current.selectedQuality,
            availableQualities: availableQualities,
            availableAudioTracks: availableAudioTracks,
            selectedAudioTrack: matchedAudio,
            clearSelectedAudioTrack: matchedAudio == null,
          ),
        );
        break;
    }
  }

  static PlaybackStatus? _parseStatus(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'idle':
        return PlaybackStatus.idle;
      case 'loading':
      case 'buffering':
        return PlaybackStatus.loading;
      case 'playing':
        return PlaybackStatus.playing;
      case 'paused':
        return PlaybackStatus.paused;
      case 'completed':
        return PlaybackStatus.completed;
      case 'error':
        return PlaybackStatus.error;
      default:
        return null;
    }
  }

  static String? _extractLocalUriFromManifest(StreamManifest manifest) {
    if (manifest.videoStreams.isNotEmpty ||
        manifest.audioStreams.isNotEmpty ||
        manifest.progressiveStreams.length != 1) {
      return null;
    }
    final url = manifest.progressiveStreams.first.url.trim();
    final lower = url.toLowerCase();
    if (lower.startsWith('file:/') || lower.startsWith('content://')) {
      return url;
    }
    return null;
  }

  static int parseMaxHeight(String qualityLabel) {
    final trimmed = qualityLabel.trim().toLowerCase();
    if (trimmed.isEmpty || trimmed == 'auto' || trimmed.startsWith('auto')) {
      return 0;
    }
    final match = _qualityHeightRegex.firstMatch(trimmed);
    if (match != null) {
      return int.tryParse(match.group(1)!) ?? 0;
    }
    if (trimmed.contains('8k')) return 4320;
    if (trimmed.contains('4k')) return 2160;
    if (trimmed.contains('2k')) return 1440;
    final parsed = int.tryParse(trimmed) ?? 0;
    return parsed > 0 ? parsed : 0;
  }

  static AudioTrack? _matchAudioTrack(
    List<AudioTrack> tracks,
    String? selectedTrackId, {
    required bool preferVietnamese,
  }) {
    if (tracks.isEmpty) return null;
    if (selectedTrackId != null && selectedTrackId.isNotEmpty) {
      for (final t in tracks) {
        if (t.id == selectedTrackId) return t;
      }
      final lowerTarget = selectedTrackId.toLowerCase();
      for (final t in tracks) {
        if (t.effectiveLanguageCode?.toLowerCase() == lowerTarget) return t;
      }
    }
    if (preferVietnamese) {
      for (final t in tracks) {
        if (t.isVietnamese && !t.isAutoDubbed) return t;
      }
      for (final t in tracks) {
        if (t.isVietnamese) return t;
      }
    }
    for (final t in tracks) {
      if (t.isDefault) return t;
    }
    return tracks.first;
  }
}
