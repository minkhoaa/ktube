import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  HistoryNotifier() : super(const HistoryState());

  void addVideo(VideoItem video) => recordHistory(video);

  void recordHistory(VideoItem video) {
    if (state.isPaused) return;
    final item = HistoryItem(video: video, watchedAt: DateTime.now());
    final list = [item, ...state.items.where((i) => i.video.id != video.id)];
    state = state.copyWith(items: list);
  }

  void removeVideo(String videoId) {
    final list = state.items.where((i) => i.video.id != videoId).toList();
    state = state.copyWith(items: list);
  }

  void clearAll() {
    state = state.copyWith(items: []);
  }

  void togglePauseHistory() {
    state = state.copyWith(isPaused: !state.isPaused);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }
}

final historyProvider = StateNotifierProvider<HistoryNotifier, HistoryState>((ref) {
  return HistoryNotifier();
});
