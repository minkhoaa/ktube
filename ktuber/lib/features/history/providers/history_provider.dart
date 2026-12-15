import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/storage/watch_history_store.dart';
import '../../../core/innertube/models/history_item.dart';
import '../../../core/innertube/models/video_item.dart';

class HistoryState {
  final List<HistoryItem> items;
  final String searchQuery;
  final bool isPaused;

  const HistoryState({
    this.items = const [],
    this.searchQuery = '',
    this.isPaused = false,
  });

  HistoryState copyWith({
    List<HistoryItem>? items,
    String? searchQuery,
    bool? isPaused,
  }) {
    return HistoryState(
      items: items ?? this.items,
      searchQuery: searchQuery ?? this.searchQuery,
      isPaused: isPaused ?? this.isPaused,
    );
  }

  List<HistoryItem> get filteredItems {
    final q = searchQuery.trim().toLowerCase();
    if (q.isEmpty) return items;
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
  HistoryNotifier([WatchHistoryStore? store])
    : _store = store ?? WatchHistoryStore(),
      super(const HistoryState()) {
    ready = _sync(_store.load());
  }

  final WatchHistoryStore _store;
  late final Future<void> ready;
  int _revision = 0;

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
        video: video,
        watchedAt: now,
        positionMs: previous?.positionMs ?? 0,
        durationMs: previous?.durationMs ?? 0,
        isCompleted: previous?.isCompleted ?? false,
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
              HistoryItem(
                video: item.video,
                watchedAt: item.watchedAt,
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

  void removeVideo(String videoId) => _change(
    (old) => (
      items: old.items.where((i) => i.video.id != videoId).toList(),
      isPaused: old.isPaused,
    ),
  );

  void clearAll() =>
      _change((old) => (items: const [], isPaused: old.isPaused));

  void togglePauseHistory() =>
      _change((old) => (items: old.items, isPaused: !old.isPaused));

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }
}

final historyProvider = StateNotifierProvider<HistoryNotifier, HistoryState>((
  ref,
) {
  return HistoryNotifier(ref.watch(watchHistoryStoreProvider));
});
