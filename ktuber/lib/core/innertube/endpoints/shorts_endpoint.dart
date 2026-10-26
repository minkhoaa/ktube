import '../models/shorts_item.dart';

class ShortsEndpoint {
  static List<ShortsItem> parseShortsJson(Map<String, dynamic> json) {
    final List<ShortsItem> items = [];
    final Set<String> seenIds = {};

    try {
      void traverse(dynamic node) {
        if (node is Map<String, dynamic>) {
          if (node.containsKey('shortsLockupViewModel')) {
            final vm = node['shortsLockupViewModel'] as Map<String, dynamic>;
            var videoId = vm['onTap']?['innertubeCommand']?['reelWatchEndpoint']?['videoId'] as String? ??
                vm['entityId'] as String? ?? '';
            if (videoId.startsWith('shorts-shelf-item-')) {
              videoId = videoId.replaceFirst('shorts-shelf-item-', '');
            }
            final title = vm['overlayMetadata']?['primaryText']?['content'] as String? ??
                _extractText(vm['headline']) ?? '';
            final thumbs = vm['thumbnail']?['thumbnails'] as List?;
            final thumbUrl = (thumbs != null && thumbs.isNotEmpty)
                ? (thumbs.last as Map)['url'] as String?
                : null;
            if (videoId.isNotEmpty && !seenIds.contains(videoId)) {
              seenIds.add(videoId);
              items.add(ShortsItem(
                videoId: videoId,
                title: title,
                thumbnailUrl: thumbUrl,
              ));
            }
          } else if (node.containsKey('reelItemRenderer')) {
            final reel = node['reelItemRenderer'] as Map<String, dynamic>;
            final videoId = reel['videoId'] as String? ?? '';
            final title = _extractText(reel['headline']) ?? '';
            final thumbs = reel['thumbnail']?['thumbnails'] as List?;
            final thumbUrl = (thumbs != null && thumbs.isNotEmpty)
                ? (thumbs.last as Map)['url'] as String?
                : null;
            if (videoId.isNotEmpty && !seenIds.contains(videoId)) {
              seenIds.add(videoId);
              items.add(ShortsItem(
                videoId: videoId,
                title: title,
                thumbnailUrl: thumbUrl,
                channelTitle: _extractText(reel['channelTitleText']),
              ));
            }
          } else {
            for (final v in node.values) {
              traverse(v);
            }
          }
        } else if (node is List) {
          for (final elem in node) {
            traverse(elem);
          }
        }
      }

      traverse(json);
    } catch (_) {}

    return items;
  }

  static String? _extractText(dynamic obj) {
    if (obj == null) return null;
    if (obj is String) return obj;
    if (obj is Map<String, dynamic>) {
      if (obj.containsKey('simpleText')) return obj['simpleText'] as String?;
      if (obj.containsKey('content')) return obj['content'] as String?;
      if (obj.containsKey('runs') && obj['runs'] is List) {
        final runs = obj['runs'] as List;
        return runs.map((r) => r['text'] ?? '').join('');
      }
    }
    return null;
  }
}
