import 'dart:async';
import 'package:flutter/services.dart';
import '../innertube/models/audio_track.dart';
import '../innertube/models/caption_track.dart';
import '../innertube/models/stream_manifest.dart';
import '../innertube/models/video_item.dart';
import 'android_media3_backend.dart';
import 'ktuber_player_backend.dart';
import 'playback_diagnostics.dart';
import 'player_state.dart';

export 'ktuber_player_backend.dart'
    show
        BackendActiveSnapshot,
        BackendPlayResult,
        PlayVideoResult,
        PreparedShortResult,
        PlaybackCommandOutcome,
        PlaybackOutcomeKind;

class ConfirmedPlaybackProgress {
  final String videoId;
  final int? playGeneration;
  final Duration position;
  final Duration duration;
  final bool isLive;
  final String resolvedLifecycle;

  const ConfirmedPlaybackProgress({
    required this.videoId,
    required this.playGeneration,
    required this.position,
    required this.duration,
    required this.isLive,
    required this.resolvedLifecycle,
  });
}

class _SlotPlayback {
  _SlotPlayback(this.videoId);

  static const int maxEarlyEvents = 24;

  final String videoId;
  int? _generation;
  bool _confirmed = false;
  bool tracksReported = false;
  bool captionsReported = false;
  int? storyboardReportedAt;
  BackendPlayerEvent? pendingReset;
  bool terminal = false;
  bool recoveryCancelled = false;
  bool privatePlayback = false;
  bool? startupConfirmed;
  bool replacingSource = false;
  int seekRevision = 0;
  int progressRevision = 0;
  ConfirmedPlaybackProgress? confirmedProgress;
  Duration? pendingSeekTarget;
  final _early = <BackendPlayerEvent>[];

  bool accepts(BackendPlayerEvent event) {
    if (terminal) return false;
    if (event.videoId != null && event.videoId != videoId) return false;
    if (event.playGeneration == null) return _generation == null;
    if (!_confirmed) {
      if (_early.length >= maxEarlyEvents) _early.removeAt(0);
      _early.add(event);
      return false;
    }
    return event.playGeneration == _generation;
  }

  void confirm(int? generation, void Function(BackendPlayerEvent) replay) {
    _generation = generation;
    _confirmed = true;
    final reset = pendingReset;
    pendingReset = null;
    if (reset != null &&
        generation != null &&
        reset.playGeneration! >= generation) {
      _early.clear();
      replay(reset);
      return;
    }
    final pending = List<BackendPlayerEvent>.from(_early);
    _early.clear();
    for (final event in pending) {
      if (terminal) break;
      if (event.playGeneration == null || event.playGeneration == generation) {
        replay(event);
      }
    }
  }

  void dropEarly() {
    _early.clear();
    terminal = true;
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
  final void Function(String, int)? _onStandbyTexture;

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
  Timer? _seekPreviewTimer;
  Duration? _previewTarget;
  ({String videoId, int generation})? _sentPreview;
  _SlotPlayback? _shortsPlayback;
  _SlotPlayback? _standbyPlayback;
  int _mainPlayGeneration = 0;
  int? _lastMainNativeGeneration;
  WatchAttemptOptions? nextWatchAttempt;
  bool get restoredPrivatePlayback => _mainPlayback?.privatePlayback == true;
  int restoredNetworkRetries = 0;
  bool restoredRecoveryIntent = false;
  bool get watchRecoveryCancelled => _mainPlayback?.recoveryCancelled == true;
  Future<void> markWatchPrivate(String videoId) async {
    final playback = _mainPlayback;
    if (_disposed || playback == null || playback.videoId != videoId) return;
    playback.privatePlayback = true;
    try {
      await _backend.markWatchPrivate(videoId, playback._generation);
    } catch (_) {}
  }

  bool get canVerifyWatchStall {
    final slot = _mainPlayback;
    return slot != null &&
        slot._confirmed &&
        !slot.terminal &&
        !slot.replacingSource &&
        !_mainPausePending &&
        slot.pendingSeekTarget == null &&
        _previewTarget == null &&
        _sentPreview == null &&
        (slot.startupConfirmed ?? (slot.confirmedProgress != null));
  }

  Duration? get confirmedShortPosition =>
      _shortsPlayback?.confirmedProgress?.position;
  Duration? get pendingShortSeekTarget => _shortsPlayback?.pendingSeekTarget;
  int _shortsPlayGeneration = 0;
  List<double>? _equalizerGains;
  int _bass = 0;
  int _virtualizer = 0;
  int _loudness = 0;
  bool _skipSilence = false;
  final _effects = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get effectStatus => _effects.stream;

  String? _lastWatchPrefetchKey;
  bool _lastWatchPrefetchPrecacheFirst = false;
  DateTime? _lastWatchPrefetchAt;
  bool _lastWatchPrefetchAccepted = true;
  int _watchPrefetchGeneration = 0;

  String? _preparedShortVideoId;
  int? _preparedShortTextureId;
  int _preparedShortWidth = 0;
  int _preparedShortHeight = 0;
  bool _preparedShortFirstFrameReady = false;

  int _shortsActivatingGeneration = 0;
  bool _receivedShortsFirstFrameDuringActivate = false;
  bool _mainPausePending = false;
  int _mainPauseGeneration = 0;

  static int? _validTextureId(int? raw) =>
      (raw != null && raw >= 0) ? raw : null;

  static int? _parseTextureId(dynamic raw) =>
      _validTextureId((raw as num?)?.toInt());

  KtuberPlayerService({
    KtuberPlayerBackend? backend,
    this.onStateChanged,
    void Function(String, int)? onStandbyTexture,
    DateTime Function()? clock,
  }) : _onStandbyTexture = onStandbyTexture,
       _backend = backend ?? AndroidMedia3Backend(),
       _now = clock ?? DateTime.now;

  KtuberPlayerState get state => _state;
  Stream<KtuberPlayerState> get stateStream => _stateController.stream;

  Duration? get confirmedPosition => confirmedPlaybackProgress?.position;

  ConfirmedPlaybackProgress? get confirmedPlaybackProgress =>
      _mainPlayback?.confirmedProgress;

  Duration? get pendingSeekTarget => _mainPlayback?.pendingSeekTarget;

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
    _watchPrefetchGeneration++;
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

  static KtuberPlayerState _applyCapabilities(
    KtuberPlayerState current,
    Map<String, dynamic> data,
  ) {
    final role = data['requestedRole'] as String?;
    final lifecycle = data['resolvedLifecycle'] as String?;
    final isLive = data['isLive'] as bool?;
    final isDynamic = data['isDynamic'] as bool?;
    final isSeekable = data['isSeekable'] as bool?;
    final isLiveDvrEnabled = data['isLiveDvrEnabled'] as bool?;
    final durationKnown = data['durationKnown'] as bool?;
    final errorCode =
        data['lastErrorCode'] as String? ?? data['errorCode'] as String?;

    Duration? duration;
    if (durationKnown == false) {
      duration = Duration.zero;
    } else if (data.containsKey('durationMs')) {
      final durMs = (data['durationMs'] as num?)?.toInt() ?? 0;
      if (durMs > 0 || durationKnown == true) {
        duration = Duration(milliseconds: durMs < 0 ? 0 : durMs);
      }
    }

    final hasLiveOffset = data.containsKey('liveOffsetMs');
    final hasDefaultPosition = data.containsKey('defaultPositionMs');
    final hasErrorCode =
        data.containsKey('lastErrorCode') || data.containsKey('errorCode');
    return current.copyWith(
      requestedRole: role?.toLowerCase(),
      resolvedLifecycle: lifecycle?.toUpperCase(),
      isLive: isLive,
      isDynamic: isDynamic,
      isSeekable: isSeekable,
      isLiveDvrEnabled: isLiveDvrEnabled,
      durationKnown: durationKnown,
      duration: duration,
      liveOffsetMs: (data['liveOffsetMs'] as num?)?.toInt(),
      clearLiveOffsetMs:
          isLive == false || (hasLiveOffset && data['liveOffsetMs'] == null),
      defaultPositionMs: hasDefaultPosition
          ? (data['defaultPositionMs'] as num?)?.toInt()
          : null,
      clearDefaultPositionMs:
          hasDefaultPosition && data['defaultPositionMs'] == null,
      windowRevision: (data['windowRevision'] as num?)?.toInt(),
      sourceAttemptId: (data['sourceAttemptId'] as num?)?.toInt(),
      surfaceEpoch: (data['surfaceEpoch'] as num?)?.toInt(),
      lastErrorCode: errorCode,
      clearLastErrorCode:
          errorCode == null &&
          (hasErrorCode || current.status != PlaybackStatus.error),
    );
  }

  static bool _canAbsoluteSeek(KtuberPlayerState state) =>
      state.currentVideo != null &&
      state.status != PlaybackStatus.idle &&
      state.status != PlaybackStatus.error &&
      state.isSeekable &&
      state.durationKnown;

  static Duration _clampSeekPosition(Duration position, Duration duration) =>
      position.isNegative
      ? Duration.zero
      : duration > Duration.zero && position > duration
      ? duration
      : position;

  static KtuberPlayerState _stateFromSnapshot(
    KtuberPlayerState current,
    BackendActiveSnapshot snap, {
    int? textureId,
  }) {
    final status = switch (snap.status.trim().toLowerCase()) {
      'idle' => PlaybackStatus.idle,
      'loading' || 'buffering' => PlaybackStatus.loading,
      'playing' => PlaybackStatus.playing,
      'paused' => PlaybackStatus.paused,
      'completed' => PlaybackStatus.completed,
      'error' => PlaybackStatus.error,
      _ => null,
    };
    if (status == null) return current;
    final matchedAudio = _matchAudioTrack(
      snap.availableAudioTracks,
      snap.selectedAudioTrackId,
      preferVietnamese: false,
    );
    final duration = snap.durationKnown
        ? Duration(milliseconds: snap.durationMs > 0 ? snap.durationMs : 0)
        : Duration.zero;
    final diagnostic = status == PlaybackStatus.error
        ? PlaybackDiagnostic.fromError(
            errorCode: snap.errorCode,
            errorMessage: snap.errorMessage,
            diagnosticData: snap.diagnostic,
            telemetry: current.lastTelemetry,
            sourceAttemptId: snap.sourceAttemptId,
            resolvedLifecycle: snap.resolvedLifecycle,
            isOffline: snap.isOffline,
          )
        : null;
    final base = current.copyWith(
      textureId:
          _validTextureId(textureId) ??
          _validTextureId(snap.textureId) ??
          current.textureId,
      currentVideo: current.currentVideo?.id == snap.videoId
          ? current.currentVideo
          : VideoItem(
              id: snap.videoId,
              title: snap.title,
              author: snap.author,
              duration: snap.isLive ? 'LIVE' : '',
              thumbnailUrl: snap.thumbnailUrl,
            ),
      status: status,
      playWhenReady:
          snap.playWhenReady ??
          (status == PlaybackStatus.loading ? true : null),
      playbackRate: snap.playbackRate,
      isLooping: snap.isLooping,
      isOffline: snap.isOffline,
      isAudioOnlyMode: snap.isAudioOnly,
      localUri: snap.localUri,
      errorMessage: snap.errorMessage,
      lastDiagnostic: diagnostic,
      position: Duration(
        milliseconds: snap.positionMs > 0 ? snap.positionMs : 0,
      ),
      duration: duration,
      videoWidth: snap.width > 0 ? snap.width : 0,
      videoHeight: snap.height > 0 ? snap.height : 0,
      selectedQuality: snap.selectedQuality,
      selectedAudioTrack: matchedAudio,
      availableQualities: snap.availableQualities,
      availableAudioTracks: snap.availableAudioTracks,
      captionTracks: snap.captionTracks,
      awaitingCaptionTracks: false,
      storyboardSpec: snap.storyboardSpec,
      clearStoryboardSpec: snap.storyboardSpec == null,
      isFirstFrameRendered: snap.isFirstFrameRendered,
      clearErrorMessage: status != PlaybackStatus.error,
      clearLastDiagnostic: status != PlaybackStatus.error,
    );
    return _applyCapabilities(base, {
      'requestedRole': snap.requestedRole,
      'resolvedLifecycle': snap.resolvedLifecycle,
      'isLive': snap.isLive,
      'isDynamic': snap.isDynamic,
      'isSeekable': snap.isSeekable,
      'isLiveDvrEnabled': snap.isLiveDvrEnabled,
      'durationKnown': snap.durationKnown,
      'durationMs': snap.durationMs,
      'liveOffsetMs': snap.liveOffsetMs,
      'defaultPositionMs': snap.defaultPositionMs,
      'windowRevision': snap.windowRevision,
      'sourceAttemptId': snap.sourceAttemptId,
      'surfaceEpoch': snap.surfaceEpoch,
      if (snap.errorCode != null) 'lastErrorCode': snap.errorCode,
    });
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
        restoredRecoveryIntent =
            snap.diagnostic?['retainedIntent'] == true &&
            snap.diagnostic?['intendedPlayback'] == true;
        restoredNetworkRetries = snap.networkRetries;
        _lastMainNativeGeneration = snap.playGeneration;
        _mainPlayback = _SlotPlayback(snap.videoId)
          ..privatePlayback = snap.privatePlayback
          ..confirm(snap.playGeneration, _handleBackendEvent);
        if (snapStatus == PlaybackStatus.error) _mainPlayback!.dropEarly();
        _emitMainState(_stateFromSnapshot(_state, snap, textureId: validTexId));
      } else if (validTexId != null) {
        _emitMainState(_state.copyWith(textureId: validTexId));
      }
      if (_hasNonDefaultEffects) {
        unawaited(_applyEffects(KtuberPlayerBackend.mainSlot));
      }
      if (_skipSilence) {
        unawaited(_applySkipSilence(KtuberPlayerBackend.mainSlot));
      }
    } finally {
      _mainInitFuture = null;
    }
  }

  bool get _hasNonDefaultEffects {
    final gains = _equalizerGains;
    if (gains == null) return _loudness != 0;
    return _bass != 0 ||
        _virtualizer != 0 ||
        _loudness != 0 ||
        gains.any((g) => g != 0.0);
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
      final validTexId = _validTextureId(result.textureId);
      if (validTexId != null) {
        _emitShortsState(_shortsState.copyWith(textureId: validTexId));
      }
      if (_hasNonDefaultEffects) {
        unawaited(_applyEffects(KtuberPlayerBackend.shortsSlot));
      }
      if (_skipSilence) {
        unawaited(_applySkipSilence(KtuberPlayerBackend.shortsSlot));
      }
      return _shortsState.textureId;
    } finally {
      _shortsInitFuture = null;
    }
  }

  Duration? _release;

  void recordPointerRelease(Duration stamp) {
    _release = stamp;
    scheduleMicrotask(() {
      if (_release == stamp) _release = null;
    });
  }

  void markWatchTap(String videoId) {
    final backend = _backend;
    final release = _release;
    _release = null;
    if (!_disposed && backend is AndroidMedia3Backend) {
      unawaited(backend.markWatchTap(videoId, upMs: release?.inMilliseconds));
    }
  }

  void supersedeWatch() {
    _cancelSeekPreview();
    _mainPlayGeneration++;
    _mainPlayback = null;
  }

  Future<void> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    if (_disposed || videoId.isEmpty) return;
    _clearWatchPrefetchDedupe();
    await _backend.prefetchPointerDown(
      videoId,
      role: role,
      preferVietnameseAudio: preferVietnameseAudio,
      preferredQualityHeight: preferredQualityHeight,
    );
  }

  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
    bool deduplicate = true,
  }) async {
    if (_disposed) return false;
    final limited = videoIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(2)
        .toList(growable: false);
    if (limited.isEmpty) return false;

    final targets = limited.map((id) => (id, roles[id] ?? 'watch')).join(',');
    final key =
        '$preferVietnameseAudio:$preferredQualityHeight:$targets:'
        '${standbyMetadata?['videoId']}:${standbyMetadata?['startPositionMs']}:'
        '${standbyMetadata?['secondaryVideoId']}';
    final now = _now();
    final withinWindow =
        _lastWatchPrefetchAt != null &&
        now.difference(_lastWatchPrefetchAt!) < watchPrefetchDedupeWindow;
    final alreadyCovered =
        _lastWatchPrefetchKey == key &&
        withinWindow &&
        (!precacheFirst || _lastWatchPrefetchPrecacheFirst);
    if (deduplicate && alreadyCovered) {
      _lastWatchPrefetchAccepted = true;
      return true;
    }

    final generation = ++_watchPrefetchGeneration;
    try {
      final accepted = await _backend.prefetchWatchCandidates(
        limited,
        precacheFirst: precacheFirst,
        roles: roles,
        standbyMetadata: standbyMetadata,
        preferVietnameseAudio: preferVietnameseAudio,
        preferredQualityHeight: preferredQualityHeight,
      );
      if (generation != _watchPrefetchGeneration || _disposed) return false;
      _lastWatchPrefetchAccepted = accepted;
      if (accepted) {
        _lastWatchPrefetchKey = key;
        _lastWatchPrefetchPrecacheFirst = precacheFirst;
        _lastWatchPrefetchAt = now;
      }
      return accepted;
    } catch (_) {
      if (generation == _watchPrefetchGeneration && !_disposed) {
        _lastWatchPrefetchAccepted = false;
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

  PlaybackDiagnostic _methodDiagnostic(Object error) {
    final platform = error is PlatformException ? error : null;
    return PlaybackDiagnostic.fromError(
      errorCode: platform?.code,
      errorMessage: platform == null ? error.toString() : platform.message,
      diagnosticData: platform?.details is Map
          ? Map<String, dynamic>.from(platform!.details as Map)
          : null,
    );
  }

  Future<PlayVideoResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
    bool forceRefresh = false,
  }) async {
    if (_disposed || videoId.isEmpty) return null;
    final generation = ++_shortsPlayGeneration;
    final playback = _shortsPlayback = _SlotPlayback(videoId);

    final prevTextureId = _shortsState.textureId;
    final optimisticTextureId =
        (!forceRefresh &&
            _preparedShortVideoId == videoId &&
            _preparedShortFirstFrameReady)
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
        playWhenReady: true,
        clearLastDiagnostic: true,
        clearLastErrorCode: true,
        currentVideo: shortVideo,
        position: Duration.zero,
        duration: Duration.zero,
        bufferPosition: Duration.zero,
        isLooping: loop,
        isFirstFrameRendered: optimisticHit,
        surfaceEpoch: 0,
        sourceAttemptId: 0,
        windowRevision: 0,
        videoWidth: optimisticWidth,
        videoHeight: optimisticHeight,
        availableQualities: const [],
        availableAudioTracks: const [],
        captionTracks: const [],
        captionLines: const [],
        clearStoryboardSpec: true,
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
        forceRefresh: forceRefresh,
      );

      if (_disposed || generation != _shortsPlayGeneration) return null;
      if (result == null) {
        if (identical(_shortsPlayback, playback)) {
          _shortsPlayback = null;
        }
        _emitShortsState(
          _shortsState.copyWith(
            textureId: optimisticHit
                ? (prevTextureId ?? _shortsState.textureId)
                : _shortsState.textureId,
            status: PlaybackStatus.idle,
            clearCurrentVideo: true,
            isFirstFrameRendered: false,
            videoWidth: 0,
            videoHeight: 0,
          ),
        );
        return null;
      }

      final statusBeforeConfirm = _shortsState.status;
      if (result.sourceAttemptId > _shortsState.sourceAttemptId) {
        _shortsState = _shortsState.copyWith(
          sourceAttemptId: result.sourceAttemptId,
        );
      }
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

      final earlyPaused =
          _shortsState.status == PlaybackStatus.paused &&
          statusBeforeConfirm != PlaybackStatus.paused;
      final frameReady =
          result.firstFrameRendered || _receivedShortsFirstFrameDuringActivate;
      final nextStatus = earlyPaused
          ? PlaybackStatus.paused
          : (frameReady && standbyHit
                ? PlaybackStatus.playing
                : !frameReady && (optimisticHit || result.standbyBufferingHit)
                ? PlaybackStatus.loading
                : _shortsState.status);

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
          captionTracks: playback.captionsReported
              ? null
              : result.captionTracks,
        ),
      );

      return result;
    } catch (e) {
      if (_disposed || generation != _shortsPlayGeneration) return null;
      playback.dropEarly();
      final failure = _methodDiagnostic(e);
      _emitShortsState(
        _shortsState.copyWith(
          textureId: optimisticHit
              ? (prevTextureId ?? _shortsState.textureId)
              : _shortsState.textureId,
          status: PlaybackStatus.error,
          errorMessage: failure.summary,
          lastDiagnostic: failure,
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
    bool autoPlay = true,
    bool forceRefresh = false,
    int startPositionMs = 0,
    String? localUri,
    bool isAudioOnly = false,
    String? role,
  }) async {
    if (_disposed) return;
    final generation = ++_mainPlayGeneration;
    _mainPausePending = false;
    _cancelSeekPreview();
    final options = nextWatchAttempt;
    final playback = _mainPlayback = _SlotPlayback(video.id)
      ..privatePlayback = options?.privatePlayback == true;
    nextWatchAttempt = null;
    _clearWatchPrefetchDedupe();
    final automatic = (options?.networkRetries ?? 0) > 0;
    if (!_mainInitialized || !automatic) {
      await initialize();
    }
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

    _emitMainState(
      _state.copyWith(
        status: PlaybackStatus.loading,
        playWhenReady: autoPlay,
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
        clearStoryboardSpec: true,
        clearSelectedQuality: true,
        clearSelectedAudioTrack: true,
        clearSelectedCaptionTrack: true,
        clearWatchNextData: true,
        clearErrorMessage: true,
        clearLastTelemetry: true,
        clearLastErrorCode: true,
        clearLastDiagnostic: true,
        clearLiveOffsetMs: true,
        clearDefaultPositionMs: true,
        requestedRole: effectiveRole,
        resolvedLifecycle: 'UNKNOWN',
        isLive: false,
        isDynamic: false,
        isSeekable: true,
        durationKnown: true,
        windowRevision: 0,
        sourceAttemptId: 0,
        surfaceEpoch: 0,
      ),
    );

    try {
      final outcome = await _backend.playVideoWithOutcome(
        options: playback.privatePlayback && options?.privatePlayback != true
            ? (
                privatePlayback: true,
                networkRetries: options?.networkRetries ?? 0,
                audioLanguage: options?.audioLanguage,
                fixedQuality: options?.fixedQuality ?? false,
              )
            : options,
        slot: KtuberPlayerBackend.mainSlot,
        videoId: video.id,
        role: effectiveRole,
        title: video.title,
        author: video.author,
        thumbnailUrl: video.thumbnailUrl,
        preferredQualityHeight: preferredQualityHeight,
        preferVietnameseAudio: preferVietnameseAudio,
        autoPlay: autoPlay,
        loop: _state.isLooping,
        localUri: effectiveLocalUri,
        isAudioOnly: effectiveLocalUri != null
            ? isAudioOnly
            : automatic && _state.isAudioOnlyMode,
        forceRefresh: forceRefresh && effectiveLocalUri == null,
        startPositionMs: startMs,
      );

      if (_disposed || generation != _mainPlayGeneration) return;
      if (outcome.isSuperseded) {
        if (identical(_mainPlayback, playback)) playback.dropEarly();
        return;
      }
      final result = outcome.playResult;
      final nativeContract = outcome.authoritativeCapabilities;
      if (result == null ||
          (nativeContract &&
              (result.videoId != video.id || result.playGeneration == null))) {
        await _reconcileWatchPlay(video, generation, playback, outcome);
        return;
      }
      if (identical(_mainPlayback, playback) && playback.terminal) return;

      final matchedAudio = _matchAudioTrack(
        result.availableAudioTracks,
        result.selectedAudioTrackId,
        preferVietnamese: preferVietnameseAudio,
      );

      final confirmed =
          result.videoId == video.id && result.playGeneration != null;
      final texture = confirmed ? _validTextureId(result.textureId) : null;
      final ready =
          texture != null && result.preDecodedHit && result.firstFrameRendered;
      var next = _state.copyWith(
        textureId: texture ?? _state.textureId,
        status: ready && result.isPlaying && _state.intendsToPlay
            ? PlaybackStatus.playing
            : null,
        isFirstFrameRendered: ready ? true : null,
        videoWidth: ready && result.width > 0 ? result.width : null,
        videoHeight: ready && result.height > 0 ? result.height : null,
        lastTelemetry: ready && result.telemetry != null
            ? {...result.telemetry!, 'playGeneration': result.playGeneration}
            : null,
        duration: !nativeContract && result.durationMs > 0
            ? Duration(milliseconds: result.durationMs)
            : (!nativeContract ? _state.duration : null),
        selectedQuality: result.selectedQuality ?? _state.selectedQuality,
        availableQualities: result.availableQualities.isNotEmpty
            ? result.availableQualities
            : _state.availableQualities,
        availableAudioTracks: result.availableAudioTracks.isNotEmpty
            ? result.availableAudioTracks
            : _state.availableAudioTracks,
        selectedAudioTrack: matchedAudio ?? _state.selectedAudioTrack,
        captionTracks: result.captionTracks,
        awaitingCaptionTracks: false,
        sourceAttemptId: result.sourceAttemptId,
        storyboardSpec: result.storyboardSpec,
      );
      if (nativeContract && outcome.payload != null) {
        next = _applyCapabilities(next, outcome.payload!);
      }
      _lastMainNativeGeneration =
          result.playGeneration ?? _lastMainNativeGeneration;
      _emitMainState(next);
      playback.confirm(result.playGeneration, _handleBackendEvent);
    } catch (e) {
      if (_disposed || generation != _mainPlayGeneration) return;
      await _reconcileWatchPlay(
        video,
        generation,
        playback,
        PlaybackCommandOutcome(
          PlaybackOutcomeKind.failed,
          code: e is PlatformException ? e.code : 'PLAY_FAILURE',
          message: e is PlatformException ? e.message : e.toString(),
          payload: e is PlatformException && e.details is Map
              ? {'diagnostic': e.details}
              : null,
          videoId: video.id,
        ),
      );
    }
  }

  Future<void> _reconcileWatchPlay(
    VideoItem video,
    int generation,
    _SlotPlayback playback,
    PlaybackCommandOutcome outcome,
  ) async {
    if (_disposed || generation != _mainPlayGeneration) return;
    final needsSnapshot =
        outcome.isDisconnected ||
        outcome.code == 'NULL_REPLY' ||
        outcome.code == 'MISSING_GENERATION' ||
        outcome.code == 'VIDEO_ID_MISMATCH';
    if (needsSnapshot) {
      try {
        final snap = await _backend.getSlotSnapshot(
          KtuberPlayerBackend.mainSlot,
        );
        if (_disposed || generation != _mainPlayGeneration) return;
        final snapGeneration = snap?.playGeneration;
        final previousGeneration = _lastMainNativeGeneration;
        if (snap != null &&
            snap.videoId == video.id &&
            snapGeneration != null &&
            (previousGeneration == null ||
                snapGeneration > previousGeneration) &&
            !playback.terminal) {
          _lastMainNativeGeneration = snapGeneration;
          final restored = _stateFromSnapshot(_state, snap);
          if (restored.status == PlaybackStatus.error) playback.dropEarly();
          _emitMainState(restored);
          playback.confirm(snapGeneration, _handleBackendEvent);
          return;
        }
      } catch (_) {
        if (_disposed || generation != _mainPlayGeneration) return;
      }
    }
    final details = outcome.payload?['diagnostic'] is Map
        ? Map<String, dynamic>.from(outcome.payload!['diagnostic'] as Map)
        : outcome.payload;
    if (identical(_mainPlayback, playback)) {
      playback._generation = (details?['playGeneration'] as num?)?.toInt();
      _lastMainNativeGeneration =
          playback._generation ?? _lastMainNativeGeneration;
      playback.recoveryCancelled = playback._early.any(
        (event) =>
            event.type == 'recoveryCancelled' &&
            event.playGeneration == playback._generation,
      );
      playback.dropEarly();
    }
    final code = outcome.code ?? outcome.kind.name.toUpperCase();
    final rawMessage = outcome.message ?? 'Không thể phát video ($code)';
    final diagnostic = PlaybackDiagnostic.fromError(
      errorCode:
          outcome.code ??
          (outcome.kind == PlaybackOutcomeKind.failed ? null : code),
      errorMessage: rawMessage,
      diagnosticData: details,
      telemetry: _state.lastTelemetry,
      sourceAttemptId: outcome.sourceAttemptId ?? _state.sourceAttemptId,
      resolvedLifecycle: _state.resolvedLifecycle,
      isOffline: _state.isOffline,
    );
    _emitMainState(
      _state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: rawMessage,
        lastErrorCode: code,
        lastDiagnostic: diagnostic,
        isFirstFrameRendered: false,
        clearLiveOffsetMs: true,
      ),
    );
  }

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

    final useManifestTracks = _mainPlayback?.tracksReported == false;
    final useManifestCaptions =
        _mainPlayback?.captionsReported == false &&
        _state.captionTracks.isEmpty &&
        manifest.captionTracks.isNotEmpty;
    final needsEnrichment =
        (useManifestTracks &&
            _state.availableQualities.isEmpty &&
            manifestQualities.isNotEmpty) ||
        (useManifestTracks &&
            _state.availableAudioTracks.isEmpty &&
            manifestAudioTracks.isNotEmpty) ||
        useManifestCaptions ||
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
          captionTracks: useManifestCaptions ? manifest.captionTracks : null,
        ),
      );
    }
  }

  Future<bool> pause() async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    final pauseGen = ++_mainPauseGeneration;
    _mainPausePending = true;
    try {
      final accepted = await _backend.pause(KtuberPlayerBackend.mainSlot);
      if (!accepted ||
          _disposed ||
          generation != _mainPlayGeneration ||
          pauseGen != _mainPauseGeneration) {
        return false;
      }
      if (_state.status != PlaybackStatus.idle &&
          _state.status != PlaybackStatus.error) {
        _emitMainState(
          _state.copyWith(
            status: _state.isLoading ? null : PlaybackStatus.paused,
            playWhenReady: false,
          ),
        );
      }
      return true;
    } finally {
      if (pauseGen == _mainPauseGeneration) {
        _mainPausePending = false;
      }
    }
  }

  Future<bool> resume() async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    _mainPausePending = false;
    final resumeGen = ++_mainPauseGeneration;
    final accepted = await _backend.resume(KtuberPlayerBackend.mainSlot);
    if (!accepted ||
        _disposed ||
        generation != _mainPlayGeneration ||
        resumeGen != _mainPauseGeneration) {
      return false;
    }
    if (_state.isLoading) {
      _emitMainState(_state.copyWith(playWhenReady: true));
    } else if (_state.status == PlaybackStatus.paused ||
        _state.status == PlaybackStatus.completed) {
      _emitMainState(_state.copyWith(status: PlaybackStatus.playing));
    }
    return true;
  }

  Future<bool> stop() async {
    if (_disposed) return false;
    _cancelSeekPreview();
    final generation = _mainPlayGeneration;
    final accepted = await _backend.stop(KtuberPlayerBackend.mainSlot);
    if (!accepted || _disposed || generation != _mainPlayGeneration) {
      return false;
    }
    _mainPlayGeneration++;
    _mainPausePending = false;
    _mainPauseGeneration++;
    _mainPlayback = null;
    _clearWatchPrefetchDedupe();
    _emitMainState(
      KtuberPlayerState(
        status: PlaybackStatus.idle,
        textureId: _state.textureId,
      ),
    );
    return true;
  }

  void previewSeek(String videoId, Duration? target) {
    final playback = _mainPlayback;
    final generation = playback?._generation;
    if (_disposed ||
        playback == null ||
        playback.videoId != videoId ||
        generation == null ||
        _previewTarget == target) {
      return;
    }
    _cancelSeekPreview();
    if (target == null) return;
    _previewTarget = target;
    _seekPreviewTimer = Timer(const Duration(milliseconds: 150), () {
      final state = _state;
      if (_disposed ||
          !identical(playback, _mainPlayback) ||
          playback.terminal ||
          playback.pendingSeekTarget != null ||
          state.currentVideo?.id != videoId ||
          !_canAbsoluteSeek(state) ||
          state.showsLiveBadge ||
          state.isOffline ||
          state.isAudioOnlyMode ||
          target.isNegative ||
          target >= state.duration ||
          (target >= state.position && target <= state.bufferPosition)) {
        return;
      }
      _sentPreview = (videoId: videoId, generation: generation);
      unawaited(
        _backend.previewSeek(videoId, generation, target.inMilliseconds),
      );
    });
  }

  void _cancelSeekPreview() {
    _seekPreviewTimer?.cancel();
    _seekPreviewTimer = null;
    _previewTarget = null;
    final sent = _sentPreview;
    _sentPreview = null;
    if (sent != null) {
      unawaited(_backend.previewSeek(sent.videoId, sent.generation, null));
    }
  }

  Future<bool> seekTo(Duration position) {
    _cancelSeekPreview();
    return _seekSlot(position, isShorts: false);
  }

  Future<bool> _seekSlot(Duration position, {required bool isShorts}) async {
    final current = isShorts ? _shortsState : _state;
    final playback = isShorts ? _shortsPlayback : _mainPlayback;
    if (_disposed ||
        playback == null ||
        playback.terminal ||
        playback.videoId != current.currentVideo?.id ||
        !_canAbsoluteSeek(current)) {
      return false;
    }

    final target = _clampSeekPosition(position, current.duration);
    final revision = ++playback.seekRevision;
    final progressRevision = playback.progressRevision;
    final previousTarget = playback.pendingSeekTarget;
    playback.pendingSeekTarget = target;
    final slot = isShorts
        ? KtuberPlayerBackend.shortsSlot
        : KtuberPlayerBackend.mainSlot;
    final accepted = await _backend.seekTo(slot, target.inMilliseconds);

    if (_disposed ||
        !identical(playback, isShorts ? _shortsPlayback : _mainPlayback) ||
        revision != playback.seekRevision) {
      return false;
    }
    if (!accepted) {
      if (playback.pendingSeekTarget == target) {
        playback.pendingSeekTarget = previousTarget;
      }
      return false;
    }

    final next = isShorts ? _shortsState : _state;
    if (playback.terminal || !_canAbsoluteSeek(next)) return false;

    if (playback.progressRevision == progressRevision &&
        next.sourceAttemptId == current.sourceAttemptId &&
        next.windowRevision == current.windowRevision) {
      final emit = isShorts ? _emitShortsState : _emitMainState;
      emit(next.copyWith(position: _clampSeekPosition(target, next.duration)));
    }
    return true;
  }

  Future<bool> seekToLiveEdge() async {
    final playback = _mainPlayback;
    if (_disposed ||
        playback == null ||
        playback.terminal ||
        _state.isOffline ||
        !_state.isLive) {
      return false;
    }
    final revision = ++playback.seekRevision;
    final previousTarget = playback.pendingSeekTarget;
    playback.pendingSeekTarget = null;
    final accepted = await _backend.seekToLiveEdge(
      KtuberPlayerBackend.mainSlot,
    );
    if (_disposed ||
        !identical(playback, _mainPlayback) ||
        revision != playback.seekRevision) {
      return false;
    }
    if (!accepted) playback.pendingSeekTarget = previousTarget;
    return accepted && !playback.terminal;
  }

  Future<bool> setContentCountry(String country) async {
    if (_disposed) return false;
    _clearWatchPrefetchDedupe();
    clearPreparedShortState();
    try {
      return await _backend.setContentCountry(country);
    } catch (_) {
      return false;
    }
  }

  Future<bool> applyRemoteClientConfig(String rawJson) async {
    if (_disposed) return false;
    try {
      final applied = await _backend.applyRemoteClientConfig(rawJson);
      if (applied && !_disposed) {
        _clearWatchPrefetchDedupe();
        clearPreparedShortState();
      }
      return applied;
    } catch (_) {
      return false;
    }
  }

  Future<bool> resetRemoteClientConfig() async {
    if (_disposed) return false;
    try {
      final changed = await _backend.resetRemoteClientConfig();
      if (changed && !_disposed) {
        _clearWatchPrefetchDedupe();
        clearPreparedShortState();
      }
      return changed;
    } catch (_) {
      return false;
    }
  }

  Future<bool> resetPlaybackIdentityContext() async {
    if (_disposed) return false;
    try {
      return await _backend.resetPlaybackIdentityContext();
    } catch (_) {
      return false;
    }
  }

  Future<bool> seekShort(String videoId, Duration position) async {
    if (_shortsState.currentVideo?.id != videoId) return false;
    return _seekSlot(position, isShorts: true);
  }

  Future<void> muteShorts(bool muted) async {
    if (!_disposed) {
      await _backend.setVolume(KtuberPlayerBackend.shortsSlot, muted ? 0 : 1);
    }
  }

  Future<bool> setShortPlaybackRate(String videoId, double rate) async {
    if (_disposed || _shortsState.currentVideo?.id != videoId) return false;
    try {
      return await _backend.setPlaybackRate(
        KtuberPlayerBackend.shortsSlot,
        rate,
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> setShortLooping(bool loop) async {
    if (_disposed || _shortsPlayback == null) return false;
    final generation = _shortsPlayGeneration;
    try {
      final accepted = await _backend.setLooping(
        KtuberPlayerBackend.shortsSlot,
        loop,
      );
      if (!accepted || _disposed || generation != _shortsPlayGeneration) {
        return false;
      }
      _emitShortsState(_shortsState.copyWith(isLooping: loop));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setPlaybackRate(double rate) async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    final clamped = rate.isFinite ? rate.clamp(0.25, 4.0) : 1.0;
    final accepted = await _backend.setPlaybackRate(
      KtuberPlayerBackend.mainSlot,
      clamped,
    );
    if (!accepted || _disposed || generation != _mainPlayGeneration) {
      return false;
    }
    _emitMainState(_state.copyWith(playbackRate: clamped));
    return true;
  }

  Future<bool> setLooping(bool looping) async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    _emitMainState(_state.copyWith(isLooping: looping));
    final accepted = await _backend.setLooping(
      KtuberPlayerBackend.mainSlot,
      looping,
    );
    if (_disposed || generation != _mainPlayGeneration) return false;
    if (!accepted) {
      _emitMainState(_state.copyWith(isLooping: !looping));
      return false;
    }
    return true;
  }

  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    final clamped = volume.isFinite ? volume.clamp(0.0, 1.0) : 1.0;
    await _backend.setVolume(KtuberPlayerBackend.mainSlot, clamped);
  }

  Future<bool> setQuality(String qualityLabel, {bool fixedMode = false}) async {
    if (_disposed) return false;
    final generation = _mainPlayGeneration;
    final trimmed = qualityLabel.trim();
    final isOfflineLabel = trimmed.toLowerCase() == 'offline';
    final maxHeight = isOfflineLabel ? 0 : parseMaxHeight(trimmed);
    final accepted = await _backend.setQuality(
      KtuberPlayerBackend.mainSlot,
      maxHeight,
      fixedMode: fixedMode,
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

  void stageLoudnessBoost(int loudnessGainMb) {
    if (_disposed) return;
    _loudness = loudnessGainMb.clamp(0, 1000);
  }

  Future<void> setLoudnessBoost(int loudnessGainMb) async {
    if (_disposed) return;
    _loudness = loudnessGainMb.clamp(0, 1000);
    await Future.wait([
      if (_mainInitialized) _applyEffects(KtuberPlayerBackend.mainSlot),
      if (_shortsInitialized) _applyEffects(KtuberPlayerBackend.shortsSlot),
    ]);
  }

  Future<void> setSkipSilence(bool enabled) async {
    if (_disposed) return;
    _skipSilence = enabled;
    await Future.wait([
      if (_mainInitialized) _applySkipSilence(KtuberPlayerBackend.mainSlot),
      if (_shortsInitialized) _applySkipSilence(KtuberPlayerBackend.shortsSlot),
    ]);
  }

  Future<void> _applySkipSilence(String slot) async {
    try {
      await _backend.setSkipSilence(slot, _skipSilence);
    } catch (_) {}
  }

  Future<void> _applyEffects(String slot) async {
    final gains = _equalizerGains ?? const <double>[0, 0, 0, 0, 0];
    try {
      final status = await _backend.setAudioEffects(
        slot,
        gains,
        bassBoostStrength: _bass,
        virtualizerStrength: _virtualizer,
        loudnessGainMb: _loudness,
      );
      if (!_disposed && (_equalizerGains == null || gains == _equalizerGains)) {
        _effects.add(status);
      }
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
        surfaceEpoch: 0,
        sourceAttemptId: 0,
        windowRevision: 0,
        videoWidth: 0,
        videoHeight: 0,
        availableQualities: const [],
        availableAudioTracks: const [],
        captionTracks: const [],
        captionLines: const [],
        clearStoryboardSpec: true,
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
        _emitShortsState(
          KtuberPlayerState(
            status: PlaybackStatus.idle,
            textureId: _shortsState.textureId,
          ),
        );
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
          sourceAttemptId: result.sourceAttemptId,
        ),
      );
      playback.confirm(result.playGeneration, _handleBackendEvent);
    } catch (e) {
      if (_disposed || generation != _shortsPlayGeneration) return;
      playback.dropEarly();
      final failure = _methodDiagnostic(e);
      _emitShortsState(
        _shortsState.copyWith(
          status: PlaybackStatus.error,
          errorMessage: failure.summary,
          lastDiagnostic: failure,
          isFirstFrameRendered: false,
        ),
      );
    }
  }

  Future<void> pauseShorts() async {
    if (_disposed) return;
    final generation = _shortsPlayGeneration;
    final accepted = await _backend.pause(KtuberPlayerBackend.shortsSlot);
    if (_disposed || generation != _shortsPlayGeneration) return;
    if (accepted &&
        _shortsState.status != PlaybackStatus.idle &&
        _shortsState.status != PlaybackStatus.error) {
      _emitShortsState(_shortsState.copyWith(status: PlaybackStatus.paused));
    }
  }

  Future<bool> resumeShorts() async {
    if (_disposed || _shortsPlayback == null) return false;
    final generation = _shortsPlayGeneration;
    final accepted = await _backend.resume(KtuberPlayerBackend.shortsSlot);
    if (!accepted || _disposed || generation != _shortsPlayGeneration) {
      return false;
    }
    if (_shortsState.status == PlaybackStatus.paused ||
        _shortsState.status == PlaybackStatus.completed) {
      _emitShortsState(_shortsState.copyWith(status: PlaybackStatus.playing));
    }
    return true;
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
    _cancelSeekPreview();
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

  Future<void> _recoverMetadata(_SlotPlayback playback, int attempt) async {
    BackendActiveSnapshot? snap;
    try {
      snap = await _backend.getSlotSnapshot(KtuberPlayerBackend.mainSlot);
    } catch (_) {
      return;
    }
    if (_disposed ||
        playback.terminal ||
        !identical(playback, _mainPlayback) ||
        _state.sourceAttemptId != attempt ||
        snap == null ||
        snap.sourceAttemptId != attempt ||
        snap.videoId != playback.videoId ||
        snap.playGeneration != playback._generation) {
      return;
    }
    final captions =
        _state.awaitingCaptionTracks && snap.captionTracks.isNotEmpty;
    final storyboard =
        playback.storyboardReportedAt != attempt && snap.storyboardSpec != null;
    if (!captions && !storyboard) return;
    _emitMainState(
      _state.copyWith(
        captionTracks: captions ? snap.captionTracks : null,
        awaitingCaptionTracks: captions ? false : null,
        storyboardSpec: storyboard ? snap.storyboardSpec : null,
      ),
    );
  }

  void _handleBackendEvent(BackendPlayerEvent event) {
    if (_disposed) return;
    if (event.slot == 'watch_next' && event.type == 'standbyTexture') {
      final texture = _parseTextureId(event.data['textureId']);
      final id = event.videoId;
      if (_mainPlayback == null &&
          id != null &&
          id.isNotEmpty &&
          texture != null &&
          texture != _state.textureId) {
        _onStandbyTexture?.call(id, texture);
      }
      return;
    }
    final playback = switch (event.slot) {
      KtuberPlayerBackend.mainSlot => _mainPlayback,
      KtuberPlayerBackend.shortsSlot => _shortsPlayback,
      KtuberPlayerBackend.shortsNextSlot => _standbyPlayback,
      _ => null,
    };
    if (playback == null) return;
    if (_backend is AndroidMedia3Backend && event.playGeneration == null) {
      return;
    }
    if (event.slot == KtuberPlayerBackend.shortsSlot &&
        event.type == 'state' &&
        _parseStatus(event.data['status'] as String?) == PlaybackStatus.idle &&
        event.data['videoId'] == null) {
      final eventGen = event.playGeneration;
      if (eventGen != null && !playback._confirmed) {
        if (eventGen > (playback.pendingReset?.playGeneration ?? -1)) {
          playback.pendingReset = event;
        }
        return;
      }
      final activeGen = playback._generation;
      if (eventGen == null || activeGen == null || eventGen >= activeGen) {
        final eventTextureId = _parseTextureId(event.data['textureId']);
        _shortsPlayback = null;
        _shortsPlayGeneration++;
        _shortsActivatingGeneration = 0;
        _receivedShortsFirstFrameDuringActivate = false;
        _emitShortsState(
          KtuberPlayerState(
            status: PlaybackStatus.idle,
            textureId: eventTextureId ?? _shortsState.textureId,
          ),
        );
      }
      return;
    }
    if (event.type == 'recoveryCancelled' &&
        playback == _mainPlayback &&
        playback._generation == event.playGeneration &&
        playback.videoId == event.videoId) {
      playback.recoveryCancelled = true;
      return;
    }
    if (!playback.accepts(event)) return;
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
    final eventSurfaceEpoch = (data['surfaceEpoch'] as num?)?.toInt();
    if (eventSurfaceEpoch != null && eventSurfaceEpoch < current.surfaceEpoch) {
      return;
    }
    final eventSourceAttemptId = (data['sourceAttemptId'] as num?)?.toInt();
    if (event.type != 'audioEffects' &&
        event.type != 'mediaAction' &&
        eventSourceAttemptId != null &&
        eventSourceAttemptId < current.sourceAttemptId) {
      return;
    }
    playback.startupConfirmed =
        data['startupConfirmed'] as bool? ?? playback.startupConfirmed;
    playback.replacingSource =
        data['replacingSource'] as bool? ?? playback.replacingSource;
    final hasCapabilities =
        _backend is AndroidMedia3Backend ||
        data.containsKey('resolvedLifecycle') ||
        data.containsKey('durationKnown') ||
        eventSourceAttemptId != null ||
        eventSurfaceEpoch != null;
    var base = hasCapabilities ? _applyCapabilities(current, data) : current;
    final replaced = base.sourceAttemptId > current.sourceAttemptId;
    final hasCaptions = data.containsKey('captionTracks');
    final hasStoryboard = data.containsKey('storyboardSpec');
    if (replaced || hasCaptions || hasStoryboard) {
      if (hasStoryboard) playback.storyboardReportedAt = base.sourceAttemptId;
      if (replaced || hasCaptions) playback.captionsReported = true;
      base = base.copyWith(
        captionTracks: hasCaptions
            ? CaptionTrack.parseList(data['captionTracks'])
            : (replaced ? const [] : null),
        awaitingCaptionTracks: hasCaptions ? false : (replaced ? true : null),
        storyboardSpec: data['storyboardSpec'] as String?,
        clearStoryboardSpec:
            (replaced || hasStoryboard) && data['storyboardSpec'] == null,
      );
    }
    if (replaced && !isShorts && (!hasStoryboard || !hasCaptions)) {
      unawaited(_recoverMetadata(playback, base.sourceAttemptId));
    }
    if (replaced && base.isLive) {
      playback.pendingSeekTarget = null;
    }
    if (base.surfaceEpoch > current.surfaceEpoch) {
      base = base.copyWith(isFirstFrameRendered: false);
    }

    switch (event.type) {
      case 'audioEffects':
        _effects.add(data);
        break;
      case 'mediaAction':
        final action = data['action'];
        if (!isShorts && action is String) _mediaActions.add(action);
        break;
      case 'surfaceReadiness':
        final ready = data['isFirstFrameRendered'] == true;
        final eventTextureId = _parseTextureId(data['textureId']);
        emit(
          base.copyWith(
            textureId: eventTextureId ?? base.textureId,
            isFirstFrameRendered: ready,
          ),
        );
        break;
      case 'state':
        if (current.status == PlaybackStatus.idle &&
            current.currentVideo == null) {
          return;
        }
        final nextStatus = _parseStatus(data['status'] as String?);
        if (nextStatus == null) return;
        final errMsg = data['errorMessage'] as String?;
        final eventPositionMs = (data['positionMs'] as num?)?.toInt();
        if (eventPositionMs != null) playback.progressRevision++;
        final eventTextureId = _parseTextureId(data['textureId']);
        if (nextStatus == PlaybackStatus.error) playback.dropEarly();

        if (!isShorts &&
            _mainPausePending &&
            nextStatus == PlaybackStatus.playing) {
          break;
        }
        final rawDiag = data['diagnostic'];
        final diagMap = rawDiag is Map
            ? Map<String, dynamic>.from(rawDiag)
            : data;
        final diagnostic = nextStatus == PlaybackStatus.error
            ? PlaybackDiagnostic.fromError(
                errorCode: data['errorCode'] as String? ?? base.lastErrorCode,
                errorMessage: errMsg,
                diagnosticData: diagMap,
                telemetry: base.lastTelemetry,
                sourceAttemptId: base.sourceAttemptId,
                resolvedLifecycle: base.resolvedLifecycle,
                isOffline: base.isOffline,
              )
            : null;

        emit(
          base.copyWith(
            textureId: (isShorts && eventTextureId != null)
                ? eventTextureId
                : base.textureId,
            status: nextStatus,
            playWhenReady: data['playWhenReady'] as bool?,
            position: eventPositionMs == null
                ? null
                : Duration(
                    milliseconds: eventPositionMs < 0 ? 0 : eventPositionMs,
                  ),
            isFirstFrameRendered: data['isFirstFrameRendered'] == false
                ? false
                : null,
            isAudioOnlyMode: data['isAudioOnly'] as bool?,
            errorMessage: nextStatus == PlaybackStatus.error ? errMsg : null,
            lastDiagnostic: diagnostic,
            clearErrorMessage: nextStatus != PlaybackStatus.error,
            clearLastDiagnostic: nextStatus != PlaybackStatus.error,
          ),
        );
        break;

      case 'timeline':
        if (current.status == PlaybackStatus.idle &&
            current.currentVideo == null) {
          return;
        }
        final timelinePosMs = (data['positionMs'] as num?)?.toInt();
        final timelineBufMs = (data['bufferedPositionMs'] as num?)?.toInt();
        if (!isShorts && _mainPausePending && base.isPlaying) {
          break;
        }
        emit(
          base.copyWith(
            position: timelinePosMs != null
                ? Duration(milliseconds: timelinePosMs < 0 ? 0 : timelinePosMs)
                : null,
            bufferPosition: timelineBufMs != null
                ? Duration(milliseconds: timelineBufMs < 0 ? 0 : timelineBufMs)
                : null,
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
        if (!isShorts && _mainPausePending && base.isPlaying) {
          break;
        }
        final eventDuration = hasCapabilities
            ? base.duration
            : (durMs > 0 ? Duration(milliseconds: durMs) : base.duration);
        void confirmProgress(int milliseconds) {
          playback.confirmedProgress = ConfirmedPlaybackProgress(
            videoId: playback.videoId,
            playGeneration: event.playGeneration,
            position: Duration(milliseconds: milliseconds),
            duration: base.durationKnown ? eventDuration : Duration.zero,
            isLive: base.isLive,
            resolvedLifecycle: base.resolvedLifecycle,
          );
        }

        playback.progressRevision++;
        final confirmedMs = (data['confirmedPositionMs'] as num?)?.toInt();
        if (confirmedMs != null && confirmedMs >= 0) {
          confirmProgress(confirmedMs);
          final targetMs = (data['confirmedSeekTargetMs'] as num?)?.toInt();
          if (targetMs == playback.pendingSeekTarget?.inMilliseconds) {
            playback.pendingSeekTarget = null;
          }
        } else if (_backend is! AndroidMedia3Backend &&
            !data.containsKey('confirmedPositionMs') &&
            current.isPlaying &&
            playback.pendingSeekTarget == null &&
            posMs >= 0) {
          confirmProgress(posMs);
        }
        emit(
          base.copyWith(
            position: Duration(milliseconds: posMs < 0 ? 0 : posMs),
            duration: eventDuration,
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
        final width = (data['width'] as num?)?.toInt() ?? base.videoWidth;
        final height = (data['height'] as num?)?.toInt() ?? base.videoHeight;
        final rawTelemetry = data['telemetry'];
        final telemetry = rawTelemetry is Map
            ? Map<String, dynamic>.from(rawTelemetry)
            : base.lastTelemetry;
        if (rawTelemetry is Map && !isShorts && event.playGeneration != null) {
          telemetry!['playGeneration'] = event.playGeneration;
        }
        emit(
          base.copyWith(
            textureId: eventTextureId ?? base.textureId,
            isFirstFrameRendered: true,
            videoWidth: width > 0 ? width : base.videoWidth,
            videoHeight: height > 0 ? height : base.videoHeight,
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
            base.copyWith(
              videoWidth: width > 0 ? width : base.videoWidth,
              videoHeight: height > 0 ? height : base.videoHeight,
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
            : base.availableQualities;
        final rawAudio = data['availableAudioTracks'];
        final parsedAudioTracks = rawAudio is List
            ? rawAudio
                  .whereType<Map>()
                  .map((m) => AudioTrack.fromJson(Map<String, dynamic>.from(m)))
                  .toList()
            : const <AudioTrack>[];
        final availableAudioTracks = rawAudio is List
            ? parsedAudioTracks
            : base.availableAudioTracks;
        AudioTrack? matchedAudio;
        if (selectedAudioTrackId != null && selectedAudioTrackId.isNotEmpty) {
          matchedAudio = _matchAudioTrack(
            availableAudioTracks,
            selectedAudioTrackId,
            preferVietnamese: false,
          );
        } else if (base.selectedAudioTrack != null &&
            availableAudioTracks.any(
              (t) => t.id == base.selectedAudioTrack!.id,
            )) {
          matchedAudio = base.selectedAudioTrack;
        } else {
          matchedAudio = _matchAudioTrack(
            availableAudioTracks,
            null,
            preferVietnamese: false,
          );
        }
        emit(
          base.copyWith(
            isAudioOnlyMode: data['isAudioOnly'] as bool?,
            selectedQuality: selectedQuality ?? base.selectedQuality,
            availableQualities: availableQualities,
            availableAudioTracks: availableAudioTracks,
            selectedAudioTrack: matchedAudio,
            clearSelectedAudioTrack: matchedAudio == null,
          ),
        );
        break;

      case 'captionsChanged':
        if (current.status == PlaybackStatus.idle &&
            current.currentVideo == null) {
          return;
        }
        emit(base);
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
