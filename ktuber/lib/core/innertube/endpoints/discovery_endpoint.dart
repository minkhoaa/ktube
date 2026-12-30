import '../models/paged_result.dart';
import '../models/search_result_item.dart';
import '../models/video_item.dart';
import 'shorts_endpoint.dart';

typedef Json = Map<String, dynamic>;

class DiscoveryPage extends PagedResult<SearchResultItem> {
  final List<BrowseChip> chips;
  final String? description;
  final List<VideoItem>? _feedVideos;
  final List<VideoItem>? _shortsShelf;
  final int? shortsShelfAnchorIndex;
  final List<HomeVideoShelf> shelves;
  const DiscoveryPage({
    required super.items,
    super.continuationToken,
    this.chips = const [],
    this.description,
    List<VideoItem>? feedVideos,
    List<VideoItem>? shortsShelf,
    this.shortsShelfAnchorIndex,
    this.shelves = const [],
  }) : _feedVideos = feedVideos,
       _shortsShelf = shortsShelf;

  List<VideoItem> get videos =>
      items.map((item) => item.video).whereType<VideoItem>().toList();
  List<VideoItem> get feedVideos =>
      _feedVideos ?? videos.where((video) => !video.isShort).toList();
  List<VideoItem> get shortsShelf =>
      _shortsShelf ?? videos.where((video) => video.isShort).toList();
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

  static String _extractHeaderText(dynamic value) {
    if (value is Map) {
      if (value['dynamicTextViewModel'] case Map dynamicText) {
        return label(dynamicText['text']).trim();
      }
      final direct = label(value).trim();
      if (direct.isNotEmpty) return direct;
      if (value['text'] != null) return label(value['text']).trim();
    }
    return label(value).trim();
  }

  static bool _isShelfKey(String key) =>
      _shelfKeys.contains(key) ||
      key.endsWith('ShelfRenderer') ||
      key.endsWith('ShelfViewModel');

  static bool _hasMatchingIcon(dynamic value, bool Function(String) match) {
    if (value is List) return value.any((item) => _hasMatchingIcon(item, match));
    if (value is! Map) return false;
    final iconType = value['iconType'];
    if (iconType is String && match(iconType.toUpperCase())) return true;
    final iconName = value['iconName'];
    if (iconName is String && match(iconName.toUpperCase())) return true;
    return value.values.any((child) => _hasMatchingIcon(child, match));
  }

  static ({String title, String? subtitle, bool isShort, bool isNews})
  _extractShelfMetadata(String shelfKey, Map node) {
    final headerMaps = <Map>[node];
    void collectHeaderMaps(dynamic value) {
      if (value is! Map) return;
      headerMaps.add(value);
      for (final entry in value.entries) {
        if (entry.value is Map) {
          final key = entry.key.toString().toLowerCase();
          if (key.contains('header') ||
              key.contains('title') ||
              key.contains('headline')) {
            collectHeaderMaps(entry.value);
          }
        }
      }
    }

    collectHeaderMaps(node['header']);
    collectHeaderMaps(node['headerRenderer']);

    var title = '';
    String? subtitle;
    for (final map in headerMaps) {
      if (title.isEmpty) {
        for (final field in const ['title', 'headline']) {
          final text = _extractHeaderText(map[field]);
          if (text.isNotEmpty) {
            title = text;
            break;
          }
        }
      }
      if (subtitle == null) {
        for (final field in const ['subtitle', 'subhead']) {
          final text = _extractHeaderText(map[field]);
          if (text.isNotEmpty) {
            subtitle = text;
            break;
          }
        }
      }
    }
    if (subtitle == title) subtitle = null;

    final lowerTitle = title.toLowerCase();
    final isShort =
        shelfKey == 'reelShelfRenderer' ||
        node['isShortsShelf'] == true ||
        lowerTitle.contains('shorts') ||
        _hasMatchingIcon(node['icon'], (name) => name.contains('SHORTS')) ||
        _hasMatchingIcon(node['header'], (name) => name.contains('SHORTS')) ||
        _hasMatchingIcon(
          node['headerRenderer'],
          (name) => name.contains('SHORTS'),
        );

    final isNews =
        !isShort &&
        (node['isTopNews'] == true ||
            node['isBreakingNews'] == true ||
            _hasMatchingIcon(node['icon'], (name) => name.contains('NEWS')) ||
            _hasMatchingIcon(node['header'], (name) => name.contains('NEWS')) ||
            _hasMatchingIcon(
              node['headerRenderer'],
              (name) => name.contains('NEWS'),
            ));

    return (title: title, subtitle: subtitle, isShort: isShort, isNews: isNews);
  }

  static DiscoveryPage parse(dynamic root, {bool shorts = false}) {
    final results = <SearchResultItem>[];
    final feedVideos = <VideoItem>[];
    final shortsShelf = <VideoItem>[];
    final shelves = <HomeVideoShelf>[];
    final shelfIndexByTitle = <String, int>{};
    final seen = <Object>{};
    final chips = <BrowseChip>[];
    int? shortsShelfAnchorIndex;
    String? token;
    String? description;

    void recordVideo(VideoItem video, List<VideoItem>? activeShelfVideos) {
      if (activeShelfVideos != null) {
        activeShelfVideos.add(video);
        return;
      }
      if (video.isShort) {
        shortsShelfAnchorIndex ??= feedVideos.length;
        shortsShelf.add(video);
      } else {
        feedVideos.add(video);
      }
    }

    void add(SearchResultItem? item, {List<VideoItem>? activeShelfVideos}) {
      if (item != null && item.id.isNotEmpty && seen.add(item.key)) {
        results.add(item);
        if (item.video case VideoItem video) {
          recordVideo(video, activeShelfVideos);
        }
      }
    }

    void mergeShelf({
      required String title,
      required String? subtitle,
      required List<VideoItem> videos,
      required int anchorIndex,
    }) {
      final normalizedTitle = title.trim().toLowerCase();
      final existingIndex = shelfIndexByTitle[normalizedTitle];
      if (existingIndex != null) {
        final existing = shelves[existingIndex];
        final seenIds = existing.videos.map((v) => v.id).toSet();
        shelves[existingIndex] = existing.copyWith(
          subtitle: existing.subtitle ?? subtitle,
          videos: [
            ...existing.videos,
            ...videos.where((v) => seenIds.add(v.id)),
          ],
        );
        return;
      }
      shelfIndexByTitle[normalizedTitle] = shelves.length;
      shelves.add(
        HomeVideoShelf(
          title: title,
          subtitle: subtitle,
          videos: videos,
          anchorIndex: anchorIndex,
        ),
      );
    }

    void visit(
      dynamic node, {
      bool short = false,
      bool shelf = false,
      List<VideoItem>? activeShelfVideos,
    }) {
      if (node is List) {
        for (final child in node) {
          visit(
            child,
            short: short,
            shelf: shelf,
            activeShelfVideos: activeShelfVideos,
          );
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
        if (!shelf &&
            name.isNotEmpty &&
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
        add(
          _parseCollectionItem(channel ?? playlist, channel != null),
          activeShelfVideos: activeShelfVideos,
        );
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
            activeShelfVideos: activeShelfVideos,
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
            activeShelfVideos: activeShelfVideos,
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
            activeShelfVideos: activeShelfVideos,
          );
        }
        return;
      }

      for (final entry in node.entries) {
        final key = entry.key.toString();
        final child = entry.value;
        if (_isShelfKey(key)) {
          if (child is! Map) continue;
          final meta = _extractShelfMetadata(key, child);
          final isShortShelf = short || meta.isShort;
          if (activeShelfVideos != null) {
            visit(
              child,
              shelf: true,
              short: isShortShelf,
              activeShelfVideos: activeShelfVideos,
            );
            continue;
          }
          final anchorIndex = feedVideos.length;
          final collected = <VideoItem>[];
          visit(
            child,
            shelf: true,
            short: isShortShelf,
            activeShelfVideos: collected,
          );
          final shelfShorts = collected.where((v) => v.isShort).toList();
          final shelfRegular = collected.where((v) => !v.isShort).toList();
          if (shelfShorts.isNotEmpty) {
            shortsShelfAnchorIndex ??= anchorIndex;
            shortsShelf.addAll(shelfShorts);
          }
          if (shelfRegular.isNotEmpty) {
            if (meta.title.isNotEmpty || meta.isNews) {
              mergeShelf(
                title: meta.title.isNotEmpty ? meta.title : 'Tin nổi bật',
                subtitle: meta.subtitle,
                videos: shelfRegular,
                anchorIndex: anchorIndex,
              );
            } else {
              feedVideos.addAll(shelfRegular);
            }
          }
        } else if (_containers.contains(key)) {
          visit(
            child,
            short: short,
            shelf: shelf,
            activeShelfVideos: activeShelfVideos,
          );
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
      feedVideos: feedVideos,
      shortsShelf: shortsShelf,
      shortsShelfAnchorIndex: shortsShelfAnchorIndex,
      shelves: shelves,
    );
  }

  static const _shelfKeys = {
    'richShelfRenderer',
    'reelShelfRenderer',
    'shelfRenderer',
    'horizontalCardListRenderer',
    'gridShelfViewModel',
    'shelfViewModel',
  };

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
    'richGridRowRenderer',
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
