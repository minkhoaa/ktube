import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/subscribed_channel.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/local_subscriptions_store.dart';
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
  final LocalSubscriptionsStore _store;

  SubscriptionsNotifier({
    required InnertubeClient client,
    required LocalSubscriptionsStore store,
  }) : _client = client,
       _store = store,
       super(const SubscriptionsState()) {
    loadSubscriptions();
  }

  Future<void> loadSubscriptions() async {
    state = state.copyWith(isLoading: true);
    try {
      final videos = await _client.getHomeFeed();
      final localChannels = await _store.getSubscriptions();
      var remoteChannels = <SubscribedChannel>[];
      if (_client.isAuthenticated) {
        try {
          remoteChannels = await _client.fetchSubscribedChannels();
        } catch (_) {
          // Local subscriptions remain available when remote sync is unavailable.
        }
      }
      final channelsById = <String, SubscribedChannel>{
        for (final channel in remoteChannels) channel.channelId: channel,
        for (final channel in localChannels) channel.channelId: channel,
      };
      state = state.copyWith(
        channels: channelsById.values.toList(),
        feedVideos: videos,
        isLoading: false,
        isAuthenticated: _client.isAuthenticated,
      );
    } catch (e) {
      final localChannels = await _store.getSubscriptions();
      state = state.copyWith(
        channels: localChannels,
        isLoading: false,
        isAuthenticated: _client.isAuthenticated,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> toggleSubscribe(SubscribedChannel channel) async {
    final alreadySubscribed =
        state.channels.any((item) => item.channelId == channel.channelId) ||
        await _store.isSubscribed(channel.channelId);
    if (alreadySubscribed) {
      await _store.removeSubscription(channel.channelId);
      state = state.copyWith(
        channels: state.channels
            .where((item) => item.channelId != channel.channelId)
            .toList(),
      );
      if (_client.isAuthenticated) {
        try {
          await _client.unsubscribeChannel(channel.channelId);
        } catch (_) {
          // Keep the optimistic local state when synchronization is offline.
        }
      }
    } else {
      await _store.addSubscription(channel);
      final channels = [...state.channels, channel];
      state = state.copyWith(channels: channels);
      if (_client.isAuthenticated) {
        try {
          await _client.subscribeChannel(channel.channelId);
        } catch (_) {
          // Keep the optimistic local state when synchronization is offline.
        }
      }
    }
  }
}

final subscriptionsProvider =
    StateNotifierProvider<SubscriptionsNotifier, SubscriptionsState>((ref) {
      final client = ref.watch(innertubeClientProvider);
      final store = ref.watch(localSubscriptionsStoreProvider);
      return SubscriptionsNotifier(client: client, store: store);
    });
