import 'dart:async';

import '../../auth/providers/incognito_mode_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/network_recovery.dart';
import '../../../core/innertube/models/search_filter.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/innertube/models/search_result_item.dart';
import '../../../core/storage/search_history_store.dart';
import '../../player/providers/player_provider.dart';

extension SearchFilterMatch on SearchFilter {
  bool matchesFilter(SearchFilter other) =>
      type == other.type &&
      sortBy == other.sortBy &&
      duration == other.duration &&
      uploadDate == other.uploadDate &&
      liveOnly == other.liveOnly;
}

class SearchState {
  final String query;
  final String submittedQuery;
  final List<String> suggestions;
  final List<String> history;
  final PagedResult<SearchResultItem> page;
  List<SearchResultItem> get results => page.items;
  String? get continuationToken => page.continuationToken;
  final bool isLoadingMore;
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
    this.page = const PagedResult(items: []),
    this.isLoadingMore = false,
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
    PagedResult<SearchResultItem>? page,
    bool? isLoadingMore,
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
      page: page ?? this.page,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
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
  late final _recovery = RecoverySlot(_ref);
  Timer? _debounceTimer;
  int _suggestionGeneration = 0;
  int _searchGeneration = 0;
  int _resultGeneration = 0;
  int _historyGeneration = 0;

  SearchNotifier(this._ref) : super(const SearchState()) {
    _ref.listen(incognitoModeProvider, (_, _) => clear());
    _ref.listen(requestCountryProvider, (_, _) {
      final previous = state;
      clear();
      if (previous.showSuggestions) {
        onQueryChanged(previous.query);
      } else {
        unawaited(
          performSearch(
            previous.submittedQuery,
            filter: previous.filter,
            recordHistory: false,
          ),
        );
      }
    });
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
    if (_ref.read(incognitoModeProvider)) return;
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
      isLoadingMore: false,
      clearError: !state.hasSearched,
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
      isLoadingMore: false,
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
    final attempt = _recovery.begin();
    if (!isRefresh) _resultGeneration++;

    final isNewQuery =
        state.submittedQuery.isNotEmpty &&
        clean.toLowerCase() != state.submittedQuery.toLowerCase();
    final effectiveFilter =
        filter ?? (isNewQuery ? const SearchFilter() : state.filter);
    final shouldRecordHistory =
        recordHistory && !isRefresh && !_ref.read(incognitoModeProvider);
    final optimisticHistory = shouldRecordHistory
        ? <String>[clean, ...state.history.where((item) => item != clean)]
        : state.history;

    state = state.copyWith(
      query: clean,
      submittedQuery: clean,
      filter: effectiveFilter,
      history: optimisticHistory,
      page: isRefresh ? state.page : const PagedResult(items: []),
      isLoadingMore: isRefresh,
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
      final results = await client.searchPage(clean, filter: effectiveFilter);
      if (!mounted || generation != _searchGeneration) return;
      if (isRefresh) _recordResultChange(results);
      state = state.copyWith(
        page: results,
        isLoadingMore: false,
        isLoading: false,
        showSuggestions: false,
        hasSearched: true,
        clearError: true,
      );
    } catch (e) {
      if (!mounted || generation != _searchGeneration) return;
      attempt.failed(
        e,
        () => performSearch(
          clean,
          filter: effectiveFilter,
          isRefresh: isRefresh,
          recordHistory: false,
        ),
        when: () =>
            mounted &&
            generation == _searchGeneration &&
            !state.showSuggestions,
      );
      state = state.copyWith(
        isLoadingMore: false,
        isLoading: false,
        showSuggestions: false,
        hasSearched: true,
        error: e.toString(),
      );
    } finally {
      if (historyFuture != null) await historyFuture;
    }
  }

  Future<void> loadMore() async {
    final token = state.continuationToken;
    if (token == null ||
        state.showSuggestions ||
        state.isLoading ||
        state.isLoadingMore) {
      return;
    }
    final generation = _searchGeneration;
    final attempt = _recovery.begin();
    state = state.copyWith(isLoadingMore: true, clearError: true);
    try {
      final next = await _ref
          .read(innertubeClientProvider)
          .searchPage(
            state.submittedQuery,
            filter: state.filter,
            continuation: token,
          );
      if (!mounted || generation != _searchGeneration) return;
      final page = state.page.append(next, (item) => item.key);
      _recordResultChange(page);
      state = state.copyWith(page: page, isLoadingMore: false);
    } catch (e) {
      if (mounted && generation == _searchGeneration) {
        attempt.failed(
          e,
          loadMore,
          when: () =>
              mounted &&
              generation == _searchGeneration &&
              !state.showSuggestions &&
              state.continuationToken == token,
        );
        state = state.copyWith(isLoadingMore: false, error: e.toString());
      }
    }
  }

  void _recordResultChange(PagedResult<SearchResultItem> page) {
    final previous = state.results;
    if (previous.length != page.items.length ||
        Iterable<int>.generate(
          previous.length,
        ).any((i) => previous[i].key != page.items[i].key)) {
      _resultGeneration++;
    }
  }

  void Function() hide(SearchResultItem item) {
    final generation = _resultGeneration;
    final index = state.results.indexOf(item);
    void replace(List<SearchResultItem> items) {
      state = state.copyWith(
        page: PagedResult(
          items: items,
          continuationToken: state.continuationToken,
        ),
      );
    }

    replace([...state.results]..remove(item));
    return () {
      if (mounted &&
          generation == _resultGeneration &&
          index >= 0 &&
          !state.results.any((result) => result.key == item.key)) {
        replace(
          [...state.results]
            ..insert(index.clamp(0, state.results.length), item),
        );
      }
    };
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
    await performSearch(target, filter: state.filter, recordHistory: false);
  }

  Future<void> applyFilter(SearchFilter filter) async {
    if (!mounted ||
        state.showSuggestions ||
        state.filter.matchesFilter(filter)) {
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
    _resultGeneration++;
    state = state.copyWith(
      query: '',
      submittedQuery: '',
      suggestions: const [],
      page: const PagedResult(items: []),
      isLoadingMore: false,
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
