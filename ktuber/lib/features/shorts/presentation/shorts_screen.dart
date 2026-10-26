import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/shorts_provider.dart';
import '../../comments/presentation/comments_bottom_sheet.dart';
import '../../comments/providers/comments_provider.dart';
import '../../player/providers/player_provider.dart';
import 'widgets/shorts_video_card.dart';

class ShortsScreen extends ConsumerStatefulWidget {
  const ShortsScreen({super.key});

  @override
  ConsumerState<ShortsScreen> createState() => _ShortsScreenState();
}

class _ShortsScreenState extends ConsumerState<ShortsScreen> {
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shortsState = ref.watch(shortsProvider);

    if (shortsState.isLoading && shortsState.items.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(color: Colors.redAccent),
        ),
      );
    }

    if (shortsState.items.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.video_collection_outlined, color: Colors.white38, size: 48),
              const SizedBox(height: 12),
              const Text(
                'Không tìm thấy video Shorts nào',
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => ref.read(shortsProvider.notifier).loadFeed(),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: PageView.builder(
        controller: _pageController,
        scrollDirection: Axis.vertical,
        itemCount: shortsState.items.length,
        onPageChanged: (index) {
          ref.read(shortsProvider.notifier).setIndex(index);
        },
        itemBuilder: (context, index) {
          final item = shortsState.items[index];
          final isCurrent = index == shortsState.currentIndex;

          return ShortsVideoCard(
            item: item,
            isPlaying: shortsState.isPlaying,
            isCurrent: isCurrent,
            onTogglePlay: () {
              ref.read(shortsProvider.notifier).togglePlay();
            },
            onLike: () {
              ref.read(shortsProvider.notifier).toggleLike(index);
            },
            onComments: () async {
              final client = ref.read(innertubeClientProvider);
              try {
                final watchNext = await client.fetchWatchNext(item.videoId);
                if (context.mounted && watchNext.commentContinuationToken != null) {
                  ref.read(commentsProvider.notifier).loadInitialComments(watchNext.commentContinuationToken!);
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (ctx) {
                      return Consumer(
                        builder: (context, ref, _) {
                          final commentsState = ref.watch(commentsProvider);
                          return CommentsBottomSheet(
                            commentCountText: watchNext.commentCount != null ? '${watchNext.commentCount}' : '0',
                            comments: commentsState.comments,
                            isLoading: commentsState.isLoading,
                            onSortChanged: (_) {},
                            onLoadMore: () {
                              ref.read(commentsProvider.notifier).loadMore();
                            },
                            onTimestampTap: (_) => Navigator.pop(ctx),
                          );
                        },
                      );
                    },
                  );
                }
              } catch (_) {}
            },
            onShare: () {},
          );
        },
      ),
    );
  }
}
