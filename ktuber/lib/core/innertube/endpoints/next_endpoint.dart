import 'discovery_endpoint.dart';
import 'comments_endpoint.dart';
import '../models/watch_next_response.dart';
import '../models/comment_thread.dart';

class NextEndpoint {
  static String? _explicitTarget(dynamic autoplay, String currentId) {
    if (autoplay case {'autoplay': {'sets': List sets}}) {
      for (final set in sets) {
        if (set case {
          'autoplayVideo': {'watchEndpoint': {'videoId': String id}},
        } when WatchNextResponse.isWatchTarget(id, currentId)) {
          return id;
        }
      }
    }
    return null;
  }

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
    RemoteLikeStatus? likeStatus;
    int? likeCount;
    String? likeCountText;
    bool? isSubscribed;
    final watch = json['contents']?['twoColumnWatchNextResults'];
    final explicitId = _explicitTarget(watch?['autoplay'], videoId);
    final rows = watch?['secondaryResults']?['secondaryResults']?['results'];
    final compact = DiscoveryEndpoint.compactAutoplay(
      rows,
    ).where((v) => WatchNextResponse.isWatchTarget(v.id, videoId)).toList();
    final related = DiscoveryEndpoint.parse(rows);
    final videos = related.videos;
    final explicit = explicitId == null
        ? null
        : WatchNextResponse.resolveTarget(
            explicitId,
            videos.followedBy(compact),
          );
    final useExplicit = explicit != null && !explicit.isShort;
    final target = useExplicit
        ? explicit
        : compact.where((v) => !v.isShort).firstOrNull;

    try {
      final results =
          json['contents']?['twoColumnWatchNextResults']?['results']?['results']?['contents']
              as List?;
      if (results != null) {
        for (final item in results) {
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);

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

            final topButtons =
                primary['videoActions']?['menuRenderer']?['topLevelButtons']
                    as List?;
            if (topButtons != null) {
              for (final btn in topButtons) {
                if (btn is! Map) continue;
                final segVm = btn['segmentedLikeDislikeButtonViewModel'];
                if (segVm is Map) {
                  final likeVm =
                      segVm['likeButtonViewModel']?['likeButtonViewModel']
                          as Map?;
                  final rawStatus =
                      likeVm?['likeStatusEntity']?['likeStatus'] as String?;
                  likeStatus ??= _parseLikeStatus(rawStatus);

                  final likeToggle =
                      likeVm?['toggleButtonViewModel']?['toggleButtonViewModel']
                          as Map?;
                  if (likeToggle != null) {
                    if (likeToggle['isToggled'] == true) {
                      likeStatus ??= RemoteLikeStatus.like;
                    }
                    final titleTxt = _extractText(
                      likeToggle['defaultButtonViewModel']?['buttonViewModel']?['title'] ??
                          likeToggle['toggledButtonViewModel']?['buttonViewModel']?['title'],
                    );
                    if (titleTxt != null && titleTxt.contains(RegExp(r'\d'))) {
                      likeCountText ??= titleTxt.trim();
                      likeCount ??= _parseShortCount(titleTxt);
                    }
                  }

                  final dislikeToggle =
                      segVm['dislikeButtonViewModel']?['dislikeButtonViewModel']?['toggleButtonViewModel']?['toggleButtonViewModel']
                          as Map?;
                  if (dislikeToggle?['isToggled'] == true) {
                    likeStatus = RemoteLikeStatus.dislike;
                  }
                }

                final segLegacy = btn['segmentedLikeDislikeButtonRenderer'];
                if (segLegacy is Map) {
                  final likeBtn =
                      segLegacy['likeButton']?['toggleButtonRenderer'] as Map?;
                  if (likeBtn != null) {
                    if (likeBtn['isToggled'] == true) {
                      likeStatus = RemoteLikeStatus.like;
                    }
                    final txt = _extractText(
                      likeBtn['defaultText'] ?? likeBtn['toggledText'],
                    );
                    if (txt != null && txt.contains(RegExp(r'\d'))) {
                      likeCountText ??= txt.trim();
                      likeCount ??= _parseShortCount(txt);
                    }
                  }
                  final dislikeBtn =
                      segLegacy['dislikeButton']?['toggleButtonRenderer']
                          as Map?;
                  if (dislikeBtn?['isToggled'] == true) {
                    likeStatus = RemoteLikeStatus.dislike;
                  }
                }

                final toggle = btn['toggleButtonRenderer'];
                if (toggle is Map) {
                  final iconType =
                      toggle['defaultIcon']?['iconType'] as String?;
                  if (iconType == 'LIKE') {
                    if (toggle['isToggled'] == true) {
                      likeStatus = RemoteLikeStatus.like;
                    }
                    final txt = _extractText(
                      toggle['defaultText'] ?? toggle['toggledText'],
                    );
                    if (txt != null && txt.contains(RegExp(r'\d'))) {
                      likeCountText ??= txt.trim();
                      likeCount ??= _parseShortCount(txt);
                    }
                  } else if (iconType == 'DISLIKE' &&
                      toggle['isToggled'] == true) {
                    likeStatus = RemoteLikeStatus.dislike;
                  }
                }
              }
            }
          }

          if (map.containsKey('videoSecondaryInfoRenderer')) {
            final secondary = Map<String, dynamic>.from(
              map['videoSecondaryInfoRenderer'] as Map,
            );
            final subBtn = secondary['subscribeButton'] as Map?;
            if (subBtn != null) {
              final legacySub = subBtn['subscribeButtonRenderer'];
              if (legacySub is Map && legacySub['subscribed'] is bool) {
                isSubscribed = legacySub['subscribed'] as bool;
              }
              final vmSub = subBtn['subscribeButtonViewModel'];
              if (vmSub is Map) {
                if (vmSub['subscribed'] is bool) {
                  isSubscribed ??= vmSub['subscribed'] as bool;
                } else if (vmSub['isSubscribed'] is bool) {
                  isSubscribed ??= vmSub['isSubscribed'] as bool;
                }
              }
            }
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
                          msg.toLowerCase().contains(
                            'tắt tính năng bình luận',
                          ))) {
                    commentsDisabled = true;
                  }
                }
              }
            }

            final continuations = itemSection['continuations'] as List?;
            if (continuations != null &&
                continuations.isNotEmpty &&
                continuations.first is Map) {
              commentContinuationToken ??=
                  (continuations.first
                          as Map)['nextContinuationData']?['continuation']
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
                  if (sub is Map &&
                      sub.containsKey('continuationItemRenderer')) {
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
          if (key != 'secondaryResults' && key != 'autoplay') visit(node[key]);
        }
      }
    }

    final mutations =
        json['frameworkUpdates']?['entityBatchUpdate']?['mutations'] as List?;
    if (mutations != null) {
      for (final mutation in mutations) {
        if (mutation is! Map) continue;
        final payload = mutation['payload'];
        if (payload is! Map) continue;
        final likeEntity = payload['likeStatusEntity'];
        if (likeEntity is Map) {
          likeStatus ??= _parseLikeStatus(likeEntity['likeStatus'] as String?);
        }
        final likeCountEntity = payload['likeCountEntity'];
        if (likeCountEntity is Map && likeCount == null) {
          final numCount =
              likeCountEntity['likeCountIfIndifferentNumber'] ??
              likeCountEntity['likeCountIfLikedNumber'];
          if (numCount is int) {
            likeCount = numCount;
          } else if (numCount is String) {
            likeCount = int.tryParse(numCount);
          }
          final countStr = _extractText(
            likeCountEntity['likeCountIfIndifferent'] ??
                likeCountEntity['likeCountIfLiked'],
          );
          if (countStr != null && countStr.contains(RegExp(r'\d'))) {
            likeCountText ??= countStr.trim();
            likeCount ??= _parseShortCount(countStr);
          }
        }
        final subEntity = payload['subscriptionStateEntity'];
        if (subEntity is Map && subEntity['subscribed'] is bool) {
          isSubscribed ??= subEntity['subscribed'] as bool;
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
      autoplayVideoId: target?.id,
      autoplayVideo: target,
      autoplaySource: useExplicit
          ? AutoplaySource.explicitSet
          : target == null
          ? null
          : AutoplaySource.compactRenderer,
      relatedVideos: videos,
      relatedContinuationToken: related.continuationToken,
      commentContinuationToken: commentContinuationToken,
      commentCount: commentCount,
      commentsDisabled: commentsDisabled,
      likeStatus: likeStatus,
      likeCount: likeCount,
      likeCountText: likeCountText,
      isSubscribed: isSubscribed,
    );
  }

  static RemoteLikeStatus? _parseLikeStatus(String? raw) => switch (raw) {
    'LIKE' => RemoteLikeStatus.like,
    'DISLIKE' => RemoteLikeStatus.dislike,
    'INDIFFERENT' => RemoteLikeStatus.indifferent,
    _ => null,
  };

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

  static List<CommentThread> parseCommentsJson(Json json) =>
      CommentsEndpoint.parse(json).threads;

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
            .map(
              (r) =>
                  (r is Map && r['text'] != null) ? r['text'].toString() : '',
            )
            .join();
      }
    }
    return null;
  }

  static final RegExp _shortCountUnitRegex = RegExp(
    r'([0-9]+(?:[.,][0-9]+)?)\s*(TRIỆU|TRIEU|NGHÌN|NGHIN|TỶ|TY|TR|K|M|B|N|T)(?:$|\s)',
  );

  static int _parseShortCount(String? text) => parseShortCount(text);
  static int parseShortCount(String? text) {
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
