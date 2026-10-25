class CommentThread {
  final String commentId;
  final String authorName;
  final String? authorAvatarUrl;
  final String text;
  final String publishedTimeText;
  final int likeCount;
  final int replyCount;
  final bool isChannelOwner;
  final String? replyContinuationToken;

  const CommentThread({
    required this.commentId,
    required this.authorName,
    this.authorAvatarUrl,
    required this.text,
    required this.publishedTimeText,
    this.likeCount = 0,
    this.replyCount = 0,
    this.isChannelOwner = false,
    this.replyContinuationToken,
  });
}
