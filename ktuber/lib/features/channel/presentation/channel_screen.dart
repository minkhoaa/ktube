import 'package:flutter/material.dart';
import '../../../core/player/viewport_idle_prefetcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/channel_detail.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import '../providers/channel_provider.dart';
import 'tabs/channel_home_tab.dart';
import 'tabs/channel_videos_tab.dart';
import 'tabs/channel_about_tab.dart';
import '../../feed/presentation/widgets/discovery_tabs.dart';
import '../../feed/presentation/widgets/pagination.dart';
import '../../player/presentation/widgets/related_videos_list.dart';
import '../../search/presentation/widgets/discovery_result_card.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
import '../../../core/innertube/models/search_result_item.dart';

final _subscribePending = StateProvider.family<bool, String>(
  (ref, id) => false,
);

class ChannelScreen extends ConsumerStatefulWidget {
  final String? channelId;
  final ChannelDetail? initialChannel;

  const ChannelScreen({super.key, this.channelId, this.initialChannel});

  @override
  ConsumerState<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends ConsumerState<ChannelScreen> {
  TabBar _buildTabs(KtuberPalette p) => TabBar(
    indicatorColor: p.navActiveIcon,
    indicator: UnderlineTabIndicator(
      borderSide: BorderSide(width: 2, color: p.navActiveIcon),
    ),
    indicatorSize: TabBarIndicatorSize.label,
    isScrollable: true,
    tabAlignment: TabAlignment.start,
    labelPadding: const EdgeInsets.symmetric(horizontal: 14),
    labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    labelColor: p.inkPrimary,
    unselectedLabelColor: p.inkSecondary,
    dividerColor: p.hairline,
    tabs: const [
      Tab(text: 'Trang chủ'),
      Tab(text: 'Video'),
      Tab(text: 'Shorts'),
      Tab(text: 'Danh sách phát'),
      Tab(text: 'Giới thiệu'),
    ],
  );

  void _showAbout(BuildContext context, double tabBarHeight) {
    DefaultTabController.of(context).animateTo(ChannelTab.about.index);
    final header = Scrollable.of(context).position;
    final scaler = MediaQuery.textScalerOf(context);
    final firstLines = 24 + 1.5 * (scaler.scale(16) + scaler.scale(14));
    final visibleBody =
        header.viewportDimension - header.extentAfter - tabBarHeight;
    if (visibleBody >= firstLines) return;
    final target = header.maxScrollExtent;
    if (target <= header.pixels) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      header.jumpTo(target);
    } else {
      header.animateTo(
        target,
        duration: kTabScrollDuration,
        curve: Curves.easeOut,
      );
    }
  }

  Widget _buildChannelTabContent(
    ChannelTab tab,
    ChannelDetail channel,
    ChannelState? source,
  ) {
    final active = source?.tab == tab;
    final page = channel.pages[tab];
    final notifier = source == null
        ? null
        : ref.read(channelProvider(widget.channelId!).notifier);
    final error = active ? source?.errorMessage : null;
    final loading = active && source?.isLoadingMore == true;
    final more = page?.continuationToken != null && active
        ? notifier?.loadMore
        : null;
    final availableSorts = ChannelSort.values.where(
      (sort) => channel.sorts.any(
        (chip) =>
            chip.token.trim().isNotEmpty &&
            (chip.label == sort.label || chip.label.toLowerCase() == sort.name),
      ),
    );
    final sort =
        tab == ChannelTab.videos &&
            notifier != null &&
            availableSorts.isNotEmpty
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final value in availableSorts)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: KtuberChoicePill(
                      label: value.label,
                      selected: source?.sort == value,
                      onSelected: () => notifier.sortVideos(value),
                    ),
                  ),
              ],
            ),
          )
        : null;
    if (active && source?.isLoading == true) {
      return Center(
        child: CircularProgressIndicator(color: context.palette.actionBg),
      );
    }
    if (error != null && source?.paginationError != true) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            children: [
              ?sort,
              const Text('Không thể tải nội dung kênh.'),
              TextButton(
                onPressed: notifier?.retry,
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }
    if (tab == ChannelTab.about) {
      return ChannelAboutTab(
        description: channel.description,
        subscriberCountText: channel.subscriberCountText,
        videosCountText: channel.videosCountText,
      );
    }
    if (tab == ChannelTab.playlists) {
      final items =
          page?.items
              .where((r) => r.type == SearchResultType.playlist)
              .toList() ??
          [];
      if (items.isEmpty && more == null) {
        return const Center(child: Text('Chưa có danh sách phát'));
      }
      return PageScroll(
        onMore: error == null ? more : null,
        child: ListView.builder(
          itemCount: items.length + (more == null ? 0 : 1),
          itemBuilder: (_, i) => i == items.length
              ? PageFooter(loading: loading, error: error, onMore: more!)
              : DiscoveryResultCard(item: items[i]),
        ),
      );
    }
    void warm(VideoItem v) =>
        ref.read(playerProvider.notifier).prefetchPointerDown(v);
    void play(VideoItem v) => _openVideo(context, v);
    if (tab == ChannelTab.home &&
        (page == null || channel.homeVideos.isEmpty && more == null)) {
      return ChannelHomeTab(
        videos: channel.homeVideos,
        onVideoTap: play,
        onVideoPointerDown: warm,
      );
    }
    final videos = switch (tab) {
      ChannelTab.home => channel.homeVideos,
      ChannelTab.shorts => channel.shortsVideos,
      _ => channel.uploadVideos,
    };
    if (videos.isEmpty && (page == null || more == null && sort == null)) {
      return ChannelVideosTab(
        videos: videos,
        onVideoTap: play,
        onVideoPointerDown: warm,
      );
    }
    return RelatedVideosList(
      videos: videos,
      onVideoTap: play,
      onVideoPointerDown: warm,
      header: page == null ? null : sort,
      prefetchVisible: tab == ChannelTab.videos,
      onMore: more,
      loading: loading,
      error: error,
    );
  }

  void _openVideo(BuildContext context, VideoItem video) {
    openWatch(context, ref, video);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final source = widget.initialChannel == null && widget.channelId != null
        ? ref.watch(channelProvider(widget.channelId!))
        : null;
    final effectiveChannel = widget.initialChannel ?? source?.channel;
    ref.watch(localSubscribedIdsProvider);

    if (effectiveChannel == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: source == null
              ? const Text('Không tìm thấy kênh')
              : source.isLoading
              ? CircularProgressIndicator(color: p.actionBg)
              : SingleChildScrollView(
                  child: Column(
                    children: [
                      const Text('Không thể tải thông tin kênh.'),
                      TextButton(
                        onPressed: () => ref
                            .read(channelProvider(widget.channelId!).notifier)
                            .loadChannel(widget.channelId!),
                        child: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }

    final pendingProvider = _subscribePending(effectiveChannel.channelId);
    final subscribePending = ref.watch(pendingProvider);
    final isSubscribed = ref
        .read(localSubscribedIdsProvider.notifier)
        .isChannelSubscribed(
          effectiveChannel.channelId,
          remoteHint: effectiveChannel.isSubscribed,
        );
    final tabs = _buildTabs(p);

    return DefaultTabController(
      length: ChannelTab.values.length,
      child: Scaffold(
        appBar: AppBar(
          surfaceTintColor: Colors.transparent,
          title: Text(
            effectiveChannel.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.inkPrimary, fontSize: 16),
          ),
        ),
        body: SafeArea(
          top: false,
          child: ViewportPrefetch(
            tabIndex: ChannelTab.videos.index,
            child: NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) {
                return [
                  if (effectiveChannel.bannerUrl?.isNotEmpty == true)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: AspectRatio(
                            aspectRatio: 6,
                            child: CachedNetworkImage(
                              imageUrl: effectiveChannel.bannerUrl!,
                              fit: BoxFit.cover,
                              placeholder: (_, _) =>
                                  ColoredBox(color: p.surfaceTonal),
                              errorWidget: (_, _, _) =>
                                  ColoredBox(color: p.surfaceTonal),
                            ),
                          ),
                        ),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 36,
                                backgroundColor: p.surfaceTonal,
                                foregroundImage:
                                    effectiveChannel.avatarUrl?.isNotEmpty ==
                                        true
                                    ? CachedNetworkImageProvider(
                                        effectiveChannel.avatarUrl!,
                                      )
                                    : null,
                                onForegroundImageError:
                                    effectiveChannel.avatarUrl?.isNotEmpty ==
                                        true
                                    ? (_, _) {}
                                    : null,
                                child: Icon(
                                  KtuberIcons.person,
                                  color: p.inkSecondary,
                                  size: 32,
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      effectiveChannel.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: p.inkPrimary,
                                        fontSize: 21,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.35,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    DefaultTextStyle(
                                      style: TextStyle(
                                        color: p.inkSecondary,
                                        fontSize: 12.5,
                                      ),
                                      child: Wrap(
                                        spacing: 5,
                                        runSpacing: 2,
                                        children: [
                                          if (effectiveChannel.channelId
                                              .startsWith('@'))
                                            Text(effectiveChannel.channelId),
                                          if (effectiveChannel
                                                  .subscriberCountText
                                                  ?.isNotEmpty ==
                                              true)
                                            Text(
                                              effectiveChannel
                                                  .subscriberCountText!,
                                            ),
                                          if (effectiveChannel
                                                  .videosCountText
                                                  ?.isNotEmpty ==
                                              true) ...[
                                            if (effectiveChannel
                                                    .subscriberCountText
                                                    ?.isNotEmpty ==
                                                true)
                                              const Text('·'),
                                            Text(
                                              effectiveChannel.videosCountText!,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (effectiveChannel.description?.trim().isNotEmpty ==
                              true)
                            Builder(
                              builder: (context) => InkWell(
                                onTap: () => _showAbout(
                                  context,
                                  tabs.preferredSize.height,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 48,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          effectiveChannel.description!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: p.inkSecondary,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                      Icon(
                                        KtuberIcons.chevronRight,
                                        color: p.inkPrimary,
                                        size: 20,
                                        semanticLabel: 'Giới thiệu',
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else
                            const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed:
                                  effectiveChannel.channelId.isEmpty ||
                                      subscribePending
                                  ? null
                                  : () async {
                                      final pending = ref.read(
                                        pendingProvider.notifier,
                                      );
                                      if (pending.state) return;
                                      pending.state = true;
                                      try {
                                        await ref
                                            .read(
                                              localSubscribedIdsProvider
                                                  .notifier,
                                            )
                                            .toggleSubscribe(
                                              SubscribedChannel(
                                                channelId:
                                                    effectiveChannel.channelId,
                                                title: effectiveChannel.title,
                                                avatarUrl:
                                                    effectiveChannel.avatarUrl,
                                              ),
                                              remoteHint:
                                                  effectiveChannel.isSubscribed,
                                            );
                                      } catch (e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                e is SubscriptionSyncException
                                                    ? e.toString()
                                                    : 'Không thể cập nhật đăng ký.',
                                              ),
                                            ),
                                          );
                                        }
                                      } finally {
                                        if (pending.mounted) {
                                          pending.state = false;
                                        }
                                      }
                                    },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isSubscribed
                                    ? p.surfaceTonal
                                    : p.actionBg,
                                minimumSize: const Size(48, 46),
                                foregroundColor: isSubscribed
                                    ? p.inkPrimary
                                    : p.actionFg,
                                side: BorderSide.none,
                                shape: const StadiumBorder(),
                                elevation: 0,
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (isSubscribed) ...[
                                    const Icon(KtuberIcons.bell, size: 18),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      isSubscribed ? 'Đã đăng ký' : 'Đăng ký',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverOverlapAbsorber(
                    handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                      context,
                    ),
                    sliver: SliverPersistentHeader(
                      pinned: true,
                      delegate: _SliverTabBarDelegate(tabs),
                    ),
                  ),
                ];
              },
              body: Padding(
                padding: EdgeInsets.only(top: tabs.preferredSize.height),
                child: DiscoveryTabs(
                  onSelected: (i) {
                    if (source != null &&
                        (effectiveChannel.endpoints.isNotEmpty ||
                            effectiveChannel.pages.isNotEmpty)) {
                      ref
                          .read(channelProvider(widget.channelId!).notifier)
                          .selectTab(ChannelTab.values[i]);
                    }
                  },
                  children: [
                    for (final tab in ChannelTab.values)
                      _buildChannelTabContent(tab, effectiveChannel, source),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SliverTabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar _tabBar;

  _SliverTabBarDelegate(this._tabBar);

  @override
  double get minExtent => _tabBar.preferredSize.height;

  @override
  double get maxExtent => _tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(color: context.palette.canvas, child: _tabBar);
  }

  @override
  bool shouldRebuild(_SliverTabBarDelegate oldDelegate) {
    return oldDelegate._tabBar != _tabBar;
  }
}
