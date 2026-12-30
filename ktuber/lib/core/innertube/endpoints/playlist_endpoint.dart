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
    String? continuationToken;
    final List<VideoItem> videos = [];
    final Map<String, String> setVideoIds = {};

    try {
      final plMeta = json['metadata']?['playlistMetadataRenderer'] as Map?;
      if (plMeta != null) {
        title = plMeta['title'] as String? ?? title;
      }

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

      final tabs =
          (json['contents']?['twoColumnBrowseResultsRenderer']?['tabs'] ??
                  json['contents']?['singleColumnBrowseResultsRenderer']?['tabs'])
              as List?;
      if (tabs != null && tabs.isNotEmpty) {
        for (final tab in tabs) {
          if (tab is! Map) continue;
          final tabContent = tab['tabRenderer']?['content'];
          if (tabContent is Map) {
            continuationToken =
                _collectPlaylistVideos(
                  tabContent,
                  videos,
                  setVideoIds,
                  fallbackAuthor: author,
                ) ??
                continuationToken;
          }
        }
      } else {
        continuationToken =
            _collectPlaylistVideos(
              json,
              videos,
              setVideoIds,
              fallbackAuthor: author,
            ) ??
            continuationToken;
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
      continuationToken: continuationToken,
      setVideoIds: setVideoIds,
    );
  }

  static String? _collectPlaylistVideos(
    dynamic node,
    List<VideoItem> videos,
    Map<String, String> setVideoIds, {
    required String fallbackAuthor,
  }) {
    if (node is List) {
      String? token;
      for (final elem in node) {
        token ??= _collectPlaylistVideos(
          elem,
          videos,
          setVideoIds,
          fallbackAuthor: fallbackAuthor,
        );
      }
      return token;
    }
    if (node is! Map) return null;

    if (node['continuationItemRenderer'] case Map cont) {
      final next =
          cont['continuationEndpoint']?['continuationCommand']?['token'];
      if (next is String && next.isNotEmpty) return next;
      return null;
    }

    if (node['playlistVideoRenderer'] is Map) {
      final renderer = Map<String, dynamic>.from(
        node['playlistVideoRenderer'] as Map,
      );
      final id = renderer['videoId'] as String? ?? '';
      if (id.isNotEmpty) {
        final vTitle = _extractText(renderer['title']) ?? '';
        final byline = renderer['shortBylineText'];
        final vAuthor = _extractText(byline) ?? fallbackAuthor;
        String? channelId;
        if (byline is Map && byline['runs'] is List) {
          final runs = byline['runs'] as List;
          if (runs.isNotEmpty && runs.first is Map) {
            channelId =
                (runs.first
                        as Map)['navigationEndpoint']?['browseEndpoint']?['browseId']
                    as String?;
          }
        }
        final vDuration = _extractText(renderer['lengthText']) ?? '';
        final vThumb =
            _extractLastImageUrl(renderer['thumbnail']?['thumbnails']) ?? '';
        final setVideoId = renderer['setVideoId'] as String?;
        if (setVideoId != null && setVideoId.isNotEmpty) {
          setVideoIds[id] = setVideoId;
        }
        videos.add(
          VideoItem(
            id: id,
            title: vTitle,
            author: vAuthor,
            duration: vDuration,
            thumbnailUrl: vThumb,
            channelId: channelId,
          ),
        );
      }
      return null;
    }

    if (node['lockupViewModel'] is Map) {
      final v = VideoItem.tryFromLockupViewModel(
        Map<String, dynamic>.from(node['lockupViewModel'] as Map),
      );
      if (v != null && v.id.isNotEmpty) {
        videos.add(v);
      }
      return null;
    }

    String? token;
    for (final key in const [
      'sectionListRenderer',
      'itemSectionRenderer',
      'playlistVideoListRenderer',
      'richGridRenderer',
      'richItemRenderer',
      'onResponseReceivedActions',
      'appendContinuationItemsAction',
      'continuationItems',
      'continuationContents',
      'playlistVideoListContinuation',
      'content',
      'contents',
    ]) {
      if (node.containsKey(key)) {
        token ??= _collectPlaylistVideos(
          node[key],
          videos,
          setVideoIds,
          fallbackAuthor: fallbackAuthor,
        );
      }
    }
    return token;
  }

  static String? _extractLastImageUrl(dynamic list) {
    if (list is! List || list.isEmpty) return null;
    for (int i = list.length - 1; i >= 0; i--) {
      final entry = list[i];
      if (entry is Map) {
        final url = entry['url'] as String?;
        if (url != null && url.isNotEmpty) {
          return url.startsWith('//') ? 'https:$url' : url;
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
