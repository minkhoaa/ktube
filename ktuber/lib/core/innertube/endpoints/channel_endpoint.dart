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
      // Fallback metadata from channelMetadataRenderer (always present on WEB)
      final metaRenderer = json['metadata']?['channelMetadataRenderer'] as Map?;
      if (metaRenderer != null) {
        channelId = metaRenderer['externalId'] as String? ?? channelId;
        title = metaRenderer['title'] as String? ?? title;
        description = metaRenderer['description'] as String? ?? description;
        avatarUrl ??= _extractLastImageUrl(
          metaRenderer['avatar']?['thumbnails'],
        );
      }

      // Legacy c4TabbedHeaderRenderer
      final c4 = json['header']?['c4TabbedHeaderRenderer'] as Map?;
      if (c4 != null) {
        channelId = (c4['channelId'] as String?)?.isNotEmpty == true
            ? c4['channelId'] as String
            : channelId;
        title = _extractText(c4['title']) ?? title;
        avatarUrl =
            _extractLastImageUrl(c4['avatar']?['thumbnails']) ?? avatarUrl;
        bannerUrl =
            _extractLastImageUrl(c4['banner']?['thumbnails']) ?? bannerUrl;
        subscriberCountText =
            _extractText(c4['subscriberCountText']) ?? subscriberCountText;
        videosCountText =
            _extractText(c4['videosCountText']) ?? videosCountText;
        description = _extractText(c4['description']) ?? description;
      }

      // YouTube 2025/2026 pageHeaderRenderer -> pageHeaderViewModel
      final pageHeader = json['header']?['pageHeaderRenderer'] as Map?;
      final vm = pageHeader?['content']?['pageHeaderViewModel'] as Map?;
      if (vm != null) {
        final vmTitle =
            _extractText(vm['title']?['dynamicTextViewModel']?['text']) ??
            _extractText(vm['title']) ??
            (pageHeader?['pageTitle'] as String?);
        if (vmTitle != null && vmTitle.isNotEmpty) {
          title = vmTitle;
        }

        avatarUrl =
            _extractLastImageUrl(
              vm['image']?['decoratedAvatarViewModel']?['avatar']?['avatarViewModel']?['image']?['sources'],
            ) ??
            _extractLastImageUrl(vm['avatar']?['thumbnails']) ??
            avatarUrl;

        bannerUrl =
            _extractLastImageUrl(
              vm['banner']?['imageBannerViewModel']?['image']?['sources'],
            ) ??
            _extractLastImageUrl(vm['banner']?['thumbnails']) ??
            bannerUrl;

        final vmDesc =
            _extractText(
              vm['description']?['descriptionPreviewViewModel']?['description'],
            ) ??
            _extractText(vm['description']);
        if (vmDesc != null && vmDesc.trim().isNotEmpty) {
          description = vmDesc.trim();
        }

        final rows =
            vm['metadata']?['contentMetadataViewModel']?['metadataRows']
                as List?;
        if (rows != null) {
          for (final row in rows) {
            if (row is! Map) continue;
            final parts = row['metadataParts'] as List?;
            if (parts == null) continue;
            for (final part in parts) {
              if (part is! Map) continue;
              final txt = _extractText(part['text'])?.trim();
              if (txt == null || txt.isEmpty) continue;
              final lower = txt.toLowerCase();
              if (subscriberCountText == null &&
                  (lower.contains('subscriber') ||
                      lower.contains('người đăng ký') ||
                      lower.contains('nguoi dang ky'))) {
                subscriberCountText = txt;
              } else if (videosCountText == null && lower.contains('video')) {
                videosCountText = txt;
              }
            }
          }
        }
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
    final Set<String> seenIds = {};
    try {
      final tabs =
          (json['contents']?['twoColumnBrowseResultsRenderer']?['tabs'] ??
                  json['contents']?['singleColumnBrowseResultsRenderer']?['tabs'])
              as List?;
      if (tabs != null) {
        for (final tab in tabs) {
          if (tab is! Map) continue;
          final tabContent = tab['tabRenderer']?['content'];
          if (tabContent is Map) {
            _collectVideosFromNode(tabContent, items, seenIds);
          }
        }
      }
    } catch (_) {}
    return items;
  }

  static void _collectVideosFromNode(
    dynamic node,
    List<VideoItem> items,
    Set<String> seenIds,
  ) {
    if (node is List) {
      for (final elem in node) {
        _collectVideosFromNode(elem, items, seenIds);
      }
      return;
    }
    if (node is! Map) return;

    if (node['videoRenderer'] is Map) {
      final v = VideoItem.fromRenderer(
        Map<String, dynamic>.from(node['videoRenderer'] as Map),
      );
      if (v.id.isNotEmpty && seenIds.add(v.id)) {
        items.add(v);
      }
      return;
    }
    if (node['gridVideoRenderer'] is Map) {
      final v = VideoItem.fromRenderer(
        Map<String, dynamic>.from(node['gridVideoRenderer'] as Map),
      );
      if (v.id.isNotEmpty && seenIds.add(v.id)) {
        items.add(v);
      }
      return;
    }
    if (node['lockupViewModel'] is Map) {
      final v = VideoItem.tryFromLockupViewModel(
        Map<String, dynamic>.from(node['lockupViewModel'] as Map),
      );
      if (v != null && v.id.isNotEmpty && seenIds.add(v.id)) {
        items.add(v);
      }
      return;
    }

    // Traverse standard container keys only (avoid unrelated metadata/menus)
    for (final key in const [
      'richGridRenderer',
      'richItemRenderer',
      'richSectionRenderer',
      'richShelfRenderer',
      'sectionListRenderer',
      'itemSectionRenderer',
      'shelfRenderer',
      'horizontalListRenderer',
      'expandedShelfContentsRenderer',
      'gridRenderer',
      'content',
      'contents',
      'items',
    ]) {
      if (node.containsKey(key)) {
        _collectVideosFromNode(node[key], items, seenIds);
      }
    }
  }

  static String? _extractLastImageUrl(dynamic list) {
    if (list is! List || list.isEmpty) return null;
    for (int i = list.length - 1; i >= 0; i--) {
      final entry = list[i];
      if (entry is Map) {
        final url = entry['url'] as String?;
        if (url != null && url.isNotEmpty) {
          return url;
        }
      }
    }
    return null;
  }

  static String? _extractText(dynamic obj) {
    if (obj == null) return null;
    if (obj is String) return obj;
    if (obj is Map) {
      if (obj['simpleText'] is String) {
        return obj['simpleText'] as String;
      }
      if (obj['content'] is String) {
        return obj['content'] as String;
      }
      if (obj['runs'] is List) {
        final runs = obj['runs'] as List;
        return runs
            .map(
              (r) =>
                  (r is Map && r['text'] != null) ? r['text'].toString() : '',
            )
            .join();
      }
    }
    return null;
  }
}
