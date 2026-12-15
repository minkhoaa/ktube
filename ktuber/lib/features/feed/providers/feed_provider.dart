import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../auth/providers/auth_provider.dart';
import '../../player/providers/player_provider.dart';

class FeedState extends HomePage {
  final String? selectedChipToken;
  final bool isLoading;
  final bool isLoadingMore;
  final String? errorMessage;
  const FeedState({
    super.items = const [],
    super.shortsShelf,
    super.chips,
    super.continuationToken,
    this.selectedChipToken,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.errorMessage,
  });

  FeedState update({
    List<VideoItem>? items,
    bool loading = false,
    bool more = false,
    String? error,
  }) => FeedState(
    items: items ?? this.items,
    chips: chips,
    selectedChipToken: selectedChipToken,
    shortsShelf: shortsShelf,
    continuationToken: continuationToken,
    isLoading: loading,
    isLoadingMore: more,
    errorMessage: error,
  );
}

class FeedNotifier extends StateNotifier<FeedState> {
  final Future<HomePage> Function({String? continuation}) _fetch;
  FeedNotifier(this._fetch) : super(const FeedState()) {
    reload();
  }
  int _generation = 0;
  FeedState? _home;

  Future<void> selectChip(String? token) async {
    if (token == state.selectedChipToken) return;
    ++_generation;
    if (state.selectedChipToken == null) _home = state.update();
    if (token == null && _home != null) {
      state = _home!;
      return;
    }
    state = FeedState(chips: state.chips, selectedChipToken: token);
    await reload();
  }

  Future<void> reload() async {
    if (state.isLoading) return;
    final generation = ++_generation;
    final token = state.selectedChipToken;
    state = state.update(loading: true);
    try {
      final page = await _fetch(continuation: token);
      if (!mounted || generation != _generation) return;
      state = FeedState(
        items: page.items,
        shortsShelf: page.shortsShelf,
        chips: token == null ? page.chips : state.chips,
        selectedChipToken: token,
        continuationToken: page.continuationToken,
      );
    } catch (e) {
      if (mounted && generation == _generation) {
        state = FeedState(
          chips: state.chips,
          selectedChipToken: token,
          errorMessage: e.toString(),
        );
      }
    }
  }

  Future<void> loadMore() async {
    final token = state.continuationToken;
    if (token == null || state.isLoading || state.isLoadingMore) return;
    final generation = _generation;
    state = state.update(more: true);
    try {
      final page = await _fetch(continuation: token);
      if (!mounted || generation != _generation) return;
      final merged = state.append(page, (v) => v.id);
      final seen = state.shortsShelf.map((v) => v.id).toSet();
      state = FeedState(
        items: merged.items,
        chips: state.chips,
        selectedChipToken: state.selectedChipToken,
        shortsShelf: [
          ...state.shortsShelf,
          ...page.shortsShelf.where((v) => seen.add(v.id)),
        ],
        continuationToken: merged.continuationToken,
      );
    } catch (e) {
      if (mounted && generation == _generation) {
        state = state.update(error: e.toString());
      }
    }
  }

  void Function() hide(VideoItem video) {
    final generation = _generation;
    final index = state.items.indexOf(video);
    if (index < 0) return () {};
    void replace(List<VideoItem> items) {
      state = state.update(
        items: items,
        loading: state.isLoading,
        more: state.isLoadingMore,
        error: state.errorMessage,
      );
    }

    replace([...state.items]..removeAt(index));
    return () {
      if (mounted &&
          generation == _generation &&
          !state.items.any((v) => v.id == video.id)) {
        replace(
          [...state.items]..insert(index.clamp(0, state.items.length), video),
        );
      }
    };
  }
}

final feedProvider = StateNotifierProvider<FeedNotifier, FeedState>((ref) {
  // Home is personalised: sign-in and sign-out must refetch it.
  ref.watch(authProvider.select((auth) => auth.isLoggedIn));
  return FeedNotifier(ref.watch(innertubeClientProvider).getHomeFeedPage);
});
