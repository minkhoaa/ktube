import '../models/playlist_detail.dart';
import '../models/video_item.dart';

class PlaylistEndpoint {
  static PlaylistDetail parsePlaylistJson(Map<String, dynamic> json, String playlistId) {
    String title = '';
    String author = '';
    String? videoCountText;
    String? thumbnailUrl;
    final List<VideoItem> videos = [];

    try {
      // Header
      final header = json['header']?['playlistHeaderRenderer'] ??
          json['header']?['pageHeaderRenderer']?['content']?['pageHeaderViewModel'];

      if (header != null && header is Map<String, dynamic>) {
        title = _extractText(header['title']) ?? '';
        author = _extractText(header['ownerText']) ?? _extractText(header['author']) ?? '';
        videoCountText = _extractText(header['numVideosText']) ?? _extractText(header['briefStatsText']);
        final thumbs = header['thumbnail']?['thumbnails'] as List?;
        if (thumbs != null && thumbs.isNotEmpty) {
          thumbnailUrl = (thumbs.last as Map)['url'] as String?;
        }
      }

      // Videos
      final tabs = json['contents']?['twoColumnBrowseResultsRenderer']?['tabs'] as List?;
      if (tabs != null && tabs.isNotEmpty) {
        final sections = tabs.first['tabRenderer']?['content']?['sectionListRenderer']?['contents'] as List?;
        if (sections != null) {
          for (final section in sections) {
            final itemSections = section['itemSectionRenderer']?['contents'] as List?;
            if (itemSections != null) {
              for (final isItem in itemSections) {
                final listContents = isItem['playlistVideoListRenderer']?['contents'] as List?;
                if (listContents != null) {
                  for (final videoContent in listContents) {
                    final renderer = videoContent['playlistVideoRenderer'] as Map<String, dynamic>?;
                    if (renderer != null) {
                      final id = renderer['videoId'] as String? ?? '';
                      final vTitle = _extractText(renderer['title']) ?? '';
                      final vAuthor = _extractText(renderer['shortBylineText']) ?? author;
                      final vDuration = _extractText(renderer['lengthText']) ?? '';
                      String vThumb = '';
                      final thumbs = renderer['thumbnail']?['thumbnails'] as List?;
                      if (thumbs != null && thumbs.isNotEmpty) {
                        vThumb = (thumbs.last as Map)['url'] as String? ?? '';
                      }
                      if (thumbnailUrl == null && vThumb.isNotEmpty) {
                        thumbnailUrl = vThumb;
                      }

                      if (id.isNotEmpty) {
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
                    }
                  }
                }
              }
            }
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
