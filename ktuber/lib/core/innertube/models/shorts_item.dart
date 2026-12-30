import 'video_item.dart';

class ShortsItem {
  final String? channelId;
  final String? duration, viewCount;

  VideoItem toVideoItem() => VideoItem(
    id: videoId,
    title: title,
    isShort: true,
    author: channelTitle ?? '',
    channelId: channelId,
    channelAvatarUrl: channelAvatarUrl,
    duration: duration ?? '',
    viewCount: viewCount,
    thumbnailUrl: thumbnailUrl ?? '',
  );
  final String videoId;
  final String title;
  final String? channelTitle;
  final String? channelAvatarUrl;
  final String? thumbnailUrl;
  final String? likeCountText;
  final String? commentCountText;
  final String? commentContinuationToken;
  final bool commentsDisabled;
  final String? soundTitle;
  final bool isLiked;

  const ShortsItem({
    required this.videoId,
    required this.title,
    this.channelTitle,
    this.channelId,
    this.duration,
    this.viewCount,
    this.channelAvatarUrl,
    this.thumbnailUrl,
    this.likeCountText,
    this.commentCountText,
    this.commentContinuationToken,
    this.commentsDisabled = false,
    this.soundTitle,
    this.isLiked = false,
  });

  ShortsItem copyWith({
    String? videoId,
    String? title,
    String? channelTitle,
    String? channelId,
    String? duration,
    String? viewCount,
    String? channelAvatarUrl,
    String? thumbnailUrl,
    String? likeCountText,
    String? commentCountText,
    String? commentContinuationToken,
    bool? commentsDisabled,
    String? soundTitle,
    bool? isLiked,
  }) {
    return ShortsItem(
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      channelTitle: channelTitle ?? this.channelTitle,
      channelId: channelId ?? this.channelId,
      duration: duration ?? this.duration,
      viewCount: viewCount ?? this.viewCount,
      channelAvatarUrl: channelAvatarUrl ?? this.channelAvatarUrl,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      likeCountText: likeCountText ?? this.likeCountText,
      commentCountText: commentCountText ?? this.commentCountText,
      commentContinuationToken:
          commentContinuationToken ?? this.commentContinuationToken,
      commentsDisabled: commentsDisabled ?? this.commentsDisabled,
      soundTitle: soundTitle ?? this.soundTitle,
      isLiked: isLiked ?? this.isLiked,
    );
  }
}
