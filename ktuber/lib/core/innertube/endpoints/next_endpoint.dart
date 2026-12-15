import '../models/video_item.dart';
import '../models/watch_next_response.dart';
import '../models/comment_thread.dart';

class NextEndpoint {
  static WatchNextResponse parseWatchNextJson(
    Map<String, dynamic> json,
    String videoId,
  ) {
    String title = '';
    String description = '';
    String channelId = '';
    String channelTitle = '';
    String? channelAvatarUrl;
    String? subscriberCountText;
    int? viewCount;
    String? publishDateText;
    String? commentContinuationToken;
    int? commentCount;
    bool commentsDisabled = false;
    final List<VideoItem> relatedVideos = [];
    final Set<String> seenRelatedIds = {};

    try {
      final results =
          json['contents']?['twoColumnWatchNextResults']?['results']?['results']?['contents']
              as List?;
      if (results != null) {
        for (final item in results) {
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);

          // Primary Info
          if (map.containsKey('videoPrimaryInfoRenderer')) {
            final primary = Map<String, dynamic>.from(
              map['videoPrimaryInfoRenderer'] as Map,
            );
            title = _extractText(primary['title']) ?? title;
            final viewRenderer =
                primary['viewCount']?['videoViewCountRenderer'] as Map?;
            final viewsText =
                _extractText(viewRenderer?['viewCount']) ??
                viewRenderer?['originalViewCount'] as String? ??
                _extractText(viewRenderer?['shortViewCount']);
            if (viewsText != null && viewsText.contains(RegExp(r'\d'))) {
              viewCount = _parseShortCount(viewsText);
            }
            publishDateText = _extractText(primary['dateText']);
          }

          // Secondary Info
          if (map.containsKey('videoSecondaryInfoRenderer')) {
            final secondary = Map<String, dynamic>.from(
              map['videoSecondaryInfoRenderer'] as Map,
            );
            final owner = secondary['owner']?['videoOwnerRenderer'] as Map?;
            if (owner != null) {
              channelTitle = _extractText(owner['title']) ?? channelTitle;
              channelId =
                  owner['navigationEndpoint']?['browseEndpoint']?['browseId']
                      as String? ??
                  owner['title']?['runs']?[0]?['navigationEndpoint']?['browseEndpoint']?['browseId']
                      as String? ??
                  channelId;
              subscriberCountText = _extractText(owner['subscriberCountText']);
              final thumbs = owner['thumbnail']?['thumbnails'] as List?;
              if (thumbs != null && thumbs.isNotEmpty && thumbs.last is Map) {
                channelAvatarUrl = (thumbs.last as Map)['url'] as String?;
              }
            }

            final descAttr =
                secondary['attributedDescription']?['content'] as String?;
            if (descAttr != null && descAttr.isNotEmpty) {
              description = descAttr;
            } else {
              description =
                  _extractText(secondary['description']) ?? description;
            }
          }

          // Comments Section
          if (map.containsKey('itemSectionRenderer')) {
            final itemSection = Map<String, dynamic>.from(
              map['itemSectionRenderer'] as Map,
            );
            final contents = itemSection['contents'] as List?;
            if (contents != null) {
              for (final subItem in contents) {
                if (subItem is! Map) continue;
                if (subItem.containsKey('commentsEntryPointHeaderRenderer')) {
                  final header =
                      subItem['commentsEntryPointHeaderRenderer'] as Map?;
                  final countStr = _extractText(header?['commentCount']);
                  if (countStr != null && countStr.trim().isNotEmpty) {
                    final parsed = _parseShortCount(countStr);
                    if (parsed > 0 || countStr.trim() == '0') {
                      commentCount = parsed;
                    }
                  }
                } else if (subItem.containsKey('messageRenderer')) {
                  final msg = _extractText(subItem['messageRenderer']?['text']);
                  if (msg != null &&
                      (msg.toLowerCase().contains('comments are turned off') ||
                          msg.toLowerCase().contains('tắt tính năng bình luận'))) {
                    commentsDisabled = true;
                  }
                }
              }
            }

            // Extract continuation token
            final continuations = itemSection['continuations'] as List?;
            if (continuations != null &&
                continuations.isNotEmpty &&
                continuations.first is Map) {
              commentContinuationToken ??=
                  (continuations.first as Map)['nextContinuationData']?['continuation']
                      as String?;
            }
            if (commentContinuationToken == null && contents != null) {
              for (final subItem in contents) {
                if (subItem is Map &&
                    subItem.containsKey('continuationItemRenderer')) {
                  commentContinuationToken =
                      subItem['continuationItemRenderer']?['continuationEndpoint']?['continuationCommand']?['token']
                          as String?;
                }
              }
            }
          }
        }
      }

      // Fallback: check engagementPanels for comment continuation token & count on WEB 2026
      if (commentContinuationToken == null || commentCount == null) {
        final panels = json['engagementPanels'] as List?;
        if (panels != null) {
          for (final panel in panels) {
            if (panel is! Map) continue;
            final renderer =
                panel['engagementPanelSectionListRenderer'] as Map?;
            if (renderer == null) continue;
            final panelId = renderer['panelIdentifier'] as String? ?? '';
            if (!panelId.contains('comment')) continue;

            if (commentCount == null) {
              final countText = _extractText(
                renderer['header']?['engagementPanelTitleHeaderRenderer']?['contextualInfo'],
              );
              if (countText != null && countText.trim().isNotEmpty) {
                final parsed = _parseShortCount(countText);
                if (parsed > 0 || countText.trim() == '0') {
                  commentCount = parsed;
                }
              }
            }

            if (commentContinuationToken == null) {
              final sections =
                  renderer['content']?['sectionListRenderer']?['contents']
                      as List?;
              if (sections == null) continue;
              for (final sec in sections) {
                if (sec is! Map) continue;
                final secContents =
                    sec['itemSectionRenderer']?['contents'] as List?;
                if (secContents == null) continue;
                for (final sub in secContents) {
                  if (sub is Map && sub.containsKey('continuationItemRenderer')) {
                    commentContinuationToken =
                        sub['continuationItemRenderer']?['continuationEndpoint']?['continuationCommand']?['token']
                            as String?;
                    if (commentContinuationToken != null) break;
                  }
                }
                if (commentContinuationToken != null) break;
              }
            }
          }
        }
      }

      // Related Videos: supports both legacy compactVideoRenderer AND YouTube 2026 lockupViewModel
      final secondaryResults =
          json['contents']?['twoColumnWatchNextResults']?['secondaryResults']?['secondaryResults']?['results']
              as List?;
      if (secondaryResults != null) {
        _extractRelatedItems(secondaryResults, relatedVideos, seenRelatedIds);
      }
    } catch (_) {}

    final markers = <int, String>{};
    String? chat;
    void visit(dynamic node) {
      if (node is List) {
        for (final entry in node) {
          visit(entry);
        }
      } else if (node is Map) {
        final marker =
            node['chapterRenderer'] ?? node['macroMarkersListItemRenderer'];
        if (marker is Map) {
          final label = _extractText(marker['title'])?.trim();
          if (label != null && label.isNotEmpty) {
            final start = _markerStart(marker);
            if (start != null && start >= 0) markers[start] = label;
          }
        }
        final liveChat =
            node['liveChatRenderer'] ?? node['liveChatContinuation'];
        if (liveChat case {'continuations': List tokens}) {
          for (final entry in tokens.whereType<Map>()) {
            for (final value in entry.values) {
              if (value case {
                'continuation': String token,
              } when token.isNotEmpty) {
                chat ??= token;
              }
            }
          }
        }
        for (final key in node.keys) {
          if (key != 'secondaryResults') visit(node[key]);
        }
      }
    }

    visit(json);
    final starts = markers.keys.toList()..sort();
    return WatchNextResponse(
      videoId: videoId,
      liveChatContinuation: chat,
      chapters: starts.isEmpty
          ? _descriptionChapters(description)
          : [
              for (final ms in starts)
                VideoChapter(
                  title: markers[ms]!,
                  start: Duration(milliseconds: ms),
                ),
            ],
      title: title,
      description: description,
      channelId: channelId,
      channelTitle: channelTitle,
      channelAvatarUrl: channelAvatarUrl,
      subscriberCountText: subscriberCountText,
      viewCount: viewCount,
      publishDateText: publishDateText,
      relatedVideos: relatedVideos,
      commentContinuationToken: commentContinuationToken,
      commentCount: commentCount,
      commentsDisabled: commentsDisabled,
    );
  }

  static int? _markerStart(Map marker) {
    final ms = int.tryParse(
      '${marker['timeRangeStartMillis'] ?? marker['startTimeMs']}',
    );
    if (ms != null) return ms;
    final endpoint = marker['onTap'] ?? marker['navigationEndpoint'];
    final seconds = endpoint is Map && endpoint['watchEndpoint'] is Map
        ? endpoint['watchEndpoint']['startTimeSeconds']
        : marker['startTimeSeconds'];
    final start = int.tryParse('$seconds');
    if (start != null) return start * 1000;
    final time = _extractText(marker['timeDescription'])?.trim() ?? '';
    return RegExp('^${VideoChapter.timestampPattern}\$').hasMatch(time)
        ? VideoChapter.parseTime(time).inMilliseconds
        : null;
  }

  static final _chapterLine = RegExp(
    r'^\s*(' +
        VideoChapter.timestampPattern +
        r')(?:\s+|[-–—:]+)\s*[-–—:]?\s*(.+)$',
  );

  static List<VideoChapter> _descriptionChapters(String description) {
    final chapters = <VideoChapter>[];
    for (final line in description.split('\n')) {
      final match = _chapterLine.firstMatch(line.trim());
      if (match == null) continue;
      final start = VideoChapter.parseTime(match[1]!);
      if (chapters.isEmpty
          ? start.inSeconds > 5
          : start <= chapters.last.start) {
        return const [];
      }
      chapters.add(VideoChapter(title: match[2]!.trim(), start: start));
    }
    return chapters.length >= 2 ? chapters : const [];
  }

  static void _extractRelatedItems(
    List items,
    List<VideoItem> out,
    Set<String> seenIds,
  ) {
    for (final raw in items) {
      if (raw is! Map) continue;

      if (raw.containsKey('compactVideoRenderer') &&
          raw['compactVideoRenderer'] is Map) {
        final renderer = Map<String, dynamic>.from(
          raw['compactVideoRenderer'] as Map,
        );
        final id = renderer['videoId'] as String? ?? '';
        if (id.isNotEmpty && seenIds.add(id)) {
          final relTitle = _extractText(renderer['title']) ?? '';
          final relAuthor =
              _extractText(renderer['shortBylineText']) ??
              _extractText(renderer['longBylineText']) ??
              '';
          final relDuration = _extractText(renderer['lengthText']) ?? '';
          String relThumb = '';
          final thumbs = renderer['thumbnail']?['thumbnails'] as List?;
          if (thumbs != null && thumbs.isNotEmpty && thumbs.last is Map) {
            relThumb = (thumbs.last as Map)['url'] as String? ?? '';
          }
          final relViews =
              _extractText(renderer['viewCountText']) ??
              _extractText(renderer['shortViewCountText']);
          final relPublished = _extractText(renderer['publishedTimeText']);
          String? relChannelId;
          final bylineRuns =
              (renderer['shortBylineText']?['runs'] ??
                      renderer['longBylineText']?['runs'])
                  as List?;
          if (bylineRuns != null &&
              bylineRuns.isNotEmpty &&
              bylineRuns.first is Map) {
            relChannelId =
                (bylineRuns.first as Map)['navigationEndpoint']?['browseEndpoint']?['browseId']
                    as String?;
          }
          out.add(
            VideoItem(
              id: id,
              title: relTitle,
              author: relAuthor,
              duration: relDuration,
              thumbnailUrl: relThumb,
              viewCount: relViews,
              publishedTime: relPublished,
              channelId: relChannelId,
            ),
          );
        }
      } else if (raw.containsKey('lockupViewModel') &&
          raw['lockupViewModel'] is Map) {
        final video = VideoItem.tryFromLockupViewModel(
          Map<String, dynamic>.from(raw['lockupViewModel'] as Map),
        );
        if (video != null && video.id.isNotEmpty && seenIds.add(video.id)) {
          out.add(video);
        }
      } else if (raw.containsKey('itemSectionRenderer') &&
          raw['itemSectionRenderer'] is Map) {
        final nested =
            (raw['itemSectionRenderer'] as Map)['contents'] as List?;
        if (nested != null) {
          _extractRelatedItems(nested, out, seenIds);
        }
      }
    }
  }

  static List<CommentThread> parseCommentsJson(Map<String, dynamic> json) {
    final List<CommentThread> comments = [];
    try {
      // Index entity payloads for YouTube 2025/2026 commentViewModel format
      final entityByKey = <String, Map<String, dynamic>>{};
      final mutations =
          json['frameworkUpdates']?['entityBatchUpdate']?['mutations'] as List?;
      if (mutations != null) {
        for (final m in mutations) {
          if (m is! Map) continue;
          final entityKey = m['entityKey'] as String?;
          final payload = m['payload']?['commentEntityPayload'];
          if (entityKey != null && payload is Map) {
            entityByKey[entityKey] = Map<String, dynamic>.from(payload);
          }
        }
      }

      List? items;
      final endpoints = json['onResponseReceivedEndpoints'] as List?;
      if (endpoints != null && endpoints.isNotEmpty) {
        for (final ep in endpoints) {
          if (ep is Map) {
            final reloadCmd =
                ep['reloadContinuationItemsCommand'] ??
                ep['appendContinuationItemsAction'];
            if (reloadCmd is Map && reloadCmd['continuationItems'] is List) {
              items = reloadCmd['continuationItems'] as List;
              if (items.any(
                (i) => i is Map && i.containsKey('commentThreadRenderer'),
              )) {
                break;
              }
            }
          }
        }
      }

      if (items == null && json.containsKey('continuationContents')) {
        items =
            json['continuationContents']?['itemSectionContinuation']?['contents']
                as List?;
      }

      if (items != null) {
        for (final item in items) {
          if (item is! Map) continue;
          if (!item.containsKey('commentThreadRenderer')) continue;
          final thread = Map<String, dynamic>.from(
            item['commentThreadRenderer'] as Map,
          );

          // Reply continuation token
          String? replyToken;
          final replies =
              thread['replies']?['commentRepliesRenderer']?['contents']
                  as List?;
          if (replies != null && replies.isNotEmpty) {
            for (final r in replies) {
              if (r is Map && r.containsKey('continuationItemRenderer')) {
                replyToken =
                    r['continuationItemRenderer']?['continuationEndpoint']?['continuationCommand']?['token']
                        as String?;
              }
            }
          }

          // Legacy commentRenderer
          final commentRenderer = thread['comment']?['commentRenderer'] as Map?;
          if (commentRenderer != null) {
            final commentId = commentRenderer['commentId'] as String? ?? '';
            final authorName =
                _extractText(commentRenderer['authorText']) ?? 'User';
            String? authorAvatarUrl;
            final thumbs =
                commentRenderer['authorThumbnail']?['thumbnails'] as List?;
            if (thumbs != null && thumbs.isNotEmpty && thumbs.last is Map) {
              authorAvatarUrl = (thumbs.last as Map)['url'] as String?;
            }
            final text = _extractText(commentRenderer['contentText']) ?? '';
            final publishedTime =
                _extractText(commentRenderer['publishedTimeText']) ?? '';
            final voteCountStr = _extractText(commentRenderer['voteCount']);
            final likeCount = _parseShortCount(voteCountStr);
            final replyCount = commentRenderer['replyCount'] as int? ?? 0;
            final isOwner =
                commentRenderer['authorIsChannelOwner'] as bool? ?? false;

            comments.add(
              CommentThread(
                commentId: commentId,
                authorName: authorName,
                authorAvatarUrl: authorAvatarUrl,
                text: text,
                publishedTimeText: publishedTime,
                likeCount: likeCount,
                replyCount: replyCount,
                isChannelOwner: isOwner,
                replyContinuationToken: replyToken,
              ),
            );
            continue;
          }

          // New WEB commentViewModel + entityBatchUpdate
          final commentVm = thread['commentViewModel']?['commentViewModel'] as Map?;
          final commentKey = commentVm?['commentKey'] as String?;
          if (commentKey != null && entityByKey.containsKey(commentKey)) {
            final entity = entityByKey[commentKey]!;
            final props = entity['properties'] as Map? ?? const {};
            final author = entity['author'] as Map? ?? const {};
            final toolbar = entity['toolbar'] as Map? ?? const {};
            final commentId =
                props['commentId'] as String? ??
                commentVm?['commentId'] as String? ??
                '';
            final authorName = author['displayName'] as String? ?? 'User';
            final authorAvatarUrl = author['avatarThumbnailUrl'] as String?;
            final text = _extractText(props['content']) ?? '';
            final publishedTime = props['publishedTime'] as String? ?? '';
            final likeCount = _parseShortCount(
              toolbar['likeCountNotliked'] as String? ??
                  toolbar['likeCountA11y'] as String?,
            );
            final replyCount = _parseShortCount(
              toolbar['replyCount'] as String?,
            );
            final isOwner = author['isCreator'] as bool? ?? false;

            comments.add(
              CommentThread(
                commentId: commentId,
                authorName: authorName,
                authorAvatarUrl: authorAvatarUrl,
                text: text,
                publishedTimeText: publishedTime,
                likeCount: likeCount,
                replyCount: replyCount,
                isChannelOwner: isOwner,
                replyContinuationToken: replyToken,
              ),
            );
          }
        }
      }
    } catch (_) {}

    return comments;
  }

  static String? _extractText(dynamic obj) {
    if (obj == null) return null;
    if (obj is String) return obj;
    if (obj is Map) {
      if (obj['simpleText'] is String) {
        return obj['simpleText'] as String;
      }
      if (obj['content'] is String) {
        return obj['content'] as String;
      }
      if (obj['runs'] is List) {
        final runs = obj['runs'] as List;
        return runs
            .map((r) => (r is Map && r['text'] != null) ? r['text'].toString() : '')
            .join();
      }
    }
    return null;
  }

  static final RegExp _shortCountUnitRegex = RegExp(
    r'([0-9]+(?:[.,][0-9]+)?)\s*(TRIỆU|TRIEU|NGHÌN|NGHIN|TỶ|TY|TR|K|M|B|N|T)(?:$|\s)',
  );

  static int _parseShortCount(String? text) {
    if (text == null || text.trim().isEmpty) return 0;
    final clean = text
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u202F', ' ')
        .trim()
        .toUpperCase();
    try {
      final match = _shortCountUnitRegex.firstMatch(clean);
      if (match != null) {
        final numStr = match.group(1)!.replaceAll(',', '.');
        final unit = match.group(2)!;
        final val = double.parse(numStr);
        switch (unit) {
          case 'K':
          case 'N':
          case 'NGHÌN':
          case 'NGHIN':
            return (val * 1000).round();
          case 'M':
          case 'TR':
          case 'TRIỆU':
          case 'TRIEU':
            return (val * 1000000).round();
          case 'B':
          case 'T':
          case 'TỶ':
          case 'TY':
            return (val * 1000000000).round();
        }
      }
      return int.tryParse(clean.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    } catch (_) {
      return 0;
    }
  }
}
