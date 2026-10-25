import 'video_item.dart';

class ChannelDetail {
  final String channelId;
  final String title;
  final String? avatarUrl;
  final String? bannerUrl;
  final String? subscriberCountText;
  final String? videosCountText;
  final String? description;
  final List<VideoItem> homeVideos;
  final List<VideoItem> uploadVideos;
  final List<VideoItem> shortsVideos;
  final bool isSubscribed;

  const ChannelDetail({
    required this.channelId,
    required this.title,
    this.avatarUrl,
    this.bannerUrl,
    this.subscriberCountText,
    this.videosCountText,
    this.description,
    this.homeVideos = const [],
    this.uploadVideos = const [],
    this.shortsVideos = const [],
    this.isSubscribed = false,
  });

  ChannelDetail copyWith({
    String? channelId,
    String? title,
    String? avatarUrl,
    String? bannerUrl,
    String? subscriberCountText,
    String? videosCountText,
    String? description,
    List<VideoItem>? homeVideos,
    List<VideoItem>? uploadVideos,
    List<VideoItem>? shortsVideos,
    bool? isSubscribed,
  }) {
    return ChannelDetail(
      channelId: channelId ?? this.channelId,
      title: title ?? this.title,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      subscriberCountText: subscriberCountText ?? this.subscriberCountText,
      videosCountText: videosCountText ?? this.videosCountText,
      description: description ?? this.description,
      homeVideos: homeVideos ?? this.homeVideos,
      uploadVideos: uploadVideos ?? this.uploadVideos,
      shortsVideos: shortsVideos ?? this.shortsVideos,
      isSubscribed: isSubscribed ?? this.isSubscribed,
    );
  }
}
