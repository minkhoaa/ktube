import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';

class TrendingState {
  final List<VideoItem> trendingVideos;
  final List<VideoItem> musicChartsVideos;
  final String currentCountry;
  final bool isLoading;
  final String? errorMessage;

  const TrendingState({
    this.trendingVideos = const [],
    this.musicChartsVideos = const [],
    this.currentCountry = 'VN',
    this.isLoading = false,
    this.errorMessage,
  });

  TrendingState copyWith({
    List<VideoItem>? trendingVideos,
    List<VideoItem>? musicChartsVideos,
    String? currentCountry,
    bool? isLoading,
    String? errorMessage,
  }) {
    return TrendingState(
      trendingVideos: trendingVideos ?? this.trendingVideos,
      musicChartsVideos: musicChartsVideos ?? this.musicChartsVideos,
      currentCountry: currentCountry ?? this.currentCountry,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class TrendingNotifier extends StateNotifier<TrendingState> {
  final InnertubeClient _client;

  TrendingNotifier({required InnertubeClient client})
      : _client = client,
        super(const TrendingState()) {
    loadTrending();
  }

  Future<void> loadTrending({String? country}) async {
    final targetCountry = country ?? state.currentCountry;
    state = state.copyWith(isLoading: true, currentCountry: targetCountry);
    try {
      final videos = await _client.getHomeFeed();
      state = state.copyWith(
        trendingVideos: videos,
        musicChartsVideos: videos.reversed.toList(),
        isLoading: false,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  void setCountry(String country) {
    loadTrending(country: country);
  }
}

final trendingProvider = StateNotifierProvider<TrendingNotifier, TrendingState>((ref) {
  final client = ref.watch(innertubeClientProvider);
  return TrendingNotifier(client: client);
});
