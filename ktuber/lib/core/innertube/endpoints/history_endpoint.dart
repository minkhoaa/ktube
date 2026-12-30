import '../models/history_item.dart';
import '../models/video_item.dart';
import 'discovery_endpoint.dart';
import 'shorts_endpoint.dart';

class HistoryPageResult {
  final List<HistoryItem> items;
  final String? continuationToken;
  final bool? isHistoryPaused;
  final String? pauseFeedbackToken;
  final String? clearAllFeedbackToken;

  const HistoryPageResult({
    this.items = const [],
    this.continuationToken,
    this.isHistoryPaused,
    this.pauseFeedbackToken,
    this.clearAllFeedbackToken,
  });
}

class HistoryEndpoint {
  static HistoryPageResult parse(
    Json json, {
    DateTime? now,
    int initialOffsetIndex = 0,
  }) {
    final anchor = now ?? DateTime.now();
    final items = <HistoryItem>[];
    final seen = <String>{};
    String? continuationToken;
    bool? isHistoryPaused;
    String? pauseFeedbackToken;
    String? clearAllFeedbackToken;
    var orderIndex = initialOffsetIndex;

    void parseActions(dynamic node) {
      if (node is List) {
        for (final child in node) {
          parseActions(child);
        }
        return;
      }
      if (node is! Map) return;
      final btn = node['buttonRenderer'];
      if (btn is Map) {
        final text = DiscoveryEndpoint.label(btn['text']).toLowerCase();
        final token = _extractButtonFeedbackToken(btn);
        if (text.contains('tạm dừng lịch sử xem') ||
            text.contains('pause watch history')) {
          isHistoryPaused ??= false;
          pauseFeedbackToken ??= token;
        } else if (text.contains('bật lịch sử xem') ||
            text.contains('tiếp tục lịch sử xem') ||
            text.contains('turn on watch history') ||
            text.contains('resume watch history')) {
          isHistoryPaused ??= true;
          pauseFeedbackToken ??= token;
        } else if (text.contains('xóa tất cả lịch sử') ||
            text.contains('xóa toàn bộ lịch sử') ||
            text.contains('clear all watch history')) {
          clearAllFeedbackToken ??= token;
        }
      }
      final vmBtn = node['buttonViewModel'];
      if (vmBtn is Map) {
        final text = DiscoveryEndpoint.label(vmBtn['title']).toLowerCase();
        final token = _extractButtonViewModelFeedbackToken(vmBtn);
        if (text.contains('tạm dừng lịch sử xem') ||
            text.contains('pause watch history')) {
          isHistoryPaused ??= false;
          pauseFeedbackToken ??= token;
        } else if (text.contains('bật lịch sử xem') ||
            text.contains('tiếp tục lịch sử xem') ||
            text.contains('turn on watch history') ||
            text.contains('resume watch history')) {
          isHistoryPaused ??= true;
          pauseFeedbackToken ??= token;
        } else if (text.contains('xóa tất cả lịch sử') ||
            text.contains('xóa toàn bộ lịch sử') ||
            text.contains('clear all watch history')) {
          clearAllFeedbackToken ??= token;
        }
      }
      for (final value in node.values) {
        parseActions(value);
      }
    }

    void addVideo(
      VideoItem video, {
      required DateTime sectionBase,
      int? percentWatched,
      String? removeToken,
    }) {
      if (video.id.isEmpty || !seen.add(video.id)) return;
      final durationMs = _parseDurationMs(video.duration);
      final pct = (percentWatched ?? 0).clamp(0, 100);
      final positionMs = durationMs > 0 && pct > 0
          ? ((durationMs * pct) / 100).round()
          : 0;
      final watchedAt = sectionBase.subtract(Duration(seconds: orderIndex++));
      items.add(
        HistoryItem(
          video: video,
          watchedAt: watchedAt,
          positionMs: positionMs,
          durationMs: durationMs,
          isCompleted: pct >= 95,
          feedbackToken: removeToken,
          isRemote: true,
        ),
      );
    }

    void visit(dynamic node, DateTime sectionBase) {
      if (node is List) {
        for (final child in node) {
          visit(child, sectionBase);
        }
        return;
      }
      if (node is! Map) return;

      if (node['browseFeedActionsRenderer'] != null) {
        parseActions(node['browseFeedActionsRenderer']);
        return;
      }

      if (node['continuationItemRenderer'] case Map cont) {
        final next =
            cont['continuationEndpoint']?['continuationCommand']?['token'];
        if (next is String && next.isNotEmpty) {
          continuationToken ??= next;
        }
        return;
      }

      if (node['itemSectionRenderer'] case Map section) {
        final headerText = DiscoveryEndpoint.label(
          section['header']?['itemSectionHeaderRenderer']?['title'],
        ).trim();
        final base = headerText.isNotEmpty
            ? _resolveSectionDate(headerText, anchor, orderIndex)
            : sectionBase;
        visit(section['contents'], base);
        return;
      }

      if (node['videoRenderer'] case Map raw) {
        final map = Json.from(raw);
        final video = VideoItem.fromRenderer(map);
        addVideo(
          video,
          sectionBase: sectionBase,
          percentWatched: _extractPercentWatched(map),
          removeToken: _extractRemoveToken(map['menu']),
        );
        return;
      }

      if (node['lockupViewModel'] case Map raw) {
        final map = Json.from(raw);
        final video = VideoItem.tryFromLockupViewModel(map);
        if (video != null) {
          addVideo(
            video,
            sectionBase: sectionBase,
            percentWatched: _extractLockupPercentWatched(map),
            removeToken: _extractRemoveToken(
              map['metadata']?['lockupMetadataViewModel']?['menuButton'] ??
                  map['menu'],
            ),
          );
        }
        return;
      }

      if (node['shortsLockupViewModel'] != null ||
          node['reelItemRenderer'] != null) {
        for (final reel in ShortsEndpoint.parseShortsJson(Json.from(node))) {
          addVideo(
            reel.toVideoItem(),
            sectionBase: sectionBase,
            removeToken: _extractRemoveToken(
              (node['shortsLockupViewModel'] ?? node['reelItemRenderer'])
                  is Map
                  ? (node['shortsLockupViewModel'] ??
                        node['reelItemRenderer'])['menu']
                  : null,
            ),
          );
        }
        return;
      }

      for (final entry in node.entries) {
        if (_containers.contains(entry.key)) {
          visit(entry.value, sectionBase);
        }
      }
    }

    final twoCol = json['contents']?['twoColumnBrowseResultsRenderer'];
    if (twoCol is Map) {
      parseActions(twoCol['secondaryContents']);
      for (final tab in DiscoveryEndpoint.tabs(json)) {
        if (tab['content'] != null) {
          visit(tab['content'], anchor);
        }
      }
    } else {
      visit(json, anchor);
    }

    return HistoryPageResult(
      items: items,
      continuationToken: continuationToken,
      isHistoryPaused: isHistoryPaused,
      pauseFeedbackToken: pauseFeedbackToken,
      clearAllFeedbackToken: clearAllFeedbackToken,
    );
  }

  static int? _extractPercentWatched(Map<String, dynamic> renderer) {
    final overlays = renderer['thumbnailOverlays'] as List?;
    if (overlays == null) return null;
    for (final overlay in overlays) {
      if (overlay is! Map) continue;
      final resume = overlay['thumbnailOverlayResumePlaybackRenderer'];
      if (resume is Map) {
        final pct = resume['percentDurationWatched'];
        if (pct is int) return pct;
        if (pct is num) return pct.round();
        if (pct is String) return int.tryParse(pct);
      }
    }
    return null;
  }

  static int? _extractLockupPercentWatched(Map<String, dynamic> vm) {
    final overlays =
        vm['contentImage']?['thumbnailViewModel']?['overlays'] as List?;
    if (overlays == null) return null;
    for (final overlay in overlays) {
      if (overlay is! Map) continue;
      final bar =
          overlay['thumbnailOverlayProgressBarViewModel'] ??
          overlay['thumbnailBottomOverlayViewModel']?['progressBar']?['thumbnailOverlayProgressBarViewModel'];
      if (bar is Map) {
        final pct = bar['startPercent'] ?? bar['percentDurationWatched'];
        if (pct is int) return pct;
        if (pct is num) return pct.round();
        if (pct is String) return int.tryParse(pct);
      }
    }
    return null;
  }

  static String? _extractRemoveToken(dynamic menuNode) {
    String? fallbackToken;
    String? explicitToken;

    void visit(dynamic node) {
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
        return;
      }
      if (node is! Map) return;

      final btn = node['buttonRenderer'];
      if (btn is Map) {
        final token =
            btn['serviceEndpoint']?['feedbackEndpoint']?['feedbackToken']
                as String?;
        if (token != null && token.isNotEmpty) {
          final tooltip = (btn['tooltip'] as String? ?? '').toLowerCase();
          final icon = (btn['icon']?['iconType'] as String? ?? '');
          if (icon == 'CLOSE' ||
              icon == 'DELETE' ||
              tooltip.contains('remove') ||
              tooltip.contains('xóa')) {
            explicitToken ??= token;
          } else {
            fallbackToken ??= token;
          }
        }
      }

      final serviceItem = node['menuServiceItemRenderer'];
      if (serviceItem is Map) {
        final token =
            serviceItem['serviceEndpoint']?['feedbackEndpoint']?['feedbackToken']
                as String?;
        if (token != null && token.isNotEmpty) {
          final text = DiscoveryEndpoint.label(
            serviceItem['text'],
          ).toLowerCase();
          final icon = (serviceItem['icon']?['iconType'] as String? ?? '');
          if (icon == 'DELETE' ||
              icon == 'TRASH' ||
              icon == 'REMOVE' ||
              text.contains('watch history') ||
              text.contains('lịch sử xem') ||
              text.contains('danh sách video đã xem')) {
            explicitToken ??= token;
          }
        }
      }

      final listItem = node['listItemViewModel'];
      if (listItem is Map) {
        final token =
            listItem['rendererContext']?['commandContext']?['onTap']?['innertubeCommand']?['feedbackEndpoint']?['feedbackToken']
                as String?;
        if (token != null && token.isNotEmpty) {
          final text = DiscoveryEndpoint.label(
            listItem['title'],
          ).toLowerCase();
          if (text.contains('watch history') ||
              text.contains('lịch sử xem') ||
              text.contains('xóa')) {
            explicitToken ??= token;
          }
        }
      }

      for (final value in node.values) {
        visit(value);
      }
    }

    visit(menuNode);
    return explicitToken ?? fallbackToken;
  }

  static String? _extractButtonFeedbackToken(Map btn) {
    final direct =
        btn['serviceEndpoint']?['feedbackEndpoint']?['feedbackToken']
            as String?;
    if (direct != null && direct.isNotEmpty) return direct;
    final navDialog =
        btn['navigationEndpoint']?['confirmDialogEndpoint']?['content']?['confirmDialogRenderer']?['confirmButton']?['buttonRenderer']?['serviceEndpoint']?['feedbackEndpoint']?['feedbackToken']
            as String?;
    if (navDialog != null && navDialog.isNotEmpty) return navDialog;
    final svcDialog =
        btn['serviceEndpoint']?['confirmDialogEndpoint']?['content']?['confirmDialogRenderer']?['confirmButton']?['buttonRenderer']?['serviceEndpoint']?['feedbackEndpoint']?['feedbackToken']
            as String?;
    if (svcDialog != null && svcDialog.isNotEmpty) return svcDialog;
    return null;
  }

  static String? _extractButtonViewModelFeedbackToken(Map btn) {
    final cmd =
        btn['onTap']?['innertubeCommand'] ??
        btn['rendererContext']?['commandContext']?['onTap']?['innertubeCommand'];
    if (cmd is! Map) return null;
    final direct = cmd['feedbackEndpoint']?['feedbackToken'] as String?;
    if (direct != null && direct.isNotEmpty) return direct;
    final dialog =
        cmd['confirmDialogEndpoint']?['content']?['confirmDialogRenderer']?['confirmButton']?['buttonRenderer']?['serviceEndpoint']?['feedbackEndpoint']?['feedbackToken']
            as String?;
    return dialog;
  }

  static int _parseDurationMs(String duration) {
    final trimmed = duration.trim();
    if (!RegExp(r'^(?:\d+:){1,2}\d{1,2}$').hasMatch(trimmed)) return 0;
    final seconds = trimmed
        .split(':')
        .fold<int>(0, (acc, part) => acc * 60 + int.parse(part));
    return seconds * 1000;
  }

  static DateTime _resolveSectionDate(
    String header,
    DateTime anchor,
    int orderIndex,
  ) {
    final lower = header.trim().toLowerCase();
    final todayEnd = DateTime(anchor.year, anchor.month, anchor.day, 23, 59);
    if (lower == 'hôm nay' || lower == 'today') {
      return anchor;
    }
    if (lower == 'hôm qua' || lower == 'yesterday') {
      return todayEnd.subtract(const Duration(days: 1));
    }
    final weekday = _weekdayFromLabel(lower);
    if (weekday != null) {
      var diff = (anchor.weekday - weekday) % 7;
      if (diff <= 1) diff += 7;
      return todayEnd.subtract(Duration(days: diff));
    }
    final viDate = RegExp(
      r'(\d{1,2})\s+thg\s+(\d{1,2})(?:[,\s]+(\d{4}))?',
    ).firstMatch(lower);
    if (viDate != null) {
      final day = int.parse(viDate[1]!);
      final month = int.parse(viDate[2]!);
      final year = viDate[3] != null ? int.parse(viDate[3]!) : anchor.year;
      var dt = DateTime(year, month, day, 23, 0);
      if (viDate[3] == null && dt.isAfter(anchor)) {
        dt = DateTime(year - 1, month, day, 23, 0);
      }
      return dt;
    }
    final enDate = RegExp(
      r'(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+(\d{1,2})(?:[,\s]+(\d{4}))?',
    ).firstMatch(lower);
    if (enDate != null) {
      const months = {
        'jan': 1,
        'feb': 2,
        'mar': 3,
        'apr': 4,
        'may': 5,
        'jun': 6,
        'jul': 7,
        'aug': 8,
        'sep': 9,
        'oct': 10,
        'nov': 11,
        'dec': 12,
      };
      final month = months[enDate[1]!]!;
      final day = int.parse(enDate[2]!);
      final year = enDate[3] != null ? int.parse(enDate[3]!) : anchor.year;
      var dt = DateTime(year, month, day, 23, 0);
      if (enDate[3] == null && dt.isAfter(anchor)) {
        dt = DateTime(year - 1, month, day, 23, 0);
      }
      return dt;
    }
    return anchor.subtract(Duration(days: 7 + (orderIndex ~/ 20)));
  }

  static int? _weekdayFromLabel(String lower) => switch (lower) {
    'thứ hai' || 'monday' => DateTime.monday,
    'thứ ba' || 'tuesday' => DateTime.tuesday,
    'thứ tư' || 'wednesday' => DateTime.wednesday,
    'thứ năm' || 'thursday' => DateTime.thursday,
    'thứ sáu' || 'friday' => DateTime.friday,
    'thứ bảy' || 'saturday' => DateTime.saturday,
    'chủ nhật' || 'sunday' => DateTime.sunday,
    _ => null,
  };

  static const _containers = {
    'contents',
    'content',
    'items',
    'results',
    'sectionListRenderer',
    'richGridRenderer',
    'richItemRenderer',
    'richSectionRenderer',
    'richShelfRenderer',
    'reelShelfRenderer',
    'shelfRenderer',
    'horizontalListRenderer',
    'verticalListRenderer',
    'gridRenderer',
    'expandedShelfContentsRenderer',
    'onResponseReceivedActions',
    'onResponseReceivedEndpoints',
    'appendContinuationItemsAction',
    'continuationItems',
    'continuationContents',
    'sectionListContinuation',
    'itemSectionContinuation',
  };
}
