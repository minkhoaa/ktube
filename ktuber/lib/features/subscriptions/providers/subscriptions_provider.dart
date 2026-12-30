import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/network_recovery.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/subscribed_channel.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/local_subscriptions_store.dart';
import '../../player/providers/player_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../history/providers/history_provider.dart';
import '../../auth/providers/auth_provider.dart';

final _age = RegExp(
  r'(\d+)\s+(giây|phút|giờ|ngày|tuần|tháng|năm|seconds?|minutes?|hours?|days?|weeks?|months?|years?)\s+(?:trước|ago)',
);
int _parsePublishedAgeSeconds(VideoItem v) {
  final text = v.publishedTime?.trim().toLowerCase() ?? '';
  if (v.isLive || text == 'vừa xong' || text == 'just now') return 0;
  if (text == 'hôm nay' || text == 'today') return 1;
  final match = _age.firstMatch(text);
  if (match == null) {
    final date = DateTime.tryParse(text);
    return date == null ? 1 << 50 : DateTime.now().difference(date).inSeconds;
  }
  final seconds = switch (match[2]) {
    'giây' || 'second' || 'seconds' => 1,
    'phút' || 'minute' || 'minutes' => 60,
    'giờ' || 'hour' || 'hours' => 3600,
    'ngày' || 'day' || 'days' => 86400,
    'tuần' || 'week' || 'weeks' => 604800,
    'tháng' || 'month' || 'months' => 2592000,
    _ => 31536000,
  };
  return int.parse(match[1]!) * seconds;
}

bool isToday(VideoItem v) {
  final date = DateTime.tryParse(v.publishedTime ?? '')?.toLocal();
  final now = DateTime.now();
  return date != null
      ? date.year == now.year && date.month == now.month && date.day == now.day
      : _parsePublishedAgeSeconds(v) < 86400;
}

bool isShortVideo(VideoItem video) {
  if (video.isShort) return true;
  if (!RegExp(r'^(?:\d+:){0,2}\d{1,2}$').hasMatch(video.duration)) return false;
  final seconds = video.duration
      .split(':')
      .fold<int>(0, (s, part) => s * 60 + int.parse(part));
  return seconds > 0 && seconds <= 60;
}

class SubscriptionSyncException implements Exception {
  @override
  String toString() => 'Đã lưu trên thiết bị nhưng chưa đồng bộ với YouTube.';
}

class SubscriptionsState {
  final List<SubscribedChannel> channels;
  final List<VideoItem> feedVideos;
  final Set<String> watchedIds;
  final bool isLoading;
  final bool isAuthenticated;
  final String? errorMessage;
  final bool isLoadingMore;
  final String? continuationToken;

  const SubscriptionsState({
    this.channels = const [],
    this.feedVideos = const [],
    this.watchedIds = const {},
    this.isLoading = false,
    this.isAuthenticated = false,
    this.errorMessage,
    this.isLoadingMore = false,
    this.continuationToken,
  });

  SubscriptionsState update({
    List<VideoItem>? videos,
    List<SubscribedChannel>? updatedChannels,
    Set<String>? watchedIds,
    bool? loading,
    bool more = false,
    String? error,
  }) => SubscriptionsState(
    channels: updatedChannels ?? channels,
    feedVideos: videos ?? feedVideos,
    watchedIds: watchedIds ?? this.watchedIds,
    isLoading: loading ?? isLoading,
    isAuthenticated: isAuthenticated,
    continuationToken: continuationToken,
    isLoadingMore: more,
    errorMessage: error,
  );
}

class LocalSubscribedIdsNotifier extends StateNotifier<Set<String>> {
  final LocalSubscriptionsStore _store;
  final InnertubeClient _client;
  final Set<String> _explicitlyUnsubscribed = <String>{};
  final Set<String> _remoteSubscribedIds = <String>{};
  List<SubscribedChannel> _remoteChannels = const [];
  int _remoteSyncGen = 0;
  late final Future<void> ready;

  final void Function()? onChanged;
  LocalSubscribedIdsNotifier({
    this.onChanged,
    required LocalSubscriptionsStore store,
    required InnertubeClient client,
  }) : _store = store,
       _client = client,
       super(const {}) {
    ready = _loadLocalSubscriptions();
  }

  List<SubscribedChannel> get remoteChannels => _remoteChannels;

  void invalidateRemoteChannels() {
    _remoteSyncGen++;
    _remoteChannels = const [];
  }

  Future<void> _loadLocalSubscriptions() async {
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
    } catch (_) {}
  }

  Future<void> syncFromYouTube() async {
    if (!_client.isAuthenticated) return;
    final gen = ++_remoteSyncGen;
    await ready;
    if (!mounted || gen != _remoteSyncGen || !_client.isAuthenticated) return;
    try {
      final channels = await _client.fetchAllSubscribedChannels();
      if (!mounted || gen != _remoteSyncGen || !_client.isAuthenticated) return;
      _remoteChannels = List.unmodifiable(channels);
      final remoteIds = channels
          .map((c) => c.channelId)
          .where((id) => id.isNotEmpty && !_explicitlyUnsubscribed.contains(id))
          .toSet();
      _remoteSubscribedIds
        ..clear()
        ..addAll(remoteIds);
      syncKnownSubscribedIds(remoteIds);
    } catch (_) {
      if (mounted && gen == _remoteSyncGen) rethrow;
    }
  }

  Future<void> clearRemoteSubscriptions() async {
    _remoteSyncGen++;
    _remoteSubscribedIds.clear();
    _remoteChannels = const [];
    _explicitlyUnsubscribed.clear();
    await ready;
    if (!mounted) return;
    try {
      final localChannels = await _store.getSubscriptions();
      if (!mounted) return;
      state = localChannels.map((c) => c.channelId).toSet();
    } catch (_) {
      if (mounted) state = const {};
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
      state = Set<String>.from(state)..remove(channelId);
    }
  }

  Future<void> toggleSubscribe(
    SubscribedChannel channel, {
    bool remoteHint = false,
  }) async {
    final alreadySubscribed =
        isChannelSubscribed(channel.channelId, remoteHint: remoteHint) ||
        await _store.isSubscribed(channel.channelId);
    final id = channel.channelId;
    if (alreadySubscribed) {
      await _store.removeSubscription(id);
    } else {
      await _store.addSubscription(channel);
    }
    if (!mounted) return;
    setSubscribedIdLocal(id, !alreadySubscribed);
    try {
      if (_client.isAuthenticated) {
        final ok = await (alreadySubscribed
            ? _client.unsubscribeChannel(id)
            : _client.subscribeChannel(id));
        if (!ok) throw SubscriptionSyncException();
      }
    } catch (_) {
      throw SubscriptionSyncException();
    } finally {
      if (mounted) onChanged?.call();
    }
  }
}

final _subscriptionRevision = StateProvider<int>((_) => 0);

final localSubscribedIdsProvider =
    StateNotifierProvider<LocalSubscribedIdsNotifier, Set<String>>((ref) {
      ref.watch(
        authProvider.select((auth) => (auth.isLoggedIn, auth.sessionRevision)),
      );
      final notifier = LocalSubscribedIdsNotifier(
        store: ref.watch(localSubscriptionsStoreProvider),
        client: ref.watch(innertubeClientProvider),
        onChanged: () => ref.read(_subscriptionRevision.notifier).state++,
      );
      ref.listen(
        settingsProvider.select((s) => s.contentCountry),
        (_, _) => notifier.invalidateRemoteChannels(),
      );
      return notifier;
    });

class SubscriptionsNotifier extends StateNotifier<SubscriptionsState> {
  final InnertubeClient _client;
  final LocalSubscriptionsStore _store;
  final LocalSubscribedIdsNotifier _ids;
  final bool _ownsIds;
  final Set<String> Function()? _watched;
  int _generation = 0;

  final RecoverySlot? recovery;
  SubscriptionsNotifier({
    this.recovery,
    required InnertubeClient client,
    required LocalSubscriptionsStore store,
    LocalSubscribedIdsNotifier? ids,
    Set<String> Function()? watched,
  }) : _client = client,
       _store = store,
       _ownsIds = ids == null,
       _ids = ids ?? LocalSubscribedIdsNotifier(store: store, client: client),
       _watched = watched,
       super(const SubscriptionsState()) {
    loadSubscriptions();
  }

  @override
  void dispose() {
    if (_ownsIds) _ids.dispose();
    super.dispose();
  }

  void refreshWatched() {
    final watched = _watched?.call() ?? const <String>{};
    if (setEquals(watched, state.watchedIds)) return;
    state = state.update(
      watchedIds: Set.unmodifiable(watched),
      updatedChannels: _annotateChannelsWithUnreadStatus(
        state.channels,
        state.feedVideos,
        watched,
      ),
      more: state.isLoadingMore,
      error: state.errorMessage,
    );
  }

  List<SubscribedChannel> _annotateChannelsWithUnreadStatus(
    Iterable<SubscribedChannel> channels,
    List<VideoItem> videos,
    Set<String> watched,
  ) {
    final fresh = videos
        .where((v) => isToday(v) && !watched.contains(v.id))
        .map((v) => v.channelId)
        .toSet();
    return [
      for (final channel in channels)
        SubscribedChannel(
          channelId: channel.channelId,
          title: channel.title,
          avatarUrl: channel.avatarUrl,
          hasNewVideos: fresh.contains(channel.channelId),
        ),
    ];
  }

  void _publishSubscriptionsState(
    Iterable<SubscribedChannel> channels,
    List<VideoItem> videos,
    String? token, {
    String? error,
  }) {
    final watched = _watched?.call() ?? const <String>{};
    final byId = <String, SubscribedChannel>{
      if (_client.isAuthenticated)
        for (final v in videos)
          if (v.channelId?.isNotEmpty == true)
            v.channelId!: SubscribedChannel(
              channelId: v.channelId!,
              title: v.author,
              avatarUrl: v.channelAvatarUrl,
            ),
      for (final c in channels) c.channelId: c,
    }..removeWhere((id, _) => _ids._explicitlyUnsubscribed.contains(id));
    state = SubscriptionsState(
      isAuthenticated: _client.isAuthenticated,
      watchedIds: Set.unmodifiable(watched),
      channels: _annotateChannelsWithUnreadStatus(byId.values, videos, watched),
      feedVideos: videos
          .where((v) => !_ids._explicitlyUnsubscribed.contains(v.channelId))
          .toList(),
      continuationToken: token,
      errorMessage: error,
    );
    _ids.syncKnownSubscribedIds(byId.keys.toSet());
  }

  Future<void> loadSubscriptions() async {
    final gen = ++_generation;
    final attempt = recovery?.begin();
    state = SubscriptionsState(
      isLoading: true,
      isAuthenticated: _client.isAuthenticated,
    );
    final channels = <SubscribedChannel>[];
    try {
      final local = await _store.getSubscriptions();
      if (!mounted || gen != _generation) return;
      channels.addAll(local);
      if (local.isNotEmpty) {
        state = SubscriptionsState(
          channels: local,
          isLoading: true,
          isAuthenticated: _client.isAuthenticated,
        );
      }
      final remote = _client.isAuthenticated
          ? await _client.getSubscriptionsFeedPage()
          : null;
      if (!mounted || gen != _generation) return;
      if (_client.isAuthenticated) {
        var allRemoteChannels = _ids.remoteChannels;
        if (allRemoteChannels.isEmpty) {
          try {
            allRemoteChannels = await _client.fetchAllSubscribedChannels();
          } catch (_) {
            allRemoteChannels = const [];
          }
          if (!mounted || gen != _generation) return;
        }
        if (allRemoteChannels.isNotEmpty) {
          channels.insertAll(0, allRemoteChannels);
        }
      }
      if (remote != null) channels.insertAll(0, remote.channels);
      if (remote != null && (remote.items.isNotEmpty || local.isEmpty)) {
        _publishSubscriptionsState(
          channels,
          remote.items,
          remote.continuationToken,
        );
        return;
      }
      final videos = <VideoItem>[];
      Object? failure;
      final seen = <String>{};
      for (var i = 0; i < local.length; i += 4) {
        await Future.wait(
          local.skip(i).take(4).map((channel) async {
            try {
              final page = await _client.getChannelTabPage(channel.channelId);
              for (final video in page.videos) {
                if (seen.add(video.id)) {
                  videos.add(
                    video.withChannel(
                      id: channel.channelId,
                      name: channel.title,
                      avatar: channel.avatarUrl,
                    ),
                  );
                }
              }
            } catch (e) {
              if (failure == null || !isTransportFailure(e)) failure = e;
            }
          }),
        );
        if (!mounted || gen != _generation) return;
      }
      final ages = {for (final v in videos) v.id: _parsePublishedAgeSeconds(v)};
      videos.sort((a, b) => ages[a.id]!.compareTo(ages[b.id]!));
      if (failure != null) {
        attempt?.failed(
          failure!,
          loadSubscriptions,
          when: () => mounted && gen == _generation,
        );
      }
      _publishSubscriptionsState(
        channels,
        videos,
        remote?.continuationToken,
        error: failure?.toString(),
      );
    } catch (e) {
      if (mounted && gen == _generation) {
        attempt?.failed(
          e,
          loadSubscriptions,
          when: () => mounted && gen == _generation,
        );
        _publishSubscriptionsState(channels, [], null, error: e.toString());
      }
    }
  }

  Future<void> loadMore() async {
    final token = state.continuationToken;
    if (token == null || state.isLoadingMore || state.isLoading) return;
    final gen = _generation;
    final attempt = recovery?.begin();
    state = state.update(more: true);
    try {
      final next = await _client.getSubscriptionsFeedPage(continuation: token);
      if (!mounted || gen != _generation) return;
      final merged = PagedResult(
        items: state.feedVideos,
        continuationToken: token,
      ).append(next, (v) => v.id);
      _publishSubscriptionsState(
        [...state.channels, ...next.channels],
        merged.items,
        merged.continuationToken,
      );
    } catch (e) {
      if (mounted && gen == _generation) {
        attempt?.failed(
          e,
          loadMore,
          when: () =>
              mounted && gen == _generation && state.continuationToken == token,
        );
        state = state.update(error: e.toString());
      }
    }
  }

  void Function() hide(VideoItem video) {
    final gen = _generation;
    final index = state.feedVideos.indexOf(video);
    void replace(List<VideoItem> videos) {
      state = state.update(
        videos: videos,
        more: state.isLoadingMore,
        error: state.errorMessage,
      );
    }

    replace([...state.feedVideos]..remove(video));
    return () {
      if (mounted &&
          gen == _generation &&
          index >= 0 &&
          !state.feedVideos.contains(video)) {
        replace(
          [...state.feedVideos]
            ..insert(index.clamp(0, state.feedVideos.length), video),
        );
      }
    };
  }

  Future<void> toggleSubscribe(SubscribedChannel channel) async {
    try {
      await _ids.toggleSubscribe(channel);
    } finally {
      if (_ownsIds && mounted) await loadSubscriptions();
    }
  }
}

final subscriptionsProvider =
    StateNotifierProvider<SubscriptionsNotifier, SubscriptionsState>((ref) {
      ref.watch(
        authProvider.select((auth) => (auth.isLoggedIn, auth.sessionRevision)),
      );
      final notifier = SubscriptionsNotifier(
        recovery: RecoverySlot(ref),
        client: ref.watch(innertubeClientProvider),
        store: ref.watch(localSubscriptionsStoreProvider),
        ids: ref.watch(localSubscribedIdsProvider.notifier),
        watched: () => ref
            .read(historyProvider)
            .items
            .map((item) => item.video.id)
            .toSet(),
      );
      ref.listen(
        historyProvider.select((history) => history.items),
        (_, _) => notifier.refreshWatched(),
      );
      ref.listen(
        requestCountryProvider,
        (_, _) => notifier.loadSubscriptions(),
      );
      ref.listen(_subscriptionRevision, (_, _) => notifier.loadSubscriptions());
      return notifier;
    });
