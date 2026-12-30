import 'dart:async';
import 'package:flutter/widgets.dart';
import '../../../core/player/playback_recovery.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/network_recovery.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/shorts_item.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../../core/player/player_state.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/incognito_mode_provider.dart';
import '../../auth/providers/personalization_sync_provider.dart';
import '../../history/providers/history_provider.dart';
import '../../player/providers/player_provider.dart';
import '../../settings/providers/settings_provider.dart';

class ShortsState {
  final List<ShortsItem> items;
  final int currentIndex;
  final String? continuationToken;
  final bool loadingMore, pageFailed, muted;
  final bool isLoading;
  final bool isPlaying;
  final bool buffering;
  final bool autoNext;
  final double playbackSpeed;
  final bool isActive;
  final int? shortsTextureId;
  final String? activeVideoId;
  final bool isFirstFrameRendered;
  final bool isPreDecodedHit;
  final int videoWidth;
  final int videoHeight;
  final String? errorMessage;
  final String? feedErrorMessage;

  const ShortsState({
    this.items = const [],
    this.currentIndex = 0,
    this.continuationToken,
    this.loadingMore = false,
    this.pageFailed = false,
    this.muted = false,
    this.isLoading = false,
    this.isPlaying = false,
    this.buffering = false,
    this.autoNext = false,
    this.playbackSpeed = 1.0,
    this.isActive = false,
    this.shortsTextureId,
    this.activeVideoId,
    this.isFirstFrameRendered = false,
    this.isPreDecodedHit = false,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.errorMessage,
    this.feedErrorMessage,
  });

  int? get textureId => shortsTextureId;
  String? get playbackErrorMessage => errorMessage;

  ShortsState copyWith({
    List<ShortsItem>? items,
    int? currentIndex,
    String? continuationToken,
    bool clearContinuation = false,
    bool? loadingMore,
    bool? pageFailed,
    bool? muted,
    bool? isLoading,
    bool? isPlaying,
    bool? buffering,
    bool? autoNext,
    double? playbackSpeed,
    bool? isActive,
    int? shortsTextureId,
    String? activeVideoId,
    bool clearActiveVideoId = false,
    bool? isFirstFrameRendered,
    bool? isPreDecodedHit,
    int? videoWidth,
    int? videoHeight,
    String? errorMessage,
    bool clearErrorMessage = false,
    String? feedErrorMessage,
    bool clearFeedErrorMessage = false,
  }) {
    return ShortsState(
      items: items ?? this.items,
      currentIndex: currentIndex ?? this.currentIndex,
      continuationToken: clearContinuation
          ? null
          : continuationToken ?? this.continuationToken,
      loadingMore: loadingMore ?? this.loadingMore,
      pageFailed: pageFailed ?? this.pageFailed,
      muted: muted ?? this.muted,
      isLoading: isLoading ?? this.isLoading,
      isPlaying: isPlaying ?? this.isPlaying,
      buffering:
          (isActive ?? this.isActive) &&
          (isPlaying ?? this.isPlaying) &&
          (buffering ?? this.buffering),
      autoNext: autoNext ?? this.autoNext,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      isActive: isActive ?? this.isActive,
      shortsTextureId: shortsTextureId ?? this.shortsTextureId,
      activeVideoId: clearActiveVideoId
          ? null
          : (activeVideoId ?? this.activeVideoId),
      isFirstFrameRendered: isFirstFrameRendered ?? this.isFirstFrameRendered,
      isPreDecodedHit: isPreDecodedHit ?? this.isPreDecodedHit,
      videoWidth: videoWidth ?? this.videoWidth,
      videoHeight: videoHeight ?? this.videoHeight,
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      feedErrorMessage: clearFeedErrorMessage
          ? null
          : (feedErrorMessage ?? this.feedErrorMessage),
    );
  }
}

class ShortsNotifier extends StateNotifier<ShortsState> {
  final InnertubeClient _client;
  final KtuberPlayerService _playerService;
  final bool Function()? preferVietnamese;
  Future<void>? _settingsReady;

  StreamSubscription<KtuberPlayerState>? _shortsSub;
  StreamSubscription<KtuberPlayerState>? _watchSub;
  bool _userPaused = false;
  final Ref? _ref;
  PlaybackRecovery? _networkPlayback;
  int? _failedAttempt;
  bool _intendedPlaybackBeforeFailure = false;
  bool _shortIntent = false;
  Duration? _retryPosition;
  bool _preferVietnamese = true;

  void _cancelNetworkRecovery() {
    _networkPlayback?.cancel();
    _failedAttempt = null;
    _shortIntent = false;
    _intendedPlaybackBeforeFailure = false;
  }

  void _onNetworkRecovery(RecoveryEvent event) {
    if (!event.isForeground) return;
    final occurrence = _networkPlayback;
    final generation = _playGeneration;
    final index = state.currentIndex;
    if (occurrence == null || index < 0 || index >= state.items.length) return;
    final id = state.items[index].videoId;
    occurrence.schedule(
      event,
      eligible: () =>
          mounted &&
          occurrence == _networkPlayback &&
          _intendedPlaybackBeforeFailure &&
          _failedAttempt == generation &&
          generation == _playGeneration &&
          state.isActive &&
          !_userPaused &&
          index == state.currentIndex &&
          index < state.items.length &&
          state.items[index].videoId == id &&
          _ref!.read(isShortsActiveProvider) &&
          readOwner?.call() == PlaybackOwner.shorts &&
          !_playerService.state.intendsToPlay &&
          _playerService.shortsState.currentVideo?.id == id &&
          !_playerService.shortsState.isOffline &&
          _playerService.shortsState.status == PlaybackStatus.error &&
          _playerService
                  .shortsState
                  .lastDiagnostic
                  ?.isAutoRecoverableNetworkFailure ==
              true,
      retry: _attemptAutomaticNetworkRecovery,
    );
  }

  Future<void> _attemptAutomaticNetworkRecovery() async {
    final generation = _playGeneration + 1;
    final id = state.items[state.currentIndex].videoId;
    final target =
        _playerService.pendingShortSeekTarget ??
        _playerService.confirmedShortPosition ??
        _retryPosition;
    _retryPosition = target;
    await _playCurrentShort(forceRefresh: true, automatic: true);
    if (!mounted ||
        generation != _playGeneration ||
        _userPaused ||
        !state.isActive ||
        readOwner?.call() != PlaybackOwner.shorts ||
        !_ref!.read(isShortsActiveProvider) ||
        _playerService.shortsState.status == PlaybackStatus.error) {
      return;
    }
    if (target != null && target > Duration.zero) {
      await _playerService.seekShort(id, target);
    }
  }

  String? _speedHoldVideo;
  int? _completedGeneration;

  int positionFor(String videoId) {
    final playback = _playerService.shortsState;
    return playback.currentVideo?.id == videoId
        ? playback.position.inMilliseconds
        : 0;
  }

  Future<bool> holdSpeed(String videoId, bool held) async {
    if (!held) {
      if (_speedHoldVideo == videoId) _endSpeedHold();
      return false;
    }
    if (!state.isActive || !state.isPlaying || state.activeVideoId != videoId) {
      return false;
    }
    _speedHoldVideo = videoId;
    final accepted = await _playerService.setShortPlaybackRate(videoId, 2);
    if (!accepted && _speedHoldVideo == videoId) _speedHoldVideo = null;
    return accepted && _speedHoldVideo == videoId;
  }

  void _endSpeedHold() {
    final id = _speedHoldVideo;
    _speedHoldVideo = null;
    if (id != null) {
      unawaited(_playerService.setShortPlaybackRate(id, state.playbackSpeed));
    }
  }

  Future<bool> setPlaybackSpeed(double rate) async {
    final clamped = rate.clamp(0.25, 2.0).toDouble();
    state = state.copyWith(playbackSpeed: clamped);
    final videoId = state.activeVideoId;
    if (videoId == null || _speedHoldVideo == videoId) return true;
    return _playerService.setShortPlaybackRate(videoId, clamped);
  }

  void setAutoNext(bool enabled) {
    state = state.copyWith(autoNext: enabled);
    unawaited(_playerService.setShortLooping(!enabled));
  }

  Future<void> _advanceOnCompletion(int generation) async {
    if (state.currentIndex + 1 >= state.items.length) await loadMore();
    if (!mounted ||
        generation != _playGeneration ||
        !state.autoNext ||
        !state.isActive ||
        _userPaused) {
      return;
    }
    if (state.currentIndex + 1 < state.items.length) {
      setIndex(state.currentIndex + 1);
    }
  }

  bool _yieldPendingFeedToWatch = false;
  bool _pendingLinkedShort = false;
  bool _needsLinkedFeed = false;

  bool get isYieldingPendingFeedToWatch =>
      state.isLoading && _yieldPendingFeedToWatch;

  String? _loadedVideoId;
  int _playGeneration = 0;
  ({int index, String videoId, Object request})? _preparedForCurrent;
  int? _activatingGeneration;
  String? _pendingStandbyVideoId;
  int? _pendingStandbyTextureId;
  bool _pausingWatchForShorts = false;
  bool _lastWatchWasActive = false;

  final void Function(VideoItem)? onWatched;
  final PlaybackOwner Function()? readOwner;
  final void Function(PlaybackOwner)? setOwner;
  int? _recordedGeneration;
  bool _retryInFlight = false;
  final bool Function()? isIncognito;
  bool _historyBlocked = false;
  Timer? _historyDwellTimer;
  String? _historyDwellVideoId;

  void revokeHistory() {
    _historyBlocked = true;
    _cancelHistoryDwell();
  }

  void _cancelHistoryDwell() {
    _historyDwellTimer?.cancel();
    _historyDwellTimer = null;
    _historyDwellVideoId = null;
  }

  void _scheduleHistoryDwell(ShortsItem currentItem) {
    if (_historyBlocked) return;
    final generation = _playGeneration;
    final video = currentItem.toVideoItem();
    onWatched?.call(video);
    final callback = onHistoryDwell;
    if (callback == null) return;
    _cancelHistoryDwell();
    _historyDwellVideoId = currentItem.videoId;
    _historyDwellTimer = Timer(const Duration(milliseconds: 1500), () {
      _historyDwellTimer = null;
      final id = _historyDwellVideoId;
      _historyDwellVideoId = null;
      if (generation == _playGeneration &&
          id == currentItem.videoId &&
          shouldReportHistoryDwell(currentItem.videoId)) {
        callback(currentItem.videoId);
      }
    });
  }

  final void Function(String videoId)? onHistoryDwell;

  bool get _isActivatingShort =>
      _activatingGeneration != null && _activatingGeneration == _playGeneration;

  static int? _validTextureId(int? raw) =>
      (raw != null && raw >= 0) ? raw : null;

  void _clearPreparedTracking({bool clearService = true}) {
    _preparedForCurrent = null;
    _pendingStandbyVideoId = null;
    _pendingStandbyTextureId = null;
    if (clearService) {
      _playerService.clearPreparedShortState();
    }
  }

  bool _canResumeCurrentShort(ShortsItem current) {
    if (_loadedVideoId != current.videoId) return false;
    final svc = _playerService.shortsState;
    if (svc.status == PlaybackStatus.idle ||
        svc.status == PlaybackStatus.error) {
      return false;
    }
    if (svc.currentVideo != null && svc.currentVideo!.id != current.videoId) {
      return false;
    }
    return true;
  }

  final RecoverySlot? recovery;
  ShortsNotifier({
    Ref? ref,
    this.recovery,
    this.onWatched,
    this.onHistoryDwell,
    this.isIncognito,
    this.preferVietnamese,
    this.readOwner,
    this.setOwner,
    Future<void>? settingsReady,
    required InnertubeClient client,
    required KtuberPlayerService playerService,
  }) : _ref = ref,
       _settingsReady = settingsReady,
       _client = client,
       _playerService = playerService,
       super(ShortsState(shortsTextureId: playerService.shortsTextureId)) {
    ref?.listen(networkRecoveryProvider, (_, event) {
      if (event != null) _onNetworkRecovery(event);
    });
    ref?.listen(playbackOwnerProvider, (_, owner) {
      if (owner != PlaybackOwner.shorts) _cancelNetworkRecovery();
    });
    ref?.listen(appLifecycleStateProvider, (_, lifecycle) {
      if (lifecycle != AppLifecycleState.resumed) _cancelNetworkRecovery();
    });
    _lastWatchWasActive =
        _playerService.state.isPlaying || _playerService.state.isLoading;
    _shortsSub = _playerService.shortsStateStream.listen(_syncFromService);
    _watchSub = _playerService.stateStream.listen(_handleWatchStateChanged);
  }

  bool get _isWatchActive {
    final watchState = _playerService.state;
    return watchState.currentVideo != null &&
        watchState.status != PlaybackStatus.idle &&
        watchState.status != PlaybackStatus.error;
  }

  void _handleWatchStateChanged(KtuberPlayerState watchState) {
    if (!mounted) return;
    final watchActive = watchState.isPlaying || watchState.isLoading;
    final wasWatchActive = _lastWatchWasActive;
    _lastWatchWasActive = watchActive;
    if (!watchActive) {
      _pausingWatchForShorts = false;
      return;
    }
    if (_pausingWatchForShorts) return;
    final owner = readOwner?.call();
    if (wasWatchActive && owner == PlaybackOwner.shorts) return;
    final hasLoadedShort =
        _loadedVideoId != null ||
        state.isPlaying ||
        _playerService.shortsState.status != PlaybackStatus.idle ||
        _playerService.preparedShortVideoId != null;
    if (hasLoadedShort) {
      _cancelNetworkRecovery();
      _playGeneration++;
      _loadedVideoId = null;
      _cancelHistoryDwell();
      _clearPreparedTracking();
      state = state.copyWith(
        isPlaying: false,
        isFirstFrameRendered: false,
        isPreDecodedHit: false,
        clearActiveVideoId: true,
      );
      unawaited(_playerService.stopShorts().catchError((_) {}));
    }
  }

  void _syncFromService(KtuberPlayerState serviceState) {
    if (!mounted) return;
    final currentItem =
        (state.currentIndex >= 0 && state.currentIndex < state.items.length)
        ? state.items[state.currentIndex]
        : null;
    final incomingId = serviceState.currentVideo?.id;
    final resolvedTextureId =
        _validTextureId(serviceState.textureId) ??
        _validTextureId(_playerService.shortsTextureId) ??
        _validTextureId(state.shortsTextureId);

    if ((!state.isActive || _userPaused) &&
        serviceState.status == PlaybackStatus.playing) {
      if (!state.isActive && _isWatchActive) {
        _loadedVideoId = null;
        unawaited(_playerService.stopShorts().catchError((_) {}));
      } else {
        unawaited(_playerService.pauseShorts().catchError((_) {}));
      }
    }

    if (serviceState.status == PlaybackStatus.idle && incomingId == null) {
      _loadedVideoId = null;
      _clearPreparedTracking();
      if (resolvedTextureId == state.shortsTextureId &&
          state.activeVideoId == null &&
          !state.isFirstFrameRendered &&
          !state.isPreDecodedHit &&
          !state.buffering &&
          !state.isPlaying) {
        return;
      }
      state = state.copyWith(
        shortsTextureId: resolvedTextureId,
        clearActiveVideoId: true,
        isFirstFrameRendered: false,
        isPreDecodedHit: false,
        isPlaying: false,
      );
      return;
    }

    if (incomingId != null &&
        currentItem != null &&
        incomingId != currentItem.videoId) {
      return;
    }

    final matchesCurrent =
        currentItem != null && incomingId == currentItem.videoId;
    if (matchesCurrent &&
        state.isActive &&
        !_userPaused &&
        serviceState.isPlaying &&
        _recordedGeneration != _playGeneration) {
      _recordedGeneration = _playGeneration;
      _scheduleHistoryDwell(currentItem);
    }
    if (matchesCurrent &&
        state.autoNext &&
        state.isActive &&
        !_userPaused &&
        serviceState.status == PlaybackStatus.completed &&
        _completedGeneration != _playGeneration) {
      _completedGeneration = _playGeneration;
      final generation = _playGeneration;
      unawaited(
        Future<void>.microtask(() async {
          if (!mounted || generation != _playGeneration) return;
          await _advanceOnCompletion(generation);
        }),
      );
    }
    final isCurrentError =
        matchesCurrent && serviceState.status == PlaybackStatus.error;

    if (matchesCurrent && !isCurrentError) {
      _shortIntent =
          serviceState.intendsToPlay && state.isActive && !_userPaused;
      if (serviceState.isPlaying && _networkPlayback != null) {
        _networkPlayback!.progress(_playerService.confirmedShortPosition);
      }
    }
    if (isCurrentError) {
      if (_failedAttempt != _playGeneration) {
        _failedAttempt = _playGeneration;
        _intendedPlaybackBeforeFailure =
            _shortIntent &&
            serviceState.lastDiagnostic?.intendedPlayback != false &&
            serviceState.lastDiagnostic?.isAutoRecoverableNetworkFailure ==
                true;
        final latest = _ref?.read(networkRecoveryProvider);
        if (_intendedPlaybackBeforeFailure &&
            latest != null &&
            _networkPlayback?.canCatchUp(latest) == true) {
          _onNetworkRecovery(latest);
        }
      }
      _loadedVideoId = null;
      _clearPreparedTracking();
    }

    final bool nextIsPlaying;
    if (!state.isActive || _userPaused || isCurrentError) {
      nextIsPlaying = false;
    } else if (serviceState.status == PlaybackStatus.playing) {
      nextIsPlaying = true;
    } else if (serviceState.status == PlaybackStatus.loading) {
      nextIsPlaying = true;
    } else {
      nextIsPlaying = false;
    }

    final String? nextErrorMessage;
    if (isCurrentError) {
      final rawMsg = serviceState.errorMessage?.trim();
      nextErrorMessage = (rawMsg != null && rawMsg.isNotEmpty)
          ? rawMsg
          : 'Không thể phát video Shorts';
    } else if (matchesCurrent &&
        (serviceState.status == PlaybackStatus.loading ||
            serviceState.status == PlaybackStatus.playing)) {
      nextErrorMessage = null;
    } else {
      nextErrorMessage = state.errorMessage;
    }

    final buffering =
        matchesCurrent &&
        state.isActive &&
        !_userPaused &&
        serviceState.isLoading;
    final nextActiveVideoId = isCurrentError
        ? null
        : (matchesCurrent ? incomingId : state.activeVideoId);
    final nextFirstFrame = isCurrentError
        ? false
        : (matchesCurrent
              ? serviceState.isFirstFrameRendered
              : state.isFirstFrameRendered);
    final nextVideoWidth = serviceState.videoWidth > 0
        ? serviceState.videoWidth
        : state.videoWidth;
    final nextVideoHeight = serviceState.videoHeight > 0
        ? serviceState.videoHeight
        : state.videoHeight;

    final isStandbySwapFirstFrame =
        matchesCurrent &&
        serviceState.isFirstFrameRendered &&
        !state.isFirstFrameRendered &&
        _pendingStandbyVideoId == incomingId &&
        _pendingStandbyTextureId != null &&
        resolvedTextureId == _pendingStandbyTextureId;

    final nextPreDecodedHit = isCurrentError
        ? false
        : (state.isPreDecodedHit || isStandbySwapFirstFrame);

    if (resolvedTextureId == state.shortsTextureId &&
        nextActiveVideoId == state.activeVideoId &&
        nextFirstFrame == state.isFirstFrameRendered &&
        nextPreDecodedHit == state.isPreDecodedHit &&
        nextIsPlaying == state.isPlaying &&
        buffering == state.buffering &&
        nextVideoWidth == state.videoWidth &&
        nextVideoHeight == state.videoHeight &&
        nextErrorMessage == state.errorMessage) {
      return;
    }

    state = state.copyWith(
      shortsTextureId: resolvedTextureId,
      activeVideoId: nextActiveVideoId,
      clearActiveVideoId: nextActiveVideoId == null,
      isFirstFrameRendered: nextFirstFrame,
      isPreDecodedHit: nextPreDecodedHit,
      isPlaying: nextIsPlaying,
      buffering: buffering,
      videoWidth: nextVideoWidth,
      videoHeight: nextVideoHeight,
      errorMessage: nextErrorMessage,
      clearErrorMessage: nextErrorMessage == null,
    );

    if (state.isFirstFrameRendered &&
        state.isActive &&
        !_userPaused &&
        !_isActivatingShort) {
      _maybePrepareAndPreloadUpcoming();
    }
  }

  Future<void> activateAndLoad({required bool isActive}) async {
    if (isActive &&
        (!_isWatchActive ||
            _playerService.state.status == PlaybackStatus.completed)) {
      setOwner?.call(PlaybackOwner.shorts);
    }
    state = state.copyWith(isActive: isActive);
    await loadFeed();
  }

  Future<int?> _initializeTexture() async {
    try {
      return _validTextureId(await _playerService.initializeShortsSlot());
    } catch (_) {
      return null;
    }
  }

  void openLinkedShort(String id, {VideoItem? video}) {
    setOwner?.call(PlaybackOwner.shorts);
    _pendingLinkedShort = !state.isActive;
    _yieldPendingFeedToWatch = false;
    if (state.isLoading) _feedGeneration++;
    final items = [...state.items];
    var index = items.indexWhere((item) => item.videoId == id);
    if (index < 0) {
      index = state.currentIndex;
      items.insert(
        index,
        ShortsItem(videoId: id, title: video?.title ?? 'Shorts'),
      );
    }
    if (video != null) {
      items[index] = items[index].copyWith(
        title: video.title,
        thumbnailUrl: video.thumbnailUrl.isEmpty ? null : video.thumbnailUrl,
        channelTitle: video.author.isEmpty ? null : video.author,
        channelId: video.channelId,
        channelAvatarUrl: video.channelAvatarUrl,
        duration: video.duration,
        viewCount: video.viewCount,
      );
    }
    _needsLinkedFeed =
        state.continuationToken == null && index == items.length - 1;
    state = state.copyWith(
      items: items,
      isLoading: false,
      clearErrorMessage: true,
    );
    setIndex(index);
  }

  int _feedGeneration = 0;
  final _enriched = <String>{};

  void resetCountry() {
    final wasLoading = state.isLoading || state.loadingMore;
    _feedGeneration++;
    _enriched.clear();
    _needsLinkedFeed = state.items.isNotEmpty;
    state = state.copyWith(
      clearContinuation: true,
      isLoading: false,
      loadingMore: false,
      pageFailed: false,
      clearFeedErrorMessage: true,
    );
    if (state.items.isEmpty) {
      if (wasLoading || state.isActive) unawaited(loadFeed());
    } else if (wasLoading || state.items.length - state.currentIndex <= 3) {
      unawaited(loadMore());
    }
  }

  Future<void> _enrichShortMetadata(ShortsItem item) async {
    if (!_enriched.add(item.videoId)) return;
    if ([
      item.channelId,
      item.channelAvatarUrl,
      item.channelTitle,
      item.likeCountText,
      item.commentCountText,
      item.soundTitle,
    ].every((s) => s?.isNotEmpty == true)) {
      return;
    }
    final generation = _feedGeneration;
    try {
      final enriched = await _client.enrichShort(item);
      if (!mounted || generation != _feedGeneration) return;
      final index = state.items.indexWhere((i) => i.videoId == item.videoId);
      if (index >= 0) {
        state = state.copyWith(items: [...state.items]..[index] = enriched);
      }
    } catch (_) {
      if (generation == _feedGeneration) _enriched.remove(item.videoId);
    }
  }

  Future<PagedResult<ShortsItem>> _fetchShortsPage(
    int generation, {
    String? continuation,
  }) async {
    final loadingFeed = state.isLoading;
    var token = continuation;
    final requested = <String?>{token};
    var requestsRemaining = 5;
    while (true) {
      final page = await _client.fetchShortsFeed(continuation: token);
      if (!mounted ||
          generation != _feedGeneration ||
          (loadingFeed && !state.isLoading)) {
        return page;
      }
      token = page.continuationToken;
      if (token == null) return page;
      if (!requested.add(token)) return PagedResult(items: page.items);
      if (--requestsRemaining == 0) return page;
      final existing = loadingFeed
          ? const <String>{}
          : state.items.map((item) => item.videoId).toSet();
      if (page.items.any((item) => !existing.contains(item.videoId))) {
        return page;
      }
    }
  }

  Future<void> loadMore() async {
    final token = state.continuationToken;
    if ((token == null && !_needsLinkedFeed) ||
        state.loadingMore ||
        state.isLoading) {
      return;
    }
    final generation = _feedGeneration;
    final attempt = recovery?.begin();
    state = state.copyWith(loadingMore: true, pageFailed: false);
    try {
      final page = await _fetchShortsPage(generation, continuation: token);
      if (!mounted || generation != _feedGeneration) return;
      _needsLinkedFeed = false;
      final merged = PagedResult(
        items: state.items,
        continuationToken: token,
      ).append(page, (item) => item.videoId);
      state = state.copyWith(
        items: merged.items,
        loadingMore: false,
        continuationToken: merged.continuationToken,
        clearContinuation: merged.continuationToken == null,
      );
      _maybePrepareAndPreloadUpcoming();
      if (_completedGeneration == _playGeneration &&
          state.autoNext &&
          state.isActive &&
          !_userPaused &&
          _playerService.shortsState.status == PlaybackStatus.completed &&
          state.currentIndex + 1 < state.items.length) {
        setIndex(state.currentIndex + 1);
      }
    } catch (e) {
      if (mounted && generation == _feedGeneration) {
        attempt?.failed(
          e,
          loadMore,
          when: () =>
              mounted &&
              state.isActive &&
              generation == _feedGeneration &&
              state.continuationToken == token,
        );
        state = state.copyWith(loadingMore: false, pageFailed: true);
      }
    }
  }

  Future<void> toggleMute() async {
    final muted = !state.muted;
    await _playerService.muteShorts(muted);
    if (mounted) state = state.copyWith(muted: muted);
  }

  Future<void> seek(String videoId, Duration time) async {
    if (state.currentIndex < 0 || state.currentIndex >= state.items.length) {
      return;
    }
    if (state.isActive &&
        state.activeVideoId == videoId &&
        state.items[state.currentIndex].videoId == videoId) {
      await _playerService.seekShort(videoId, time);
    }
  }

  Future<void> loadFeed() async {
    if (state.isLoading) return;
    final continuation = state.items.isEmpty ? state.continuationToken : null;
    _yieldPendingFeedToWatch = false;
    _needsLinkedFeed = false;
    final generation = ++_feedGeneration;
    final attempt = recovery?.begin();
    _enriched.clear();
    state = state.copyWith(
      isLoading: true,
      loadingMore: false,
      pageFailed: false,
      clearFeedErrorMessage: true,
      clearErrorMessage: state.items.isEmpty,
    );
    try {
      final existing =
          _validTextureId(state.shortsTextureId) ??
          _validTextureId(_playerService.shortsTextureId);
      final pendingTexture = existing == null ? _initializeTexture() : null;
      final page = await _fetchShortsPage(
        generation,
        continuation: continuation,
      );
      final ids = <String>{};
      final shorts = page.items.where((item) => ids.add(item.videoId)).toList();
      final texId = existing ?? await pendingTexture;
      if (!mounted || generation != _feedGeneration || !state.isLoading) return;
      if (shorts.isEmpty && state.items.isNotEmpty) {
        state = state.copyWith(isLoading: false);
        return;
      }

      _clearPreparedTracking();
      state = state.copyWith(
        items: shorts,
        continuationToken: page.continuationToken,
        clearContinuation: page.continuationToken == null,
        currentIndex: 0,
        isLoading: false,
        shortsTextureId: texId ?? state.shortsTextureId,
        isFirstFrameRendered: false,
        isPreDecodedHit: false,
        videoWidth: 0,
        videoHeight: 0,
        clearActiveVideoId: true,
      );

      if (shorts.length <= 3 && shorts.isNotEmpty) unawaited(loadMore());

      if (_yieldPendingFeedToWatch &&
          (_playerService.state.isPlaying || _playerService.state.isLoading)) {
        return;
      }
      if (shorts.isNotEmpty && state.isActive && !_userPaused) {
        await _playCurrentShort();
      }
    } catch (e) {
      if (!mounted || generation != _feedGeneration || !state.isLoading) return;
      if (state.items.isEmpty) {
        attempt?.failed(
          e,
          loadFeed,
          when: () =>
              mounted &&
              state.isActive &&
              state.items.isEmpty &&
              generation == _feedGeneration,
        );
      }
      state = state.copyWith(isLoading: false, feedErrorMessage: e.toString());
    }
  }

  void _pauseWatchIfActive() {
    final watchState = _playerService.state;
    if (watchState.isPlaying || watchState.isLoading) {
      _pausingWatchForShorts = true;
      unawaited(
        _playerService.pause().then<void>(
          (_) {
            _pausingWatchForShorts = false;
          },
          onError: (_) {
            _pausingWatchForShorts = false;
          },
        ),
      );
    }
  }

  Future<void> setActive(bool active, {bool fromWatchCollapse = false}) async {
    if (!active) {
      _cancelNetworkRecovery();
      _endSpeedHold();
    }
    if (state.isActive == active) return;

    if (!active) {
      _playGeneration++;
      _activatingGeneration = null;
      _cancelHistoryDwell();
      _clearPreparedTracking();
      if (_isWatchActive || readOwner?.call() == PlaybackOwner.watch) {
        _loadedVideoId = null;
        state = state.copyWith(
          isActive: false,
          isPlaying: false,
          isFirstFrameRendered: false,
          isPreDecodedHit: false,
          clearActiveVideoId: true,
        );
        try {
          await _playerService.stopShorts();
        } catch (_) {}
      } else {
        state = state.copyWith(
          isActive: false,
          isPlaying: false,
          isPreDecodedHit: false,
        );
        try {
          await _playerService.pauseShorts();
        } catch (_) {}
      }
      return;
    }

    _yieldPendingFeedToWatch = false;
    state = state.copyWith(isActive: true);

    final passiveReturn = fromWatchCollapse && !_pendingLinkedShort;
    _pendingLinkedShort = false;
    final watchPlayingOrLoading =
        _playerService.state.isPlaying || _playerService.state.isLoading;
    if (passiveReturn &&
        (watchPlayingOrLoading || readOwner?.call() == PlaybackOwner.watch)) {
      _yieldPendingFeedToWatch = state.isLoading;
      state = state.copyWith(isPlaying: false);
      return;
    }

    setOwner?.call(PlaybackOwner.shorts);

    if (state.items.isEmpty) {
      if (!state.isLoading) {
        await loadFeed();
      }
      return;
    }

    if (_userPaused) return;

    _pauseWatchIfActive();

    final current = state.items[state.currentIndex];
    if (_canResumeCurrentShort(current)) {
      final generation = _playGeneration;
      state = state.copyWith(isPlaying: true);
      var resumed = false;
      try {
        resumed = await _playerService.resumeShorts();
      } catch (_) {
        resumed = false;
      }
      if (!mounted ||
          generation != _playGeneration ||
          !state.isActive ||
          _userPaused) {
        return;
      }
      if (!resumed) {
        _loadedVideoId = null;
        await _playCurrentShort();
        return;
      }
      _loadMoreNearEnd();
      _maybePrepareAndPreloadUpcoming();
    } else {
      await _playCurrentShort();
    }
  }

  void setIndex(int index) {
    if (index < 0 || index >= state.items.length) return;
    final targetItem = state.items[index];
    if (index == state.currentIndex &&
        _loadedVideoId == targetItem.videoId &&
        state.isPlaying) {
      if (!_isActivatingShort) _loadMoreNearEnd();
      return;
    }
    _cancelNetworkRecovery();
    _endSpeedHold();
    _userPaused = false;
    _cancelHistoryDwell();
    final matchesStandby =
        _playerService.preparedShortVideoId == targetItem.videoId;
    final validStandbyTexId = matchesStandby
        ? _validTextureId(_playerService.preparedShortTextureId)
        : null;
    final optimisticPreDecodedHit =
        state.isActive &&
        matchesStandby &&
        _playerService.isPreparedShortReady &&
        validStandbyTexId != null;
    final optimisticWidth = optimisticPreDecodedHit
        ? _playerService.preparedShortWidth
        : 0;
    final optimisticHeight = optimisticPreDecodedHit
        ? _playerService.preparedShortHeight
        : 0;

    _clearPreparedTracking(clearService: !state.isActive);
    if (state.isActive && matchesStandby) {
      _pendingStandbyVideoId = targetItem.videoId;
      _pendingStandbyTextureId = validStandbyTexId;
    }

    state = state.copyWith(
      currentIndex: index,
      isPlaying: state.isActive,
      shortsTextureId: optimisticPreDecodedHit
          ? validStandbyTexId
          : state.shortsTextureId,
      activeVideoId: optimisticPreDecodedHit ? targetItem.videoId : null,
      clearActiveVideoId: !optimisticPreDecodedHit,
      isFirstFrameRendered: optimisticPreDecodedHit,
      isPreDecodedHit: optimisticPreDecodedHit,
      videoWidth: optimisticWidth,
      videoHeight: optimisticHeight,
      clearErrorMessage: true,
    );
    if (state.isActive) {
      setOwner?.call(PlaybackOwner.shorts);
      unawaited(_playCurrentShort(optimisticHit: optimisticPreDecodedHit));
    }
  }

  void _loadMoreNearEnd() {
    if (state.items.length - state.currentIndex <= 3) unawaited(loadMore());
  }

  Future<void> _playCurrentShort({
    bool optimisticHit = false,
    bool forceRefresh = false,
    bool automatic = false,
  }) async {
    final generation = ++_playGeneration;
    _cancelHistoryDwell();
    _intendedPlaybackBeforeFailure = false;
    _failedAttempt = null;
    if (!automatic) {
      final ref = _ref;
      if (ref != null) _networkPlayback = PlaybackRecovery(ref);
      _historyBlocked = isIncognito?.call() ?? false;
      _retryPosition = null;
    } else if (_recordedGeneration == generation - 1) {
      _recordedGeneration = generation;
    }
    if (!state.isActive ||
        _userPaused ||
        state.items.isEmpty ||
        state.currentIndex < 0 ||
        state.currentIndex >= state.items.length) {
      return;
    }

    final texId =
        _validTextureId(state.shortsTextureId) ??
        _validTextureId(_playerService.shortsTextureId) ??
        await _initializeTexture();
    if (_settingsReady != null) {
      await _settingsReady;
      _settingsReady = null;
    }
    if (!mounted ||
        generation != _playGeneration ||
        !state.isActive ||
        _userPaused ||
        readOwner?.call() == PlaybackOwner.watch) {
      return;
    }

    if (!automatic) {
      setOwner?.call(PlaybackOwner.shorts);
      _pauseWatchIfActive();
      _preferVietnamese = preferVietnamese?.call() ?? true;
    } else if (readOwner?.call() != PlaybackOwner.shorts ||
        !_ref!.read(isShortsActiveProvider)) {
      return;
    }
    _shortIntent = true;
    final item = state.items[state.currentIndex];
    _loadedVideoId = item.videoId;
    _activatingGeneration = generation;
    state = state.copyWith(
      isPlaying: true,
      shortsTextureId: texId ?? state.shortsTextureId,
      clearErrorMessage: true,
    );

    try {
      _networkPlayback?.markDispatched();
      final result = await _playerService.activatePreparedShort(
        videoId: item.videoId,
        title: item.title,
        author: item.channelTitle,
        thumbnailUrl: item.thumbnailUrl,
        preferVietnameseAudio: _preferVietnamese,
        loop: !state.autoNext,
        forceRefresh: forceRefresh,
      );
      if (mounted &&
          generation == _playGeneration &&
          result != null &&
          _playerService.shortsState.isLooping == state.autoNext) {
        unawaited(_playerService.setShortLooping(!state.autoNext));
      }
      if (mounted &&
          generation == _playGeneration &&
          result != null &&
          _speedHoldVideo != item.videoId) {
        unawaited(
          _playerService.setShortPlaybackRate(
            item.videoId,
            state.playbackSpeed,
          ),
        );
      }
      if (_activatingGeneration == generation) {
        _activatingGeneration = null;
      }
      if (generation == _playGeneration) {
        _pendingStandbyVideoId = null;
        _pendingStandbyTextureId = null;
      }
      if (!mounted) return;
      if (!state.isActive ||
          _userPaused ||
          readOwner?.call() == PlaybackOwner.watch) {
        _clearPreparedTracking();
        if (result == null && _loadedVideoId == item.videoId) {
          _loadedVideoId = null;
        }
        if ((!state.isActive && _isWatchActive) ||
            readOwner?.call() == PlaybackOwner.watch) {
          _loadedVideoId = null;
          unawaited(_playerService.stopShorts().catchError((_) {}));
        } else {
          unawaited(_playerService.pauseShorts().catchError((_) {}));
        }
        return;
      }
      if (generation != _playGeneration) return;
      if (result == null) {
        if (_loadedVideoId == item.videoId) {
          _loadedVideoId = null;
        }
        if (optimisticHit) {
          state = state.copyWith(
            shortsTextureId:
                _validTextureId(_playerService.shortsTextureId) ??
                state.shortsTextureId,
            isFirstFrameRendered: false,
            isPreDecodedHit: false,
            videoWidth: 0,
            videoHeight: 0,
            clearActiveVideoId: true,
          );
        }
        return;
      }

      _loadMoreNearEnd();
      if (result.preDecodedHit || result.standbyBufferingHit) {
        final swappedTextureId =
            _validTextureId(result.textureId) ??
            _validTextureId(_playerService.shortsTextureId) ??
            state.shortsTextureId;
        final frameReady = _playerService.shortsState.isFirstFrameRendered;
        if (frameReady) {
          final nextWidth = result.width > 0 ? result.width : state.videoWidth;
          final nextHeight = result.height > 0
              ? result.height
              : state.videoHeight;
          if (state.shortsTextureId != swappedTextureId ||
              state.activeVideoId != item.videoId ||
              !state.isFirstFrameRendered ||
              state.isPreDecodedHit != result.preDecodedHit ||
              !state.isPlaying ||
              state.videoWidth != nextWidth ||
              state.videoHeight != nextHeight ||
              state.errorMessage != null) {
            state = state.copyWith(
              shortsTextureId: swappedTextureId,
              activeVideoId: item.videoId,
              isFirstFrameRendered: true,
              isPreDecodedHit: result.preDecodedHit,
              isPlaying: true,
              videoWidth: nextWidth,
              videoHeight: nextHeight,
              clearErrorMessage: true,
            );
          }
          _maybePrepareAndPreloadUpcoming();
        } else {
          state = state.copyWith(
            shortsTextureId: swappedTextureId,
            isFirstFrameRendered: false,
            isPreDecodedHit: false,
            isPlaying: true,
            videoWidth: 0,
            videoHeight: 0,
            clearActiveVideoId: true,
            clearErrorMessage: true,
          );
        }
      } else {
        if (optimisticHit && !_playerService.shortsState.isFirstFrameRendered) {
          state = state.copyWith(
            shortsTextureId:
                _validTextureId(result.textureId) ??
                _validTextureId(_playerService.shortsTextureId) ??
                state.shortsTextureId,
            isFirstFrameRendered: false,
            isPreDecodedHit: false,
            videoWidth: 0,
            videoHeight: 0,
            clearActiveVideoId: true,
          );
        }
        _syncFromService(_playerService.shortsState);
        if (state.isFirstFrameRendered && state.isActive && !_userPaused) {
          _maybePrepareAndPreloadUpcoming();
        }
      }
    } catch (e) {
      if (_activatingGeneration == generation) {
        _activatingGeneration = null;
      }
      if (generation == _playGeneration) {
        _pendingStandbyVideoId = null;
        _pendingStandbyTextureId = null;
      }
      if (_loadedVideoId == item.videoId) {
        _loadedVideoId = null;
      }
      if (!mounted || generation != _playGeneration) return;
      _clearPreparedTracking();
      state = state.copyWith(
        shortsTextureId:
            _validTextureId(_playerService.shortsTextureId) ??
            state.shortsTextureId,
        isPlaying: false,
        isFirstFrameRendered: false,
        isPreDecodedHit: false,
        videoWidth: 0,
        videoHeight: 0,
        clearActiveVideoId: true,
        errorMessage: e.toString(),
      );
    } finally {
      if (_activatingGeneration == generation) {
        _activatingGeneration = null;
      }
    }
  }

  Future<void> retryCurrentShort() async {
    if (_retryInFlight) return;
    if (state.items.isEmpty) {
      return loadFeed();
    }
    if (!state.isActive || state.errorMessage == null) return;
    _retryInFlight = true;
    _userPaused = false;
    _loadedVideoId = null;
    _clearPreparedTracking();
    state = state.copyWith(
      isFirstFrameRendered: false,
      isPreDecodedHit: false,
      clearActiveVideoId: true,
      clearErrorMessage: true,
    );
    try {
      await _playCurrentShort(forceRefresh: true);
    } finally {
      _retryInFlight = false;
    }
  }

  void _maybePrepareAndPreloadUpcoming() {
    if (!mounted || !state.isActive || _userPaused || _isActivatingShort) {
      return;
    }
    if (!state.isFirstFrameRendered) return;
    final idx = state.currentIndex;
    if (idx < 0 || idx >= state.items.length) return;
    final currentItem = state.items[idx];
    if (state.activeVideoId != currentItem.videoId) return;
    unawaited(_enrichShortMetadata(currentItem));
    if (idx + 1 >= state.items.length) return;
    if (_preparedForCurrent?.index == idx &&
        _preparedForCurrent?.videoId == currentItem.videoId) {
      return;
    }
    final nextItem = state.items[idx + 1];
    if (nextItem.videoId.trim().isEmpty ||
        nextItem.videoId == currentItem.videoId) {
      return;
    }

    final request = Object();
    _preparedForCurrent = (
      index: idx,
      videoId: currentItem.videoId,
      request: request,
    );
    unawaited(_prepareStandby(nextItem, request));
    _preloadUpcoming(idx);
  }

  Future<void> _prepareStandby(ShortsItem item, Object request) async {
    try {
      final result = await _playerService.prepareNextShort(
        videoId: item.videoId,
        title: item.title,
        author: item.channelTitle,
        thumbnailUrl: item.thumbnailUrl,
        preferVietnameseAudio: preferVietnamese?.call() ?? true,
      );
      if (result?.videoId == item.videoId) return;
    } catch (_) {}
    if (_preparedForCurrent?.request == request) _preparedForCurrent = null;
  }

  void _preloadUpcoming(int index) {
    final upcomingIds = <String>[];
    for (var offset = 1; offset <= 2; offset++) {
      final nextIdx = index + offset;
      if (nextIdx < state.items.length) {
        final id = state.items[nextIdx].videoId;
        if (id.isNotEmpty) {
          upcomingIds.add(id);
        }
      }
    }
    if (upcomingIds.isNotEmpty) {
      unawaited(
        _playerService
            .preloadShorts(
              upcomingIds,
              preferVietnameseAudio: preferVietnamese?.call() ?? true,
            )
            .catchError((_) {}),
      );
    }
  }

  void togglePlay() {
    _cancelNetworkRecovery();
    if (state.isPlaying) {
      _userPaused = true;
      _playGeneration++;
      _activatingGeneration = null;
      _cancelHistoryDwell();
      _clearPreparedTracking();
      state = state.copyWith(isPlaying: false);
      unawaited(_playerService.pauseShorts().catchError((_) {}));
    } else {
      _userPaused = false;
      setOwner?.call(PlaybackOwner.shorts);
      state = state.copyWith(
        isPlaying: true,
        isActive: true,
        clearErrorMessage: true,
      );
      _pauseWatchIfActive();
      final current =
          (state.currentIndex >= 0 && state.currentIndex < state.items.length)
          ? state.items[state.currentIndex]
          : null;
      if (current != null && _canResumeCurrentShort(current)) {
        final generation = _playGeneration;
        unawaited(_resumeOrReloadShort(generation));
      } else {
        unawaited(_playCurrentShort());
      }
    }
  }

  Future<void> _resumeOrReloadShort(int generation) async {
    var resumed = false;
    try {
      resumed = await _playerService.resumeShorts();
    } catch (_) {
      resumed = false;
    }
    if (!mounted ||
        generation != _playGeneration ||
        !state.isActive ||
        _userPaused) {
      return;
    }
    if (!resumed) {
      _loadedVideoId = null;
      await _playCurrentShort();
      return;
    }
    if (state.isFirstFrameRendered) {
      _maybePrepareAndPreloadUpcoming();
    }
  }

  bool shouldReportHistoryDwell(String videoId) =>
      mounted &&
      !_historyBlocked &&
      state.isActive &&
      state.isPlaying &&
      state.activeVideoId == videoId;

  void reloadIfLoaded() {
    _cancelHistoryDwell();
    if (state.items.isNotEmpty ||
        (state.isActive && state.feedErrorMessage != null)) {
      unawaited(loadFeed());
    }
  }

  @override
  void dispose() {
    _endSpeedHold();
    _playGeneration++;
    _cancelHistoryDwell();
    _clearPreparedTracking();
    _shortsSub?.cancel();
    _watchSub?.cancel();
    if (_isWatchActive) {
      unawaited(_playerService.stopShorts().catchError((_) {}));
    } else {
      unawaited(_playerService.pauseShorts().catchError((_) {}));
    }
    super.dispose();
  }
}

final shortsProvider = StateNotifierProvider<ShortsNotifier, ShortsState>((
  ref,
) {
  final client = ref.watch(innertubeClientProvider);
  final playerService = ref.watch(playerServiceProvider);
  final notifier = ShortsNotifier(
    ref: ref,
    recovery: RecoverySlot(ref),
    client: client,
    playerService: playerService,
    settingsReady: ref.read(settingsProvider.notifier).ready,
    preferVietnamese: () => ref.read(settingsProvider).prioritizeVietnameseDub,
    readOwner: () => ref.read(playbackOwnerProvider),
    setOwner: (owner) => ref.read(playbackOwnerProvider.notifier).state = owner,
    isIncognito: () => ref.read(incognitoModeProvider),
    onWatched: (video) {
      ref.read(historyProvider.notifier).recordHistory(video);
    },
    onHistoryDwell: (videoId) {
      ref.read(playbackHistoryReporterProvider).onPlaybackStarted(videoId);
    },
  );
  final screen = ref.watch(playbackScreenProvider);
  notifier.addListener(
    (s) => screen.request(PlaybackOwner.shorts, s.isActive && s.isPlaying),
  );
  ref.onDispose(() => screen.request(PlaybackOwner.shorts, false));
  ref.listen(requestCountryProvider, (_, _) => notifier.resetCountry());
  ref.listen(incognitoModeProvider, (_, _) => notifier.revokeHistory());
  ref.listen(authProvider.select((a) => a.ownerKey), (previous, next) {
    if (previous != next) {
      notifier._cancelNetworkRecovery();
      notifier.revokeHistory();
      notifier.reloadIfLoaded();
    }
  });
  return notifier;
});
