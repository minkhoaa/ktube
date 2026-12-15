import 'package:flutter/material.dart';
import '../../../core/player/viewport_idle_prefetcher.dart';
import '../../../core/innertube/models/search_result_item.dart';
import '../../feed/presentation/widgets/pagination.dart';
import 'widgets/discovery_result_card.dart';
import '../../history/presentation/confirm_clear_history.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/search_filter.dart';
import '../../feed/presentation/widgets/video_card.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../providers/search_provider.dart';
import 'widgets/search_filter_bottom_sheet.dart';
import 'widgets/search_history_view.dart';

class SearchScreen extends ConsumerStatefulWidget {
  final String? initialQuery;
  const SearchScreen({super.key, this.initialQuery});

  // Multiple tabs and Watch can each have a live Search route.
  static Widget session({String? initialQuery}) => ProviderScope(
    overrides: [searchProvider.overrideWith(SearchNotifier.new)],
    child: SearchScreen(initialQuery: initialQuery),
  );

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  PageStorageBucket _resultPosition = PageStorageBucket();

  @override
  void initState() {
    super.initState();
    final query = widget.initialQuery;
    if (query != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submitSearch(query);
      });
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  // Focus alone can be Tab traversal. Only an explicit tap or an actual
  // edit should replace results and cancel any pending search.
  void _handleSearchBarTap() {
    if (!ref.read(searchProvider).showSuggestions) {
      ref.read(searchProvider.notifier).enterEditingMode(_controller.text);
      _focusNode.requestFocus();
    }
  }

  void _cancelEditingToResults() {
    final submitted = ref.read(searchProvider).submittedQuery;
    if (submitted.isEmpty) return;
    FocusScope.of(context).unfocus();
    _controller.value = TextEditingValue(
      text: submitted,
      selection: TextSelection.collapsed(offset: submitted.length),
    );
    ref.read(searchProvider.notifier).exitEditingMode();
  }

  void _fillQueryWithoutSubmit(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focusNode.requestFocus();
    ref.read(searchProvider.notifier).onQueryChanged(text);
  }

  void _submitSearch(String rawQuery) {
    final clean = rawQuery.trim();
    if (clean.isEmpty) {
      _focusNode.requestFocus();
      return;
    }
    _controller.value = TextEditingValue(
      text: clean,
      selection: TextSelection.collapsed(offset: clean.length),
    );
    FocusScope.of(context).unfocus();
    ref.read(searchProvider.notifier).performSearch(clean);
  }

  void _clearSearch() {
    _controller.clear();
    ref.read(searchProvider.notifier).clear();
    _focusNode.requestFocus();
  }

  void _openFilterSheet(BuildContext context) {
    FocusScope.of(context).unfocus();
    final searchNotifier = ref.read(searchProvider.notifier);
    final currentFilter = ref.read(searchProvider).filter;

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SearchFilterBottomSheet(
        currentFilter: currentFilter,
        onFilterApplied: (newFilter) {
          searchNotifier.applyFilter(newFilter);
        },
      ),
    );
  }

  Widget _buildSuggestionsBody(SearchState searchState) {
    if (searchState.query.trim().isEmpty) {
      return SearchHistoryView(
        history: searchState.history,
        onSelectQuery: _submitSearch,
        onInsertQuery: _fillQueryWithoutSubmit,
        onDeleteQuery: (query) {
          ref.read(searchProvider.notifier).removeHistoryItem(query);
        },
        onClearAll: () async {
          if (await confirmClearHistory(
                context,
                'Xóa toàn bộ lịch sử tìm kiếm?',
              ) &&
              mounted) {
            await ref.read(searchProvider.notifier).clearHistory();
          }
        },
      );
    }

    final matchedHistory = searchState.matchingHistory;
    final liveSuggestions = searchState.deduplicatedSuggestions;
    final totalCount = matchedHistory.length + liveSuggestions.length;

    if (totalCount == 0) {
      return const SizedBox.shrink();
    }

    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: totalCount,
      itemBuilder: (context, index) {
        final isHistoryItem = index < matchedHistory.length;
        final text = isHistoryItem
            ? matchedHistory[index]
            : liveSuggestions[index - matchedHistory.length];

        return SearchSuggestionTile(
          text: text,
          query: searchState.query,
          onTap: () => _submitSearch(text),
          onInsert: () => _fillQueryWithoutSubmit(text),
          onDelete: isHistoryItem
              ? () => ref.read(searchProvider.notifier).removeHistoryItem(text)
              : null,
        );
      },
    );
  }

  Widget _buildResultsBody(BuildContext context, SearchState searchState) {
    if (searchState.isLoading) {
      return const _SearchSkeleton();
    }

    if (searchState.error != null && searchState.results.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.error_outline,
                color: Color(0xFFFF0033),
                size: 48,
              ),
              const SizedBox(height: 12),
              Text(
                'Lỗi tìm kiếm: ${searchState.error}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFF0033),
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  ref.read(searchProvider.notifier).retrySearch();
                },
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }

    if (searchState.results.isEmpty && searchState.continuationToken == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.search_off_rounded,
                color: Colors.white38,
                size: 56,
              ),
              const SizedBox(height: 12),
              const Text(
                'Không tìm thấy kết quả',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Hãy thử từ khóa khác hoặc điều chỉnh bộ lọc',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFAAAAAA), fontSize: 13),
              ),
              if (searchState.filter.hasActiveFilters) ...[
                const SizedBox(height: 16),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white30),
                  ),
                  onPressed: () {
                    ref
                        .read(searchProvider.notifier)
                        .applyFilter(const SearchFilter());
                  },
                  child: const Text('Đặt lại bộ lọc'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final notifier = ref.read(searchProvider.notifier);
    return ViewportPrefetch(
      canPrefetch: () {
        final current = ref.read(searchProvider);
        return !current.showSuggestions &&
            !current.isLoading &&
            current.results == searchState.results;
      },
      child: PageScroll(
        onMore:
            searchState.continuationToken != null && searchState.error == null
            ? notifier.loadMore
            : null,
        child: RefreshIndicator(
          color: const Color(0xFFFF0033),
          backgroundColor: const Color(0xFF212121),
          onRefresh: () async {
            final error = await ref
                .read(searchProvider.notifier)
                .refreshSearch();
            if (error != null && context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text('Không thể làm mới kết quả: $error'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
          child: ListView.separated(
            key: const PageStorageKey<String>('search-results'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 80),
            itemCount:
                searchState.results.length +
                (searchState.continuationToken == null ? 0 : 1),
            separatorBuilder: (context, index) => const Divider(
              color: Color(0xFF0F0F0F),
              height: 8,
              thickness: 8,
            ),
            itemBuilder: (context, index) {
              if (index == searchState.results.length) {
                return PageFooter(
                  loading: searchState.isLoadingMore,
                  error: searchState.error,
                  onMore: notifier.loadMore,
                );
              }
              final result = searchState.results[index];
              if (result.type != SearchResultType.video) {
                return DiscoveryResultCard(item: result);
              }
              final video = result.video!;
              return ViewportPrefetchVideo(
                key: ValueKey(result.key),
                video: video,
                child: VideoCard(
                  onHide: () => notifier.hide(result),
                  video: video,
                  onPointerDown: () {
                    ref
                        .read(playerProvider.notifier)
                        .prefetchPointerDown(video);
                  },
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    openWatch(context, ref, video);
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep one result offset while the user edits a draft. Drop it on a
    // new submission/filter, even when the response arrives in one frame.
    ref.listen(searchProvider.select((s) => s.isLoading), (_, loading) {
      if (loading) _resultPosition = PageStorageBucket();
    });
    final searchState = ref.watch(searchProvider);
    final canCancelEditing =
        searchState.showSuggestions &&
        searchState.hasSearched &&
        searchState.submittedQuery.isNotEmpty;

    return PopScope(
      canPop: !canCancelEditing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canCancelEditing) {
          _cancelEditingToResults();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F0F0F),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F0F0F),
          elevation: 0,
          scrolledUnderElevation: 0,
          leadingWidth: 44,
          centerTitle: false,
          toolbarHeight: (MediaQuery.textScalerOf(context).scale(15) * 1.6 + 12)
              .clamp(56.0, double.infinity),
          titleSpacing: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            tooltip: 'Quay lại',
            onPressed: () {
              if (canCancelEditing) {
                _cancelEditingToResults();
              } else {
                Navigator.of(context).maybePop();
              }
            },
          ),
          title: Padding(
            padding: EdgeInsets.only(
              right: searchState.showSuggestions ? 12 : 4,
            ),
            child: Container(
              constraints: const BoxConstraints(minHeight: 38),
              decoration: BoxDecoration(
                color: const Color(0xFF222222),
                borderRadius: BorderRadius.circular(20),
              ),
              alignment: Alignment.center,
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (context, value, _) {
                  return TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    autofocus: widget.initialQuery == null,
                    textInputAction: TextInputAction.search,
                    textAlignVertical: TextAlignVertical.center,
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                    cursorColor: const Color(0xFFFF0033),
                    decoration: InputDecoration(
                      hintText: 'Tìm kiếm trên KTuber...',
                      hintStyle: const TextStyle(
                        color: Color(0xFFAAAAAA),
                        fontSize: 15,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.only(left: 16, right: 8),
                      suffixIconConstraints: const BoxConstraints(
                        minWidth: 44,
                        maxWidth: 44,
                        minHeight: 44,
                        maxHeight: 44,
                      ),
                      suffixIcon: value.text.isNotEmpty
                          ? IconButton(
                              key: const ValueKey('search_clear_button'),
                              icon: const Icon(
                                Icons.clear,
                                color: Colors.white70,
                                size: 20,
                              ),
                              tooltip: 'Xóa',
                              padding: EdgeInsets.zero,
                              onPressed: _clearSearch,
                            )
                          : null,
                    ),
                    onTap: _handleSearchBarTap,
                    onChanged: (text) {
                      ref.read(searchProvider.notifier).onQueryChanged(text);
                    },
                    onSubmitted: _submitSearch,
                  );
                },
              ),
            ),
          ),
          actions: [
            if (!searchState.showSuggestions)
              IconButton(
                key: const ValueKey('search_filter_button'),
                tooltip: searchState.filter.hasActiveFilters
                    ? 'Bộ lọc tìm kiếm (đang áp dụng)'
                    : 'Bộ lọc tìm kiếm',
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.tune, color: Colors.white),
                    if (searchState.filter.hasActiveFilters)
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          key: const ValueKey('search_filter_active_dot'),
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: Color(0xFFFF0033),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
                onPressed: () => _openFilterSheet(context),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: searchState.showSuggestions
              ? _buildSuggestionsBody(searchState)
              : LayoutBuilder(
                  builder: (context, bounds) {
                    // During IME dismissal the available landscape height can
                    // briefly fall below a single row. Keep results mounted.
                    final showRail =
                        bounds.maxHeight >=
                        72 + MediaQuery.textScalerOf(context).scale(14) * 1.6;
                    return Column(
                      children: [
                        if (showRail)
                          _QuickFilters(
                            current: searchState.filter,
                            onChanged: ref
                                .read(searchProvider.notifier)
                                .applyFilter,
                          ),
                        Expanded(
                          child: PageStorage(
                            key: ObjectKey(_resultPosition),
                            bucket: _resultPosition,
                            child: _buildResultsBody(context, searchState),
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _QuickFilters extends StatelessWidget {
  const _QuickFilters({required this.current, required this.onChanged});
  final SearchFilter current;
  final ValueChanged<SearchFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final presets = {
      'Tất cả': const SearchFilter(),
      'Video': current.copyWith(type: SearchContentType.video),
      'Shorts': current.copyWith(type: SearchContentType.shorts),
      'Kênh': current.copyWith(type: SearchContentType.channel),
      'Mới nhất': current.copyWith(sortBy: SearchSortBy.uploadDate),
    };

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final preset in presets.entries)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: _chip(context, preset.key, preset.value),
            ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String label, SearchFilter preset) {
    final selected = current.matchesFilter(preset);
    return ChoiceChip(
      selected: selected,
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: selected ? const Color(0xFF0F0F0F) : const Color(0xFFF1F1F1),
      ),
      showCheckmark: false,
      side: BorderSide.none,
      selectedColor: const Color(0xFFF1F1F1),
      backgroundColor: const Color(0xFF272727),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      onSelected: (_) => onChanged(preset),
    );
  }
}

class _SearchSkeleton extends StatefulWidget {
  const _SearchSkeleton();

  @override
  State<_SearchSkeleton> createState() => _SearchSkeletonState();
}

class _SearchSkeletonState extends State<_SearchSkeleton>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sweep.stop();
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const placeholder = Color(0xFF272727);
    final cards = ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      itemBuilder: (context, index) => const Column(
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(color: placeholder),
          ),
          Padding(
            padding: EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(radius: 18, backgroundColor: placeholder),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ColoredBox(
                        color: placeholder,
                        child: SizedBox(height: 14, width: double.infinity),
                      ),
                      SizedBox(height: 8),
                      FractionallySizedBox(
                        widthFactor: .6,
                        child: ColoredBox(
                          color: placeholder,
                          child: SizedBox(height: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      label: 'Đang tìm kiếm',
      liveRegion: true,
      container: true,
      excludeSemantics: true,
      child: MediaQuery.disableAnimationsOf(context)
          ? cards
          : AnimatedBuilder(
              animation: _sweep,
              child: cards,
              builder: (context, child) {
                final x = _sweep.value * 4 - 2;
                return ShaderMask(
                  blendMode: BlendMode.srcATop,
                  shaderCallback: (bounds) => LinearGradient(
                    begin: Alignment(x - .8, -.1),
                    end: Alignment(x + .8, .1),
                    colors: const [
                      Colors.transparent,
                      Color(0x17FFFFFF),
                      Colors.transparent,
                    ],
                  ).createShader(bounds),
                  child: child,
                );
              },
            ),
    );
  }
}
