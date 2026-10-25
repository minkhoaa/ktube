import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/shorts_item.dart';
import '../../player/providers/player_provider.dart';

class ShortsState {
  final List<ShortsItem> items;
  final int currentIndex;
  final bool isLoading;
  final bool isPlaying;
  final String? errorMessage;

  const ShortsState({
    this.items = const [],
    this.currentIndex = 0,
    this.isLoading = false,
    this.isPlaying = true,
    this.errorMessage,
  });

  ShortsState copyWith({
    List<ShortsItem>? items,
    int? currentIndex,
    bool? isLoading,
    bool? isPlaying,
    String? errorMessage,
  }) {
    return ShortsState(
      items: items ?? this.items,
      currentIndex: currentIndex ?? this.currentIndex,
      isLoading: isLoading ?? this.isLoading,
      isPlaying: isPlaying ?? this.isPlaying,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class ShortsNotifier extends StateNotifier<ShortsState> {
  final InnertubeClient _client;

  ShortsNotifier({required InnertubeClient client})
      : _client = client,
        super(const ShortsState()) {
    loadFeed();
  }

  Future<void> loadFeed() async {
    state = state.copyWith(isLoading: true);
    try {
      final shorts = await _client.fetchShortsFeed();
      state = state.copyWith(
        items: shorts,
        isLoading: false,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  void setIndex(int index) {
    if (index >= 0 && index < state.items.length) {
      state = state.copyWith(currentIndex: index, isPlaying: true);
    }
  }

  void togglePlay() {
    state = state.copyWith(isPlaying: !state.isPlaying);
  }

  void toggleLike(int index) {
    if (index >= 0 && index < state.items.length) {
      final current = state.items[index];
      final updated = current.copyWith(isLiked: !current.isLiked);
      final list = [...state.items];
      list[index] = updated;
      state = state.copyWith(items: list);
    }
  }
}

final shortsProvider = StateNotifierProvider<ShortsNotifier, ShortsState>((ref) {
  final client = ref.watch(innertubeClientProvider);
  return ShortsNotifier(client: client);
});
