import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/search_filter.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/search_history_store.dart';
import '../../player/providers/player_provider.dart';

class SearchState {
  final String query;
  final List<String> suggestions;
  final List<String> history;
  final List<VideoItem> results;
  final SearchFilter filter;
  final bool isLoading;
  final String? error;

  const SearchState({
    this.query = '',
    this.suggestions = const [],
    this.history = const [],
    this.results = const [],
    this.filter = const SearchFilter(),
    this.isLoading = false,
    this.error,
  });

  SearchState copyWith({
    String? query,
    List<String>? suggestions,
    List<String>? history,
    List<VideoItem>? results,
    SearchFilter? filter,
    bool? isLoading,
    String? error,
  }) {
    return SearchState(
      query: query ?? this.query,
      suggestions: suggestions ?? this.suggestions,
      history: history ?? this.history,
      results: results ?? this.results,
      filter: filter ?? this.filter,
      isLoading: isLoading ?? this.isLoading,
      error: error ?? this.error,
    );
  }
}

class SearchNotifier extends StateNotifier<SearchState> {
  final Ref _ref;
  Timer? _debounceTimer;

  SearchNotifier(this._ref) : super(const SearchState()) {
    loadHistory();
  }

  Future<void> loadHistory() async {
    final store = _ref.read(searchHistoryStoreProvider);
    final history = await store.getHistory();
    state = state.copyWith(history: history);
  }

  void onQueryChanged(String query) {
    state = state.copyWith(query: query);
    _debounceTimer?.cancel();

    if (query.trim().isEmpty) {
      state = state.copyWith(suggestions: []);
      return;
    }

    _debounceTimer = Timer(const Duration(milliseconds: 300), () async {
      try {
        final client = _ref.read(innertubeClientProvider);
        final suggestions = await client.getSearchSuggestions(query);
        if (state.query == query) {
          state = state.copyWith(suggestions: suggestions);
        }
      } catch (_) {}
    });
  }

  Future<void> performSearch(String query, {SearchFilter? filter}) async {
    final clean = query.trim();
    if (clean.isEmpty) return;

    _debounceTimer?.cancel();
    final effectiveFilter = filter ?? state.filter;
    state = state.copyWith(
      query: clean,
      filter: effectiveFilter,
      isLoading: true,
      error: null,
      suggestions: [],
    );

    // Save query to local history
    final store = _ref.read(searchHistoryStoreProvider);
    await store.addQuery(clean);
    final updatedHistory = await store.getHistory();

    try {
      final client = _ref.read(innertubeClientProvider);
      final results = await client.search(clean, filter: effectiveFilter);
      state = state.copyWith(
        results: results,
        history: updatedHistory,
        isLoading: false,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString(), history: updatedHistory);
    }
  }

  Future<void> applyFilter(SearchFilter filter) async {
    state = state.copyWith(filter: filter);
    if (state.query.isNotEmpty) {
      await performSearch(state.query, filter: filter);
    }
  }

  Future<void> removeHistoryItem(String query) async {
    final store = _ref.read(searchHistoryStoreProvider);
    await store.removeQuery(query);
    final updated = await store.getHistory();
    state = state.copyWith(history: updated);
  }

  Future<void> clearHistory() async {
    final store = _ref.read(searchHistoryStoreProvider);
    await store.clearAll();
    state = state.copyWith(history: []);
  }

  void clear() {
    state = state.copyWith(query: '', suggestions: [], results: [], error: null);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }
}

final searchProvider = StateNotifierProvider.autoDispose<SearchNotifier, SearchState>((ref) {
  return SearchNotifier(ref);
});
