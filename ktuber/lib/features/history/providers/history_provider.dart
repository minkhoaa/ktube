import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/storage/watch_history_store.dart';
import '../../../core/innertube/models/history_item.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';
import '../../auth/providers/incognito_mode_provider.dart';

class HistoryState {
  final List<HistoryItem> items;
  final String searchQuery;
  final bool isPaused;
  final bool isSyncing;
  final bool isLoadingMore;
  final String? continuationToken;
  final String? syncError;
  final Object? syncFailure;
  final DateTime? lastSyncedAt;
  final String? pauseFeedbackToken;
  final String? clearAllFeedbackToken;
  final List<HistoryItem>? remoteSearchItems;
  final String? remoteSearchContinuation;
  final bool isSearchingRemote;
  final int searchResetRevision;

  const HistoryState({
    this.items = const [],
    this.searchQuery = '',
    this.isPaused = false,
    this.isSyncing = false,
    this.isLoadingMore = false,
    this.continuationToken,
    this.syncError,
    this.syncFailure,
    this.lastSyncedAt,
    this.pauseFeedbackToken,
    this.clearAllFeedbackToken,
    this.remoteSearchItems,
    this.remoteSearchContinuation,
    this.isSearchingRemote = false,
    this.searchResetRevision = 0,
  });

  HistoryState copyWith({
    List<HistoryItem>? items,
    String? searchQuery,
    bool? isPaused,
    bool? isSyncing,
    bool? isLoadingMore,
    String? continuationToken,
    bool clearContinuationToken = false,
    String? syncError,
    Object? syncFailure,
    bool clearSyncError = false,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    String? pauseFeedbackToken,
    bool clearPauseFeedbackToken = false,
    String? clearAllFeedbackToken,
    bool clearClearAllFeedbackToken = false,
    List<HistoryItem>? remoteSearchItems,
    bool clearRemoteSearchItems = false,
    String? remoteSearchContinuation,
    bool clearRemoteSearchContinuation = false,
    bool? isSearchingRemote,
    int? searchResetRevision,
  }) {
    return HistoryState(
      items: items ?? this.items,
      searchQuery: searchQuery ?? this.searchQuery,
      isPaused: isPaused ?? this.isPaused,
      isSyncing: isSyncing ?? this.isSyncing,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      continuationToken: clearContinuationToken
          ? null
          : (continuationToken ?? this.continuationToken),
      syncError: clearSyncError ? null : (syncError ?? this.syncError),
      syncFailure: clearSyncError
          ? null
          : (syncError != null ? syncFailure : this.syncFailure),
      lastSyncedAt: clearLastSyncedAt
          ? null
          : (lastSyncedAt ?? this.lastSyncedAt),
      pauseFeedbackToken: clearPauseFeedbackToken
          ? null
          : (pauseFeedbackToken ?? this.pauseFeedbackToken),
      clearAllFeedbackToken: clearClearAllFeedbackToken
          ? null
          : (clearAllFeedbackToken ?? this.clearAllFeedbackToken),
      remoteSearchItems: clearRemoteSearchItems
          ? null
          : (remoteSearchItems ?? this.remoteSearchItems),
      remoteSearchContinuation: clearRemoteSearchContinuation
          ? null
          : (remoteSearchContinuation ?? this.remoteSearchContinuation),
      isSearchingRemote: isSearchingRemote ?? this.isSearchingRemote,
      searchResetRevision: searchResetRevision ?? this.searchResetRevision,
    );
  }

  List<HistoryItem> get filteredItems {
    final q = searchQuery.trim().toLowerCase();
    if (q.isEmpty) return items;
    if (remoteSearchItems != null) return remoteSearchItems!;
    return items
        .where(
          (i) =>
              i.video.title.toLowerCase().contains(q) ||
              i.video.author.toLowerCase().contains(q),
        )
        .toList();
  }
}

class HistoryNotifier extends StateNotifier<HistoryState> {
  HistoryNotifier([
    WatchHistoryStore? store,
    InnertubeClient? client,
    bool Function()? isIncognito,
  ]) : _store = store ?? WatchHistoryStore(),
       _client = client,
       _isIncognito = isIncognito,
       super(const HistoryState()) {
    ready = _syncWithHistoryStore(
      _store.load(),
    ).whenComplete(() => _isReady = true);
  }

  final WatchHistoryStore _store;
  final InnertubeClient? _client;
  final bool Function()? _isIncognito;
  final _removedVideos = <String, Object>{};
  int _deletionEpoch = 0;

  List<HistoryItem> _excludeRemovedHistoryItems(List<HistoryItem> items) =>
      items
          .where((item) => !_removedVideos.containsKey(item.video.id))
          .toList();
  late final Future<void> ready;
  bool _isReady = false;
  bool get isReady => _isReady;
  int _revision = 0;
  int _remoteSyncGeneration = 0;
  int _searchGeneration = 0;
  int _pageGeneration = 0;
  Timer? _searchDebounce;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _syncWithHistoryStore(Future<WatchHistory> operation) async {
    final revision = ++_revision;
    try {
      final saved = await operation;
      if (mounted && revision == _revision) {
        state = state.copyWith(items: saved.items, isPaused: saved.isPaused);
      }
    } catch (error) {
      debugPrint('Cannot persist watch history: $error');
    }
  }

  void _mutateWatchHistory(WatchHistory Function(WatchHistory) change) {
    final next = change((items: state.items, isPaused: state.isPaused));
    state = state.copyWith(items: next.items, isPaused: next.isPaused);
    _syncWithHistoryStore(_store.update(change));
  }

  static VideoItem _mergeVideoMetadata(VideoItem primary, VideoItem fallback) =>
      VideoItem(
        isShort: primary.isShort || fallback.isShort,
        id: primary.id,
        title: primary.title.isNotEmpty ? primary.title : fallback.title,
        author: primary.author.isNotEmpty ? primary.author : fallback.author,
        duration: primary.duration.isNotEmpty
            ? primary.duration
            : fallback.duration,
        thumbnailUrl: primary.thumbnailUrl.isNotEmpty
            ? primary.thumbnailUrl
            : fallback.thumbnailUrl,
        viewCount: primary.viewCount ?? fallback.viewCount,
        publishedTime: primary.publishedTime ?? fallback.publishedTime,
        channelId: (primary.channelId?.isNotEmpty == true)
            ? primary.channelId
            : fallback.channelId,
        channelAvatarUrl: (primary.channelAvatarUrl?.isNotEmpty == true)
            ? primary.channelAvatarUrl
            : fallback.channelAvatarUrl,
        notInterestedFeedbackToken:
            primary.notInterestedFeedbackToken ??
            fallback.notInterestedFeedbackToken,
        dontRecommendChannelFeedbackToken:
            primary.dontRecommendChannelFeedbackToken ??
            fallback.dontRecommendChannelFeedbackToken,
      );

  static List<HistoryItem> _mergeHistoryLists(
    List<HistoryItem> existing,
    List<HistoryItem> incomingRemote,
  ) {
    final byId = <String, HistoryItem>{
      for (final item in existing) item.video.id: item,
    };

    for (final remote in incomingRemote) {
      final local = byId[remote.video.id];
      if (local == null) {
        byId[remote.video.id] = remote;
        continue;
      }
      final preferRemoteTime = remote.watchedAt.isAfter(local.watchedAt);
      final useRemoteProgress =
          remote.durationMs > 0 &&
          (local.durationMs <= 0 ||
              (preferRemoteTime && remote.positionMs > 0) ||
              (local.positionMs == 0 && remote.positionMs > 0));
      byId[remote.video.id] = HistoryItem(
        video: _mergeVideoMetadata(remote.video, local.video),
        watchedAt: preferRemoteTime ? remote.watchedAt : local.watchedAt,
        positionMs: useRemoteProgress ? remote.positionMs : local.positionMs,
        durationMs: useRemoteProgress
            ? remote.durationMs
            : (local.durationMs > 0 ? local.durationMs : remote.durationMs),
        isCompleted: useRemoteProgress
            ? remote.isCompleted
            : (local.isCompleted || remote.isCompleted),
        feedbackToken: remote.feedbackToken ?? local.feedbackToken,
        isRemote: local.isRemote,
      );
    }

    final merged = byId.values.toList()
      ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    return merged.take(500).toList();
  }

  Future<void> syncFromYouTube() async {
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    final gen = ++_remoteSyncGeneration;
    await ready;
    if (!mounted || gen != _remoteSyncGeneration || !client.isAuthenticated) {
      return;
    }
    final refreshingHistory = state.searchQuery.trim().isEmpty;
    if (refreshingHistory) _pageGeneration++;
    state = state.copyWith(
      isSyncing: true,
      clearSyncError: true,
      isLoadingMore: refreshingHistory ? false : state.isLoadingMore,
    );
    try {
      final page = await client.getWatchHistoryPage();
      if (!mounted || gen != _remoteSyncGeneration || !client.isAuthenticated) {
        return;
      }
      final nextPaused = page.isHistoryPaused ?? state.isPaused;
      final incoming = _excludeRemovedHistoryItems(page.items);
      final merged = _mergeHistoryLists(state.items, incoming);
      state = state.copyWith(
        items: merged,
        isPaused: nextPaused,
        isSyncing: false,
        continuationToken: page.continuationToken,
        clearContinuationToken: page.continuationToken == null,
        pauseFeedbackToken: page.pauseFeedbackToken,
        clearPauseFeedbackToken: page.pauseFeedbackToken == null,
        clearAllFeedbackToken: page.clearAllFeedbackToken,
        clearClearAllFeedbackToken: page.clearAllFeedbackToken == null,
        lastSyncedAt: DateTime.now(),
        clearSyncError: true,
      );
      await _syncWithHistoryStore(
        _store.update(
          (old) => (
            items: _mergeHistoryLists(old.items, incoming),
            isPaused: nextPaused,
          ),
        ),
      );
    } catch (e) {
      if (mounted && gen == _remoteSyncGeneration) {
        state = state.copyWith(
          isSyncing: false,
          syncError: e.toString(),
          syncFailure: e,
        );
      }
    }
  }

  Future<void> loadMoreRemote() async {
    final client = _client;
    final searching = state.searchQuery.trim().isNotEmpty;
    final token = searching
        ? state.remoteSearchContinuation
        : state.continuationToken;
    if (client == null ||
        !client.isAuthenticated ||
        token == null ||
        token.isEmpty ||
        state.isSyncing ||
        state.isSearchingRemote ||
        state.isLoadingMore) {
      return;
    }
    final owner = ++_pageGeneration;
    final offset = searching
        ? state.remoteSearchItems?.length ?? 0
        : state.items.length;
    state = state.copyWith(isLoadingMore: true, clearSyncError: true);
    try {
      final page = await client.getWatchHistoryPage(
        continuation: token,
        initialOffsetIndex: offset,
      );
      if (!mounted || owner != _pageGeneration || !client.isAuthenticated) {
        return;
      }
      final incoming = _excludeRemovedHistoryItems(page.items);
      if (searching) {
        final latest = state.remoteSearchItems ?? const <HistoryItem>[];
        final ids = latest.map((e) => e.video.id).toSet();
        state = state.copyWith(
          remoteSearchItems: [
            ...latest,
            ...incoming.where((e) => ids.add(e.video.id)),
          ],
          remoteSearchContinuation: page.continuationToken,
          clearRemoteSearchContinuation: page.continuationToken == null,
          isLoadingMore: false,
          clearSyncError: true,
        );
      } else {
        state = state.copyWith(
          items: _mergeHistoryLists(state.items, incoming),
          isLoadingMore: false,
          continuationToken: page.continuationToken,
          clearContinuationToken: page.continuationToken == null,
          clearSyncError: true,
        );
        await _syncWithHistoryStore(
          _store.update(
            (old) => (
              items: _mergeHistoryLists(old.items, incoming),
              isPaused: old.isPaused,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted && owner == _pageGeneration) {
        state = state.copyWith(isLoadingMore: false, syncError: e.toString());
      }
    } finally {
      if (mounted && owner == _pageGeneration && state.isLoadingMore) {
        state = state.copyWith(isLoadingMore: false);
      }
    }
  }

  void _onCountryChanged() {
    _remoteSyncGeneration++;
    state = state.copyWith(
      isSyncing: false,
      clearContinuationToken: true,
      clearLastSyncedAt: true,
      clearPauseFeedbackToken: true,
      clearClearAllFeedbackToken: true,
    );
    setSearchQuery(state.searchQuery);
  }

  Future<void> clearRemoteHistory() async {
    _deletionEpoch++;
    _removedVideos.clear();
    _pageGeneration++;
    _remoteSyncGeneration++;
    _searchGeneration++;
    _searchDebounce?.cancel();
    state = state.copyWith(
      searchQuery: '',
      isLoadingMore: false,
      clearContinuationToken: true,
      searchResetRevision: state.searchResetRevision + 1,
      isSearchingRemote: false,
      clearRemoteSearchItems: true,
      clearRemoteSearchContinuation: true,
      clearSyncError: true,
    );
    await ready;
    if (!mounted) return;
    List<HistoryItem> localOnly(List<HistoryItem> items) => items
        .where((item) => !item.isRemote)
        .map((item) => item.copyWith(clearFeedbackToken: true))
        .toList();
    state = state.copyWith(
      items: localOnly(state.items),
      isSyncing: false,
      isLoadingMore: false,
      clearContinuationToken: true,
      clearSyncError: true,
      clearLastSyncedAt: true,
      clearPauseFeedbackToken: true,
      clearClearAllFeedbackToken: true,
    );
    await _syncWithHistoryStore(
      _store.update(
        (old) => (items: localOnly(old.items), isPaused: old.isPaused),
      ),
    );
  }

  void addVideo(VideoItem video) => recordHistory(video);

  void recordHistory(VideoItem video) {
    if (state.isPaused || _isIncognito?.call() == true) return;
    _removedVideos.remove(video.id);
    final now = DateTime.now();
    _mutateWatchHistory((old) {
      if (old.isPaused) return old;
      final previous = old.items
          .where((i) => i.video.id == video.id)
          .firstOrNull;
      final item = HistoryItem(
        video: previous == null
            ? video
            : _mergeVideoMetadata(video, previous.video),
        watchedAt: now,
        positionMs: previous?.positionMs ?? 0,
        durationMs: previous?.durationMs ?? 0,
        isCompleted: previous?.isCompleted ?? false,
        feedbackToken: previous?.feedbackToken,
        isRemote: false,
      );
      return (
        items: [item, ...old.items.where((i) => i.video.id != video.id)],
        isPaused: false,
      );
    });
  }

  Duration getResumePosition(String videoId) {
    final item = state.items.where((i) => i.video.id == videoId).firstOrNull;
    if (item == null ||
        item.positionMs <= 5000 ||
        item.durationMs <= 0 ||
        item.watchProgress >= .95) {
      return Duration.zero;
    }
    return Duration(milliseconds: item.positionMs);
  }

  void updateProgress(String videoId, Duration position, Duration duration) {
    if (state.isPaused ||
        _isIncognito?.call() == true ||
        duration.inMilliseconds <= 0 ||
        !state.items.any((i) => i.video.id == videoId)) {
      return;
    }
    final ms = position.inMilliseconds.clamp(0, duration.inMilliseconds);
    _mutateWatchHistory((old) {
      if (old.isPaused) return old;
      return (
        items: [
          for (final item in old.items)
            if (item.video.id == videoId)
              item.copyWith(
                positionMs: ms,
                durationMs: duration.inMilliseconds,
                isCompleted: ms >= duration.inMilliseconds * .95,
              )
            else
              item,
        ],
        isPaused: false,
      );
    });
  }

  void Function() removeVideo(String videoId, {Future<void>? undoUntil}) {
    final local = state.items.where((i) => i.video.id == videoId).firstOrNull;
    final search = state.remoteSearchItems;
    final searchIndex = search?.indexWhere((i) => i.video.id == videoId) ?? -1;
    final remote = searchIndex < 0 ? null : search![searchIndex];
    if (local == null && remote == null) return () {};
    final searchGeneration = _searchGeneration;
    final epoch = _deletionEpoch;
    final profile = _profileRevision();
    final marker = Object();
    _removedVideos[videoId] = marker;

    _mutateWatchHistory(
      (old) => (
        items: old.items.where((i) => i.video.id != videoId).toList(),
        isPaused: old.isPaused,
      ),
    );
    if (search != null) {
      state = state.copyWith(
        remoteSearchItems: _excludeRemovedHistoryItems(search),
      );
    }

    var open = undoUntil != null;
    bool stillCurrent() =>
        mounted &&
        epoch == _deletionEpoch &&
        _removedVideos[videoId] == marker &&
        _profileRevision() == profile;
    void commit() {
      open = false;
      if (stillCurrent()) {
        _sendHistoryFeedback(local?.feedbackToken ?? remote?.feedbackToken);
      }
    }

    if (undoUntil == null) {
      commit();
    } else {
      unawaited(
        undoUntil.then((_) => commit(), onError: (Object _) => commit()),
      );
    }
    return () {
      if (!open || !stillCurrent()) return;
      open = false;
      _removedVideos.remove(videoId);
      if (local != null) {
        _mutateWatchHistory(
          (old) => (
            items: _mergeHistoryLists(old.items, [local]),
            isPaused: old.isPaused,
          ),
        );
      }
      final latest = state.remoteSearchItems;
      if (remote != null &&
          latest != null &&
          searchGeneration == _searchGeneration &&
          !latest.any((i) => i.video.id == videoId)) {
        state = state.copyWith(
          remoteSearchItems: [...latest]
            ..insert(searchIndex.clamp(0, latest.length), remote),
        );
      }
    };
  }

  int? _profileRevision() {
    try {
      return _client?.profileRevision;
    } catch (_) {
      return null;
    }
  }

  void _sendHistoryFeedback(String? token) {
    final client = _client;
    if (client == null || token == null || token.isEmpty) return;
    unawaited(
      Future<void>.sync(() async {
        if (client.isAuthenticated) await client.sendFeedback([token]);
      }).catchError((_) {}),
    );
  }

  void clearAll() {
    final clearToken = state.clearAllFeedbackToken;
    _pageGeneration++;
    _deletionEpoch++;
    _remoteSyncGeneration++;
    _searchGeneration++;
    _searchDebounce?.cancel();
    for (final item in [...state.items, ...?state.remoteSearchItems]) {
      _removedVideos[item.video.id] = Object();
    }
    _mutateWatchHistory((old) => (items: const [], isPaused: old.isPaused));
    state = state.copyWith(
      remoteSearchItems: const [],
      clearRemoteSearchContinuation: true,
      clearContinuationToken: true,
      isSearchingRemote: false,
      isLoadingMore: false,
      isSyncing: false,
    );
    _sendHistoryFeedback(clearToken);
  }

  void togglePauseHistory() {
    final pauseToken = state.pauseFeedbackToken;
    _mutateWatchHistory((old) => (items: old.items, isPaused: !old.isPaused));
    final client = _client;
    if (client != null &&
        client.isAuthenticated &&
        pauseToken != null &&
        pauseToken.isNotEmpty) {
      unawaited(
        client
            .sendFeedback([pauseToken])
            .then((_) => syncFromYouTube())
            .catchError((_) {}),
      );
    }
  }

  void setSearchQuery(String query) {
    _searchDebounce?.cancel();
    final trimmed = query.trim();
    final searchGen = ++_searchGeneration;
    _pageGeneration++;
    state = state.copyWith(
      searchQuery: query,
      isLoadingMore: false,
      isSearchingRemote: false,
      clearRemoteSearchItems: true,
      clearRemoteSearchContinuation: true,
      clearSyncError: true,
    );
    if (trimmed.isEmpty) return;
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_performRemoteSearch(trimmed, searchGen));
    });
  }

  Future<void> _performRemoteSearch(String query, int searchGen) async {
    final client = _client;
    if (client == null ||
        !client.isAuthenticated ||
        !mounted ||
        searchGen != _searchGeneration) {
      return;
    }
    state = state.copyWith(isSearchingRemote: true, clearSyncError: true);
    try {
      final page = await client.getWatchHistoryPage(query: query);
      if (!mounted ||
          searchGen != _searchGeneration ||
          !client.isAuthenticated) {
        return;
      }
      state = state.copyWith(
        remoteSearchItems: _excludeRemovedHistoryItems(page.items),
        remoteSearchContinuation: page.continuationToken,
        clearRemoteSearchContinuation: page.continuationToken == null,
        isSearchingRemote: false,
        clearSyncError: true,
      );
    } catch (e) {
      if (mounted && searchGen == _searchGeneration) {
        state = state.copyWith(
          isSearchingRemote: false,
          syncError: e.toString(),
        );
      }
    }
  }
}

final historyProvider = StateNotifierProvider<HistoryNotifier, HistoryState>((
  ref,
) {
  final notifier = HistoryNotifier(
    ref.watch(watchHistoryStoreProvider),
    ref.watch(innertubeClientProvider),
    () => ref.read(incognitoModeProvider),
  );
  ref.listen(requestCountryProvider, (_, _) => notifier._onCountryChanged());
  return notifier;
});
