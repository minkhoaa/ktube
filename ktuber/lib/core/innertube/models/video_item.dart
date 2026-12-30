class VideoItem {
  final bool isShort;
  final String id;
  final String title;
  final String author;
  final String duration;
  final String thumbnailUrl;
  final String? viewCount;
  final String? publishedTime;
  final String? channelId;
  final String? channelAvatarUrl;
  final String? notInterestedFeedbackToken;
  final String? dontRecommendChannelFeedbackToken;

  const VideoItem({
    this.isShort = false,
    required this.id,
    required this.title,
    required this.author,
    required this.duration,
    required this.thumbnailUrl,
    this.viewCount,
    this.publishedTime,
    this.channelId,
    this.channelAvatarUrl,
    this.notInterestedFeedbackToken,
    this.dontRecommendChannelFeedbackToken,
  });

  bool get isLive {
    final badge = duration.trim().toLowerCase();
    final views = viewCount?.toLowerCase() ?? '';
    return badge.contains('live') ||
        badge.contains('trực tiếp') ||
        badge.contains('truc tiep') ||
        (badge.isEmpty &&
            (views.contains('đang xem') || views.endsWith(' watching')));
  }

  Map<String, dynamic> toMap() => {
    if (isShort) 'isShort': true,
    'id': id,
    'title': title,
    'author': author,
    'duration': duration,
    'thumbnailUrl': thumbnailUrl,
    'viewCount': viewCount,
    'publishedTime': publishedTime,
    'channelId': channelId,
    'channelAvatarUrl': channelAvatarUrl,
  };

  factory VideoItem.fromMap(Map<String, dynamic> map) => VideoItem(
    isShort: map['isShort'] == true,
    id: map['id'] as String,
    title: map['title'] as String,
    author: map['author'] as String,
    duration: map['duration'] as String,
    thumbnailUrl: map['thumbnailUrl'] as String,
    viewCount: map['viewCount'] as String?,
    publishedTime: map['publishedTime'] as String?,
    channelId: map['channelId'] as String?,
    channelAvatarUrl: map['channelAvatarUrl'] as String?,
  );

  VideoItem withChannel({
    String? id,
    String? name,
    String? avatar,
    bool short = false,
  }) => VideoItem(
    id: this.id,
    title: title,
    author: author.isEmpty ? name ?? '' : author,
    duration: duration,
    thumbnailUrl: thumbnailUrl,
    viewCount: viewCount,
    publishedTime: publishedTime,
    channelId: channelId?.isNotEmpty == true ? channelId : id,
    channelAvatarUrl: channelAvatarUrl ?? avatar,
    isShort: short || isShort,
    notInterestedFeedbackToken: notInterestedFeedbackToken,
    dontRecommendChannelFeedbackToken: dontRecommendChannelFeedbackToken,
  );

  static ({String? notInterested, String? dontRecommend})
  _extractFeedFeedbackTokens(dynamic menuNode) {
    String? notInterested;
    String? dontRecommend;
    void visit(dynamic node) {
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
        return;
      }
      if (node is! Map) return;
      final serviceItem = node['menuServiceItemRenderer'];
      if (serviceItem is Map) {
        final token =
            serviceItem['serviceEndpoint']?['feedbackEndpoint']?['feedbackToken']
                as String?;
        if (token != null && token.isNotEmpty) {
          final iconType = serviceItem['icon']?['iconType'] as String? ?? '';
          final text = (_extractText(serviceItem['text']) ?? '').toLowerCase();
          if (iconType == 'NOT_INTERESTED' ||
              text.contains('not interested') ||
              text.contains('không quan tâm')) {
            notInterested ??= token;
          } else if (iconType == 'REMOVE' ||
              iconType == 'DO_NOT_DISTURB' ||
              text.contains("don't recommend") ||
              text.contains('không đề xuất')) {
            dontRecommend ??= token;
          }
        }
      }
      final listItem = node['listItemViewModel'];
      if (listItem is Map) {
        final token =
            listItem['rendererContext']?['commandContext']?['onTap']?['innertubeCommand']?['feedbackEndpoint']?['feedbackToken']
                as String?;
        if (token != null && token.isNotEmpty) {
          final text = (_extractText(listItem['title']) ?? '').toLowerCase();
          if (text.contains('not interested') ||
              text.contains('không quan tâm')) {
            notInterested ??= token;
          } else if (text.contains("don't recommend") ||
              text.contains('không đề xuất')) {
            dontRecommend ??= token;
          }
        }
      }
      for (final value in node.values) {
        visit(value);
      }
    }

    visit(menuNode);
    return (notInterested: notInterested, dontRecommend: dontRecommend);
  }

  static String? _extractText(dynamic obj) {
    if (obj == null) return null;
    if (obj is String) return obj;
    if (obj is Map) {
      if (obj['simpleText'] is String) return obj['simpleText'] as String;
      if (obj['content'] is String) return obj['content'] as String;
      if (obj['runs'] is List) {
        return (obj['runs'] as List)
            .whereType<Map>()
            .map((r) => r['text']?.toString() ?? '')
            .join();
      }
    }
    return null;
  }

  factory VideoItem.fromRenderer(Map<String, dynamic> json) {
    final endpoint = json['navigationEndpoint'];
    final videoId =
        (json['videoId'] ??
                endpoint?['watchEndpoint']?['videoId'] ??
                endpoint?['reelWatchEndpoint']?['videoId'])
            as String? ??
        '';
    final title = _extractText(json['title']) ?? '';

    String channelId = '';
    final ownerOrByline =
        json['ownerText'] ??
        json['shortBylineText'] ??
        json['longBylineText'] ??
        json['bylineText'];
    final author = _extractText(ownerOrByline) ?? '';
    if (ownerOrByline is Map) {
      final runs = ownerOrByline['runs'];
      if (runs is List && runs.isNotEmpty && runs.first is Map) {
        final firstRun = runs.first as Map;
        channelId =
            firstRun['navigationEndpoint']?['browseEndpoint']?['browseId']
                as String? ??
            '';
      }
    }

    String? channelAvatarUrl;
    final channelThumb =
        json['channelThumbnailSupportedRenderers']?['channelThumbnailWithLinkRenderer']?['thumbnail']?['thumbnails']
            as List?;
    if (channelThumb != null &&
        channelThumb.isNotEmpty &&
        channelThumb.last is Map) {
      channelAvatarUrl = (channelThumb.last as Map)['url'] as String?;
    }

    final live = (json['badges'] as List? ?? []).any(
      (badge) =>
          badge['metadataBadgeRenderer']?['style'] ==
          'BADGE_STYLE_TYPE_LIVE_NOW',
    );
    final duration = live ? 'LIVE' : _extractText(json['lengthText']) ?? '';

    String thumbnailUrl = '';
    if (json['thumbnail'] is Map) {
      final thumbs = (json['thumbnail'] as Map)['thumbnails'] as List?;
      if (thumbs != null && thumbs.isNotEmpty && thumbs.last is Map) {
        thumbnailUrl = (thumbs.last as Map)['url'] as String? ?? '';
      }
    }

    final viewCount =
        _extractText(json['viewCountText']) ??
        _extractText(json['shortViewCountText']) ??
        _extractText(json['metadataText']);
    final publishedTime = _extractText(json['publishedTimeText']);

    final feedback = _extractFeedFeedbackTokens(json['menu']);

    return VideoItem(
      id: videoId,
      isShort: endpoint?['reelWatchEndpoint'] != null,
      title: title,
      author: author,
      duration: duration,
      thumbnailUrl: thumbnailUrl,
      viewCount: viewCount,
      publishedTime: publishedTime,
      channelId: channelId,
      channelAvatarUrl: channelAvatarUrl,
      notInterestedFeedbackToken: feedback.notInterested,
      dontRecommendChannelFeedbackToken: feedback.dontRecommend,
    );
  }

  static VideoItem? tryFromLockupViewModel(Map<String, dynamic> vm) {
    final contentType = vm['contentType'] as String?;
    if (contentType != null &&
        contentType != 'LOCKUP_CONTENT_TYPE_VIDEO' &&
        contentType != 'LOCKUP_CONTENT_TYPE_SHORTS' &&
        contentType != 'LOCKUP_CONTENT_TYPE_CLIP') {
      return null;
    }

    final rendererContext = vm['rendererContext'] as Map?;
    final watchVideoId =
        rendererContext?['commandContext']?['onTap']?['innertubeCommand']?['watchEndpoint']?['videoId']
            as String?;
    final reelVideoId =
        rendererContext?['commandContext']?['onTap']?['innertubeCommand']?['reelWatchEndpoint']?['videoId']
            as String?;
    final contentId = vm['contentId'] as String?;
    final videoId = (watchVideoId != null && watchVideoId.isNotEmpty)
        ? watchVideoId
        : (reelVideoId != null && reelVideoId.isNotEmpty)
        ? reelVideoId
        : (contentId ?? '');
    if (videoId.isEmpty) return null;

    String thumbnailUrl = '';
    String duration = '';
    final contentImage = vm['contentImage'] as Map?;
    final thumbVm =
        (contentImage?['thumbnailViewModel'] ??
                contentImage?['collectionThumbnailViewModel']?['primaryThumbnail']?['thumbnailViewModel'])
            as Map?;
    if (thumbVm != null) {
      final sources = thumbVm['image']?['sources'] as List?;
      if (sources != null) {
        for (int i = sources.length - 1; i >= 0; i--) {
          final entry = sources[i];
          if (entry is Map) {
            final url = entry['url'] as String?;
            if (url != null && url.isNotEmpty) {
              thumbnailUrl = url;
              break;
            }
          }
        }
      }
      final overlays = thumbVm['overlays'] as List?;
      if (overlays != null) {
        for (final overlay in overlays) {
          if (overlay is! Map) continue;
          final badges =
              (overlay['thumbnailBottomOverlayViewModel']?['badges'] ??
                      overlay['thumbnailOverlayBadgeViewModel']?['thumbnailBadges'])
                  as List?;
          if (badges != null) {
            for (final badge in badges) {
              if (badge is! Map) continue;
              final badgeVm = badge['thumbnailBadgeViewModel'] as Map?;
              final text =
                  badgeVm?['badgeStyle'] == 'THUMBNAIL_BADGE_STYLE_LIVE'
                  ? 'LIVE'
                  : _extractText(badgeVm?['text']);
              if (text != null && text.trim().isNotEmpty) {
                duration = text.trim();
                break;
              }
            }
          }
          if (duration.isEmpty &&
              overlay['thumbnailOverlayTimeStatusRenderer'] is Map) {
            final text = _extractText(
              (overlay['thumbnailOverlayTimeStatusRenderer'] as Map)['text'],
            );
            if (text != null && text.trim().isNotEmpty) {
              duration = text.trim();
            }
          }
          if (duration.isNotEmpty) break;
        }
      }
    }

    String title = '';
    String author = '';
    String? viewCount;
    String? publishedTime;
    String? channelId;
    String? channelAvatarUrl;

    final metaVm = vm['metadata']?['lockupMetadataViewModel'] as Map?;
    if (metaVm != null) {
      title = _extractText(metaVm['title']) ?? '';

      final avatarVm = metaVm['image']?['decoratedAvatarViewModel'] as Map?;
      if (avatarVm != null) {
        final avatarSources =
            avatarVm['avatar']?['avatarViewModel']?['image']?['sources']
                as List?;
        if (avatarSources != null &&
            avatarSources.isNotEmpty &&
            avatarSources.last is Map) {
          channelAvatarUrl = (avatarSources.last as Map)['url'] as String?;
        }
        channelId =
            avatarVm['rendererContext']?['commandContext']?['onTap']?['innertubeCommand']?['browseEndpoint']?['browseId']
                as String?;
      }

      final rows =
          metaVm['metadata']?['contentMetadataViewModel']?['metadataRows']
              as List?;
      if (rows != null) {
        final rowTexts = <List<String>>[];
        for (final row in rows) {
          if (row is! Map) continue;
          final parts = row['metadataParts'] as List?;
          if (parts == null) continue;
          final texts = <String>[];
          for (final part in parts) {
            if (part is! Map) continue;
            final partText = part['text'];
            final txt = _extractText(partText);
            if (txt != null && txt.trim().isNotEmpty) {
              texts.add(txt.trim());
            }
            if (channelId == null && partText is Map) {
              final commandRuns = partText['commandRuns'] as List?;
              if (commandRuns != null) {
                for (final run in commandRuns) {
                  if (run is! Map) continue;
                  final cid =
                      run['onTap']?['innertubeCommand']?['browseEndpoint']?['browseId']
                          as String?;
                  if (cid != null && cid.isNotEmpty) {
                    channelId = cid;
                    break;
                  }
                }
              }
            }
          }
          if (texts.isNotEmpty) {
            rowTexts.add(texts);
          }
        }

        if (rowTexts.length == 1 &&
            rowTexts.first.length >= 2 &&
            channelId == null) {
          viewCount = rowTexts.first.first;
          publishedTime = rowTexts.first[1];
        } else if (rowTexts.isNotEmpty) {
          author = rowTexts.first.first;
          if (rowTexts.length >= 2) {
            viewCount = rowTexts[1].first;
            publishedTime = rowTexts[1].elementAtOrNull(1);
          }
        }
      }
    }

    final feedback = _extractFeedFeedbackTokens(
      metaVm?['menuButton'] ?? vm['menu'],
    );

    return VideoItem(
      id: videoId,
      title: title,
      author: author,
      duration: duration,
      thumbnailUrl: thumbnailUrl,
      viewCount: viewCount,
      publishedTime: publishedTime,
      channelId: channelId,
      channelAvatarUrl: channelAvatarUrl,
      isShort:
          reelVideoId != null || contentType == 'LOCKUP_CONTENT_TYPE_SHORTS',
      notInterestedFeedbackToken: feedback.notInterested,
      dontRecommendChannelFeedbackToken: feedback.dontRecommend,
    );
  }
}
