import '../models/paged_result.dart';
import '../models/subscribed_channel.dart';
import 'discovery_endpoint.dart';

class RemotePlaylistSummary {
  final String playlistId;
  final String title;
  final String? thumbnailUrl;
  final int? videoCount;
  final String? author;

  const RemotePlaylistSummary({
    required this.playlistId,
    required this.title,
    this.thumbnailUrl,
    this.videoCount,
    this.author,
  });
}

class LibraryShelfPage extends PagedResult<RemotePlaylistSummary> {
  const LibraryShelfPage({required super.items, super.continuationToken});
}

class UserLibraryEndpoint {
  static PagedResult<RemotePlaylistSummary> parseUserPlaylistsPage(Json json) {
    final page = DiscoveryEndpoint.parse(json);
    final playlists = <RemotePlaylistSummary>[];
    final seen = <String>{};

    for (final item in page.items) {
      if (item.type.name != 'playlist') continue;
      final normalized = _normalizePlaylistId(item.id);
      if (normalized.isEmpty ||
          normalized == 'WL' ||
          normalized == 'LL' ||
          normalized == 'LM' ||
          !seen.add(normalized)) {
        continue;
      }
      playlists.add(
        RemotePlaylistSummary(
          playlistId: normalized,
          title: item.title.trim().isEmpty ? 'Danh sách phát' : item.title.trim(),
          thumbnailUrl: item.thumbnailUrl.isEmpty ? null : item.thumbnailUrl,
          videoCount: _parseVideoCount(item.videoCount),
          author: item.subtitle.isEmpty ? null : item.subtitle,
        ),
      );
    }

    return PagedResult(
      items: playlists,
      continuationToken: page.continuationToken,
    );
  }

  static PagedResult<SubscribedChannel> parseSubscribedChannelsPage(Json json) {
    final channels = <String, SubscribedChannel>{};
    String? continuationToken;

    void visit(dynamic node) {
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
        return;
      }
      if (node is! Map) return;

      if (node['continuationItemRenderer'] case Map cont) {
        final next =
            cont['continuationEndpoint']?['continuationCommand']?['token'];
        if (next is String && next.isNotEmpty) {
          continuationToken ??= next;
        }
        return;
      }

      final ch = node['channelRenderer'] ?? node['gridChannelRenderer'];
      if (ch is Map) {
        final id =
            (ch['channelId'] ??
                    ch['navigationEndpoint']?['browseEndpoint']?['browseId'])
                as String?;
        if (id != null && id.isNotEmpty) {
          final title = DiscoveryEndpoint.label(ch['title']).trim();
          final thumbs = ch['thumbnail']?['thumbnails'] as List?;
          final avatar = _extractBestThumbnailUrl(thumbs);
          channels[id] = SubscribedChannel(
            channelId: id,
            title: title.isEmpty ? id : title,
            avatarUrl: avatar,
          );
        }
        return;
      }

      if (node['guideEntryRenderer'] case Map entry) {
        final id =
            entry['navigationEndpoint']?['browseEndpoint']?['browseId']
                as String?;
        if (id != null && id.startsWith('UC')) {
          final title = DiscoveryEndpoint.label(
            entry['formattedTitle'] ?? entry['title'],
          ).trim();
          final thumbs = entry['thumbnail']?['thumbnails'] as List?;
          channels[id] = SubscribedChannel(
            channelId: id,
            title: title.isEmpty ? id : title,
            avatarUrl: _extractBestThumbnailUrl(thumbs),
            hasNewVideos:
                entry['badges']?['liveBroadcasting'] == true ||
                entry['presentationStyle'] ==
                    'GUIDE_ENTRY_PRESENTATION_STYLE_NEW_CONTENT',
          );
        }
        return;
      }

      for (final value in node.values) {
        visit(value);
      }
    }

    visit(json);
    return PagedResult(
      items: channels.values.toList(),
      continuationToken: continuationToken,
    );
  }

  static String _normalizePlaylistId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('VL') && trimmed.length > 2) {
      return trimmed.substring(2);
    }
    return trimmed;
  }

  static int? _parseVideoCount(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    final digits = RegExp(r'[\d.,]+').firstMatch(text)?.group(0);
    if (digits == null) return null;
    return int.tryParse(digits.replaceAll(RegExp(r'[^0-9]'), ''));
  }

  static String? _extractBestThumbnailUrl(List? list) {
    if (list == null || list.isEmpty) return null;
    for (var i = list.length - 1; i >= 0; i--) {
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
}
