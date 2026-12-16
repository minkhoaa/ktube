import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/audio_track.dart';
import '../../../core/innertube/models/caption_track.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/innertube/models/watch_next_response.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/player/playback_queue.dart';
import '../../../core/player/player_state.dart';
import '../../history/providers/history_provider.dart';
import '../../settings/providers/settings_provider.dart';

final innertubeClientProvider = Provider<InnertubeClient>((ref) {
  final client = InnertubeClient();
  ref.onDispose(() => client.dispose());
  return client;
});

final ktuberPlayerServiceProvider = Provider<KtuberPlayerService>((ref) {
  final service = KtuberPlayerService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

final playerServiceProvider = ktuberPlayerServiceProvider;

/// Tracks the currently selected bottom-navigation tab index in PersistentShell.
final activeTabIndexProvider = StateProvider<int>((ref) => 0);

/// Tracks whether the full-screen Watch player overlay is expanded.
final playerExpandedProvider = StateProvider<bool>((ref) => false);

final playerFullscreenProvider = StateProvider<bool>((ref) => false);

class _Lifecycle extends StateNotifier<AppLifecycleState> with WidgetsBindingObserver {
  _Lifecycle() : super(WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) {
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState next) => state = next;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

final appLifecycleStateProvider = StateNotifierProvider<_Lifecycle, AppLifecycleState>((ref) => _Lifecycle());

/// True ONLY when the Shorts tab (index 1) is active and NOT covered by
/// the expanded Watch VideoPlayerView or active PiP mode.
final isShortsActiveProvider = Provider<bool>((ref) {
  final activeTab = ref.watch(activeTabIndexProvider);
  final isExpanded = ref.watch(playerExpandedProvider);
  final isInPipMode = ref.watch(isInPipModeProvider);
  final foreground = ref.watch(appLifecycleStateProvider) == AppLifecycleState.resumed;
  return foreground && activeTab == 1 && !isExpanded && !isInPipMode;
});

const sleepAtVideoEnd = (preset: null, sleepTimerEndsAt: null);
typedef SleepTimer = ({Duration? preset, DateTime? sleepTimerEndsAt});

final sleepTimerProvider = StateProvider<SleepTimer?>((ref) {
  ref.watch(playerServiceProvider);
  return null;
});

// Only tick while a timer sheet is visible.
final sleepTimerLabelProvider = StateProvider.autoDispose<String?>((ref) {
  final timer = ref.watch(sleepTimerProvider);
  if (timer == null) return null;
  final end = timer.sleepTimerEndsAt;
  if (end == null) return 'Hết video hiện tại';
  int secondsLeft() => (end.difference(DateTime.now()).inMilliseconds / 1000)
      .ceil()
      .clamp(0, timer.preset!.inSeconds);
  String label(int seconds) =>
      'Còn ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  final initial = secondsLeft();
  final ticker = Timer.periodic(const Duration(seconds: 1), (t) {
    ref.controller.state = label((initial - t.tick).clamp(0, secondsLeft()));
  });
  ref.onDispose(ticker.cancel);
  return label(initial);
});

class UpNextCountdownState {
  final VideoItem nextVideo;
  final int secondsRemaining;
  const UpNextCountdownState(this.nextVideo, this.secondsRemaining);
}

final autoplayCountdownProvider = StateProvider<UpNextCountdownState?>((ref) {
  ref.watch(playerServiceProvider);
  return null;
});

class _PendingPause {
  final int generation;
  bool consumed = false;

  _PendingPause(this.generation);
}

class PlayerNotifier extends StateNotifier<KtuberPlayerState> {
  final KtuberPlayerService _playerService;
  final InnertubeClient _innertubeClient;
  final PipController _pipController;
  final Ref _ref;

  StreamSubscription<KtuberPlayerState>? _stateSub;
  Timer? _sleepTimer;
  Timer? _countdown;
  Duration _lastSaved = Duration.zero;
  late final StreamSubscription<String> _actions;
  PlaybackQueueNotifier get _queue => _ref.read(playbackQueueProvider.notifier);
  PlaybackQueueState get _order => _ref.read(playbackQueueProvider);
  HistoryNotifier get _history => _ref.read(historyProvider.notifier);
  int _playGeneration = 0;
  int _prefetchGeneration = 0;
  int _captionRequest = 0;
  final _captions = <(String?, String), Future<List<CaptionLine>>>{};
  final List<_PendingPause> _pendingPauses = <_PendingPause>[];

  bool _awaitingPlayResult = false;
  Timer? _startupWorkTimer;
  bool _awaitingServiceLoadingAck = false;
  bool _localErrorActive = false;
  bool _lastAutoPipEnabled = false;
  bool _screenOn = false;
  int _lastAutoPipWidth = 0;
  int _lastAutoPipHeight = 0;
  List<CaptionTrack> _staleCaptionTracks = const [];
  List<String> _staleAvailableQualities = const [];
  List<AudioTrack> _staleAvailableAudioTracks = const [];
  AudioTrack? _staleSelectedAudioTrack;
  String? _staleSelectedQuality;

  (String, String, bool, int?)? _lastPointerPrefetch;
  DateTime? _lastPrefetchAt;

  String? _autoNextPrefetchedForVideoId;
  int? _autoNextPrefetchedGeneration;
  int _autoNextRejectionRetries = 0;

  static const Duration _prefetchDedupeWindow = Duration(seconds: 3);

  static KtuberPlayerState _initialStateFrom(
    KtuberPlayerService playerService,
  ) {
    final svc = playerService.state;
    if (svc.currentVideo != null && svc.status != PlaybackStatus.idle) {
      return svc;
    }
    return KtuberPlayerState(
      status: PlaybackStatus.idle,
      textureId: playerService.textureId,
    );
  }

  PlayerNotifier({
    required KtuberPlayerService playerService,
    required InnertubeClient innertubeClient,
    required Ref ref,
    PipController? pipController,
  }) : _playerService = playerService,
       _innertubeClient = innertubeClient,
       _ref = ref,
       _pipController = pipController ?? ref.read(pipControllerProvider),
       super(_initialStateFrom(playerService)) {
    _stateSub = _playerService.stateStream.listen(_syncFromServiceState);
    _ref.read(settingsProvider.notifier).ready.then((_) {
      if (mounted) _restoreCaptions();
    });
    _ref.read(historyProvider.notifier); // Restore progress alongside Media3.
    _actions = _playerService.mediaActions.listen((action) {
      if (!mounted || state.currentVideo == null) return;
      if (action == 'next') unawaited(skipNext());
      if (action == 'previous') unawaited(skipPrevious());
    });
    _ref.listen(settingsProvider.select((s) => s.autoplayEnabled), (
      _,
      enabled,
    ) {
      if (!enabled) cancelAutoplay();
    });
    _ref.listen(playbackQueueProvider, (old, order) {
      if (old?.repeatMode != order.repeatMode) {
        final loop = order.repeatMode == QueueRepeatMode.one;
        if (loop && _sleepAtEnd) setSleepTimer(null);
        if (loop != state.isLooping) {
          state = state.copyWith(isLooping: loop);
          unawaited(_playerService.setLooping(loop));
        }
      }
      if (order.hasNext || order.repeatMode == QueueRepeatMode.one) {
        cancelAutoplay();
      }
    });
    _ref.listen(settingsProvider.select((s) => s.autoPipEnabled), (_, _) {
      _syncAutoPip();
    });
    _ref.listen(settingsProvider.select((s) => s.backgroundPlayMode), (_, mode) {
      unawaited(_pipController.setBackgroundPlaybackEnabled(mode != 'off'));
    }, fireImmediately: true);
    _ref.listen(appLifecycleStateProvider, (_, next) {
      _syncScreen();
      if (next == AppLifecycleState.resumed) {
        _pipController.refreshMeteredNetwork();
      }
      if (next == AppLifecycleState.paused) unawaited(_checkBackgroundPlay());
    });
    _syncScreen();
    _ref.listen<bool>(playerExpandedProvider, (_, expanded) {
      if (expanded &&
          state.isAudioOnlyMode &&
          (!state.isOffline || _order.current?.isAudioOnly == false)) {
        unawaited(setAudioOnlyMode(false));
      }
      if (!expanded) _ref.read(playerFullscreenProvider.notifier).state = false;
      _syncAutoPip();
    });
    if (!state.isOffline &&
        state.currentVideo != null &&
        state.status != PlaybackStatus.idle &&
        state.watchNextData == null) {
      unawaited(
        _loadWatchNextInBackground(state.currentVideo!.id, _playGeneration),
      );
    }
    _syncAutoPip();
    unawaited(_initPlayerService());
  }

  @override
  set state(KtuberPlayerState value) {
    super.state = value;
    _syncScreen();
    _syncAutoPip();
  }

  void _syncScreen() {
    final keep = state.isPlaying && !state.isAudioOnlyMode &&
        _ref.read(appLifecycleStateProvider) == AppLifecycleState.resumed;
    if (_screenOn == keep) return;
    _screenOn = keep;
    unawaited(_pipController.setKeepScreenOn(keep));
  }

  Future<void> _checkBackgroundPlay() async {
    if (!state.isPlaying && !state.isLoading) return;
    final mode = _ref.read(settingsProvider).backgroundPlayMode;
    if (mode == 'always' || _pipController.isInPipMode || await _pipController.inNativePip()) return;
    if (mode == 'headphones' && await _pipController.hasExternalAudio()) return;
    if (!mounted || _ref.read(appLifecycleStateProvider) != AppLifecycleState.paused ||
        _pipController.isInPipMode) {
      return;
    }
    await pause();
  }

  void _syncAutoPip() {
    if (!mounted) return;
    final isExpanded = _ref.read(playerExpandedProvider);
    final shouldEnable =
        state.isPlaying &&
        !state.isAudioOnlyMode &&
        isExpanded &&
        _ref.read(settingsProvider).autoPipEnabled;
    final hasDims = state.videoWidth > 0 && state.videoHeight > 0;
    final width = hasDims ? state.videoWidth : 16;
    final height = hasDims ? state.videoHeight : 9;

    if (shouldEnable == _lastAutoPipEnabled &&
        (!shouldEnable ||
            (width == _lastAutoPipWidth && height == _lastAutoPipHeight))) {
      return;
    }

    _lastAutoPipEnabled = shouldEnable;
    if (shouldEnable) {
      _lastAutoPipWidth = width;
      _lastAutoPipHeight = height;
    }

    unawaited(
      _pipController
          .setAutoPipEnabled(
            enabled: shouldEnable,
            width: shouldEnable ? width : null,
            height: shouldEnable ? height : null,
          )
          .catchError((_) => false),
    );
  }

  void _restoreFromServiceState(KtuberPlayerState serviceState) {
    final restoredVideo = serviceState.currentVideo;
    if (restoredVideo == null || serviceState.status == PlaybackStatus.idle) {
      return;
    }
    state = state.copyWith(
      status: serviceState.status,
      currentVideo: restoredVideo,
      isAudioOnlyMode: serviceState.isAudioOnlyMode,
      isOffline: serviceState.isOffline,
      localUri: serviceState.localUri,
      position: serviceState.position,
      duration: serviceState.duration,
      bufferPosition: serviceState.bufferPosition,
      playbackRate: serviceState.playbackRate,
      isLooping: serviceState.isLooping,
      errorMessage: serviceState.errorMessage,
      clearErrorMessage: serviceState.status != PlaybackStatus.error,
      selectedQuality: serviceState.selectedQuality,
      selectedAudioTrack: serviceState.selectedAudioTrack,
      availableQualities: serviceState.availableQualities,
      availableAudioTracks: serviceState.availableAudioTracks,
      captionTracks: serviceState.captionTracks,
      textureId:
          serviceState.textureId ?? _playerService.textureId ?? state.textureId,
      isFirstFrameRendered: serviceState.isFirstFrameRendered,
      videoWidth: serviceState.videoWidth,
      videoHeight: serviceState.videoHeight,
      lastTelemetry: serviceState.lastTelemetry,
    );
    _restoreCaptions();
    if (!state.isOffline &&
        state.watchNextData == null &&
        restoredVideo.id.isNotEmpty) {
      unawaited(_loadWatchNextInBackground(restoredVideo.id, _playGeneration));
    } else {
      _maybePrefetchAutoNext();
    }
  }

  Future<void> _initPlayerService() async {
    try {
      await _playerService.initialize();
      if (!mounted) return;
      final serviceState = _playerService.state;
      if (_playGeneration == 0 &&
          serviceState.currentVideo != null &&
          _order.current == null) {
        _queue.playSingle(
          serviceState.currentVideo!,
          localPath: serviceState.localUri,
        );
        if (serviceState.isLooping) _queue.setRepeatMode(QueueRepeatMode.one);
      }
      if (state.currentVideo == null &&
          state.status == PlaybackStatus.idle &&
          !_localErrorActive &&
          _playGeneration == 0 &&
          serviceState.currentVideo != null &&
          serviceState.status != PlaybackStatus.idle) {
        _restoreFromServiceState(serviceState);
        return;
      }
      final texId = _playerService.textureId;
      if (texId != null && state.textureId != texId) {
        state = state.copyWith(textureId: texId);
      }
    } catch (_) {
      // Safe fallback when native engine is unavailable (e.g. headless tests).
    }
  }

  void _releaseShortsForWatch() {
    if (_playerService.shortsState.status != PlaybackStatus.idle ||
        _playerService.preparedShortVideoId != null) {
      unawaited(_playerService.stopShorts().catchError((_) {}));
    } else {
      unawaited(_playerService.pauseShorts().catchError((_) {}));
    }
  }

  void _resetForNewVideo(
    VideoItem video, {
    bool isOffline = false,
    bool isAudioOnly = false,
    String? localUri,
    int startPositionMs = 0,
  }) {
    final prevService = _playerService.state;
    if (prevService.currentVideo != null) {
      _staleCaptionTracks = prevService.captionTracks;
      _staleAvailableQualities = prevService.availableQualities;
      _staleAvailableAudioTracks = prevService.availableAudioTracks;
      _staleSelectedAudioTrack = prevService.selectedAudioTrack;
      _staleSelectedQuality = prevService.selectedQuality;
    } else {
      _clearStaleTrackRefs();
    }

    _awaitingPlayResult = true;
    _localErrorActive = false;
    _autoNextPrefetchedForVideoId = null;
    _autoNextPrefetchedGeneration = null;
    _autoNextRejectionRetries = 0;
    _awaitingServiceLoadingAck =
        prevService.currentVideo?.id == video.id &&
        (prevService.isFirstFrameRendered ||
            prevService.position > Duration.zero);

    // Construct a fresh per-video state so selectedQuality, watchNextData,
    // captions, audio tracks, and telemetry from the previous video never leak.
    state = KtuberPlayerState(
      status: PlaybackStatus.loading,
      currentVideo: video,
      isOffline: isOffline,
      isAudioOnlyMode: isOffline
          ? isAudioOnly
          : !state.isOffline && state.isAudioOnlyMode,
      localUri: localUri,
      position: Duration(milliseconds: startPositionMs),
      playbackRate: state.playbackRate,
      isLooping: state.isLooping,
      textureId: _playerService.textureId ?? state.textureId,
    );
  }

  void _clearStaleTrackRefs() {
    _staleCaptionTracks = const [];
    _staleAvailableQualities = const [];
    _staleAvailableAudioTracks = const [];
    _staleSelectedAudioTrack = null;
    _staleSelectedQuality = null;
  }

  void _syncFromServiceState(KtuberPlayerState serviceState) {
    if (!mounted) return;

    final resolvedTextureId =
        serviceState.textureId ?? _playerService.textureId ?? state.textureId;

    // Never allow delayed backend events to revive a stopped/idle player or
    // clobber a local validation error (e.g. blank offline path).
    if (_localErrorActive) {
      if (resolvedTextureId != state.textureId) {
        state = state.copyWith(textureId: resolvedTextureId);
      }
      return;
    }

    final currentId = state.currentVideo?.id;
    // initialize() may publish a texture-only idle snapshot in the middle
    // of a new play. Keep the texture but never roll loading back to idle.
    if (currentId == null ||
        (_awaitingPlayResult &&
            serviceState.currentVideo == null &&
            serviceState.status == PlaybackStatus.idle)) {
      if (resolvedTextureId != state.textureId) {
        state = state.copyWith(textureId: resolvedTextureId);
      }
      return;
    }

    // Guard against stale events emitted for a previously requested video.
    final incomingId = serviceState.currentVideo?.id;
    if (incomingId != null && incomingId != currentId) {
      return;
    }

    // When replaying the same videoId, ignore stale progress/firstFrame events
    // from the previous session until the engine acknowledges the loading reset.
    if (_awaitingServiceLoadingAck) {
      if (serviceState.status == PlaybackStatus.loading &&
          !serviceState.isFirstFrameRendered) {
        _awaitingServiceLoadingAck = false;
      } else if (_awaitingPlayResult) {
        return;
      }
    }

    // Ignore stale paused emission caused by an in-flight pause() from a
    // previous video generation finishing inside KtuberPlayerService after a
    // newer playVideo() already advanced _playGeneration.
    if (serviceState.status == PlaybackStatus.paused &&
        !_pendingPauses.any((p) => p.generation == _playGeneration)) {
      final staleIdx = _pendingPauses.indexWhere(
        (p) => p.generation != _playGeneration && !p.consumed,
      );
      if (staleIdx != -1) {
        final token = _pendingPauses.removeAt(staleIdx);
        token.consumed = true;
        return;
      }
    }

    final previousStatus = state.status;

    // Filter out stale pre-switch references that KtuberPlayerService may
    // retain during loading or when the new video has empty captions/tracks.
    final hadNoTracks = state.captionTracks.isEmpty;
    List<CaptionTrack> resolvedCaptionTracks = state.captionTracks;
    if (serviceState.captionTracks.isNotEmpty) {
      final isStaleCaptions =
          _staleCaptionTracks.isNotEmpty &&
          identical(serviceState.captionTracks, _staleCaptionTracks);
      if (!isStaleCaptions) {
        resolvedCaptionTracks = serviceState.captionTracks;
        _staleCaptionTracks = const [];
      }
    }

    List<String> resolvedQualities = state.availableQualities;
    if (serviceState.availableQualities.isNotEmpty) {
      final isStaleQualities =
          _staleAvailableQualities.isNotEmpty &&
          identical(serviceState.availableQualities, _staleAvailableQualities);
      if (!isStaleQualities) {
        resolvedQualities = serviceState.availableQualities;
        _staleAvailableQualities = const [];
      }
    }

    List<AudioTrack> resolvedAudioTracks = state.availableAudioTracks;
    final isStaleAudioList =
        _staleAvailableAudioTracks.isNotEmpty &&
        identical(
          serviceState.availableAudioTracks,
          _staleAvailableAudioTracks,
        );
    if (!isStaleAudioList) {
      if (serviceState.availableAudioTracks.isNotEmpty ||
          !_awaitingPlayResult) {
        resolvedAudioTracks = serviceState.availableAudioTracks;
        _staleAvailableAudioTracks = const [];
      }
    }

    AudioTrack? resolvedAudioTrack = state.selectedAudioTrack;
    var clearSelectedAudio = false;
    if (serviceState.selectedAudioTrack != null) {
      final isStaleAudio =
          _staleSelectedAudioTrack != null &&
          identical(
            serviceState.selectedAudioTrack,
            _staleSelectedAudioTrack,
          ) &&
          (_awaitingPlayResult || resolvedAudioTracks.isEmpty);
      if (!isStaleAudio) {
        resolvedAudioTrack = serviceState.selectedAudioTrack;
        _staleSelectedAudioTrack = null;
      } else if (!_awaitingPlayResult && resolvedAudioTracks.isEmpty) {
        resolvedAudioTrack = null;
        clearSelectedAudio = true;
      }
    } else if (!_awaitingPlayResult && resolvedAudioTracks.isEmpty) {
      resolvedAudioTrack = null;
      clearSelectedAudio = true;
    }

    String? resolvedQuality = state.selectedQuality;
    if (serviceState.selectedQuality != null) {
      final qualitiesStillStale =
          _staleAvailableQualities.isNotEmpty &&
          identical(serviceState.availableQualities, _staleAvailableQualities);
      final isStaleQuality =
          _staleSelectedQuality != null &&
          serviceState.selectedQuality == _staleSelectedQuality &&
          (_awaitingPlayResult || qualitiesStillStale);
      if (!isStaleQuality) {
        resolvedQuality = serviceState.selectedQuality;
        _staleSelectedQuality = null;
      }
    }

    // Preserve watchNextData, selectedCaptionTrack, and captionLines across
    // all engine state updates (including pause/resume/progress ticks).
    state = state.copyWith(
      status: serviceState.status,
      isAudioOnlyMode: serviceState.isAudioOnlyMode,
      position: serviceState.position,
      duration: serviceState.duration > Duration.zero
          ? serviceState.duration
          : state.duration,
      bufferPosition: serviceState.bufferPosition,
      playbackRate: serviceState.playbackRate,
      isLooping: serviceState.isLooping,
      errorMessage: serviceState.errorMessage,
      clearErrorMessage:
          serviceState.errorMessage == null &&
          serviceState.status != PlaybackStatus.error,
      selectedQuality: resolvedQuality,
      selectedAudioTrack: resolvedAudioTrack,
      clearSelectedAudioTrack: clearSelectedAudio,
      availableAudioTracks: resolvedAudioTracks,
      availableQualities: resolvedQualities,
      captionTracks: resolvedCaptionTracks,
      textureId: resolvedTextureId,
      isFirstFrameRendered:
          state.isFirstFrameRendered || serviceState.isFirstFrameRendered,
      videoWidth: serviceState.videoWidth > 0
          ? serviceState.videoWidth
          : state.videoWidth,
      videoHeight: serviceState.videoHeight > 0
          ? serviceState.videoHeight
          : state.videoHeight,
      lastTelemetry: serviceState.lastTelemetry ?? state.lastTelemetry,
    );

    if (resolvedCaptionTracks.isNotEmpty && hadNoTracks) _restoreCaptions();
    if (state.isFirstFrameRendered) {
      _runStartupWork(currentId, _playGeneration);
      _maybePrefetchAutoNext();
    }

    final due =
        (state.position - _lastSaved).abs() >= const Duration(seconds: 5);
    final paused =
        state.status == PlaybackStatus.paused &&
        previousStatus != PlaybackStatus.paused;
    if ((state.isPlaying && due) || paused) {
      _saveProgress();
    }
    if (_countdown != null && state.status != PlaybackStatus.completed) {
      cancelAutoplay();
    }

    if (serviceState.status == PlaybackStatus.completed &&
        previousStatus != PlaybackStatus.completed) {
      handlePlaybackCompleted();
    }
  }

  static int? _parseQualityHeight(String? label) {
    if (label == null) return null;
    final parsed = KtuberPlayerService.parseMaxHeight(label);
    return parsed > 0 ? parsed : null;
  }

  Future<({bool preferVietnameseAudio, int? preferredQualityHeight})?>
  _resolvePlaybackDefaults({bool offline = false}) async {
    await _ref.read(settingsProvider.notifier).ready;
    if (!mounted) return null;
    final metered = !offline &&
        (_pipController.cachedMeteredNetwork ??
            await _pipController.isMeteredNetwork());
    if (!mounted) return null;
    final settings = _ref.read(settingsProvider);
    return (
      preferVietnameseAudio: settings.prioritizeVietnameseDub,
      preferredQualityHeight: offline
          ? null
          : _parseQualityHeight(
              metered
                  ? settings.defaultCellularQuality
                  : settings.defaultWifiQuality,
            ),
    );
  }

  /// Warms the manifest and media connection on pointer down.
  Future<void> prefetchPointerDown(VideoItem video) async {
    final id = video.id.trim();
    if (!mounted || id.isEmpty) return;
    final generation = ++_prefetchGeneration;
    if (state.currentVideo?.id == id) return;

    try {
      final defaults = await _resolvePlaybackDefaults();
      if (!mounted || defaults == null || generation != _prefetchGeneration) {
        return;
      }
      final role = KtuberPlayerService.resolvePlaybackRole(video);
      final key = (
        id,
        role,
        defaults.preferVietnameseAudio,
        defaults.preferredQualityHeight,
      );
      final now = DateTime.now();
      if (_lastPointerPrefetch == key &&
          now.difference(_lastPrefetchAt!) < _prefetchDedupeWindow) {
        return;
      }
      _lastPointerPrefetch = key;
      _lastPrefetchAt = now;
      await _playerService.prefetchPointerDown(
        id,
        role: role,
        preferVietnameseAudio: defaults.preferVietnameseAudio,
        preferredQualityHeight: defaults.preferredQualityHeight,
      );
    } catch (_) {
      // Prefetch failures are non-fatal and must never disrupt UI gestures.
    }
  }

  /// Prefetches top 1-2 watch candidates (viewport-idle or auto-next preload).
  Future<bool> prefetchWatchCandidates(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
  }) async {
    if (!mounted) return false;
    final generation = _prefetchGeneration;
    final roles = <String, String>{};
    for (final video in videos) {
      final id = video.id.trim();
      if (id.isEmpty) continue;
      roles.putIfAbsent(id, () => KtuberPlayerService.resolvePlaybackRole(video));
      if (roles.length == 2) break;
    }
    if (roles.isEmpty) return false;

    try {
      final defaults = await _resolvePlaybackDefaults();
      if (!mounted || defaults == null || generation != _prefetchGeneration) {
        return false;
      }
      final accepted = await _playerService.prefetchWatchCandidates(
        roles.keys.toList(),
        roles: roles,
        preferVietnameseAudio: defaults.preferVietnameseAudio,
        preferredQualityHeight: defaults.preferredQualityHeight,
        precacheFirst: precacheFirst,
        deduplicate: deduplicate,
      );
      return mounted && generation == _prefetchGeneration && accepted;
    } catch (_) {
      // Prefetch failures are non-fatal and must never disrupt playback or UI.
      return false;
    }
  }

  void _maybePrefetchAutoNext() {
    if (!mounted || state.isOffline) return;
    final currentId = state.currentVideo?.id.trim();
    if (currentId == null || currentId.isEmpty) return;
    if (!state.isFirstFrameRendered) return;
    if (state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error) {
      return;
    }
    if (_autoNextPrefetchedForVideoId == currentId &&
        _autoNextPrefetchedGeneration == _playGeneration) {
      return;
    }
    final next = _queue.peekNextEntry()?.video;
    final candidates = <String, VideoItem>{};
    for (final item in [
      ?next,
      ...?state.watchNextData?.relatedVideos,
    ]) {
      final id = item.id.trim();
      if (id.isEmpty || id == currentId) continue;
      candidates.putIfAbsent(id, () => item);
      if (candidates.length == 2) break;
    }
    if (candidates.isEmpty) return;

    _autoNextPrefetchedForVideoId = currentId;
    _autoNextPrefetchedGeneration = _playGeneration;
    unawaited(
      _dispatchAutoNextPrefetch(
        videoId: currentId,
        candidates: candidates.values.toList(),
        generation: _playGeneration,
        statusAtDispatch: state.status,
      ),
    );
  }

  Future<void> _dispatchAutoNextPrefetch({
    required String videoId,
    required List<VideoItem> candidates,
    required int generation,
    required PlaybackStatus statusAtDispatch,
  }) async {
    final prefetchGeneration = _prefetchGeneration;
    final accepted = await prefetchWatchCandidates(candidates);
    if (!mounted ||
        generation != _playGeneration ||
        prefetchGeneration != _prefetchGeneration) {
      return;
    }
    if (!accepted &&
        statusAtDispatch == PlaybackStatus.loading &&
        _autoNextRejectionRetries < 1) {
      // Native can reject prefetchWatch while main slot is still transitioning
      // out of STATE_BUFFERING when Frame 1 fires; allow one retry once playing.
      _autoNextRejectionRetries++;
      if (_autoNextPrefetchedForVideoId == videoId &&
          _autoNextPrefetchedGeneration == generation) {
        _autoNextPrefetchedForVideoId = null;
        _autoNextPrefetchedGeneration = null;
      }
      if (state.status == PlaybackStatus.playing &&
          state.isFirstFrameRendered) {
        _maybePrefetchAutoNext();
      }
    }
  }

  static final RegExp _uriSchemeRegex = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  static String? _normalizeOfflineLocalUri(String rawLocal) {
    final lower = rawLocal.toLowerCase();
    if (lower.startsWith('file:/')) {
      return rawLocal;
    }
    if (lower.startsWith('content://')) {
      final parsed = Uri.tryParse(rawLocal);
      if (parsed == null || parsed.authority.isEmpty) {
        return null;
      }
      return rawLocal;
    }
    // Reject remote or unsupported URI schemes (http://, https://, etc.)
    // instead of wrapping them into bogus relative paths via Uri.file().
    if (_uriSchemeRegex.hasMatch(rawLocal)) {
      return null;
    }
    return Uri.file(rawLocal).toString();
  }

  Future<void> playOfflineVideo({
    required VideoItem video,
    bool isAudioOnly = false,
    String? localPath,
    String? localUri,
    int? startPositionMs,
  }) {
    final path = localUri?.trim().isNotEmpty == true
        ? localUri
        : localPath ?? '';
    _queue.playSingle(video, localPath: path, isAudioOnly: isAudioOnly);
    return _playEntry(_order.current!, startPositionMs: startPositionMs);
  }

  Future<void> playVideo(
    VideoItem video, {
    String? localUri,
    int? startPositionMs,
  }) {
    _queue.playSingle(
      video,
      localPath: localUri?.trim().isNotEmpty == true ? localUri : null,
    );
    return _playEntry(_order.current!, startPositionMs: startPositionMs);
  }

  Future<void> playPlaylist(
    List<VideoItem> videos, {
    int startIndex = 0,
    bool shuffle = false,
    String? title,
  }) {
    return playQueue(
      [
        for (final video in videos)
          QueueEntry(video: video, playlistTitle: title),
      ],
      startIndex: startIndex,
      shuffle: shuffle,
      title: title,
      source: QueueSourceType.playlist,
    );
  }

  Future<void> playQueue(
    List<QueueEntry> items, {
    required QueueSourceType source,
    int startIndex = 0,
    bool shuffle = false,
    String? title,
  }) {
    if (items.isEmpty) return Future.value();
    _queue.playList(
      items,
      startIndex: startIndex,
      shuffle: shuffle,
      sourceTitle: title,
      sourceType: source,
    );
    return _playEntry(_order.current!);
  }

  Future<void> playLinkedVideo(String id, Duration start) => playVideo(
    VideoItem(
      id: id,
      title: 'Video · $id',
      author: '',
      duration: '',
      thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    ),
    startPositionMs: start.inMilliseconds,
  );

  Future<void> _playEntry(
    QueueEntry entry, {
    int? startPositionMs,
    bool forceRefresh = false,
  }) async {
    cancelAutoplay();
    if (_sleepAtEnd && entry.video.id != state.currentVideo?.id) {
      setSleepTimer(null);
    }
    _saveProgress();
    _cancelStartupWork();
    _prefetchGeneration++;
    final generation = ++_playGeneration;
    _releaseShortsForWatch();
    final video = entry.video;
    final localUri = entry.localPath;
    final offline = localUri != null;
    final live = !offline && video.isLive;
    final rawLocal = localUri?.trim() ?? '';
    final resolvedLocalUri = rawLocal.isEmpty
        ? null
        : _normalizeOfflineLocalUri(rawLocal);
    _resetForNewVideo(
      video,
      isOffline: offline,
      isAudioOnly: entry.isAudioOnly,
      localUri: resolvedLocalUri,
      startPositionMs: startPositionMs ?? 0,
    );
    _lastSaved = Duration.zero;
    if (offline && resolvedLocalUri == null) {
      _awaitingPlayResult = false;
      _awaitingServiceLoadingAck = false;
      _localErrorActive = true;
      await _playerService.stop().catchError((_) {});
      if (!mounted || generation != _playGeneration) return;
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: 'Đường dẫn tệp ngoại tuyến không hợp lệ',
      );
      return;
    }

    if (startPositionMs == null && !live) {
      await _history.ready;
      if (!mounted || generation != _playGeneration) return;
      startPositionMs = _history.getResumePosition(video.id).inMilliseconds;
    }
    try {
      final defaults = await _resolvePlaybackDefaults(offline: offline);
      if (defaults == null || generation != _playGeneration) return;

      if (!offline) {
        _startupWorkTimer = Timer(
          const Duration(milliseconds: 300),
          () => _runStartupWork(video.id, generation),
        );
      }
      await _playerService.playVideoById(
        video,
        preferredQualityHeight: defaults.preferredQualityHeight,
        localUri: resolvedLocalUri,
        isAudioOnly: entry.isAudioOnly,
        forceRefresh: forceRefresh,
        startPositionMs: live ? 0 : startPositionMs ?? 0,
        preferVietnameseAudio: defaults.preferVietnameseAudio,
      );

      if (!mounted || generation != _playGeneration) return;
      _awaitingPlayResult = false;
      _awaitingServiceLoadingAck = false;

      if (offline && _playerService.state.status != PlaybackStatus.error) {
        _history.recordHistory(video);
        state = state.copyWith(selectedQuality: 'Offline');
      }
      _syncFromServiceState(_playerService.state);
      if (_ref.read(appLifecycleStateProvider) == AppLifecycleState.paused) {
        await _checkBackgroundPlay();
      }
    } catch (e) {
      if (!mounted || generation != _playGeneration) return;
      _awaitingPlayResult = false;
      _awaitingServiceLoadingAck = false;
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  void _cancelStartupWork() {
    _startupWorkTimer?.cancel();
    _startupWorkTimer = null;
  }

  void _runStartupWork(String videoId, int generation) {
    if (!mounted ||
        generation != _playGeneration ||
        _startupWorkTimer == null ||
        state.currentVideo?.id != videoId) {
      return;
    }
    _cancelStartupWork();
    if (state.status != PlaybackStatus.error) {
      _history.recordHistory(state.currentVideo!);
      if (state.status == PlaybackStatus.paused ||
          state.position >= const Duration(seconds: 5)) {
        _saveProgress();
      }
    }
    unawaited(_loadWatchNextInBackground(videoId, generation));
  }

  Future<void> _loadWatchNextInBackground(
    String videoId,
    int generation,
  ) async {
    try {
      final watchNext = await _innertubeClient.fetchWatchNext(videoId);
      if (!mounted ||
          generation != _playGeneration ||
          state.currentVideo?.id != videoId) {
        return;
      }
      state = state.copyWith(watchNextData: watchNext);
      _maybePrefetchAutoNext();
    } catch (e) {
      if (!mounted || generation != _playGeneration || state.currentVideo?.id != videoId) return;
      state = state.copyWith(watchNextData: WatchNextResponse(videoId: videoId, title: '', description: '',
        channelId: '', channelTitle: '', relatedError: e.toString()));
    }
  }

  Future<void> loadMoreRelated() async {
    final current = state.watchNextData;
    if (current == null || current.loadingRelated || state.currentVideo?.id != current.videoId) return;
    final token = current.relatedContinuationToken;
    if (token == null && current.relatedError == null) return;
    final generation = _playGeneration;
    state = state.copyWith(watchNextData: current.withRelated(loading: true));
    if (token == null) return _loadWatchNextInBackground(current.videoId, generation);
    try {
      final next = await _innertubeClient.getRelatedVideosPage(current.videoId, continuation: token);
      if (!mounted || generation != _playGeneration || state.currentVideo?.id != current.videoId) return;
      final page = PagedResult(items: current.relatedVideos, continuationToken: token).append(next, (v) => v.id);
      state = state.copyWith(watchNextData: current.withRelated(page: page));
      _maybePrefetchAutoNext();
    } catch (e) {
      if (mounted && generation == _playGeneration && state.currentVideo?.id == current.videoId) {
        state = state.copyWith(watchNextData: current.withRelated(error: e.toString()));
      }
    }
  }

  void _restoreCaptions() {
    if (state.captionTracks.isEmpty ||
        state.selectedCaptionTrack != null ||
        state.captionError != null ||
        state.currentVideo == null) {
      return;
    }
    final settings = _ref.read(settingsProvider);
    if (settings.captionsEnabled) {
      unawaited(
        _loadCaptions(
          CaptionTrack.preferred(
            state.captionTracks,
            settings.captionLanguageCode,
          ),
        ),
      );
    }
  }

  Future<void> selectCaptionTrack(CaptionTrack? track) {
    _ref
        .read(settingsProvider.notifier)
        .setCaptions(track != null, languageCode: track?.languageCode);
    return _loadCaptions(track);
  }

  Future<void> _loadCaptions(CaptionTrack? track) async {
    final generation = _playGeneration;
    final request = ++_captionRequest;

    // A second CC tap must see the user's selection even while the first
    // download is pending. Never display text from the previous language.
    state = state.copyWith(
      selectedCaptionTrack: track,
      clearSelectedCaptionTrack: track == null,
      captionLines: const [],
    );
    if (track == null) return;

    bool isCurrent() =>
        mounted && generation == _playGeneration && request == _captionRequest;
    final key = (state.currentVideo?.id, track.languageCode);
    final pending =
        _captions.remove(key) ??
        Future.sync(() => _innertubeClient.fetchCaptionLines(track.url));
    _captions[key] = pending;
    if (_captions.length > 12) _captions.remove(_captions.keys.first);
    String message;
    try {
      final lines = await pending;
      if (lines.isNotEmpty) {
        if (isCurrent()) state = state.copyWith(captionLines: lines);
        return;
      }
      message = 'Phụ đề trống hoặc không hỗ trợ';
    } catch (_) {
      message = 'Không thể tải phụ đề';
    }
    if (_captions[key] == pending) _captions.remove(key);
    if (isCurrent()) {
      state = state.copyWith(
        clearSelectedCaptionTrack: true,
        captionError: (track: track, message: message),
      );
    }
  }

  void _saveProgress() {
    if (_startupWorkTimer != null) return;
    final video = state.currentVideo;
    if (video == null || state.duration <= Duration.zero || video.isLive) {
      return;
    }
    final position = state.status == PlaybackStatus.completed
        ? state.duration
        : state.position;
    if (position == _lastSaved && position != Duration.zero) return;
    _lastSaved = position;
    _history.updateProgress(video.id, position, state.duration);
  }

  VideoItem? get _related => state.isOffline
      ? null
      : state.watchNextData?.relatedVideos
            .where((v) => v.id.isNotEmpty && v.id != state.currentVideo?.id)
            .firstOrNull;

  Future<void> skipNext() async {
    final next = _queue.nextEntry();
    if (next != null) return _playEntry(next);
    final related = _related;
    if (related != null) return playVideo(related);
  }

  Future<void> skipPrevious() async {
    if (state.position <= const Duration(seconds: 3)) {
      final previous = _queue.previousEntry();
      if (previous != null) return _playEntry(previous);
    }
    return seek(Duration.zero);
  }

  Future<void> jumpToQueueItem(int index) async {
    final entry = _queue.jumpTo(index);
    if (entry != null) return _playEntry(entry);
  }

  Future<void> removeQueueItem(int index) async {
    if (index < 0 || index >= _order.items.length) return;
    final wasCurrent = index == _order.currentIndex;
    _queue.removeAt(index);
    if (!wasCurrent) return;
    final entry = _order.current;
    if (entry == null) return stop();
    return _playEntry(entry);
  }

  void cancelAutoplay() {
    _countdown?.cancel();
    _countdown = null;
    if (_ref.read(autoplayCountdownProvider) != null) {
      _ref.read(autoplayCountdownProvider.notifier).state = null;
    }
  }

  void playUpNext() {
    final next = _ref.read(autoplayCountdownProvider)?.nextVideo;
    if (next != null) unawaited(playVideo(next));
  }

  void handlePlaybackCompleted() {
    if (_sleepAtEnd) {
      setSleepTimer(null);
      cancelAutoplay();
      unawaited(pause());
      return;
    }
    // Media3 owns the loop.
    if (_order.repeatMode == QueueRepeatMode.one) return;
    final next = _queue.nextEntry();
    if (next != null) {
      unawaited(_playEntry(next));
      return;
    }
    _saveProgress();
    final related = _related;
    if (_order.sourceType != QueueSourceType.single ||
        !_ref.read(settingsProvider).autoplayEnabled ||
        related == null) {
      return;
    }
    cancelAutoplay();
    final countdown = _ref.read(autoplayCountdownProvider.notifier);
    countdown.state = UpNextCountdownState(related, 5);
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (timer.tick >= 5) {
        playUpNext();
      } else {
        countdown.state = UpNextCountdownState(related, 5 - timer.tick);
      }
    });
  }

  Future<bool> setAudioOnlyMode(bool enabled) async {
    final generation = _playGeneration;
    try {
      if (!await _playerService.setAudioOnlyMode(enabled) ||
          !mounted || generation != _playGeneration) {
        return false;
      }
      state = state.copyWith(isAudioOnlyMode: enabled);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> pause() async {
    final generation = _playGeneration;
    if (state.currentVideo == null ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error) {
      return;
    }
    _saveProgress();
    final token = _PendingPause(generation);
    _pendingPauses.add(token);
    try {
      await _playerService.pause();
    } finally {
      if (generation == _playGeneration || token.consumed) {
        _pendingPauses.remove(token);
      } else {
        // Real broadcast streams may drain pending paused events across microtasks;
        // keep the token alive through the current microtask queue before cleanup.
        unawaited(
          Future<void>.delayed(Duration.zero, () {
            _pendingPauses.remove(token);
          }),
        );
      }
    }
    if (!mounted || generation != _playGeneration) return;
    if (state.status != PlaybackStatus.idle &&
        state.status != PlaybackStatus.error) {
      // Never overwrite state with _playerService.state; preserve watchNextData & captions.
      state = state.copyWith(status: PlaybackStatus.paused);
    }
  }

  /// Retries playback of the currently selected video using its original
  /// source (offline local path/URI vs online stream).
  Future<void> retryCurrentVideo() async {
    final video = state.currentVideo;
    if (video == null) return;
    final position = state.position;
    final canResume =
        position > Duration.zero &&
        (state.duration <= Duration.zero || position < state.duration);
    final startMs = canResume ? position.inMilliseconds : 0;
    return _playEntry(
      QueueEntry(
        video: video,
        localPath: state.isOffline ? state.localUri ?? '' : null,
        isAudioOnly: state.isOffline &&
            (_order.current?.isAudioOnly ?? state.isAudioOnlyMode),
      ),
      forceRefresh: !state.isOffline,
      startPositionMs: startMs,
    );
  }

  Future<void> resume() async {
    cancelAutoplay();
    final generation = _playGeneration;
    if (state.currentVideo == null ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error) {
      return;
    }
    if (state.status == PlaybackStatus.completed) {
      await seek(Duration.zero);
      if (!mounted || generation != _playGeneration) return;
    }
    _releaseShortsForWatch();
    await _playerService.resume();
    if (!mounted || generation != _playGeneration) return;
    if (state.status == PlaybackStatus.paused ||
        state.status == PlaybackStatus.completed) {
      // Never overwrite state with _playerService.state; preserve watchNextData & captions.
      state = state.copyWith(status: PlaybackStatus.playing);
    }
  }

  Future<void> seek(Duration pos) async {
    cancelAutoplay();
    final generation = _playGeneration;
    final clamped = pos < Duration.zero ? Duration.zero : pos;
    await _playerService.seekTo(clamped);
    if (!mounted || generation != _playGeneration) return;
    state = state.copyWith(position: clamped);
  }

  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.25, 4.0);
    await _playerService.setPlaybackRate(clamped);
    if (!mounted) return;
    state = state.copyWith(playbackRate: clamped);
  }

  Future<void> toggleLoop(bool loop) async {
    _queue.setRepeatMode(loop ? QueueRepeatMode.one : QueueRepeatMode.off);
  }

  bool get _sleepAtEnd => _ref.read(sleepTimerProvider) == sleepAtVideoEnd;

  void sleepAtEndOfVideo() {
    _sleepTimer?.cancel();
    cancelAutoplay();
    if (_order.repeatMode == QueueRepeatMode.one) unawaited(toggleLoop(false));
    _ref.read(sleepTimerProvider.notifier).state = sleepAtVideoEnd;
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _ref.read(sleepTimerProvider.notifier).state = duration == null
        ? null
        : (preset: duration, sleepTimerEndsAt: DateTime.now().add(duration));
    if (duration != null) {
      _sleepTimer = Timer(duration, () {
        setSleepTimer(null);
        cancelAutoplay();
        pause();
      });
    }
  }

  Future<void> setQuality(String quality) async {
    final generation = _playGeneration;
    _staleSelectedQuality = null;
    final accepted = await _playerService.setQuality(quality);
    if (!accepted || !mounted || generation != _playGeneration) return;
    state = state.copyWith(selectedQuality: quality);
  }

  Future<void> setAudioTrack(AudioTrack track) async {
    final generation = _playGeneration;
    _staleSelectedAudioTrack = null;
    final accepted = await _playerService.setAudioTrack(track);
    if (!accepted || !mounted || generation != _playGeneration) return;
    state = state.copyWith(selectedAudioTrack: track);
  }

  Future<void> stop() async {
    cancelAutoplay();
    _saveProgress();
    _cancelStartupWork();
    _prefetchGeneration++;
    _queue.clear();
    final generation = ++_playGeneration;
    _awaitingPlayResult = false;
    _awaitingServiceLoadingAck = false;
    _localErrorActive = false;
    _autoNextPrefetchedForVideoId = null;
    _autoNextPrefetchedGeneration = null;
    _autoNextRejectionRetries = 0;
    _clearStaleTrackRefs();
    setSleepTimer(null);
    _ref.read(playerExpandedProvider.notifier).state = false;
    _ref.read(playerFullscreenProvider.notifier).state = false;
    await _playerService.stop();
    if (!mounted || generation != _playGeneration) return;
    state = KtuberPlayerState(
      status: PlaybackStatus.idle,
      playbackRate: state.playbackRate,
      isLooping: state.isLooping,
      textureId: _playerService.textureId ?? state.textureId,
    );
  }

  @override
  void dispose() {
    _playGeneration++;
    _cancelStartupWork();
    _actions.cancel();
    _countdown?.cancel();
    _stateSub?.cancel();
    _sleepTimer?.cancel();
    if (_screenOn) unawaited(_pipController.setKeepScreenOn(false));
    if (_lastAutoPipEnabled) {
      _lastAutoPipEnabled = false;
      unawaited(
        _pipController
            .setAutoPipEnabled(enabled: false)
            .catchError((_) => false),
      );
    }
    super.dispose();
  }
}

final playerProvider = StateNotifierProvider<PlayerNotifier, KtuberPlayerState>(
  (ref) {
    final playerService = ref.watch(playerServiceProvider);
    final innertubeClient = ref.watch(innertubeClientProvider);
    final pipController = ref.watch(pipControllerProvider);
    return PlayerNotifier(
      playerService: playerService,
      innertubeClient: innertubeClient,
      pipController: pipController,
      ref: ref,
    );
  },
);
