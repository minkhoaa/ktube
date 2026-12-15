import '../models/shorts_item.dart';

class ShortsEndpoint {
  static List<ShortsItem> parseShortsJson(Map<String, dynamic> json) {
    final List<ShortsItem> items = [];
    final Set<String> seenIds = {};

    try {
      void traverse(dynamic node) {
        if (node is Map) {
          if (node.containsKey('shortsLockupViewModel') &&
              node['shortsLockupViewModel'] is Map) {
            final vm = Map<String, dynamic>.from(
              node['shortsLockupViewModel'] as Map,
            );
            var videoId =
                vm['onTap']?['innertubeCommand']?['reelWatchEndpoint']?['videoId']
                    as String? ??
                vm['entityId'] as String? ??
                '';
            if (videoId.startsWith('shorts-shelf-item-')) {
              videoId = videoId.replaceFirst('shorts-shelf-item-', '');
            }

            final title =
                vm['overlayMetadata']?['primaryText']?['content'] as String? ??
                _extractText(vm['headline']) ??
                (vm['accessibilityText'] as String? ?? '');
            final thumbUrl = _extractShortsLockupThumbnail(vm);

            if (videoId.isNotEmpty && seenIds.add(videoId)) {
              items.add(
                ShortsItem(
                  videoId: videoId,
                  title: title,
                  thumbnailUrl: thumbUrl,
                ),
              );
            }
          } else if (node.containsKey('reelItemRenderer') &&
              node['reelItemRenderer'] is Map) {
            final reel = Map<String, dynamic>.from(
              node['reelItemRenderer'] as Map,
            );
            final videoId = reel['videoId'] as String? ?? '';
            final title = _extractText(reel['headline']) ?? '';
            final thumbUrl =
                _extractThumbnailFromList(reel['thumbnail']?['thumbnails']) ??
                _extractThumbnailFromList(reel['thumbnail']?['sources']);
            if (videoId.isNotEmpty && seenIds.add(videoId)) {
              items.add(
                ShortsItem(
                  videoId: videoId,
                  title: title,
                  thumbnailUrl: thumbUrl,
                  channelTitle: _extractText(reel['channelTitleText']),
                ),
              );
            }
          } else if (node.containsKey('videoRenderer') &&
              node['videoRenderer'] is Map) {
            final vr = Map<String, dynamic>.from(node['videoRenderer'] as Map);
            final reelEp =
                vr['navigationEndpoint']?['reelWatchEndpoint'] as Map?;
            if (reelEp != null) {
              final videoId =
                  (reelEp['videoId'] as String?) ??
                  (vr['videoId'] as String?) ??
                  '';
              final title = _extractText(vr['title']) ?? '';
              final thumbUrl =
                  _extractThumbnailFromList(vr['thumbnail']?['thumbnails']) ??
                  _extractThumbnailFromList(reelEp['thumbnail']?['thumbnails']);
              final channelTitle =
                  _extractText(vr['ownerText']) ??
                  _extractText(vr['shortBylineText']);
              if (videoId.isNotEmpty && seenIds.add(videoId)) {
                items.add(
                  ShortsItem(
                    videoId: videoId,
                    title: title,
                    thumbnailUrl: thumbUrl,
                    channelTitle: channelTitle,
                  ),
                );
              }
            } else {
              for (final v in node.values) {
                traverse(v);
              }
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

  /// Extracts thumbnail URL from YouTube's `shortsLockupViewModel`, prioritizing
  /// `thumbnailViewModel` (nested or direct), `contentImage.thumbnailViewModel`,
  /// `thumbnail.sources`, `thumbnail.thumbnails`, and `reelWatchEndpoint.thumbnail`.
  static String? _extractShortsLockupThumbnail(Map<String, dynamic> vm) {
    // 1. thumbnailViewModel.thumbnailViewModel.image.sources (YouTube 2025/2026)
    final nestedVmSources =
        vm['thumbnailViewModel']?['thumbnailViewModel']?['image']?['sources'];
    final fromNestedVm = _extractThumbnailFromList(nestedVmSources);
    if (fromNestedVm != null) return fromNestedVm;

    // 2. thumbnailViewModel.image.sources
    final directVmSources = vm['thumbnailViewModel']?['image']?['sources'];
    final fromDirectVm = _extractThumbnailFromList(directVmSources);
    if (fromDirectVm != null) return fromDirectVm;

    // 3. contentImage.thumbnailViewModel.image.sources
    final contentImgSources =
        vm['contentImage']?['thumbnailViewModel']?['image']?['sources'];
    final fromContentImg = _extractThumbnailFromList(contentImgSources);
    if (fromContentImg != null) return fromContentImg;

    // 4. thumbnail.sources (WEB 2025/2026 shortsLockupViewModel)
    final fromThumbSources = _extractThumbnailFromList(
      vm['thumbnail']?['sources'],
    );
    if (fromThumbSources != null) return fromThumbSources;

    // 5. thumbnail.thumbnails (legacy)
    final fromLegacyThumbs = _extractThumbnailFromList(
      vm['thumbnail']?['thumbnails'],
    );
    if (fromLegacyThumbs != null) return fromLegacyThumbs;

    // 6. onTap.innertubeCommand.reelWatchEndpoint.thumbnail.thumbnails
    final reelThumb =
        vm['onTap']?['innertubeCommand']?['reelWatchEndpoint']?['thumbnail']?['thumbnails'];
    return _extractThumbnailFromList(reelThumb);
  }

  static String? _extractThumbnailFromList(dynamic list) {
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
      if (obj['simpleText'] is String) return obj['simpleText'] as String;
      if (obj['content'] is String) return obj['content'] as String;
      if (obj['runs'] is List) {
        final runs = obj['runs'] as List;
        return runs
            .map((r) => (r is Map && r['text'] != null) ? r['text'].toString() : '')
            .join();
      }
    }
    return null;
  }
}
