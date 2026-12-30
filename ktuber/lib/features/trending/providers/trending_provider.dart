import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/network_recovery.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';

class TrendingState {
  final Map<TrendingTab, PagedResult<VideoItem>> pages;
  final TrendingTab tab;
  final String currentCountry;
  final bool isLoading;
  final bool isLoadingMore;
  final String? errorMessage;

  const TrendingState({
    this.pages = const {},
    this.tab = TrendingTab.now,
    this.currentCountry = 'VN',
    this.isLoading = false,
    this.isLoadingMore = false,
    this.errorMessage,
  });

  List<VideoItem> get trendingVideos => pages[TrendingTab.now]?.items ?? [];
  List<VideoItem> get musicChartsVideos =>
      pages[TrendingTab.music]?.items ?? [];
}

class TrendingNotifier extends StateNotifier<TrendingState> {
  final InnertubeClient _client;
  int _generation = 0;
  final RecoverySlot? recovery;
  TrendingNotifier({
    this.recovery,
    required InnertubeClient client,
    String initialCountry = 'VN',
  }) : _client = client,
       super(TrendingState(currentCountry: initialCountry)) {
    loadTrending();
  }

  Future<void> loadTrending({
    String? country,
    TrendingTab? tab,
    bool more = false,
  }) async {
    final region = country ?? state.currentCountry;
    final category = tab ?? state.tab;
    final pages = region == state.currentCountry
        ? state.pages
        : <TrendingTab, PagedResult<VideoItem>>{};
    final previous = pages[category];
    if (more &&
        (previous?.continuationToken == null ||
            state.isLoadingMore ||
            state.isLoading)) {
      return;
    }
    final generation = ++_generation;
    final attempt = recovery?.begin();
    if (tab != null && previous != null && !more) {
      state = TrendingState(
        currentCountry: region,
        tab: category,
        pages: pages,
      );
      return;
    }
    state = TrendingState(
      currentCountry: region,
      tab: category,
      pages: pages,
      isLoading: !more,
      isLoadingMore: more,
    );
    try {
      final page = await _client.getTrendingPage(
        country: region,
        tab: category,
        continuation: more ? previous!.continuationToken : null,
      );
      if (!mounted || generation != _generation) return;
      state = TrendingState(
        currentCountry: region,
        tab: category,
        pages: {
          ...pages,
          category: more ? previous!.append(page, (v) => v.id) : page,
        },
      );
    } catch (e) {
      if (mounted && generation == _generation) {
        attempt?.failed(
          e,
          more ? loadMore : () => loadTrending(),
          when: () =>
              mounted &&
              generation == _generation &&
              state.currentCountry == region &&
              state.tab == category,
        );
        state = TrendingState(
          currentCountry: region,
          tab: category,
          pages: pages,
          errorMessage: e.toString(),
        );
      }
    }
  }

  bool _countryOverridden = false;

  void setCountry(String country) {
    _countryOverridden = true;
    loadTrending(country: country);
  }

  void followCountry(String country) {
    if (!_countryOverridden && country != state.currentCountry) {
      loadTrending(country: country);
    }
  }

  Future<void> loadMore() => loadTrending(more: true);
}

final trendingRouteScopeProvider = Provider<void>((ref) {}, dependencies: []);

final trendingProvider =
    StateNotifierProvider.autoDispose<TrendingNotifier, TrendingState>((ref) {
      final notifier = TrendingNotifier(
        client: ref.watch(innertubeClientProvider),
        initialCountry: ref.read(requestCountryProvider),
        recovery: RecoverySlot(ref),
      );
      ref.listen(
        requestCountryProvider,
        (_, code) => notifier.followCountry(code),
      );
      return notifier;
    }, dependencies: [trendingRouteScopeProvider]);
