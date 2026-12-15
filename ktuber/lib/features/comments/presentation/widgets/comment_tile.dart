import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import '../../../../core/player/system_player.dart';

class CommentTile extends StatefulWidget {
  final CommentThread comment;
  final ValueChanged<Duration> onTimestampTap;
  final VoidCallback? onToggleReplies;
  final bool isRepliesExpanded;
  final ValueChanged<bool>? onVote;
  final VoidCallback? onReply;

  const CommentTile({
    super.key,
    required this.comment,
    required this.onTimestampTap,
    this.onToggleReplies,
    this.onVote,
    this.onReply,
    this.isRepliesExpanded = false,
  });

  @override
  State<CommentTile> createState() => _CommentTileState();
}

class _CommentTileState extends State<CommentTile> {
  static final _linksPattern = RegExp(
    r'https?://[^\s<>]+|(?<![\w@])[#@][\p{L}\p{M}\d_.-]+|\b(?:(\d{1,2}):)?(\d{1,2}):(\d{2})\b',
    unicode: true,
  );
  static const _blue = Color(0xff3ea6ff);
  static const _secondary = Color(0xffaaaaaa);
  final List<TapGestureRecognizer> _links = [];
  late List<InlineSpan> _spans;

  @override
  void initState() {
    super.initState();
    _spans = _parse(widget.comment.text);
  }

  @override
  void didUpdateWidget(CommentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comment.text != widget.comment.text) {
      _disposeLinks();
      _spans = _parse(widget.comment.text);
    }
  }

  void _disposeLinks() {
    for (final link in _links) {
      link.dispose();
    }
    _links.clear();
  }

  @override
  void dispose() {
    _disposeLinks();
    super.dispose();
  }

  List<InlineSpan> _parse(String text) {
    final spans = <InlineSpan>[];
    int offset = 0;
    for (final match in _linksPattern.allMatches(text)) {
      if (match.start > offset) {
        spans.add(TextSpan(text: text.substring(offset, match.start)));
      }
      final link = match[0]!;
      final recognizer = TapGestureRecognizer()
        ..onTap = () async {
          if (match[3] != null) {
            widget.onTimestampTap(
              Duration(
                hours: int.parse(match[1] ?? '0'),
                minutes: int.parse(match[2]!),
                seconds: int.parse(match[3]!),
              ),
            );
            return;
          }
          final url = link.startsWith('#')
              ? Uri.https(
                  'www.youtube.com',
                  '/hashtag/${link.substring(1)}',
                ).toString()
              : link.startsWith('@')
              ? Uri.https('www.youtube.com', '/$link').toString()
              : link;
          if (await systemPlayer<bool>('openUrl', url) != true && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Không thể mở liên kết')),
            );
          }
        };
      _links.add(recognizer);
      spans.add(
        TextSpan(
          text: match.group(0),
          recognizer: recognizer,
          style: const TextStyle(
            color: _blue,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      );
      offset = match.end;
    }
    if (offset < text.length) spans.add(TextSpan(text: text.substring(offset)));
    return spans;
  }

  Widget _action(
    IconData icon,
    String label,
    VoidCallback? onTap, {
    int? count,
    bool selected = false,
  }) {
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: selected ? _blue : _secondary),
                if (count != null && count > 0) ...[
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '$count',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _secondary,
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final comment = widget.comment;
    final avatar = comment.authorAvatarUrl;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: const Color(0xff272727),
            foregroundImage: avatar != null && avatar.isNotEmpty
                ? CachedNetworkImageProvider(avatar)
                : null,
            onForegroundImageError: avatar != null && avatar.isNotEmpty
                ? (_, _) {}
                : null,
            child: const Icon(Icons.person, color: Colors.white70, size: 16),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DefaultTextStyle(
                  style: const TextStyle(color: _secondary, fontSize: 12),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    runSpacing: 2,
                    children: [
                      Text(
                        comment.authorName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (comment.isChannelOwner)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            child: Text(
                              'Chủ kênh',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      if (comment.publishedTimeText.isNotEmpty)
                        Text(
                          '· ${comment.publishedTimeText}',
                          style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                RichText(
                  textScaler: MediaQuery.textScalerOf(context),
                  text: TextSpan(
                    style: const TextStyle(
                      color: Color(0xfff1f1f1),
                      fontSize: 14,
                      height: 1.35,
                    ),
                    children: _spans,
                  ),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _action(
                      Icons.thumb_up_outlined,
                      'Thích',
                      () => widget.onVote?.call(false),
                      count: comment.likeCount,
                      selected: comment.rating == 'like',
                    ),
                    _action(
                      Icons.thumb_down_outlined,
                      'Không thích',
                      () => widget.onVote?.call(true),
                      selected: comment.rating == 'dislike',
                    ),
                    _action(
                      Icons.reply_rounded,
                      'Viết phản hồi',
                      widget.onReply,
                    ),
                  ],
                ),
                if (comment.replyCount > 0 ||
                    comment.replyContinuationToken != null)
                  TextButton(
                    onPressed: widget.onToggleReplies,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(44, 44),
                      foregroundColor: _blue,
                      disabledForegroundColor: _secondary,
                      textStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Semantics(
                      expanded: widget.onToggleReplies == null
                          ? null
                          : widget.isRepliesExpanded,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.isRepliesExpanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 20,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              comment.replyCount == 0
                                  ? 'Xem phản hồi'
                                  : '${comment.replyCount} phản hồi',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
