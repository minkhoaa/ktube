import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/channel_detail.dart';
import '../../player/providers/player_provider.dart';

class ChannelState {
  final ChannelDetail? channel;
  final bool isLoading;
  final String? errorMessage;

  const ChannelState({
    this.channel,
    this.isLoading = false,
    this.errorMessage,
  });

  ChannelState copyWith({
    ChannelDetail? channel,
    bool? isLoading,
    String? errorMessage,
  }) {
    return ChannelState(
      channel: channel ?? this.channel,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class ChannelNotifier extends StateNotifier<ChannelState> {
  final InnertubeClient _client;

  ChannelNotifier({required InnertubeClient client})
      : _client = client,
        super(const ChannelState());

  Future<void> loadChannel(String channelId) async {
    state = state.copyWith(isLoading: true);
    try {
      final detail = await _client.fetchChannel(channelId);
      state = state.copyWith(channel: detail, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  void toggleSubscribe() {
    if (state.channel != null) {
      final updated = state.channel!.copyWith(isSubscribed: !state.channel!.isSubscribed);
      state = state.copyWith(channel: updated);
    }
  }
}

final channelProvider = StateNotifierProvider.family<ChannelNotifier, ChannelState, String>((ref, channelId) {
  final client = ref.watch(innertubeClientProvider);
  final notifier = ChannelNotifier(client: client);
  notifier.loadChannel(channelId);
  return notifier;
});
