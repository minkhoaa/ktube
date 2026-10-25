import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../channel/presentation/channel_screen.dart';
import '../../feed/presentation/widgets/video_card.dart';
import '../../player/providers/player_provider.dart';
import '../providers/subscriptions_provider.dart';
import 'widgets/subscribed_channels_carousel.dart';

class SubscriptionsScreen extends ConsumerWidget {
  const SubscriptionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subState = ref.watch(subscriptionsProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: const Text(
          'Kênh đăng ký',
          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ),
      body: subState.isLoading && subState.feedVideos.isEmpty
          ? const Center(child: CircularProgressIndicator(color: Colors.redAccent))
          : !subState.isAuthenticated
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.subscriptions_outlined, color: Colors.white38, size: 64),
                        const SizedBox(height: 16),
                        const Text(
                          'Đăng nhập để xem video từ các kênh bạn đăng ký',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: () {},
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                          child: const Text('Đăng nhập Google'),
                        ),
                      ],
                    ),
                  ),
                )
              : CustomScrollView(
                  slivers: [
                    // Top Channels Carousel
                    SliverToBoxAdapter(
                      child: SubscribedChannelsCarousel(
                        channels: subState.channels,
                        onChannelTap: (ch) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ChannelScreen(channelId: ch.channelId),
                            ),
                          );
                        },
                      ),
                    ),
                    const SliverToBoxAdapter(
                      child: Divider(color: Colors.white12, height: 1),
                    ),

                    // Subscription Videos Feed
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final video = subState.feedVideos[index];
                          return VideoCard(
                            video: video,
                            onTap: () {
                              ref.read(playerProvider.notifier).playVideo(video);
                            },
                          );
                        },
                        childCount: subState.feedVideos.length,
                      ),
                    ),
                  ],
                ),
    );
  }
}
