import '../models/paged_result.dart';
import '../models/search_result_item.dart';
import '../models/video_item.dart';
import 'shorts_endpoint.dart';

typedef Json = Map<String, dynamic>;

class DiscoveryPage extends PagedResult<SearchResultItem> {
  final List<BrowseChip> chips;
  final String? description;
  const DiscoveryPage({
    required super.items,
    super.continuationToken,
    this.chips = const [],
    this.description,
  });

  List<VideoItem> get videos =>
      items.map((item) => item.video).whereType<VideoItem>().toList();
  PagedResult<VideoItem> videoPage() =>
      PagedResult(items: videos, continuationToken: continuationToken);
}

class DiscoveryEndpoint {
  static Iterable<VideoItem> compactAutoplay(dynamic results) sync* {
    if (results is! List) return;
    for (final row in results) {
      if (row case {'compactAutoplayRenderer': {'contents': List cards}}) {
        for (final card in cards) {
          try {
            final video = switch (card) {
              {'compactVideoRenderer': Map renderer} => VideoItem.fromRenderer(
                Json.from(renderer),
              ),
              {'lockupViewModel': Map vm} => VideoItem.tryFromLockupViewModel(
                Json.from(vm),
              ),
              _ => null,
            };
            if (video != null) yield video;
          } catch (_) {
          }
        }
      }
    }
  }

  static Iterable<Map> tabs(Json json) {
    final root = json['contents'];
    if (root is! Map) return const [];
    final tabs =
        root['twoColumnBrowseResultsRenderer']?['tabs'] ??
        root['singleColumnBrowseResultsRenderer']?['tabs'];
    return (tabs as List? ?? [])
        .whereType<Map>()
        .map((t) => t['tabRenderer'])
        .whereType<Map>();
  }

  static String label(dynamic value) {
    if (value is String) return value;
    if (value is! Map) return '';
    return value['simpleText'] ??
        value['content'] ??
        (value['runs'] as List? ?? [])
            .whereType<Map>()
            .map((r) => r['text'] ?? '')
            .join();
  }

  static String _extractThumbnailUrl(dynamic node) {
    if (node is List) {
      for (final part in node.reversed) {
        final url = _extractThumbnailUrl(part);
        if (url.isNotEmpty) return url;
      }
    } else if (node is Map) {
      if (node['url'] case String url) {
        return url.startsWith('//') ? 'https:$url' : url;
      }
      for (final part in node.values) {
        final url = _extractThumbnailUrl(part);
        if (url.isNotEmpty) return url;
      }
    }
    return '';
  }

  static SearchResultItem? _parseCollectionItem(Map renderer, bool isChannel) {
    final meta = renderer['metadata']?['lockupMetadataViewModel'];
    final id =
        renderer['contentId'] ??
        renderer[isChannel ? 'channelId' : 'playlistId'] ??
        renderer['navigationEndpoint']?['browseEndpoint']?['browseId'];
    if (id is! String || id.isEmpty) return null;
    final rows =
        meta?['metadata']?['contentMetadataViewModel']?['metadataRows']
            as List? ??
        [];
    final details = [
      if (isChannel) ...[
        label(renderer['subscriberCountText']),
        label(renderer['videoCountText']),
      ] else
        label(
          renderer['shortBylineText'] ??
              renderer['longBylineText'] ??
              renderer['ownerText'],
        ),
      for (final row in rows)
        for (final part in row['metadataParts'] ?? []) label(part['text']),
    ].where((s) => s.isNotEmpty).toList();
    final thumb =
        renderer['contentImage']?['collectionThumbnailViewModel']?['primaryThumbnail']?['thumbnailViewModel'] ??
        renderer['contentImage']?['thumbnailViewModel'];
    String count = label(
      renderer['videoCountText'] ??
          renderer['videoCount']?.toString() ??
          renderer['videoCountShortText'],
    );
    for (final overlay in thumb?['overlays'] ?? []) {
      for (final badge
          in overlay['thumbnailBottomOverlayViewModel']?['badges'] ??
              overlay['thumbnailOverlayBadgeViewModel']?['thumbnailBadges'] ??
              []) {
        if (count.isEmpty) {
          count = label(badge['thumbnailBadgeViewModel']?['text']);
        }
      }
    }
    return SearchResultItem(
      type: isChannel ? SearchResultType.channel : SearchResultType.playlist,
      id: id,
      title: label(meta?['title'] ?? renderer['title']),
      thumbnailUrl: _extractThumbnailUrl(
        renderer['thumbnail'] ??
            renderer['thumbnails'] ??
            renderer['contentImage'] ??
            meta?['image'],
      ),
      subtitle: isChannel ? details.join(' · ') : details.firstOrNull ?? '',
      videoCount: count.isEmpty ? null : count,
    );
  }

  static DiscoveryPage parse(dynamic root, {bool shorts = false}) {
    final results = <SearchResultItem>[];
    final seen = <Object>{};
    final chips = <BrowseChip>[];
    String? token;
    String? description;
    void add(SearchResultItem? item) {
      if (item != null && item.id.isNotEmpty && seen.add(item.key)) {
        results.add(item);
      }
    }

    void visit(dynamic node, {bool short = false, bool shelf = false}) {
      if (node is List) {
        for (final child in node) {
          visit(child, short: short, shelf: shelf);
        }
        return;
      }
      if (node is! Map) return;
      if (node['continuationItemRenderer'] case Map continuation) {
        final next =
            continuation['continuationEndpoint']?['continuationCommand']?['token'];
        if (!shelf && next is String && next.isNotEmpty) token = next;
        return;
      }
      if (node['chipCloudChipRenderer'] ?? node['chipViewModel']
          case Map chip) {
        final name = label(chip['text']);
        final command =
            chip['rendererContext']?['commandContext']?['onTap']?['innertubeCommand'];
        final cursor =
            chip['navigationEndpoint']?['continuationCommand']?['token'] ??
            chip['serviceEndpoint']?['continuationCommand']?['token'] ??
            command?['continuationCommand']?['token'];
        if (name.isNotEmpty &&
            cursor is String &&
            cursor.isNotEmpty &&
            chip['isSelected'] != true) {
          chips.add((label: name, token: cursor));
        }
        return;
      }
      if (node['sortFilterSubMenuRenderer']?['subMenuItems']
          case List options) {
        for (final item in options.whereType<Map>()) {
          final name = label(item['title']);
          final cursor =
              item['serviceEndpoint']?['continuationCommand']?['token'] ??
              item['continuation']?['reloadContinuationData']?['continuation'];
          if (name.isNotEmpty &&
              cursor is String &&
              cursor.isNotEmpty &&
              item['selected'] != true) {
            chips.add((label: name, token: cursor));
          }
        }
        return;
      }
      if (node['channelAboutFullMetadataRenderer'] ??
              node['aboutChannelViewModel']
          case Map about) {
        description = label(about['description']);
        return;
      }
      final channel = node['channelRenderer'] ?? node['gridChannelRenderer'];
      final playlist = node['playlistRenderer'] ?? node['gridPlaylistRenderer'];
      final lockup = node['lockupViewModel'];
      if (channel is Map || playlist is Map) {
        add(_parseCollectionItem(channel ?? playlist, channel != null));
        return;
      }
      if (node['reelItemRenderer'] != null ||
          node['shortsLockupViewModel'] != null) {
        for (final reel in ShortsEndpoint.parseShortsJson(Json.from(node))) {
          add(
            SearchResultItem.fromVideo(
              VideoItem(
                id: reel.videoId,
                title: reel.title,
                author: reel.channelTitle ?? '',
                thumbnailUrl: reel.thumbnailUrl ?? '',
                duration: '',
                isShort: true,
              ),
            ),
          );
        }
        return;
      }
      final renderer =
          node['videoRenderer'] ??
          node['gridVideoRenderer'] ??
          node['compactVideoRenderer'] ??
          node['videoCardRenderer'];
      if (renderer is Map || lockup is Map) {
        final type = lockup?['contentType'];
        if (type == 'LOCKUP_CONTENT_TYPE_CHANNEL' ||
            type == 'LOCKUP_CONTENT_TYPE_PLAYLIST') {
          add(
            _parseCollectionItem(
              lockup,
              type == 'LOCKUP_CONTENT_TYPE_CHANNEL',
            ),
          );
          return;
        }
        final video = renderer is Map
            ? VideoItem.fromRenderer(Json.from(renderer))
            : VideoItem.tryFromLockupViewModel(Json.from(lockup));
        if (video != null) {
          add(
            SearchResultItem.fromVideo(
              short ? video.withChannel(short: true) : video,
            ),
          );
        }
        return;
      }

      for (final entry in node.entries) {
        final key = entry.key;
        final child = entry.value;
        if (key == 'richShelfRenderer' ||
            key == 'reelShelfRenderer' ||
            key == 'shelfRenderer' ||
            key == 'horizontalCardListRenderer' ||
            key == 'gridShelfViewModel') {
          visit(
            child,
            shelf: true,
            short:
                short ||
                key == 'reelShelfRenderer' ||
                label(child['title']).toLowerCase().contains('shorts') ||
                child['icon']?['iconType'] == 'YOUTUBE_SHORTS_BRAND_24',
          );
        } else if (_containers.contains(key)) {
          visit(child, short: short, shelf: shelf);
        }
      }
    }

    if (root is Json && tabs(root).isNotEmpty) {
      final all = tabs(root);
      final tab =
          all.where((t) => t['selected'] == true).firstOrNull ??
          all.where((t) => t['content'] != null).firstOrNull;
      visit(tab?['content'], short: shorts);
    } else {
      visit(root, short: shorts);
    }
    return DiscoveryPage(
      items: results,
      continuationToken: token,
      chips: chips,
      description: description,
    );
  }

  static const _containers = {
    'contents',
    'content',
    'items',
    'cards',
    'results',
    'header',
    'chips',
    'chipCloudRenderer',
    'feedFilterChipBarRenderer',
    'filterChipBarRenderer',
    'richGridRenderer',
    'chipBarViewModel',
    'chipCloudViewModel',
    'sortMenu',
    'sortFilterHeaderRenderer',
    'richItemRenderer',
    'richSectionRenderer',
    'sectionListRenderer',
    'itemSectionRenderer',
    'gridRenderer',
    'horizontalListRenderer',
    'expandedShelfContentsRenderer',
    'verticalListRenderer',
    'twoColumnSearchResultsRenderer',
    'primaryContents',
    'onResponseReceivedActions',
    'onResponseReceivedEndpoints',
    'onResponseReceivedCommands',
    'appendContinuationItemsAction',
    'reloadContinuationItemsCommand',
    'continuationItems',
    'continuationContents',
    'richGridContinuation',
    'gridContinuation',
    'sectionListContinuation',
    'itemSectionContinuation',
    'aboutChannelRenderer',
    'metadata',
    'reelShelfContinuation',
  };
}
