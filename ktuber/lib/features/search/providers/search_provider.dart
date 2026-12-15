import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/search_filter.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/search_history_store.dart';
import '../../player/providers/player_provider.dart';

extension SearchFilterMatch on SearchFilter {
  bool matchesFilter(SearchFilter other) =>
      type == other.type &&
      sortBy == other.sortBy &&
      duration == other.duration &&
      uploadDate == other.uploadDate;
}

class SearchState {
  final String query;
  final String submittedQuery;
  final List<String> suggestions;
  final List<String> history;
  final List<VideoItem> results;
  final SearchFilter filter;
  final bool isLoading;
  final bool showSuggestions;
  final bool hasSearched;
  final String? error;

  const SearchState({
    this.query = '',
    this.submittedQuery = '',
    this.suggestions = const [],
    this.history = const [],
    this.results = const [],
    this.filter = const SearchFilter(),
    this.isLoading = false,
    this.showSuggestions = true,
    this.hasSearched = false,
    this.error,
  });

  List<String> get matchingHistory {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return history;
    return history
        .where((item) => item.toLowerCase().contains(trimmed))
        .toList(growable: false);
  }

  List<String> get deduplicatedSuggestions {
    if (suggestions.isEmpty) return const [];
    final seen = matchingHistory
        .map((item) => item.trim().toLowerCase())
        .toSet();
    final unique = <String>[];
    for (final raw in suggestions) {
      final clean = raw.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) {
        unique.add(clean);
      }
    }
    return List.unmodifiable(unique);
  }

  SearchState copyWith({
    String? query,
    String? submittedQuery,
    List<String>? suggestions,
    List<String>? history,
    List<VideoItem>? results,
    SearchFilter? filter,
    bool? isLoading,
    bool? showSuggestions,
    bool? hasSearched,
    String? error,
    bool clearError = false,
  }) {
    return SearchState(
      query: query ?? this.query,
      submittedQuery: submittedQuery ?? this.submittedQuery,
      suggestions: suggestions ?? this.suggestions,
      history: history ?? this.history,
      results: results ?? this.results,
      filter: filter ?? this.filter,
      isLoading: isLoading ?? this.isLoading,
      showSuggestions: showSuggestions ?? this.showSuggestions,
      hasSearched: hasSearched ?? this.hasSearched,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class SearchNotifier extends StateNotifier<SearchState> {
  static const Duration suggestionDebounce = Duration(milliseconds: 200);

  final Ref _ref;
  Timer? _debounceTimer;
  int _suggestionGeneration = 0;
  int _searchGeneration = 0;
  int _historyGeneration = 0;

  SearchNotifier(this._ref) : super(const SearchState()) {
    loadHistory();
  }

  Future<void> loadHistory() async {
    final historyGen = _historyGeneration;
    try {
      final store = _ref.read(searchHistoryStoreProvider);
      final history = await store.getHistory();
      if (!mounted || historyGen != _historyGeneration) return;
      state = state.copyWith(history: history);
    } catch (_) {}
  }

  Future<void> _persistHistoryQuery(String clean) async {
    final historyGen = ++_historyGeneration;
    try {
      final store = _ref.read(searchHistoryStoreProvider);
      await store.addQuery(clean);
      final updatedHistory = await store.getHistory();
      if (!mounted || historyGen != _historyGeneration) return;
      state = state.copyWith(history: updatedHistory);
    } catch (_) {}
  }

  void _scheduleSuggestionsFetch(String query) {
    _debounceTimer?.cancel();
    final generation = ++_suggestionGeneration;
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(suggestions: const []);
      return;
    }

    _debounceTimer = Timer(suggestionDebounce, () async {
      try {
        final client = _ref.read(innertubeClientProvider);
        final suggestions = await client.getSearchSuggestions(trimmed);
        if (!mounted ||
            generation != _suggestionGeneration ||
            !state.showSuggestions ||
            state.query.trim() != trimmed) {
          return;
        }
        state = state.copyWith(suggestions: suggestions);
      } catch (_) {}
    });
  }

  void onQueryChanged(String query) {
    final trimmed = query.trim();
    if (!state.showSuggestions || state.isLoading) {
      _searchGeneration++;
    }
    final retainedSuggestions = trimmed.isEmpty
        ? const <String>[]
        : state.suggestions
            .where((s) => s.toLowerCase().contains(trimmed.toLowerCase()))
            .toList(growable: false);

    state = state.copyWith(
      query: query,
      showSuggestions: true,
      isLoading: false,
      // A draft temporarily hides the submitted search. Back must still
      // restore its Retry state, not turn a failure into empty results.
      clearError: !state.hasSearched || state.results.isNotEmpty,
      suggestions: retainedSuggestions,
    );
    _scheduleSuggestionsFetch(query);
  }

  void enterEditingMode([String? currentText]) {
    final effectiveQuery = currentText ?? state.query;
    if (!state.showSuggestions || state.isLoading) {
      _searchGeneration++;
    }
    final trimmed = effectiveQuery.trim();
    final retainedSuggestions = trimmed.isEmpty
        ? const <String>[]
        : state.suggestions
            .where((s) => s.toLowerCase().contains(trimmed.toLowerCase()))
            .toList(growable: false);

    state = state.copyWith(
      query: effectiveQuery,
      showSuggestions: true,
      isLoading: false,
      suggestions: retainedSuggestions,
    );
    _scheduleSuggestionsFetch(effectiveQuery);
  }

  void exitEditingMode() {
    if (!state.hasSearched || state.submittedQuery.isEmpty) return;
    _debounceTimer?.cancel();
    _suggestionGeneration++;
    state = state.copyWith(
      query: state.submittedQuery,
      showSuggestions: false,
      suggestions: const [],
    );
  }

  Future<void> performSearch(
    String query, {
    SearchFilter? filter,
    bool isRefresh = false,
    bool recordHistory = true,
  }) async {
    if (!mounted) return;
    final clean = query.trim();
    if (clean.isEmpty) return;

    _debounceTimer?.cancel();
    _suggestionGeneration++;
    final generation = ++_searchGeneration;

    final isNewQuery =
        state.submittedQuery.isNotEmpty &&
        clean.toLowerCase() != state.submittedQuery.toLowerCase();
    final effectiveFilter =
        filter ?? (isNewQuery ? const SearchFilter() : state.filter);
    final shouldRecordHistory = recordHistory && !isRefresh;
    final optimisticHistory = shouldRecordHistory
        ? <String>[
            clean,
            ...state.history.where((item) => item != clean),
          ]
        : state.history;

    state = state.copyWith(
      query: clean,
      submittedQuery: clean,
      filter: effectiveFilter,
      history: optimisticHistory,
      results: isRefresh ? state.results : const [],
      isLoading: !isRefresh,
      showSuggestions: false,
      hasSearched: isRefresh ? state.hasSearched : false,
      clearError: true,
      suggestions: const [],
    );

    final Future<void>? historyFuture = shouldRecordHistory
        ? _persistHistoryQuery(clean)
        : null;

    try {
      final client = _ref.read(innertubeClientProvider);
      final results = await client.search(clean, filter: effectiveFilter);
      if (!mounted || generation != _searchGeneration) return;
      state = state.copyWith(
        results: results,
        isLoading: false,
        showSuggestions: false,
        hasSearched: true,
        clearError: true,
      );
    } catch (e) {
      if (!mounted || generation != _searchGeneration) return;
      state = state.copyWith(
        results: isRefresh ? state.results : const [],
        isLoading: false,
        showSuggestions: false,
        hasSearched: true,
        error: e.toString(),
      );
    } finally {
      // Preserve the completion contract for callers that await persistence,
      // but publish results (including errors) without waiting for disk I/O.
      if (historyFuture != null) await historyFuture;
    }
  }

  Future<String?> refreshSearch() async {
    final target = state.submittedQuery.isNotEmpty
        ? state.submittedQuery
        : state.query;
    if (target.trim().isEmpty) return null;
    final expectedGeneration = _searchGeneration + 1;
    await performSearch(
      target,
      filter: state.filter,
      isRefresh: true,
      recordHistory: false,
    );
    if (!mounted || _searchGeneration != expectedGeneration) return null;
    return state.error;
  }

  Future<void> retrySearch() async {
    if (!mounted || state.showSuggestions || state.error == null) return;
    final target = state.submittedQuery.isNotEmpty
        ? state.submittedQuery
        : state.query;
    if (target.trim().isEmpty) return;
    await performSearch(
      target,
      filter: state.filter,
      recordHistory: false,
    );
  }

  Future<void> applyFilter(SearchFilter filter) async {
    // Taps can arrive before a chip rebuilds or disappears after Clear.
    // Compare with the live selection, not the one in the last frame.
    if (!mounted || state.showSuggestions || state.filter.matchesFilter(filter)) {
      return;
    }
    await performSearch(
      state.submittedQuery,
      filter: filter,
      recordHistory: false,
    );
  }

  Future<void> removeHistoryItem(String query) async {
    final historyGen = ++_historyGeneration;
    try {
      final store = _ref.read(searchHistoryStoreProvider);
      await store.removeQuery(query);
      final updated = await store.getHistory();
      if (!mounted || historyGen != _historyGeneration) return;
      state = state.copyWith(history: updated);
    } catch (_) {}
  }

  Future<void> clearHistory() async {
    final historyGen = ++_historyGeneration;
    try {
      final store = _ref.read(searchHistoryStoreProvider);
      await store.clearAll();
      if (!mounted || historyGen != _historyGeneration) return;
      state = state.copyWith(history: const []);
    } catch (_) {}
  }

  void clear() {
    _debounceTimer?.cancel();
    _suggestionGeneration++;
    _searchGeneration++;
    state = state.copyWith(
      query: '',
      submittedQuery: '',
      suggestions: const [],
      results: const [],
      filter: const SearchFilter(),
      isLoading: false,
      showSuggestions: true,
      hasSearched: false,
      clearError: true,
    );
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }
}

final searchProvider =
    StateNotifierProvider.autoDispose<SearchNotifier, SearchState>((ref) {
  return SearchNotifier(ref);
});
