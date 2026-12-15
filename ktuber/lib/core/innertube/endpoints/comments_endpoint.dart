import '../models/comment_thread.dart';
import 'discovery_endpoint.dart';
import 'next_endpoint.dart';

class CommentsPageResult {
  final List<CommentThread> threads;
  final String? nextContinuationToken,
      topSortToken,
      newestSortToken,
      createCommentParams;
  final bool commentsDisabled;

  const CommentsPageResult({
    required this.threads,
    this.nextContinuationToken,
    this.topSortToken,
    this.newestSortToken,
    this.createCommentParams,
    this.commentsDisabled = false,
  });
}

class CommentsEndpoint {
  // Commands can be wrapped in buttons, dialogs or command executors.
  static dynamic _find(dynamic node, String key) {
    if (node is Map && node.containsKey(key)) return node[key];
    if (node is Map || node is List) {
      for (final child in node is Map ? node.values : node) {
        final found = _find(child, key);
        if (found != null) return found;
      }
    }
    return null;
  }

  static String? _token(dynamic node) =>
      _find(node, 'continuationCommand')?['token'] ??
      _find(node, 'nextContinuationData')?['continuation'];

  static CommentsPageResult parse(Json json) {
    final entities = <String, Map>{};
    final mutations =
        json['frameworkUpdates']?['entityBatchUpdate']?['mutations'] as List? ??
        [];
    for (final mutation in mutations) {
      if (mutation case {'entityKey': String key, 'payload': Map payload}) {
        entities[key] = payload;
      }
    }
    final comments = <String, CommentThread>{};
    String? next, top, newest, params;
    var disabled = false;

    void readComment(Map thread) {
      final legacy =
          thread['comment']?['commentRenderer'] ?? thread['commentRenderer'];
      final model =
          thread['commentViewModel']?['commentViewModel'] ??
          thread['commentViewModel'] ??
          thread['comment']?['commentViewModel'];
      final entity =
          entities[model?['commentKey']]?['commentEntityPayload'] ?? model;
      final properties = entity?['properties'];
      final author = entity?['author'];
      final toolbar = entity?['toolbar'];
      final id =
          legacy?['commentId'] ??
          properties?['commentId'] ??
          model?['commentId'];
      if (id is! String || id.isEmpty) return;
      final surface =
          entities[model?['toolbarSurfaceKey']]?['engagementToolbarSurfaceEntityPayload'] ??
          legacy?['actionButtons']?['commentActionButtonsRenderer'] ??
          toolbar;
      final rating =
          entities[model?['toolbarStateKey']]?['engagementToolbarStateEntityPayload']?['likeState'] ??
          legacy?['voteStatus'];
      final liked = rating == 'TOOLBAR_LIKE_STATE_LIKED' || rating == 'LIKE';
      final disliked =
          rating == 'TOOLBAR_LIKE_STATE_DISLIKED' || rating == 'DISLIKE';
      final actions = <String, List<String>>{};
      for (final name in ['like', 'dislike', 'unlike', 'undislike']) {
        final undo = name.startsWith('un');
        final button =
            surface?['${undo ? name.substring(2) : name}Button']?['toggleButtonRenderer'];
        final command =
            surface?['${name}Command'] ??
            button?[undo ? 'toggledServiceEndpoint' : 'defaultServiceEndpoint'];
        final endpoint = _find(command, 'performCommentActionEndpoint');
        if (endpoint?['actions'] case List values) {
          actions[name] = values.whereType<String>().toList();
        } else if (endpoint?['action'] case String action) {
          actions[name] = [action];
        }
      }
      final photo =
          legacy?['authorThumbnail']?['thumbnails'] ??
          entity?['avatar']?['image']?['thumbnails'];
      final likes =
          legacy?['voteCount'] ??
          (liked ? (toolbar?['likeCountLiked']) : null) ??
          toolbar?['likeCountNotliked'] ??
          toolbar?['likeCountA11y'];
      final replies = thread['replies']?['commentRepliesRenderer'];
      final replyParams =
          _find(surface, 'createReplyParams') ??
          _find(surface, 'createCommentReplyParams');
      comments[id] = CommentThread(
        commentId: id,
        authorName: DiscoveryEndpoint.label(
          legacy?['authorText'] ?? author?['displayName'] ?? 'User',
        ),
        authorAvatarUrl:
            (photo as List?)?.lastOrNull?['url'] ??
            author?['avatarThumbnailUrl'],
        text: DiscoveryEndpoint.label(
          legacy?['contentText'] ??
              properties?['content'] ??
              model?['contentText'],
        ),
        publishedTimeText: DiscoveryEndpoint.label(
          legacy?['publishedTimeText'] ?? properties?['publishedTime'],
        ),
        likeCount: NextEndpoint.parseShortCount(DiscoveryEndpoint.label(likes)),
        replyCount: NextEndpoint.parseShortCount(
          '${legacy?['replyCount'] ?? toolbar?['replyCount'] ?? 0}',
        ),
        isChannelOwner:
            legacy?['authorIsChannelOwner'] == true ||
            author?['isCreator'] == true,
        replyContinuationToken: _token(replies),
        createReplyParams: replyParams,
        actions: actions,
        rating: liked
            ? 'like'
            : disliked
            ? 'dislike'
            : null,
      );
    }

    void visit(dynamic node) {
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
      } else if (node is Map) {
        if (node['commentThreadRenderer'] case Map thread) {
          readComment(thread);
        } else if (node['commentRenderer'] != null ||
            node['commentViewModel'] != null) {
          readComment(node);
        } else if (node['commentsHeaderRenderer'] case Map header) {
          final menu = _find(header, 'subMenuItems') as List? ?? [];
          for (final (index, item) in menu.indexed) {
            final title = DiscoveryEndpoint.label(item['title']).toLowerCase();
            if (title.contains('new') ||
                title.contains('mới') ||
                index == 1 &&
                    !title.contains('top') &&
                    !title.contains('hàng đầu')) {
              newest = _token(item);
            } else {
              top = _token(item);
            }
          }
          params = _find(header, 'createCommentParams');
        } else if (node['continuationItemRenderer'] != null ||
            node['nextContinuationData'] != null) {
          next = _token(node);
        } else if (node['messageRenderer'] case Map message) {
          final label = DiscoveryEndpoint.label(message['text']).toLowerCase();
          disabled =
              label.contains('turned off') ||
              label.contains('disabled') ||
              label.contains('tắt');
          if (!disabled) {
            throw const FormatException('Không tải được bình luận.');
          }
        } else {
          for (final entry in node.entries) {
            if (entry.key != 'frameworkUpdates' &&
                entry.key != 'responseContext') {
              visit(entry.value);
            }
          }
        }
      }
    }

    visit(json);
    return CommentsPageResult(
      threads: comments.values.toList(),
      nextContinuationToken: next,
      topSortToken: top,
      newestSortToken: newest,
      createCommentParams: params,
      commentsDisabled: disabled,
    );
  }
}
