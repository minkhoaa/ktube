import '../models/shorts_item.dart';
import '../models/paged_result.dart';
import '../models/watch_next_response.dart';
import 'discovery_endpoint.dart';

class ShortsEndpoint {
  static PagedResult<ShortsItem> parsePage(Json json) => PagedResult(
    items: parseShortsJson(json),
    continuationToken: DiscoveryEndpoint.parse(json).continuationToken,
  );

  static String? _extractNonEmptyText(dynamic value) {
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
                _extractNonEmptyText(meta?['primaryText']) ??
                _extractNonEmptyText(renderer['headline']) ??
                _extractNonEmptyText(renderer['title']) ??
                _extractNonEmptyText(renderer['accessibilityText']) ??
                '',
            thumbnailUrl:
                _extractShortsLockupThumbnail(renderer) ??
                _extractThumbnailFromList(reel?['thumbnail']?['thumbnails']),
            channelTitle:
                _extractNonEmptyText(owner) ??
                _extractNonEmptyText(renderer['channelTitle']),
            channelId: renderer['channelId'] ?? channel?['browseId'],
            channelAvatarUrl:
                renderer['channelAvatarUrl'] ??
                _extractThumbnailFromList(
                  avatar?['thumbnails'] ?? avatar?['sources'],
                ),
            viewCount: _extractNonEmptyText(
              renderer['viewCountText'] ?? meta?['secondaryText'],
            ),
            duration: _extractNonEmptyText(renderer['lengthText']),
            likeCountText: _extractNonEmptyText(
              renderer['likeCountText'] ?? meta?['likeCountText'],
            ),
            commentCountText: _extractNonEmptyText(
              renderer['commentCountText'] ?? meta?['commentCountText'],
            ),
            soundTitle: _extractNonEmptyText(
              renderer['soundTitle'] ?? meta?['soundTitle'],
            ),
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
          likes ??= _extractNonEmptyText(toggle['defaultText']);
        }
        if (node['likeButtonViewModel'] case Map like) {
          likes ??= _extractNonEmptyText(
            like['toggleButtonViewModel']?['toggleButtonViewModel']?['defaultButtonViewModel']?['buttonViewModel']?['title'],
          );
        }
        likes ??= _extractNonEmptyText(node['likeCountText']);
        sound ??= _extractNonEmptyText(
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
      title: _extractNonEmptyText(watch.title),
      channelTitle: _extractNonEmptyText(watch.channelTitle),
      channelId: _extractNonEmptyText(watch.channelId),
      channelAvatarUrl: watch.channelAvatarUrl,
      commentCountText: watch.commentCount?.toString(),
      commentContinuationToken: watch.commentContinuationToken,
      commentsDisabled: watch.commentsDisabled,
      likeCountText: likes,
      soundTitle: sound,
      viewCount: watch.viewCount?.toString(),
    );
  }

  static String? _extractShortsLockupThumbnail(Map<String, dynamic> vm) =>
      _extractThumbnailFromList(
        vm['thumbnailViewModel']?['thumbnailViewModel']?['image']?['sources'],
      ) ??
      _extractThumbnailFromList(
        vm['thumbnailViewModel']?['image']?['sources'],
      ) ??
      _extractThumbnailFromList(
        vm['contentImage']?['thumbnailViewModel']?['image']?['sources'],
      ) ??
      _extractThumbnailFromList(vm['thumbnail']?['sources']) ??
      _extractThumbnailFromList(vm['thumbnail']?['thumbnails']) ??
      _extractThumbnailFromList(
        vm['onTap']?['innertubeCommand']?['reelWatchEndpoint']?['thumbnail']?['thumbnails'],
      );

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
