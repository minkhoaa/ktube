import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/subscribed_channel.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';

class SubscriptionsState {
  final List<SubscribedChannel> channels;
  final List<VideoItem> feedVideos;
  final bool isLoading;
  final bool isAuthenticated;
  final String? errorMessage;

  const SubscriptionsState({
    this.channels = const [],
    this.feedVideos = const [],
    this.isLoading = false,
    this.isAuthenticated = false,
    this.errorMessage,
  });

  SubscriptionsState copyWith({
    List<SubscribedChannel>? channels,
    List<VideoItem>? feedVideos,
    bool? isLoading,
    bool? isAuthenticated,
    String? errorMessage,
  }) {
    return SubscriptionsState(
      channels: channels ?? this.channels,
      feedVideos: feedVideos ?? this.feedVideos,
      isLoading: isLoading ?? this.isLoading,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class SubscriptionsNotifier extends StateNotifier<SubscriptionsState> {
  final InnertubeClient _client;

  SubscriptionsNotifier({required InnertubeClient client})
      : _client = client,
        super(const SubscriptionsState()) {
    loadSubscriptions();
  }

  Future<void> loadSubscriptions() async {
    state = state.copyWith(isLoading: true);
    try {
      final videos = await _client.getHomeFeed();
      final channels = [
        const SubscribedChannel(
          channelId: 'UC_sample',
          title: 'Kênh Đăng Ký',
          hasNewVideos: true,
        ),
      ];
      state = state.copyWith(
        channels: channels,
        feedVideos: videos,
        isLoading: false,
        isAuthenticated: true,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }
}

final subscriptionsProvider = StateNotifierProvider<SubscriptionsNotifier, SubscriptionsState>((ref) {
  final client = ref.watch(innertubeClientProvider);
  return SubscriptionsNotifier(client: client);
});
