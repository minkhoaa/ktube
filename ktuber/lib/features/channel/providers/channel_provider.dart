import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/channel_detail.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';

enum ChannelSort {
  latest('Mới nhất'),
  popular('Phổ biến'),
  oldest('Cũ nhất');

  const ChannelSort(this.label);
  final String label;
}

class ChannelState {
  final ChannelDetail? channel;
  final ChannelTab tab;
  final ChannelSort sort;
  final bool isLoading;
  final bool isLoadingMore;
  final bool paginationError;
  final String? errorMessage;

  const ChannelState({
    this.channel,
    this.tab = ChannelTab.home,
    this.sort = ChannelSort.latest,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.paginationError = false,
    this.errorMessage,
  });

  ChannelState update({
    ChannelDetail? channel,
    ChannelTab? tab,
    ChannelSort? sort,
    bool loading = false,
    bool more = false,
    bool paginationError = false,
    String? error,
  }) => ChannelState(
    channel: channel ?? this.channel,
    tab: tab ?? this.tab,
    sort: sort ?? this.sort,
    isLoading: loading,
    isLoadingMore: more,
    paginationError: paginationError,
    errorMessage: error,
  );
}

class ChannelNotifier extends StateNotifier<ChannelState> {
  final InnertubeClient _client;
  int _generation = 0;
  ChannelNotifier({required InnertubeClient client})
    : _client = client,
      super(const ChannelState());

  Future<void> loadChannel(String channelId) async {
    final gen = ++_generation;
    state = const ChannelState(isLoading: true);
    try {
      final detail = await _client.fetchChannel(channelId);
      if (!mounted || gen != _generation) return;
      state = ChannelState(channel: detail);
      await selectTab(ChannelTab.home);
    } catch (e) {
      if (mounted && gen == _generation) {
        state = state.update(error: e.toString());
      }
    }
  }

  Future<void> selectTab(ChannelTab tab) async {
    ++_generation;
    state = state.update(tab: tab);
    final channel = state.channel;
    if (channel == null ||
        channel.pages.containsKey(tab) ||
        !channel.endpoints.containsKey(tab)) {
      return;
    }
    await _fetch();
  }

  Future<void> sortVideos(ChannelSort sort) async {
    if (state.tab != ChannelTab.videos || state.sort == sort) return;
    // Don't paginate the previous sort if the new request fails or is cancelled.
    final channel = state.channel!;
    state = state.update(
      sort: sort,
      channel: channel.copyWith(
        pages: {...channel.pages}..remove(ChannelTab.videos),
        uploadVideos: const [],
      ),
    );
    await _fetch();
  }

  Future<void> loadMore() => _fetch(more: true);
  Future<void> retry() => _fetch();

  Future<void> _fetch({bool more = false}) async {
    final channel = state.channel;
    final tab = state.tab;
    final sort = state.sort;
    final previous = channel?.pages[tab];
    if (channel == null ||
        state.isLoading ||
        state.isLoadingMore ||
        (more && previous?.continuationToken == null)) {
      return;
    }
    final gen = ++_generation;
    state = state.update(loading: !more, more: more);
    try {
      final endpoint = channel.endpoints[tab];
      String? cursor = more ? previous!.continuationToken : null;
      if (!more && tab == ChannelTab.videos && sort != ChannelSort.latest) {
        cursor = channel.sorts
            .where(
              (c) =>
                  c.label == sort.label || c.label.toLowerCase() == sort.name,
            )
            .firstOrNull
            ?.token;
        if (cursor == null) {
          throw StateError('Kênh này không hỗ trợ cách sắp xếp đã chọn.');
        }
      }
      final next = await _client.getChannelTabPage(
        endpoint?.browseId ?? channel.channelId,
        tab: tab,
        params: endpoint?.params,
        continuation: cursor,
      );
      if (!mounted || gen != _generation) return;
      final page = more ? previous!.append(next, (item) => item.key) : next;
      final videos = page.items
          .map((item) => item.video)
          .whereType<VideoItem>()
          .toList();
      state = state.update(
        channel: channel.copyWith(
          pages: {...channel.pages, tab: page},
          homeVideos: tab == ChannelTab.home ? videos : null,
          uploadVideos: tab == ChannelTab.videos ? videos : null,
          shortsVideos: tab == ChannelTab.shorts ? videos : null,
          sorts:
              tab == ChannelTab.videos &&
                  sort == ChannelSort.latest &&
                  next.chips.isNotEmpty
              ? next.chips
              : null,
          description: tab == ChannelTab.about ? next.description : null,
        ),
      );
    } catch (e) {
      if (mounted && gen == _generation) {
        state = state.update(error: e.toString(), paginationError: more);
      }
    }
  }
}

final channelProvider = StateNotifierProvider.autoDispose
    .family<ChannelNotifier, ChannelState, String>(
      (ref, channelId) =>
          ChannelNotifier(client: ref.watch(innertubeClientProvider))
            ..loadChannel(channelId),
    );
