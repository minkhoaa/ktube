class CommentThread {
  final String commentId;
  final String authorName;
  final String? authorAvatarUrl;
  final String text;
  final String publishedTimeText;
  final int likeCount;
  final int replyCount;
  final bool isChannelOwner;
  final bool isPinned;
  final bool isHearted;
  final String? replyContinuationToken;
  String? get nextRepliesContinuationToken => replyContinuationToken;
  final String? createReplyParams;
  final Map<String, List<String>> actions;
  final String? rating;

  CommentThread updated({String? vote, int? replies}) {
    final next = vote == 'remove' ? null : vote ?? rating;
    final delta = (next == 'like' ? 1 : 0) - (rating == 'like' ? 1 : 0);
    return CommentThread(
      commentId: commentId,
      authorName: authorName,
      authorAvatarUrl: authorAvatarUrl,
      text: text,
      publishedTimeText: publishedTimeText,
      likeCount: (likeCount + delta).clamp(0, 1 << 53),
      replyCount: replies ?? replyCount,
      isChannelOwner: isChannelOwner,
      isPinned: isPinned,
      isHearted: isHearted,
      replyContinuationToken: replyContinuationToken,
      createReplyParams: createReplyParams,
      actions: actions,
      rating: next,
    );
  }

  const CommentThread({
    required this.commentId,
    required this.authorName,
    this.authorAvatarUrl,
    required this.text,
    required this.publishedTimeText,
    this.likeCount = 0,
    this.replyCount = 0,
    this.isChannelOwner = false,
    this.isPinned = false,
    this.isHearted = false,
    this.replyContinuationToken,
    this.createReplyParams,
    this.actions = const {},
    this.rating,
  });
}
