import '../models/channel_detail.dart';
import 'discovery_endpoint.dart';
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
      final metaRenderer = json['metadata']?['channelMetadataRenderer'] as Map?;
      if (metaRenderer != null) {
        channelId = metaRenderer['externalId'] as String? ?? channelId;
        title = metaRenderer['title'] as String? ?? title;
        description = metaRenderer['description'] as String? ?? description;
        avatarUrl ??= _extractLastImageUrl(
          metaRenderer['avatar']?['thumbnails'],
        );
      }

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

  static List<VideoItem> parseChannelVideos(Json json) =>
      DiscoveryEndpoint.parse(json).videos;

  static ChannelTab? tabType(Map tab) {
    final url =
        tab['endpoint']?['commandMetadata']?['webCommandMetadata']?['url']
            as String?;
    for (final key in [
      tab['tabIdentifier'],
      url?.split('/').last,
      tab['title'],
    ]) {
      final type = switch (key?.toString().trim().toLowerCase()) {
        'featured' || 'home' || 'trang chủ' => ChannelTab.home,
        'videos' || 'video' => ChannelTab.videos,
        'shorts' => ChannelTab.shorts,
        'playlists' || 'danh sách phát' => ChannelTab.playlists,
        'about' || 'giới thiệu' => ChannelTab.about,
        _ => null,
      };
      if (type != null) return type;
    }
    return null;
  }

  static ChannelDetail parseChannel(Json json, String id) {
    final header = parseChannelHeader(json);
    final pages = <ChannelTab, DiscoveryPage>{};
    final endpoints = <ChannelTab, TabEndpoint>{};
    for (final tab in DiscoveryEndpoint.tabs(json)) {
      final type =
          tabType(tab) ?? (tab['title'] == null ? ChannelTab.home : null);
      if (type == null) continue;
      final browse = tab['endpoint']?['browseEndpoint'];
      if (browse != null) {
        endpoints[type] = (
          browseId: browse['browseId'] as String? ?? id,
          params: browse['params'] as String?,
        );
      }
      if (tab['content'] != null) {
        pages[type] = DiscoveryEndpoint.parse(
          tab['content'],
          shorts: type == ChannelTab.shorts,
        );
      }
    }
    return header.copyWith(
      channelId: header.channelId.isEmpty ? id : header.channelId,
      isSubscribed: _extractIsSubscribed(json),
      endpoints: endpoints,
      pages: pages,
      sorts: pages[ChannelTab.videos]?.chips,
      homeVideos: pages[ChannelTab.home]?.videos,
      uploadVideos: pages[ChannelTab.videos]?.videos,
      shortsVideos: pages[ChannelTab.shorts]?.videos,
      description: pages[ChannelTab.about]?.description,
    );
  }

  static bool _extractIsSubscribed(Json json) {
    if (json['header']?['c4TabbedHeaderRenderer']?['subscribeButton']?['subscribeButtonRenderer']?['subscribed'] ==
        true) {
      return true;
    }
    final mutations =
        json['frameworkUpdates']?['entityBatchUpdate']?['mutations'] as List?;
    if (mutations != null) {
      for (final mutation in mutations) {
        if (mutation is! Map) continue;
        final sub = mutation['payload']?['subscriptionStateEntity'];
        if (sub is Map && sub['subscribed'] is bool) {
          return sub['subscribed'] as bool;
        }
      }
    }
    bool found = false;
    void visit(dynamic node) {
      if (found) return;
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
      } else if (node is Map) {
        final vm = node['subscribeButtonViewModel'];
        if (vm is Map &&
            (vm['subscribed'] == true || vm['isSubscribed'] == true)) {
          found = true;
          return;
        }
        final legacy = node['subscribeButtonRenderer'];
        if (legacy is Map && legacy['subscribed'] == true) {
          found = true;
          return;
        }
        for (final value in node.values) {
          visit(value);
        }
      }
    }

    visit(json['header']);
    return found;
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
