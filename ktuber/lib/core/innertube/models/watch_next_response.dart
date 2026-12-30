import 'video_item.dart';
import 'paged_result.dart';

enum RemoteLikeStatus { like, dislike, indifferent }

class VideoChapter {
  final String title;
  final Duration start;
  const VideoChapter({required this.title, required this.start});

  static const timestampPattern = r'(?:\d{1,3}:[0-5]\d|\d{1,3}):[0-5]\d';

  static Duration parseTime(String timestamp) => Duration(
    seconds: timestamp
        .split(':')
        .fold(0, (sum, part) => sum * 60 + int.parse(part)),
  );
}

enum AutoplaySource { explicitSet, compactRenderer }

class WatchNextResponse {
  final String? autoplayVideoId;
  final VideoItem? autoplayVideo;
  final AutoplaySource? autoplaySource;

  static final _videoIdPattern = RegExp(r'^[a-zA-Z0-9_-]+$');

  static bool isWatchTarget(String id, String currentId) =>
      id != currentId && _videoIdPattern.hasMatch(id);

  static VideoItem resolveTarget(String id, Iterable<VideoItem> cards) =>
      cards.where((card) => card.id == id).firstOrNull ??
      VideoItem(
        id: id,
        title: 'Video · $id',
        author: '',
        duration: '',
        thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
      );

  final List<VideoChapter> chapters;
  final String? liveChatContinuation;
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
  final String? relatedContinuationToken;
  final bool loadingRelated;
  final String? relatedError;
  final String? commentContinuationToken;
  final int? commentCount;
  final bool commentsDisabled;
  final RemoteLikeStatus? likeStatus;
  final int? likeCount;
  final String? likeCountText;
  final bool? isSubscribed;

  WatchNextResponse withRelated({
    PagedResult<VideoItem>? page,
    bool loading = false,
    String? error,
  }) => WatchNextResponse(
    videoId: videoId,
    title: title,
    description: description,
    channelId: channelId,
    channelTitle: channelTitle,
    channelAvatarUrl: channelAvatarUrl,
    subscriberCountText: subscriberCountText,
    viewCount: viewCount,
    publishDateText: publishDateText,
    chapters: chapters,
    liveChatContinuation: liveChatContinuation,
    commentContinuationToken: commentContinuationToken,
    commentCount: commentCount,
    commentsDisabled: commentsDisabled,
    likeStatus: likeStatus,
    likeCount: likeCount,
    likeCountText: likeCountText,
    isSubscribed: isSubscribed,
    autoplayVideoId: autoplayVideoId,
    autoplayVideo: autoplayVideo,
    autoplaySource: autoplaySource,
    relatedVideos: page?.items ?? relatedVideos,
    loadingRelated: loading,
    relatedError: error,
    relatedContinuationToken: page == null
        ? relatedContinuationToken
        : page.continuationToken,
  );

  const WatchNextResponse({
    required this.videoId,
    this.chapters = const [],
    this.liveChatContinuation,
    required this.title,
    required this.description,
    required this.channelId,
    required this.channelTitle,
    this.channelAvatarUrl,
    this.subscriberCountText,
    this.viewCount,
    this.publishDateText,
    this.autoplayVideoId,
    this.autoplayVideo,
    this.autoplaySource,
    this.relatedVideos = const [],
    this.relatedContinuationToken,
    this.loadingRelated = false,
    this.relatedError,
    this.commentContinuationToken,
    this.commentCount,
    this.commentsDisabled = false,
    this.likeStatus,
    this.likeCount,
    this.likeCountText,
    this.isSubscribed,
  });
}
