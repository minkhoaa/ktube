import '../models/channel_detail.dart';
import '../models/video_item.dart';

class ChannelEndpoint {
  static ChannelDetail parseChannelHeader(Map<String, dynamic> json) {
    String channelId = '';
    String title = '';
    String? avatarUrl;
    String? bannerUrl;
    String? subscriberCountText;
    String? videosCountText;
    String? description;

    try {
      final header = json['header']?['c4TabbedHeaderRenderer'] ??
          json['header']?['pageHeaderRenderer']?['content']?['pageHeaderViewModel'];

      if (header != null && header is Map<String, dynamic>) {
        channelId = header['channelId'] as String? ?? '';
        title = _extractText(header['title']) ?? '';

        // Avatar
        final avatarThumbs = header['avatar']?['thumbnails'] as List?;
        if (avatarThumbs != null && avatarThumbs.isNotEmpty) {
          avatarUrl = (avatarThumbs.last as Map)['url'] as String?;
        }

        // Banner
        final bannerThumbs = header['banner']?['thumbnails'] as List?;
        if (bannerThumbs != null && bannerThumbs.isNotEmpty) {
          bannerUrl = (bannerThumbs.last as Map)['url'] as String?;
        }

        subscriberCountText = _extractText(header['subscriberCountText']);
        videosCountText = _extractText(header['videosCountText']);
        description = _extractText(header['description']);
      }
    } catch (_) {}

    return ChannelDetail(
      channelId: channelId,
      title: title,
      avatarUrl: avatarUrl,
      bannerUrl: bannerUrl,
      subscriberCountText: subscriberCountText,
      videosCountText: videosCountText,
      description: description,
    );
  }

  static List<VideoItem> parseChannelVideos(Map<String, dynamic> json) {
    final List<VideoItem> items = [];
    try {
      final contents = json['contents']?['twoColumnBrowseResultsRenderer']?['tabs'];
      if (contents is List) {
        for (final tab in contents) {
          final tabContent = tab['tabRenderer']?['content']?['richGridRenderer']?['contents'] ??
              tab['tabRenderer']?['content']?['sectionListRenderer']?['contents'];
          if (tabContent is List) {
            for (final section in tabContent) {
              final subItems = section['richItemRenderer']?['content']?['videoRenderer'] ??
                  section['itemSectionRenderer']?['contents'];
              if (subItems is Map && subItems.containsKey('videoId')) {
                items.add(VideoItem.fromRenderer(subItems as Map<String, dynamic>));
              } else if (subItems is List) {
                for (final item in subItems) {
                  if (item is Map && item.containsKey('videoRenderer')) {
                    items.add(VideoItem.fromRenderer(item['videoRenderer']));
                  }
                }
              }
            }
          }
        }
      }
    } catch (_) {}
    return items;
  }

  static String? _extractText(dynamic obj) {
    if (obj == null) return null;
    if (obj is String) return obj;
    if (obj is Map<String, dynamic>) {
      if (obj.containsKey('simpleText')) {
        return obj['simpleText'] as String?;
      }
      if (obj.containsKey('runs') && obj['runs'] is List) {
        final runs = obj['runs'] as List;
        return runs.map((r) => (r is Map && r.containsKey('text')) ? r['text'] : '').join();
      }
    }
    return null;
  }
}
