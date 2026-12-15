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

/// Lightweight local-only subscribed channel IDs notifier.
/// Reads exclusively from [LocalSubscriptionsStore] so watching it from
/// VideoPlayerView or ChannelScreen NEVER triggers [InnertubeClient.getHomeFeed].
class LocalSubscribedIdsNotifier extends StateNotifier<Set<String>> {
  final LocalSubscriptionsStore _store;
  final InnertubeClient _client;
  final Set<String> _explicitlyUnsubscribed = <String>{};

  LocalSubscribedIdsNotifier({
    required LocalSubscriptionsStore store,
    required InnertubeClient client,
  }) : _store = store,
       _client = client,
       super(const {}) {
    _loadLocal();
  }

  Future<void> _loadLocal() async {
    try {
      final localChannels = await _store.getSubscriptions();
      if (!mounted) return;
      final localIds = localChannels
          .map((c) => c.channelId)
          .where((id) => !_explicitlyUnsubscribed.contains(id));
      final merged = {...state, ...localIds};
      if (merged.length != state.length) {
        state = merged;
      }
    } catch (_) {
      // Keep current state when local storage is unavailable.
    }
  }

  bool isChannelSubscribed(String channelId, {bool remoteHint = false}) {
    if (state.contains(channelId)) return true;
    if (_explicitlyUnsubscribed.contains(channelId)) return false;
    return remoteHint;
  }

  void syncKnownSubscribedIds(Set<String> ids) {
    if (!mounted) return;
    final filtered = ids.where((id) => !_explicitlyUnsubscribed.contains(id));
    final merged = {...state, ...filtered};
    if (merged.length != state.length || !merged.containsAll(state)) {
      state = merged;
    }
  }

  void setSubscribedIdLocal(String channelId, bool subscribed) {
    if (!mounted) return;
    if (subscribed) {
      _explicitlyUnsubscribed.remove(channelId);
      if (!state.contains(channelId)) {
        state = {...state, channelId};
      }
    } else {
      _explicitlyUnsubscribed.add(channelId);
      if (state.contains(channelId)) {
        state = Set<String>.from(state)..remove(channelId);
      }
    }
  }

  Future<void> toggleSubscribe(
    SubscribedChannel channel, {
    bool remoteHint = false,
  }) async {
    final alreadySubscribed =
        isChannelSubscribed(channel.channelId, remoteHint: remoteHint) ||
        await _store.isSubscribed(channel.channelId);
    if (alreadySubscribed) {
      _explicitlyUnsubscribed.add(channel.channelId);
      await _store.removeSubscription(channel.channelId);
      if (!mounted) return;
      final updated = Set<String>.from(state)..remove(channel.channelId);
      state = updated;
      if (_client.isAuthenticated) {
        try {
          await _client.unsubscribeChannel(channel.channelId);
        } catch (_) {
          // Keep optimistic local state when offline.
        }
      }
    } else {
      _explicitlyUnsubscribed.remove(channel.channelId);
      await _store.addSubscription(channel);
      if (!mounted) return;
      state = {...state, channel.channelId};
      if (_client.isAuthenticated) {
        try {
          await _client.subscribeChannel(channel.channelId);
        } catch (_) {
          // Keep optimistic local state when offline.
        }
      }
    }
  }
}

final localSubscribedIdsProvider =
    StateNotifierProvider<LocalSubscribedIdsNotifier, Set<String>>((ref) {
      final store = ref.watch(localSubscriptionsStoreProvider);
      final client = ref.watch(innertubeClientProvider);
      return LocalSubscribedIdsNotifier(store: store, client: client);
    });

class SubscriptionsNotifier extends StateNotifier<SubscriptionsState> {
  final InnertubeClient _client;
  final LocalSubscriptionsStore _store;
  final void Function(Set<String> ids)? _onIdsLoaded;
  final void Function(String channelId, bool subscribed)? _onChannelToggled;

  SubscriptionsNotifier({
    required InnertubeClient client,
    required LocalSubscriptionsStore store,
    void Function(Set<String> ids)? onIdsLoaded,
    void Function(String channelId, bool subscribed)? onChannelToggled,
  }) : _client = client,
       _store = store,
       _onIdsLoaded = onIdsLoaded,
       _onChannelToggled = onChannelToggled,
       super(const SubscriptionsState()) {
    loadSubscriptions();
  }

  Future<void> syncFromLocalStore(Set<String> activeIds) async {
    try {
      final localChannels = await _store.getSubscriptions();
      if (!mounted) return;
      final channelsById = <String, SubscribedChannel>{
        for (final channel in state.channels)
          if (activeIds.contains(channel.channelId)) channel.channelId: channel,
        for (final channel in localChannels)
          if (activeIds.contains(channel.channelId)) channel.channelId: channel,
      };
      state = state.copyWith(channels: channelsById.values.toList());
    } catch (_) {
      // Non-fatal if local store is unavailable.
    }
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
      if (!mounted) return;
      state = state.copyWith(
        channels: channelsById.values.toList(),
        feedVideos: videos,
        isLoading: false,
        isAuthenticated: _client.isAuthenticated,
      );
      _onIdsLoaded?.call(channelsById.keys.toSet());
    } catch (e) {
      final localChannels = await _store.getSubscriptions();
      if (!mounted) return;
      state = state.copyWith(
        channels: localChannels,
        isLoading: false,
        isAuthenticated: _client.isAuthenticated,
        errorMessage: e.toString(),
      );
      _onIdsLoaded?.call(localChannels.map((c) => c.channelId).toSet());
    }
  }

  Future<void> toggleSubscribe(SubscribedChannel channel) async {
    final alreadySubscribed =
        state.channels.any((item) => item.channelId == channel.channelId) ||
        await _store.isSubscribed(channel.channelId);
    if (alreadySubscribed) {
      await _store.removeSubscription(channel.channelId);
      if (!mounted) return;
      state = state.copyWith(
        channels: state.channels
            .where((item) => item.channelId != channel.channelId)
            .toList(),
      );
      _onChannelToggled?.call(channel.channelId, false);
      if (_client.isAuthenticated) {
        try {
          await _client.unsubscribeChannel(channel.channelId);
        } catch (_) {
          // Keep the optimistic local state when synchronization is offline.
        }
      }
    } else {
      await _store.addSubscription(channel);
      if (!mounted) return;
      final channels = [...state.channels, channel];
      state = state.copyWith(channels: channels);
      _onChannelToggled?.call(channel.channelId, true);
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
      final notifier = SubscriptionsNotifier(
        client: client,
        store: store,
        onIdsLoaded: (ids) => ref
            .read(localSubscribedIdsProvider.notifier)
            .syncKnownSubscribedIds(ids),
        onChannelToggled: (channelId, subscribed) => ref
            .read(localSubscribedIdsProvider.notifier)
            .setSubscribedIdLocal(channelId, subscribed),
      );
      ref.listen<Set<String>>(localSubscribedIdsProvider, (previous, next) {
        if (previous != next) {
          notifier.syncFromLocalStore(next);
        }
      });
      return notifier;
    });
