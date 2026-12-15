import 'video_item.dart';
import 'paged_result.dart';
import 'search_result_item.dart';

enum ChannelTab { home, videos, shorts, playlists, about }

typedef TabEndpoint = ({String browseId, String? params});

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
  final Map<ChannelTab, TabEndpoint> endpoints;
  final Map<ChannelTab, PagedResult<SearchResultItem>> pages;
  final List<BrowseChip> sorts;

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
    this.endpoints = const {},
    this.pages = const {},
    this.sorts = const [],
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
    Map<ChannelTab, TabEndpoint>? endpoints,
    Map<ChannelTab, PagedResult<SearchResultItem>>? pages,
    List<BrowseChip>? sorts,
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
      endpoints: endpoints ?? this.endpoints,
      pages: pages ?? this.pages,
      sorts: sorts ?? this.sorts,
    );
  }
}
