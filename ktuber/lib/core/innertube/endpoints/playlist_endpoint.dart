import '../models/playlist_detail.dart';
import '../models/video_item.dart';

class PlaylistEndpoint {
  static PlaylistDetail parsePlaylistJson(
    Map<String, dynamic> json,
    String playlistId,
  ) {
    String title = '';
    String author = '';
    String? videoCountText;
    String? thumbnailUrl;
    final List<VideoItem> videos = [];
    final Set<String> seenIds = {};

    try {
      // Fallback metadata from playlistMetadataRenderer
      final plMeta = json['metadata']?['playlistMetadataRenderer'] as Map?;
      if (plMeta != null) {
        title = plMeta['title'] as String? ?? title;
      }

      // Legacy playlistHeaderRenderer
      final legacyHeader = json['header']?['playlistHeaderRenderer'] as Map?;
      if (legacyHeader != null) {
        title = _extractText(legacyHeader['title']) ?? title;
        author =
            _extractText(legacyHeader['ownerText']) ??
            _extractText(legacyHeader['author']) ??
            author;
        videoCountText =
            _extractText(legacyHeader['numVideosText']) ??
            _extractText(legacyHeader['briefStatsText']) ??
            videoCountText;
        thumbnailUrl =
            _extractLastImageUrl(legacyHeader['thumbnail']?['thumbnails']) ??
            thumbnailUrl;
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

        thumbnailUrl =
            _extractLastImageUrl(
              vm['heroImage']?['contentPreviewImageViewModel']?['image']?['sources'],
            ) ??
            _extractLastImageUrl(vm['thumbnail']?['thumbnails']) ??
            thumbnailUrl;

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
              if (author.isEmpty && part['avatarStack'] is Map) {
                final stackText = _extractText(
                  part['avatarStack']?['avatarStackViewModel']?['text'],
                );
                if (stackText != null && stackText.trim().isNotEmpty) {
                  author = stackText.trim();
                }
              }
              final txt = _extractText(part['text'])?.trim();
              if (txt != null && txt.isNotEmpty) {
                final lower = txt.toLowerCase();
                if (videoCountText == null && lower.contains('video')) {
                  videoCountText = txt;
                }
              }
            }
          }
        }
      }

      // Videos: supports BOTH legacy playlistVideoRenderer AND 2026 lockupViewModel
      final tabs =
          (json['contents']?['twoColumnBrowseResultsRenderer']?['tabs'] ??
                  json['contents']?['singleColumnBrowseResultsRenderer']?['tabs'])
              as List?;
      if (tabs != null && tabs.isNotEmpty) {
        for (final tab in tabs) {
          if (tab is! Map) continue;
          final tabContent = tab['tabRenderer']?['content'];
          if (tabContent is Map) {
            _collectPlaylistVideos(
              tabContent,
              videos,
              seenIds,
              fallbackAuthor: author,
            );
          }
        }
      }

      if (thumbnailUrl == null && videos.isNotEmpty) {
        for (final v in videos) {
          if (v.thumbnailUrl.isNotEmpty) {
            thumbnailUrl = v.thumbnailUrl;
            break;
          }
        }
      }
    } catch (_) {}

    return PlaylistDetail(
      id: playlistId,
      title: title,
      author: author,
      videoCountText: videoCountText,
      thumbnailUrl: thumbnailUrl,
      videos: videos,
    );
  }

  static void _collectPlaylistVideos(
    dynamic node,
    List<VideoItem> videos,
    Set<String> seenIds, {
    required String fallbackAuthor,
  }) {
    if (node is List) {
      for (final elem in node) {
        _collectPlaylistVideos(
          elem,
          videos,
          seenIds,
          fallbackAuthor: fallbackAuthor,
        );
      }
      return;
    }
    if (node is! Map) return;

    if (node['playlistVideoRenderer'] is Map) {
      final renderer = Map<String, dynamic>.from(
        node['playlistVideoRenderer'] as Map,
      );
      final id = renderer['videoId'] as String? ?? '';
      if (id.isNotEmpty && seenIds.add(id)) {
        final vTitle = _extractText(renderer['title']) ?? '';
        final vAuthor =
            _extractText(renderer['shortBylineText']) ?? fallbackAuthor;
        final vDuration = _extractText(renderer['lengthText']) ?? '';
        final vThumb =
            _extractLastImageUrl(renderer['thumbnail']?['thumbnails']) ?? '';
        videos.add(
          VideoItem(
            id: id,
            title: vTitle,
            author: vAuthor,
            duration: vDuration,
            thumbnailUrl: vThumb,
          ),
        );
      }
      return;
    }

    if (node['lockupViewModel'] is Map) {
      final v = VideoItem.tryFromLockupViewModel(
        Map<String, dynamic>.from(node['lockupViewModel'] as Map),
      );
      if (v != null && v.id.isNotEmpty && seenIds.add(v.id)) {
        videos.add(v);
      }
      return;
    }

    for (final key in const [
      'sectionListRenderer',
      'itemSectionRenderer',
      'playlistVideoListRenderer',
      'richGridRenderer',
      'richItemRenderer',
      'content',
      'contents',
    ]) {
      if (node.containsKey(key)) {
        _collectPlaylistVideos(
          node[key],
          videos,
          seenIds,
          fallbackAuthor: fallbackAuthor,
        );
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
