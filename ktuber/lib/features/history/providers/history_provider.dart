import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/storage/watch_history_store.dart';
import '../../../core/innertube/models/history_item.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';

class HistoryState {
  final List<HistoryItem> items;
  final String searchQuery;
  final bool isPaused;
  final bool isSyncing;
  final bool isLoadingMore;
  final String? continuationToken;
  final String? syncError;
  final DateTime? lastSyncedAt;
  final String? pauseFeedbackToken;
  final String? clearAllFeedbackToken;
  final List<HistoryItem>? remoteSearchItems;
  final String? remoteSearchContinuation;
  final bool isSearchingRemote;

  const HistoryState({
    this.items = const [],
    this.searchQuery = '',
    this.isPaused = false,
    this.isSyncing = false,
    this.isLoadingMore = false,
    this.continuationToken,
    this.syncError,
    this.lastSyncedAt,
    this.pauseFeedbackToken,
    this.clearAllFeedbackToken,
    this.remoteSearchItems,
    this.remoteSearchContinuation,
    this.isSearchingRemote = false,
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
  HistoryNotifier([WatchHistoryStore? store, InnertubeClient? client])
    : _store = store ?? WatchHistoryStore(),
      _client = client,
      super(const HistoryState()) {
    ready = _sync(_store.load());
  }

  final WatchHistoryStore _store;
  final InnertubeClient? _client;
  late final Future<void> ready;
  int _revision = 0;
  int _remoteSyncGeneration = 0;
  int _searchGeneration = 0;
  Timer? _searchDebounce;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _sync(Future<WatchHistory> operation) async {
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

  void _change(WatchHistory Function(WatchHistory) change) {
    final next = change((items: state.items, isPaused: state.isPaused));
    state = state.copyWith(items: next.items, isPaused: next.isPaused);
    _sync(_store.update(change));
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
        // Preserve local ownership if the item was originally watched locally.
        isRemote: local.isRemote,
      );
    }

    final merged = byId.values.toList()
      ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    return merged.take(500).toList();
  }

  /// Syncs the signed-in user's YouTube Watch History (`FEhistory`) into local
  /// state, including watched progress bars, pause state, and feedback tokens.
  Future<void> syncFromYouTube() async {
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    final gen = ++_remoteSyncGeneration;
    await ready;
    if (!mounted || gen != _remoteSyncGeneration || !client.isAuthenticated) {
      return;
    }
    state = state.copyWith(isSyncing: true, clearSyncError: true);
    try {
      final page = await client.getWatchHistoryPage();
      if (!mounted || gen != _remoteSyncGeneration || !client.isAuthenticated) {
        return;
      }
      final nextPaused = page.isHistoryPaused ?? state.isPaused;
      final merged = _mergeHistoryLists(state.items, page.items);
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
      await _sync(
        _store.update(
          (old) => (
            items: _mergeHistoryLists(old.items, page.items),
            isPaused: nextPaused,
          ),
        ),
      );
    } catch (e) {
      if (mounted && gen == _remoteSyncGeneration) {
        state = state.copyWith(isSyncing: false, syncError: e.toString());
      }
    }
  }

  /// Loads the next page of remote YouTube Watch History (or remote search
  /// results when searching).
  Future<void> loadMoreRemote() async {
    final client = _client;
    final searching = state.searchQuery.trim().isNotEmpty;
    final token =
        searching ? state.remoteSearchContinuation : state.continuationToken;
    if (client == null ||
        !client.isAuthenticated ||
        token == null ||
        token.isEmpty ||
        state.isSyncing ||
        state.isSearchingRemote ||
        state.isLoadingMore) {
      return;
    }
    if (searching) {
      final searchGen = _searchGeneration;
      final currentItems = state.remoteSearchItems ?? const <HistoryItem>[];
      state = state.copyWith(isLoadingMore: true, clearSyncError: true);
      try {
        final page = await client.getWatchHistoryPage(
          continuation: token,
          initialOffsetIndex: currentItems.length,
        );
        if (!mounted ||
            searchGen != _searchGeneration ||
            !client.isAuthenticated) {
          return;
        }
        final existingIds = currentItems.map((e) => e.video.id).toSet();
        final combined = [
          ...currentItems,
          ...page.items.where((e) => existingIds.add(e.video.id)),
        ];
        state = state.copyWith(
          remoteSearchItems: combined,
          remoteSearchContinuation: page.continuationToken,
          clearRemoteSearchContinuation: page.continuationToken == null,
          isLoadingMore: false,
          clearSyncError: true,
        );
      } catch (e) {
        if (mounted && searchGen == _searchGeneration) {
          state = state.copyWith(isLoadingMore: false, syncError: e.toString());
        }
      }
      return;
    }
    final gen = _remoteSyncGeneration;
    state = state.copyWith(isLoadingMore: true, clearSyncError: true);
    try {
      final page = await client.getWatchHistoryPage(
        continuation: token,
        initialOffsetIndex: state.items.length,
      );
      if (!mounted || gen != _remoteSyncGeneration || !client.isAuthenticated) {
        return;
      }
      final merged = _mergeHistoryLists(state.items, page.items);
      state = state.copyWith(
        items: merged,
        isLoadingMore: false,
        continuationToken: page.continuationToken,
        clearContinuationToken: page.continuationToken == null,
        clearSyncError: true,
      );
      await _sync(
        _store.update(
          (old) => (
            items: _mergeHistoryLists(old.items, page.items),
            isPaused: old.isPaused,
          ),
        ),
      );
    } catch (e) {
      if (mounted && gen == _remoteSyncGeneration) {
        state = state.copyWith(isLoadingMore: false, syncError: e.toString());
      }
    }
  }

  /// Clears account-synced remote watch history entries on logout or account
  /// switch while preserving device-local watch history.
  Future<void> clearRemoteHistory() async {
    _remoteSyncGeneration++;
    await ready;
    if (!mounted) return;
    final localOnly = state.items.where((i) => !i.isRemote).toList();
    state = state.copyWith(
      items: localOnly,
      isSyncing: false,
      isLoadingMore: false,
      clearContinuationToken: true,
      clearSyncError: true,
      clearLastSyncedAt: true,
      clearPauseFeedbackToken: true,
      clearClearAllFeedbackToken: true,
    );
    await _sync(
      _store.update(
        (old) => (
          items: old.items.where((i) => !i.isRemote).toList(),
          isPaused: old.isPaused,
        ),
      ),
    );
  }

  void addVideo(VideoItem video) => recordHistory(video);

  void recordHistory(VideoItem video) {
    if (state.isPaused) return;
    final now = DateTime.now();
    _change((old) {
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
        duration.inMilliseconds <= 0 ||
        !state.items.any((i) => i.video.id == videoId)) {
      return;
    }
    final ms = position.inMilliseconds.clamp(0, duration.inMilliseconds);
    _change((old) {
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

  void removeVideo(String videoId) {
    final token = state.items
        .where((i) => i.video.id == videoId)
        .firstOrNull
        ?.feedbackToken;
    _change(
      (old) => (
        items: old.items.where((i) => i.video.id != videoId).toList(),
        isPaused: old.isPaused,
      ),
    );
    final client = _client;
    if (client != null &&
        client.isAuthenticated &&
        token != null &&
        token.isNotEmpty) {
      unawaited(client.sendFeedback([token]).catchError((_) {}));
    }
  }

  void clearAll() {
    final clearToken = state.clearAllFeedbackToken;
    _change((old) => (items: const [], isPaused: old.isPaused));
    final client = _client;
    if (client != null &&
        client.isAuthenticated &&
        clearToken != null &&
        clearToken.isNotEmpty) {
      unawaited(client.sendFeedback([clearToken]).catchError((_) {}));
    }
  }

  void togglePauseHistory() {
    final pauseToken = state.pauseFeedbackToken;
    _change((old) => (items: old.items, isPaused: !old.isPaused));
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
    if (trimmed.isEmpty) {
      state = state.copyWith(
        searchQuery: query,
        isSearchingRemote: false,
        clearRemoteSearchItems: true,
        clearRemoteSearchContinuation: true,
        clearSyncError: true,
      );
      return;
    }
    state = state.copyWith(
      searchQuery: query,
      clearRemoteSearchItems: true,
      clearRemoteSearchContinuation: true,
      clearSyncError: true,
    );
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
        remoteSearchItems: page.items,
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
  return HistoryNotifier(
    ref.watch(watchHistoryStoreProvider),
    ref.watch(innertubeClientProvider),
  );
});
