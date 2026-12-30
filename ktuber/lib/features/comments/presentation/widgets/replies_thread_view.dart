import 'package:flutter/material.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import '../../../../core/theme/yt_theme.dart';
import 'comment_tile.dart';

class RepliesThreadView extends StatelessWidget {
  final CommentThread? reply;
  final bool empty;
  final bool isLoading;
  final ValueChanged<Duration> onTimestampTap;
  final VoidCallback? onRetry, onMore;

  final ValueChanged<CommentThread>? onReply;
  final void Function(CommentThread, bool)? onVote;

  const RepliesThreadView({
    super.key,
    this.reply,
    this.empty = false,
    required this.isLoading,
    required this.onTimestampTap,
    this.onRetry,
    this.onMore,
    this.onReply,
    this.onVote,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reply = this.reply;
    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(left: 30, bottom: reply == null ? 12 : 0),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: p.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reply != null)
            CommentTile(
              key: ValueKey(reply.commentId),
              comment: reply,
              onTimestampTap: onTimestampTap,
              onReply: () => onReply?.call(reply),
              onVote: (down) => onVote?.call(reply, down),
            )
          else if (isLoading)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: p.actionBg,
                ),
              ),
            )
          else if (onMore != null)
            TextButton(
              onPressed: onMore,
              child: const Text('Xem thêm phản hồi'),
            )
          else if (onRetry != null || empty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Chưa thể hiển thị phản hồi.',
                    style: TextStyle(color: p.inkSecondary, fontSize: 13),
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
