import '../models/video_item.dart';
import '../models/watch_next_response.dart';
import '../models/comment_thread.dart';

class NextEndpoint {
  static WatchNextResponse parseWatchNextJson(Map<String, dynamic> json, String videoId) {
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

    try {
      final results = json['contents']?['twoColumnWatchNextResults']?['results']?['results']?['contents'] as List?;
      if (results != null) {
        for (final item in results) {
          if (item is! Map<String, dynamic>) continue;

          // Primary Info
          if (item.containsKey('videoPrimaryInfoRenderer')) {
            final primary = item['videoPrimaryInfoRenderer'] as Map<String, dynamic>;
            title = _extractText(primary['title']) ?? title;
            final viewsText = primary['viewCount']?['videoViewCountRenderer']?['viewCount']?['simpleText'] as String?;
            if (viewsText != null) {
              final cleaned = viewsText.replaceAll(RegExp(r'[^0-9]'), '');
              viewCount = int.tryParse(cleaned);
            }
            publishDateText = _extractText(primary['dateText']);
          }

          // Secondary Info
          if (item.containsKey('videoSecondaryInfoRenderer')) {
            final secondary = item['videoSecondaryInfoRenderer'] as Map<String, dynamic>;
            final owner = secondary['owner']?['videoOwnerRenderer'] as Map<String, dynamic>?;
            if (owner != null) {
              channelTitle = _extractText(owner['title']) ?? channelTitle;
              channelId = owner['navigationEndpoint']?['browseEndpoint']?['browseId'] as String? ??
                  owner['title']?['runs']?[0]?['navigationEndpoint']?['browseEndpoint']?['browseId'] as String? ??
                  channelId;
              subscriberCountText = _extractText(owner['subscriberCountText']);
              final thumbs = owner['thumbnail']?['thumbnails'] as List?;
              if (thumbs != null && thumbs.isNotEmpty) {
                channelAvatarUrl = thumbs.last['url'] as String?;
              }
            }

            final descAttr = secondary['attributedDescription']?['content'] as String?;
            if (descAttr != null && descAttr.isNotEmpty) {
              description = descAttr;
            } else {
              description = _extractText(secondary['description']) ?? description;
            }
          }

          // Comments Section
          if (item.containsKey('itemSectionRenderer')) {
            final itemSection = item['itemSectionRenderer'] as Map<String, dynamic>;
            final contents = itemSection['contents'] as List?;
            if (contents != null) {
              for (final subItem in contents) {
                if (subItem is Map<String, dynamic>) {
                  if (subItem.containsKey('commentsEntryPointHeaderRenderer')) {
                    final header = subItem['commentsEntryPointHeaderRenderer'];
                    final countStr = _extractText(header['commentCount']);
                    if (countStr != null) {
                      final cleaned = countStr.replaceAll(RegExp(r'[^0-9]'), '');
                      commentCount = int.tryParse(cleaned);
                    }
                  } else if (subItem.containsKey('messageRenderer')) {
                    final msg = _extractText(subItem['messageRenderer']?['text']);
                    if (msg != null && msg.toLowerCase().contains('comments are turned off')) {
                      commentsDisabled = true;
                    }
                  }
                }
              }
            }

            // Extract continuation token
            final continuations = itemSection['continuations'] as List?;
            if (continuations != null && continuations.isNotEmpty) {
              commentContinuationToken = continuations.first['nextContinuationData']?['continuation'] as String?;
            }
            if (commentContinuationToken == null && contents != null) {
              for (final subItem in contents) {
                if (subItem is Map<String, dynamic> && subItem.containsKey('continuationItemRenderer')) {
                  commentContinuationToken = subItem['continuationItemRenderer']?['continuationEndpoint']?['continuationCommand']?['token'] as String?;
                }
              }
            }
          }
        }
      }

      // Related Videos
      final secondaryResults = json['contents']?['twoColumnWatchNextResults']?['secondaryResults']?['secondaryResults']?['results'] as List?;
      if (secondaryResults != null) {
        for (final item in secondaryResults) {
          if (item is! Map<String, dynamic>) continue;
          if (item.containsKey('compactVideoRenderer')) {
            final renderer = item['compactVideoRenderer'] as Map<String, dynamic>;
            final id = renderer['videoId'] as String? ?? '';
            final relTitle = _extractText(renderer['title']) ?? '';
            final relAuthor = _extractText(renderer['shortBylineText']) ?? _extractText(renderer['longBylineText']) ?? '';
            final relDuration = _extractText(renderer['lengthText']) ?? '';
            String relThumb = '';
            final thumbs = renderer['thumbnail']?['thumbnails'] as List?;
            if (thumbs != null && thumbs.isNotEmpty) {
              relThumb = thumbs.last['url'] as String? ?? '';
            }
            final relViews = _extractText(renderer['viewCountText']);

            if (id.isNotEmpty) {
              relatedVideos.add(
                VideoItem(
                  id: id,
                  title: relTitle,
                  author: relAuthor,
                  duration: relDuration,
                  thumbnailUrl: relThumb,
                  viewCount: relViews,
                ),
              );
            }
          }
        }
      }
    } catch (_) {}

    return WatchNextResponse(
      videoId: videoId,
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

  static List<CommentThread> parseCommentsJson(Map<String, dynamic> json) {
    final List<CommentThread> comments = [];
    try {
      List? items;
      final endpoints = json['onResponseReceivedEndpoints'] as List?;
      if (endpoints != null && endpoints.isNotEmpty) {
        for (final ep in endpoints) {
          if (ep is Map<String, dynamic>) {
            final reloadCmd = ep['reloadContinuationItemsCommand'] ?? ep['appendContinuationItemsAction'];
            if (reloadCmd != null && reloadCmd['continuationItems'] != null) {
              items = reloadCmd['continuationItems'] as List?;
              break;
            }
          }
        }
      }

      if (items == null && json.containsKey('continuationContents')) {
        items = json['continuationContents']?['itemSectionContinuation']?['contents'] as List?;
      }

      if (items != null) {
        for (final item in items) {
          if (item is! Map<String, dynamic>) continue;
          if (item.containsKey('commentThreadRenderer')) {
            final thread = item['commentThreadRenderer'] as Map<String, dynamic>;
            final commentRenderer = thread['comment']?['commentRenderer'] as Map<String, dynamic>?;
            if (commentRenderer == null) continue;

            final commentId = commentRenderer['commentId'] as String? ?? '';
            final authorName = _extractText(commentRenderer['authorText']) ?? 'User';
            String? authorAvatarUrl;
            final thumbs = commentRenderer['authorThumbnail']?['thumbnails'] as List?;
            if (thumbs != null && thumbs.isNotEmpty) {
              authorAvatarUrl = thumbs.last['url'] as String?;
            }
            final text = _extractText(commentRenderer['contentText']) ?? '';
            final publishedTime = _extractText(commentRenderer['publishedTimeText']) ?? '';
            final voteCountStr = _extractText(commentRenderer['voteCount']);
            final likeCount = _parseShortCount(voteCountStr);
            final replyCount = commentRenderer['replyCount'] as int? ?? 0;
            final isOwner = commentRenderer['authorIsChannelOwner'] as bool? ?? false;

            // Reply continuation token
            String? replyToken;
            final replies = thread['replies']?['commentRepliesRenderer']?['contents'] as List?;
            if (replies != null && replies.isNotEmpty) {
              for (final r in replies) {
                if (r is Map && r.containsKey('continuationItemRenderer')) {
                  replyToken = r['continuationItemRenderer']?['continuationEndpoint']?['continuationCommand']?['token'] as String?;
                }
              }
            }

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
    if (obj is Map<String, dynamic>) {
      if (obj.containsKey('simpleText')) {
        return obj['simpleText'] as String?;
      }
      if (obj.containsKey('runs') && obj['runs'] is List) {
        final runs = obj['runs'] as List;
        return runs.map((r) => (r is Map && r.containsKey('text')) ? r['text'] : '').join();
      }
    }
    return null;
  }

  static int _parseShortCount(String? text) {
    if (text == null || text.trim().isEmpty) return 0;
    final clean = text.trim().toUpperCase();
    try {
      if (clean.endsWith('K')) {
        final val = double.parse(clean.substring(0, clean.length - 1).replaceAll(',', ''));
        return (val * 1000).toInt();
      } else if (clean.endsWith('M')) {
        final val = double.parse(clean.substring(0, clean.length - 1).replaceAll(',', ''));
        return (val * 1000000).toInt();
      }
      return int.tryParse(clean.replaceAll(',', '')) ?? 0;
    } catch (_) {
      return 0;
    }
  }
}
