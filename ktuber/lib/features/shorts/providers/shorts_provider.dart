import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/shorts_item.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../../core/player/player_state.dart';
import '../../../core/innertube/models/video_item.dart';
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
  final bool isActive;
  final int? shortsTextureId;
  final String? activeVideoId;
  final bool isFirstFrameRendered;
  final bool isPreDecodedHit;
  final int videoWidth;
  final int videoHeight;
  final String? errorMessage;

  const ShortsState({
    this.items = const [],
    this.currentIndex = 0,
    this.continuationToken,
    this.loadingMore = false,
    this.pageFailed = false,
    this.muted = false,
    this.isLoading = false,
    this.isPlaying = false,
    this.isActive = false,
    this.shortsTextureId,
    this.activeVideoId,
    this.isFirstFrameRendered = false,
    this.isPreDecodedHit = false,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.errorMessage,
  });

  int? get textureId => shortsTextureId;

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
  bool _yieldPendingFeedToWatch = false;
  bool _pendingLinkedShort = false;
  bool _needsLinkedFeed = false;

  // Unlike a deliberate trip to Shorts, returning from a minimized Watch
  // while the feed is pending must preserve background audio even across Search.
  bool get isYieldingPendingFeedToWatch =>
      state.isLoading && _yieldPendingFeedToWatch;

  String? _loadedVideoId;
  int _playGeneration = 0;
  ({int index, String videoId, Object request})? _preparedForCurrent;
  int? _activatingGeneration;
  String? _pendingStandbyVideoId;
  int? _pendingStandbyTextureId;

  final void Function(VideoItem)? onWatched;
  int? _recordedGeneration;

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

  /// Does NOT auto-load feed or auto-play in the constructor to completely
  /// eliminate Ghost Background Shorts on Home Feed startup.
  ShortsNotifier({
    this.onWatched,
    this.preferVietnamese,
    Future<void>? settingsReady,
    required InnertubeClient client,
    required KtuberPlayerService playerService,
  }) : _settingsReady = settingsReady,
       _client = client,
       _playerService = playerService,
       super(ShortsState(shortsTextureId: playerService.shortsTextureId)) {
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
    if (watchState.isPlaying || watchState.isLoading) {
      final hasLoadedShort =
          _loadedVideoId != null ||
          state.isPlaying ||
          _playerService.shortsState.status != PlaybackStatus.idle ||
          _playerService.preparedShortVideoId != null;
      if (hasLoadedShort) {
        _playGeneration++;
        _loadedVideoId = null;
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

    // Kill-switch: if native Shorts transitions to playing while the Shorts tab
    // is inactive or user-paused (e.g. an in-flight playShort completed after
    // switching tabs or tapping pause during loading), silence native immediately.
    if ((!state.isActive || _userPaused) &&
        serviceState.status == PlaybackStatus.playing) {
      if (!state.isActive && _isWatchActive) {
        _loadedVideoId = null;
        unawaited(_playerService.stopShorts().catchError((_) {}));
      } else {
        unawaited(_playerService.pauseShorts().catchError((_) {}));
      }
    }

    // If the Shorts slot was stopped/reset externally (e.g. by
    // PlayerNotifier._releaseShortsForWatch()), clear _loadedVideoId and
    // surface state so returning to Shorts cleanly reloads via playShort()
    // instead of calling resumeShorts() on a stopped/empty ExoPlayer.
    if (serviceState.status == PlaybackStatus.idle && incomingId == null) {
      _loadedVideoId = null;
      _clearPreparedTracking();
      if (resolvedTextureId == state.shortsTextureId &&
          state.activeVideoId == null &&
          !state.isFirstFrameRendered &&
          !state.isPreDecodedHit &&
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

    // Ignore stale frame/state events belonging to a previous Short card.
    if (incomingId != null &&
        currentItem != null &&
        incomingId != currentItem.videoId) {
      // A queued progress tick can still reference the old active texture
      // after setIndex has synchronously revealed the prepared card.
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
      onWatched?.call(currentItem.toVideoItem());
    }
    final isCurrentError =
        matchesCurrent && serviceState.status == PlaybackStatus.error;

    if (isCurrentError) {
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

    // Avoid emitting duplicate states on high-frequency 250ms progress ticks
    // (ShortsState does not track playback position; prevents rebuild storm).
    if (resolvedTextureId == state.shortsTextureId &&
        nextActiveVideoId == state.activeVideoId &&
        nextFirstFrame == state.isFirstFrameRendered &&
        nextPreDecodedHit == state.isPreDecodedHit &&
        nextIsPlaying == state.isPlaying &&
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

  /// Called lazily when [ShortsScreen] is first mounted upon entering tab 1.
  Future<void> activateAndLoad({required bool isActive}) async {
    state = state.copyWith(isActive: isActive);
    await loadFeed();
  }

  Future<int?> _initializeTexture() async {
    try {
      return _validTextureId(await _playerService.initializeShortsSlot());
    } catch (_) {
      // A missing native surface should not prevent displaying the feed.
      return null;
    }
  }

  void openLinkedShort(String id, {VideoItem? video}) {
    _pendingLinkedShort = !state.isActive;
    _yieldPendingFeedToWatch = false;
    if (state.isLoading) _feedGeneration++;
    final items = [...state.items];
    var index = items.indexWhere((item) => item.videoId == id);
    if (index < 0) {
      index = state.currentIndex;
      items.insert(index, ShortsItem(videoId: id, title: video?.title ?? 'Shorts'));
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
    _needsLinkedFeed = state.continuationToken == null && index == items.length - 1;
    state = state.copyWith(
      items: items,
      isLoading: false,
      clearErrorMessage: true,
    );
    setIndex(index);
  }

  int _feedGeneration = 0;
  final _enriched = <String>{};

  Future<void> _enrich(ShortsItem item) async {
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
      // Metadata is optional; retry on the next visit without blocking playback.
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
    // Mixed search pages can have a cursor without adding any playable Shorts.
    // Keep the next cursor if the request budget runs out.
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
    } catch (_) {
      if (mounted && generation == _feedGeneration) {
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
    _enriched.clear();
    state = state.copyWith(
      isLoading: true,
      loadingMore: false,
      pageFailed: false,
      clearErrorMessage: true,
    );
    try {
      // The feed request does not require a native surface. Start both now,
      // but join before publishing a playable card or activating the pool.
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
      // A shared Short can supersede an outstanding feed request.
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

      // A passive return from Watch may happen while either startup task
      // is pending. Respect that audio hand-off just like setActive does.
      if (_yieldPendingFeedToWatch &&
          (_playerService.state.isPlaying || _playerService.state.isLoading)) {
        return;
      }
      if (shorts.isNotEmpty && state.isActive && !_userPaused) {
        await _playCurrentShort();
      }
    } catch (e) {
      if (!mounted || generation != _feedGeneration || !state.isLoading) return;
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  void _pauseWatchIfActive() {
    final watchState = _playerService.state;
    if (watchState.isPlaying || watchState.isLoading) {
      unawaited(_playerService.pause().catchError((_) {}));
    }
  }

  /// Synchronizes Shorts playback with tab & full-player visibility
  /// (`isShortsActive = activeTab == 1 && !isExpanded`).
  ///
  /// When [fromWatchCollapse] is true (user minimized the Watch player back
  /// onto tab 1) and the Watch video is actively playing/loading for background
  /// listening, Shorts yields instead of hijacking and pausing Watch audio.
  Future<void> setActive(bool active, {bool fromWatchCollapse = false}) async {
    if (state.isActive == active) return;

    if (!active) {
      _playGeneration++;
      _clearPreparedTracking();
      if (_isWatchActive) {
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

    // An explicit Shorts link takes audio even when it also collapses Watch.
    final passiveReturn = fromWatchCollapse && !_pendingLinkedShort;
    _pendingLinkedShort = false;
    if (passiveReturn &&
        (_playerService.state.isPlaying || _playerService.state.isLoading)) {
      _yieldPendingFeedToWatch = state.isLoading;
      state = state.copyWith(isPlaying: false);
      return;
    }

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
      state = state.copyWith(isPlaying: true);
      try {
        await _playerService.resumeShorts();
      } catch (_) {}
      if (mounted && state.isActive && !_userPaused) {
        _loadMoreNearEnd();
        _maybePrepareAndPreloadUpcoming();
      }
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
    _userPaused = false;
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
      unawaited(_playCurrentShort(optimisticHit: optimisticPreDecodedHit));
    }
  }

  void _loadMoreNearEnd() {
    if (state.items.length - state.currentIndex <= 3) unawaited(loadMore());
  }

  Future<void> _playCurrentShort({bool optimisticHit = false}) async {
    final generation = ++_playGeneration;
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
        _userPaused) {
      return;
    }

    _pauseWatchIfActive();

    final item = state.items[state.currentIndex];
    _loadedVideoId = item.videoId;
    _activatingGeneration = generation;
    state = state.copyWith(
      isPlaying: true,
      shortsTextureId: texId ?? state.shortsTextureId,
      clearErrorMessage: true,
    );

    try {
      final result = await _playerService.activatePreparedShort(
        videoId: item.videoId,
        title: item.title,
        author: item.channelTitle,
        thumbnailUrl: item.thumbnailUrl,
        preferVietnameseAudio: preferVietnamese?.call() ?? true,
        loop: true,
      );
      if (_activatingGeneration == generation) {
        _activatingGeneration = null;
      }
      if (generation == _playGeneration) {
        _pendingStandbyVideoId = null;
        _pendingStandbyTextureId = null;
      }
      if (!mounted) return;
      if (!state.isActive || _userPaused) {
        // User left Shorts tab or paused while activatePreparedShort was in flight.
        _clearPreparedTracking();
        if (result == null && _loadedVideoId == item.videoId) {
          _loadedVideoId = null;
        }
        if (!state.isActive && _isWatchActive) {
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
          // Standby swapped while still STATE_BUFFERING (Frame 0 not decoded yet):
          // swap to standby textureId immediately but keep thumbnail visible until
          // real firstFrame arrives so we never flash a black surface!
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

  /// Immediately retries playback for the currently displayed Short after an error.
  Future<void> retryCurrentShort() async {
    if (state.items.isEmpty) {
      return loadFeed();
    }
    // A second tap can arrive before the error overlay repaints. The first
    // retry clears the error synchronously; only a new failure can retry.
    if (!state.isActive || state.errorMessage == null) return;
    _userPaused = false;
    _loadedVideoId = null;
    _clearPreparedTracking();
    state = state.copyWith(
      isFirstFrameRendered: false,
      isPreDecodedHit: false,
      clearActiveVideoId: true,
      clearErrorMessage: true,
    );
    await _playCurrentShort();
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
    unawaited(_enrich(currentItem));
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
    // Cache the manifests and segment heads for the next two Shorts.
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
    } catch (_) {
      // A later playback or pagination event can retry standby preparation.
    }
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
    if (state.isPlaying) {
      _userPaused = true;
      _playGeneration++;
      _clearPreparedTracking();
      state = state.copyWith(isPlaying: false);
      unawaited(_playerService.pauseShorts().catchError((_) {}));
    } else {
      _userPaused = false;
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
        unawaited(_playerService.resumeShorts().catchError((_) {}));
        if (state.isFirstFrameRendered) {
          _maybePrepareAndPreloadUpcoming();
        }
      } else {
        unawaited(_playCurrentShort());
      }
    }
  }

  @override
  void dispose() {
    _playGeneration++;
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
  return ShortsNotifier(
    client: client,
    playerService: playerService,
    settingsReady: ref.read(settingsProvider.notifier).ready,
    preferVietnamese: () => ref.read(settingsProvider).prioritizeVietnameseDub,
    onWatched: (video) =>
        ref.read(historyProvider.notifier).recordHistory(video),
  );
});
