import 'package:flutter/material.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import 'comment_tile.dart';

class RepliesThreadView extends StatelessWidget {
  final List<CommentThread> replies;
  final bool isLoading;
  final ValueChanged<Duration> onTimestampTap;
  final VoidCallback? onRetry, onMore;
  final Widget? composer;
  final ValueChanged<CommentThread>? onReply;
  final void Function(CommentThread, bool)? onVote;

  const RepliesThreadView({
    super.key,
    required this.replies,
    required this.isLoading,
    required this.onTimestampTap,
    this.onRetry,
    this.onMore,
    this.composer,
    this.onReply,
    this.onVote,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(left: 30, bottom: 12),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: Colors.white24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?composer,
          for (final reply in replies)
            CommentTile(
              key: ValueKey(reply.commentId),
              comment: reply,
              onTimestampTap: onTimestampTap,
              onReply: () => onReply?.call(reply),
              onVote: (down) => onVote?.call(reply, down),
            ),
          if (isLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white60,
                ),
              ),
            )
          else if (onMore != null)
            TextButton(
              onPressed: onMore,
              child: const Text('Xem thêm phản hồi'),
            )
          else if (onRetry != null || replies.isEmpty && composer == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Chưa thể hiển thị phản hồi.',
                    style: TextStyle(color: Color(0xffaaaaaa), fontSize: 13),
                  ),
                  if (onRetry != null)
                    TextButton(
                      onPressed: onRetry,
                      child: const Text('Thử lại'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
