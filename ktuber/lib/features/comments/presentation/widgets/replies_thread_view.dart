import 'package:flutter/material.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import 'comment_tile.dart';

class RepliesThreadView extends StatelessWidget {
  final List<CommentThread> replies;
  final bool isLoading;
  final ValueChanged<Duration> onTimestampTap;

  const RepliesThreadView({
    super.key,
    required this.replies,
    required this.isLoading,
    required this.onTimestampTap,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Padding(
        padding: EdgeInsets.only(left: 48.0, top: 8.0, bottom: 8.0),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white60),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(left: 36.0),
      child: Column(
        children: replies.map((reply) {
          return CommentTile(
            comment: reply,
            onTimestampTap: onTimestampTap,
          );
        }).toList(),
      ),
    );
  }
}
