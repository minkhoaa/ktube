import '../models/shorts_item.dart';
import '../models/paged_result.dart';
import '../models/watch_next_response.dart';
import 'discovery_endpoint.dart';

class ShortsEndpoint {
  static PagedResult<ShortsItem> parsePage(Json json) => PagedResult(
    items: parseShortsJson(json),
    continuationToken: DiscoveryEndpoint.parse(json).continuationToken,
  );

  static String? _text(dynamic value) {
    final text = DiscoveryEndpoint.label(value).trim();
    return text.isEmpty ? null : text;
  }

  static List<ShortsItem> parseShortsJson(Json json) {
    final items = <String, ShortsItem>{};

    void visit(dynamic node) {
      if (node is List) {
        for (final child in node) {
          visit(child);
        }
      } else if (node is Map) {
        final renderer =
            node['shortsLockupViewModel'] ??
            node['reelItemRenderer'] ??
            node['videoRenderer'];
        if (renderer is! Json) {
          for (final child in node.values) {
            visit(child);
          }
          return;
        }
        final reel =
            renderer['onTap']?['innertubeCommand']?['reelWatchEndpoint'] ??
            renderer['navigationEndpoint']?['reelWatchEndpoint'];
        if (node['videoRenderer'] != null && reel == null) return;
        final raw =
            reel?['videoId'] ?? renderer['videoId'] ?? renderer['entityId'];
        if (raw is! String || raw.isEmpty) return;
        final id = raw.replaceFirst('shorts-shelf-item-', '');
        final owner =
            renderer['channelTitleText'] ??
            renderer['ownerText'] ??
            renderer['shortBylineText'];
        final runs = owner is Map ? owner['runs'] as List? : null;
        final channel =
            runs?.firstOrNull?['navigationEndpoint']?['browseEndpoint'] ??
            renderer['channelNavigationEndpoint']?['browseEndpoint'];
        final avatar =
            renderer['channelThumbnail'] ??
            renderer['channelThumbnailSupportedRenderers']?['channelThumbnailWithLinkRenderer']?['thumbnail'];
        final meta = renderer['overlayMetadata'];
        items.putIfAbsent(
          id,
          () => ShortsItem(
            videoId: id,
            title:
                _text(meta?['primaryText']) ??
                _text(renderer['headline']) ??
                _text(renderer['title']) ??
                _text(renderer['accessibilityText']) ??
                '',
            thumbnailUrl:
                _extractShortsLockupThumbnail(renderer) ??
                _extractThumbnailFromList(reel?['thumbnail']?['thumbnails']),
            channelTitle: _text(owner) ?? _text(renderer['channelTitle']),
            channelId: renderer['channelId'] ?? channel?['browseId'],
            channelAvatarUrl:
                renderer['channelAvatarUrl'] ??
                _extractThumbnailFromList(
                  avatar?['thumbnails'] ?? avatar?['sources'],
                ),
            viewCount: _text(
              renderer['viewCountText'] ?? meta?['secondaryText'],
            ),
            duration: _text(renderer['lengthText']),
            likeCountText: _text(
              renderer['likeCountText'] ?? meta?['likeCountText'],
            ),
            commentCountText: _text(
              renderer['commentCountText'] ?? meta?['commentCountText'],
            ),
            soundTitle: _text(renderer['soundTitle'] ?? meta?['soundTitle']),
          ),
        );
      }
    }

    visit(json);
    return items.values.toList();
  }

  static ShortsItem enrich(
    ShortsItem item,
    Json json,
    WatchNextResponse watch,
  ) {
    String? likes, sound;
    void visit(dynamic node) {
      if (node is List) {
        for (final child in node) {
          visit(child);
        }
      } else if (node is Map) {
        final toggle = node['toggleButtonRenderer'];
        if (toggle?['defaultIcon']?['iconType'] == 'LIKE') {
          likes ??= _text(toggle['defaultText']);
        }
        if (node['likeButtonViewModel'] case Map like) {
          likes ??= _text(
            like['toggleButtonViewModel']?['toggleButtonViewModel']?['defaultButtonViewModel']?['buttonViewModel']?['title'],
          );
        }
        likes ??= _text(node['likeCountText']);
        sound ??= _text(
          node['soundTitle'] ??
              node['reelSoundMetadataRenderer']?['soundTitle'] ??
              node['reelPlayerOverlayRenderer']?['soundMetadata']?['title'] ??
              node['musicTrackRenderer']?['track'],
        );
        for (final entry in node.entries) {
          if (entry.key != 'secondaryResults' &&
              entry.key != 'commentThreadRenderer') {
            visit(entry.value);
          }
        }
      }
    }

    visit(json);
    return item.copyWith(
      title: _text(watch.title),
      channelTitle: _text(watch.channelTitle),
      channelId: _text(watch.channelId),
      channelAvatarUrl: watch.channelAvatarUrl,
      commentCountText: watch.commentCount?.toString(),
      likeCountText: likes,
      soundTitle: sound,
      viewCount: watch.viewCount?.toString(),
    );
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
}
