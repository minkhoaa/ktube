import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';

class SearchState {
  final String query;
  final List<String> suggestions;
  final List<VideoItem> results;
  final bool isLoading;
  final String? error;

  const SearchState({
    this.query = '',
    this.suggestions = const [],
    this.results = const [],
    this.isLoading = false,
    this.error,
  });

  SearchState copyWith({
    String? query,
    List<String>? suggestions,
    List<VideoItem>? results,
    bool? isLoading,
    String? error,
  }) {
    return SearchState(
      query: query ?? this.query,
      suggestions: suggestions ?? this.suggestions,
      results: results ?? this.results,
      isLoading: isLoading ?? this.isLoading,
      error: error ?? this.error,
    );
  }
}

class SearchNotifier extends StateNotifier<SearchState> {
  final Ref _ref;

  SearchNotifier(this._ref) : super(const SearchState());

  Future<void> onQueryChanged(String query) async {
    state = state.copyWith(query: query);
    if (query.trim().isEmpty) {
      state = state.copyWith(suggestions: []);
      return;
    }
    final client = _ref.read(innertubeClientProvider);
    final suggestions = await client.getSearchSuggestions(query);
    state = state.copyWith(suggestions: suggestions);
  }

  Future<void> performSearch(String query) async {
    if (query.trim().isEmpty) return;
    state = state.copyWith(query: query, isLoading: true, error: null, suggestions: []);
    try {
      final client = _ref.read(innertubeClientProvider);
      final results = await client.search(query);
      state = state.copyWith(results: results, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void clear() {
    state = const SearchState();
  }
}

final searchProvider = StateNotifierProvider.autoDispose<SearchNotifier, SearchState>((ref) {
  return SearchNotifier(ref);
});
