import 'package:flutter/material.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import 'widgets/comment_tile.dart';

class CommentsBottomSheet extends StatelessWidget {
  final String commentCountText;
  final List<CommentThread> comments;
  final bool isLoading;
  final bool commentsDisabled;
  final ValueChanged<String> onSortChanged;
  final VoidCallback onLoadMore;
  final ValueChanged<Duration> onTimestampTap;

  const CommentsBottomSheet({
    super.key,
    required this.commentCountText,
    required this.comments,
    this.isLoading = false,
    this.commentsDisabled = false,
    required this.onSortChanged,
    required this.onLoadMore,
    required this.onTimestampTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.72,
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            // Header bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Text(
                    '$commentCountText bình luận',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.sort_rounded, color: Colors.white, size: 22),
                    color: const Color(0xFF2C2C2C),
                    onSelected: onSortChanged,
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'top',
                        child: Text('Bình luận hàng đầu', style: TextStyle(color: Colors.white)),
                      ),
                      const PopupMenuItem(
                        value: 'newest',
                        child: Text('Mới nhất trước', style: TextStyle(color: Colors.white)),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),

            // Body
            Expanded(
              child: commentsDisabled
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24.0),
                        child: Text(
                          'Tính năng bình luận đã bị tắt cho video này.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white60, fontSize: 14),
                        ),
                      ),
                    )
                  : comments.isEmpty && !isLoading
                      ? const Center(
                          child: Text(
                            'Chưa có bình luận nào.',
                            style: TextStyle(color: Colors.white60, fontSize: 14),
                          ),
                        )
                      : NotificationListener<ScrollNotification>(
                          onNotification: (scrollInfo) {
                            if (scrollInfo.metrics.pixels >= scrollInfo.metrics.maxScrollExtent * 0.85) {
                              onLoadMore();
                            }
                            return false;
                          },
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: comments.length + (isLoading ? 1 : 0),
                            separatorBuilder: (context, index) => const SizedBox(height: 4),
                            itemBuilder: (context, index) {
                              if (index == comments.length) {
                                return const Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(16.0),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.redAccent,
                                    ),
                                  ),
                                );
                              }
                              final comment = comments[index];
                              return CommentTile(
                                comment: comment,
                                onTimestampTap: onTimestampTap,
                              );
                            },
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
