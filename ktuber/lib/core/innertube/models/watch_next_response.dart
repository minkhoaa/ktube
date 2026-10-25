import 'video_item.dart';

class WatchNextResponse {
  final String videoId;
  final String title;
  final String description;
  final String channelId;
  final String channelTitle;
  final String? channelAvatarUrl;
  final String? subscriberCountText;
  final int? viewCount;
  final String? publishDateText;
  final List<VideoItem> relatedVideos;
  final String? commentContinuationToken;
  final int? commentCount;
  final bool commentsDisabled;

  const WatchNextResponse({
    required this.videoId,
    required this.title,
    required this.description,
    required this.channelId,
    required this.channelTitle,
    this.channelAvatarUrl,
    this.subscriberCountText,
    this.viewCount,
    this.publishDateText,
    this.relatedVideos = const [],
    this.commentContinuationToken,
    this.commentCount,
    this.commentsDisabled = false,
  });
}
