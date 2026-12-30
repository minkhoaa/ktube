import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import '../../../../core/player/system_player.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';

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
  final List<TapGestureRecognizer> _links = [];
  List<InlineSpan> _spans = const [];
  Color? _linkColor;
  String? _parsedText;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final linkColor = context.palette.link;
    if (_linkColor != linkColor || _parsedText != widget.comment.text) {
      _refreshCommentSpans(linkColor);
    }
  }

  @override
  void didUpdateWidget(CommentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comment.text != widget.comment.text) {
      _refreshCommentSpans(_linkColor ?? context.palette.link);
    }
  }

  void _refreshCommentSpans(Color linkColor) {
    _disposeLinks();
    _linkColor = linkColor;
    _parsedText = widget.comment.text;
    _spans = _parseCommentSpans(widget.comment.text, linkColor);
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

  List<InlineSpan> _parseCommentSpans(String text, Color linkColor) {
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
          style: TextStyle(
            color: linkColor,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );
      offset = match.end;
    }
    if (offset < text.length) spans.add(TextSpan(text: text.substring(offset)));
    return spans;
  }

  Widget _buildCommentActionButton(
    IconData icon,
    String label,
    VoidCallback? onTap,
    KtuberPalette p, {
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
                Icon(
                  icon,
                  size: 18,
                  color: selected ? p.navActiveIcon : p.inkSecondary,
                ),
                if (count != null && count > 0) ...[
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '$count',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? p.navActiveIcon : p.inkSecondary,
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        fontFeatures: const [FontFeature.tabularFigures()],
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
    final p = context.palette;
    final comment = widget.comment;
    final avatar = comment.authorAvatarUrl;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: p.surfaceTonal,
            foregroundImage: avatar != null && avatar.isNotEmpty
                ? CachedNetworkImageProvider(avatar)
                : null,
            onForegroundImageError: avatar != null && avatar.isNotEmpty
                ? (_, _) {}
                : null,
            child: Icon(KtuberIcons.person, color: p.inkSecondary, size: 16),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (comment.isPinned)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Icon(Icons.push_pin, size: 12, color: p.inkSecondary),
                        Text(
                          'Đã ghim',
                          style: TextStyle(
                            color: p.inkSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                DefaultTextStyle(
                  style: TextStyle(color: p.inkSecondary, fontSize: 12),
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
                            color: p.actionTonalBg,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            child: Text(
                              'Chủ kênh',
                              style: TextStyle(
                                color: p.actionTonalFg,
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
                    style: TextStyle(
                      color: p.inkPrimary,
                      fontSize: 14,
                      height: 1.35,
                    ),
                    children: _spans,
                  ),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _buildCommentActionButton(
                      comment.rating == 'like'
                          ? KtuberIcons.likeActive
                          : KtuberIcons.like,
                      'Thích',
                      () => widget.onVote?.call(false),
                      p,
                      count: comment.likeCount,
                      selected: comment.rating == 'like',
                    ),
                    _buildCommentActionButton(
                      comment.rating == 'dislike'
                          ? KtuberIcons.dislikeActive
                          : KtuberIcons.dislike,
                      'Không thích',
                      () => widget.onVote?.call(true),
                      p,
                      selected: comment.rating == 'dislike',
                    ),
                    _buildCommentActionButton(
                      KtuberIcons.reply,
                      'Viết phản hồi',
                      widget.onReply,
                      p,
                    ),
                    if (comment.isHearted)
                      Tooltip(
                        message: 'Chủ kênh đã thả tim',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: p.surfaceTonal,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 4,
                                children: [
                                  Icon(
                                    KtuberIcons.heart,
                                    size: 13,
                                    color: p.danger,
                                  ),
                                  Text(
                                    'Tim chủ kênh',
                                    style: TextStyle(
                                      color: p.inkSecondary,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (comment.replyCount > 0 ||
                    comment.replyContinuationToken != null)
                  TextButton(
                    onPressed: widget.onToggleReplies,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(48, 48),
                      foregroundColor: p.navActiveIcon,
                      disabledForegroundColor: p.inkSecondary,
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
                                ? KtuberIcons.chevronUp
                                : KtuberIcons.chevronDown,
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
