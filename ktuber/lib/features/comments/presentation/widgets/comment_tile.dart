import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/comment_thread.dart';

class CommentTile extends StatelessWidget {
  final CommentThread comment;
  final ValueChanged<Duration> onTimestampTap;
  final VoidCallback? onToggleReplies;
  final bool isRepliesExpanded;

  const CommentTile({
    super.key,
    required this.comment,
    required this.onTimestampTap,
    this.onToggleReplies,
    this.isRepliesExpanded = false,
  });

  Duration? _parseTimestamp(String timestamp) {
    try {
      final parts = timestamp.split(':').map((p) => int.parse(p)).toList();
      if (parts.length == 2) {
        return Duration(minutes: parts[0], seconds: parts[1]);
      } else if (parts.length == 3) {
        return Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]);
      }
    } catch (_) {}
    return null;
  }

  List<InlineSpan> _buildFormattedTextSpans(String text) {
    final List<InlineSpan> spans = [];
    final regex = RegExp(r'\b(?:(\d{1,2}):)?(\d{1,2}):(\d{2})\b');
    int lastMatchEnd = 0;

    for (final match in regex.allMatches(text)) {
      if (match.start > lastMatchEnd) {
        spans.add(TextSpan(
          text: text.substring(lastMatchEnd, match.start),
          style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4),
        ));
      }

      final tsString = match.group(0)!;
      final duration = _parseTimestamp(tsString);

      spans.add(TextSpan(
        text: tsString,
        style: const TextStyle(
          color: Colors.lightBlueAccent,
          fontSize: 13,
          fontWeight: FontWeight.bold,
          decoration: TextDecoration.underline,
        ),
        recognizer: TapGestureRecognizer()
          ..onTap = () {
            if (duration != null) {
              onTimestampTap(duration);
            }
          },
      ));

      lastMatchEnd = match.end;
    }

    if (lastMatchEnd < text.length) {
      spans.add(TextSpan(
        text: text.substring(lastMatchEnd),
        style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4),
      ));
    }

    return spans;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Author Avatar
          CircleAvatar(
            radius: 16,
            backgroundColor: Colors.white12,
            backgroundImage: comment.authorAvatarUrl != null
                ? CachedNetworkImageProvider(comment.authorAvatarUrl!)
                : null,
            child: comment.authorAvatarUrl == null
                ? const Icon(Icons.person, color: Colors.white70, size: 18)
                : null,
          ),
          const SizedBox(width: 12),

          // Content
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Author row & badges
                Row(
                  children: [
                    Text(
                      comment.authorName,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (comment.isChannelOwner) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'Chủ kênh',
                          style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Text(
                      comment.publishedTimeText,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),

                // Formatted Comment Text
                RichText(
                  text: TextSpan(
                    children: _buildFormattedTextSpans(comment.text),
                  ),
                ),
                const SizedBox(height: 6),

                // Actions: Like count & reply expansion button
                Row(
                  children: [
                    const Icon(Icons.thumb_up_outlined, size: 14, color: Colors.white60),
                    const SizedBox(width: 4),
                    if (comment.likeCount > 0)
                      Text(
                        '${comment.likeCount}',
                        style: const TextStyle(color: Colors.white60, fontSize: 12),
                      ),
                    const SizedBox(width: 16),
                    if (comment.replyCount > 0)
                      InkWell(
                        onTap: onToggleReplies,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Row(
                            children: [
                              Text(
                                '${comment.replyCount} câu trả lời',
                                style: const TextStyle(
                                  color: Colors.lightBlueAccent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Icon(
                                isRepliesExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                                size: 16,
                                color: Colors.lightBlueAccent,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
