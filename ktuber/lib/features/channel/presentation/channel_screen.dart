import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/channel_detail.dart';
import '../../player/providers/player_provider.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';
import '../providers/channel_provider.dart';
import 'tabs/channel_home_tab.dart';
import 'tabs/channel_videos_tab.dart';
import 'tabs/channel_about_tab.dart';

class ChannelScreen extends ConsumerStatefulWidget {
  final String? channelId;
  final ChannelDetail? initialChannel;

  const ChannelScreen({
    super.key,
    this.channelId,
    this.initialChannel,
  });

  @override
  ConsumerState<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends ConsumerState<ChannelScreen> {

  @override
  Widget build(BuildContext context) {
    final effectiveChannel = widget.initialChannel ??
        (widget.channelId != null ? ref.watch(channelProvider(widget.channelId!)).channel : null);
    final subscriptions = ref.watch(subscriptionsProvider);

    if (effectiveChannel == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF0F0F0F),
        body: Center(
          child: CircularProgressIndicator(color: Colors.redAccent),
        ),
      );
    }

    final isSubscribed = subscriptions.channels.any((channel) => channel.channelId == effectiveChannel.channelId) ||
        (subscriptions.channels.isEmpty && effectiveChannel.isSubscribed);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F0F0F),
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) {
            return [
              SliverAppBar(
                expandedHeight: effectiveChannel.bannerUrl != null ? 140 : 80,
                pinned: true,
                backgroundColor: const Color(0xFF0F0F0F),
                title: Text(
                  effectiveChannel.title,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
                flexibleSpace: effectiveChannel.bannerUrl != null
                    ? FlexibleSpaceBar(
                        background: CachedNetworkImage(
                          imageUrl: effectiveChannel.bannerUrl!,
                          fit: BoxFit.cover,
                          errorWidget: (context, url, error) => Container(color: Colors.white10),
                        ),
                      )
                    : null,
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
                            radius: 32,
                            backgroundColor: Colors.white12,
                            backgroundImage: effectiveChannel.avatarUrl != null
                                ? CachedNetworkImageProvider(effectiveChannel.avatarUrl!)
                                : null,
                            child: effectiveChannel.avatarUrl == null
                                ? const Icon(Icons.person, color: Colors.white70, size: 32)
                                : null,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  effectiveChannel.title,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (effectiveChannel.subscriberCountText != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    effectiveChannel.subscriberCountText!,
                                    style: const TextStyle(color: Colors.white60, fontSize: 13),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () {
                            ref.read(subscriptionsProvider.notifier).toggleSubscribe(
                                  SubscribedChannel(
                                    channelId: effectiveChannel.channelId,
                                    title: effectiveChannel.title,
                                    avatarUrl: effectiveChannel.avatarUrl,
                                  ),
                                );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isSubscribed ? Colors.white12 : Colors.white,
                            foregroundColor: isSubscribed ? Colors.white : Colors.black,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            elevation: 0,
                          ),
                          child: Text(
                            isSubscribed ? 'Đã đăng ký' : 'Đăng ký',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPersistentHeader(
                pinned: true,
                delegate: _SliverTabBarDelegate(
                  const TabBar(
                    indicatorColor: Colors.white,
                    labelColor: Colors.white,
                    unselectedLabelColor: Colors.white60,
                    tabs: [
                      Tab(text: 'Trang chủ'),
                      Tab(text: 'Video'),
                      Tab(text: 'Giới thiệu'),
                    ],
                  ),
                ),
              ),
            ];
          },
          body: TabBarView(
            children: [
              ChannelHomeTab(
                videos: effectiveChannel.homeVideos.isNotEmpty
                    ? effectiveChannel.homeVideos
                    : effectiveChannel.uploadVideos,
                onVideoTap: (v) => ref.read(playerProvider.notifier).playVideo(v),
              ),
              ChannelVideosTab(
                videos: effectiveChannel.uploadVideos,
                onVideoTap: (v) => ref.read(playerProvider.notifier).playVideo(v),
              ),
              ChannelAboutTab(
                description: effectiveChannel.description,
                subscriberCountText: effectiveChannel.subscriberCountText,
                videosCountText: effectiveChannel.videosCountText,
              ),
            ],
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
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      color: const Color(0xFF0F0F0F),
      child: _tabBar,
    );
  }

  @override
  bool shouldRebuild(_SliverTabBarDelegate oldDelegate) {
    return false;
  }
}
