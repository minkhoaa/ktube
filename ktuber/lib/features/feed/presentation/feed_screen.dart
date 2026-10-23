import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/feed_provider.dart';
import '../../player/providers/player_provider.dart';
import 'widgets/video_card.dart';

class FeedScreen extends ConsumerWidget {
  const FeedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feedAsync = ref.watch(feedProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: Row(
          children: const [
            Icon(Icons.play_circle_fill, color: Colors.red, size: 28),
            SizedBox(width: 8),
            Text(
              'KTuber',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 20,
                letterSpacing: -0.5,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.cast, color: Colors.white),
            onPressed: () {},
          ),
          IconButton(
            icon: const Icon(Icons.notifications_outlined, color: Colors.white),
            onPressed: () {},
          ),
        ],
      ),
      body: feedAsync.when(
        data: (videos) {
          if (videos.isEmpty) {
            return const Center(
              child: Text(
                'Không có video nào',
                style: TextStyle(color: Colors.white60),
              ),
            );
          }
          return RefreshIndicator(
            color: Colors.red,
            backgroundColor: const Color(0xFF212121),
            onRefresh: () async {
              ref.invalidate(feedProvider);
            },
            child: ListView.separated(
              padding: const EdgeInsets.only(bottom: 80),
              itemCount: videos.length,
              separatorBuilder: (context, index) => const Divider(
                color: Colors.black,
                height: 8,
                thickness: 8,
              ),
              itemBuilder: (context, index) {
                final video = videos[index];
                return VideoCard(
                  video: video,
                  onTap: () {
                    ref.read(playerProvider.notifier).playVideo(video);
                    ref.read(playerExpandedProvider.notifier).state = true;
                  },
                );
              },
            ),
          );
        },
        loading: () => const Center(
          child: CircularProgressIndicator(color: Colors.red),
        ),
        error: (err, stack) => Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 12),
              Text(
                'Lỗi tải trang chủ: $err',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => ref.invalidate(feedProvider),
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
