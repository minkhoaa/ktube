class ShortsItem {
  final String videoId;
  final String title;
  final String? channelTitle;
  final String? channelAvatarUrl;
  final String? thumbnailUrl;
  final String? likeCountText;
  final String? commentCountText;
  final String? soundTitle;
  final bool isLiked;

  const ShortsItem({
    required this.videoId,
    required this.title,
    this.channelTitle,
    this.channelAvatarUrl,
    this.thumbnailUrl,
    this.likeCountText,
    this.commentCountText,
    this.soundTitle,
    this.isLiked = false,
  });

  ShortsItem copyWith({
    String? videoId,
    String? title,
    String? channelTitle,
    String? channelAvatarUrl,
    String? thumbnailUrl,
    String? likeCountText,
    String? commentCountText,
    String? soundTitle,
    bool? isLiked,
  }) {
    return ShortsItem(
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      channelTitle: channelTitle ?? this.channelTitle,
      channelAvatarUrl: channelAvatarUrl ?? this.channelAvatarUrl,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      likeCountText: likeCountText ?? this.likeCountText,
      commentCountText: commentCountText ?? this.commentCountText,
      soundTitle: soundTitle ?? this.soundTitle,
      isLiked: isLiked ?? this.isLiked,
    );
  }
}
