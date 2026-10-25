import '../models/shorts_item.dart';

class ShortsEndpoint {
  static List<ShortsItem> parseShortsJson(Map<String, dynamic> json) {
    final List<ShortsItem> items = [];
    try {
      List? rawItems;
      final endpoints = json['onResponseReceivedEndpoints'] as List?;
      if (endpoints != null && endpoints.isNotEmpty) {
        for (final ep in endpoints) {
          if (ep is Map<String, dynamic>) {
            final action = ep['appendContinuationItemsAction'] ?? ep['reloadContinuationItemsCommand'];
            if (action != null && action['continuationItems'] != null) {
              rawItems = action['continuationItems'] as List?;
              break;
            }
          }
        }
      }

      if (rawItems == null) {
        // Direct browse /shorts
        final tabs = json['contents']?['twoColumnBrowseResultsRenderer']?['tabs'] as List?;
        if (tabs != null && tabs.isNotEmpty) {
          final contents = tabs.first['tabRenderer']?['content']?['richGridRenderer']?['contents'] as List?;
          if (contents != null) {
            rawItems = contents.map((c) => c['richItemRenderer']?['content']).toList();
          }
        }
      }

      if (rawItems != null) {
        for (final item in rawItems) {
          if (item is! Map<String, dynamic>) continue;
          final reel = item['reelItemRenderer'] ?? item['shortsLockupViewModel'];
          if (reel != null && reel is Map<String, dynamic>) {
            final videoId = reel['videoId'] as String? ??
                reel['entityId'] as String? ?? '';
            final title = _extractText(reel['headline']) ??
                _extractText(reel['overlayMetadata']?['primaryText']) ?? '';
            String? thumbUrl;
            final thumbs = reel['thumbnail']?['thumbnails'] as List?;
            if (thumbs != null && thumbs.isNotEmpty) {
              thumbUrl = (thumbs.last as Map)['url'] as String?;
            }

            if (videoId.isNotEmpty) {
              items.add(
                ShortsItem(
                  videoId: videoId,
                  title: title,
                  thumbnailUrl: thumbUrl,
                  channelTitle: _extractText(reel['channelTitleText']),
                  likeCountText: _extractText(reel['likeCount']),
                  commentCountText: _extractText(reel['commentCount']),
                ),
              );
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
