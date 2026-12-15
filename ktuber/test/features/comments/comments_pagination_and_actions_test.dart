import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/comments_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/comments/providers/comments_provider.dart';

Map<String, dynamic> _token(String token) => {
  'continuationItemRenderer': {
    'continuationEndpoint': {
      'continuationCommand': {'token': token},
    },
  },
};

Map<String, dynamic> _text(String value) => {
  'runs': [
    {'text': value},
  ],
};

Map<String, dynamic> _legacy(String id, {String text = 'hello'}) => {
  'commentId': id,
  'authorText': _text('Author $id'),
  'contentText': _text(text),
  'publishedTimeText': _text('1 day ago'),
  'voteCount': {'simpleText': '12'},
  'replyCount': 3,
  'actionButtons': {
    'commentActionButtonsRenderer': {
      'likeButton': {
        'toggleButtonRenderer': {
          'defaultServiceEndpoint': {
            'performCommentActionEndpoint': {'action': 'LIKE_$id'},
          },
          'toggledServiceEndpoint': {
            'performCommentActionEndpoint': {'action': 'UNLIKE_$id'},
          },
        },
      },
      'dislikeButton': {
        'toggleButtonRenderer': {
          'defaultServiceEndpoint': {
            'performCommentActionEndpoint': {'action': 'DISLIKE_$id'},
          },
          'toggledServiceEndpoint': {
            'performCommentActionEndpoint': {'action': 'UNDISLIKE_$id'},
          },
        },
      },
      'replyButton': {
        'buttonRenderer': {
          'command': {
            'createCommentReplyDialogEndpoint': {
              'dialog': {
                'commentReplyDialogRenderer': {
                  'replyButton': {
                    'buttonRenderer': {
                      'serviceEndpoint': {
                        'createCommentReplyEndpoint': {
                          'createReplyParams': 'REPLY_$id',
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        },
      },
    },
  },
};

Map<String, dynamic> _threadPage() => {
  'onResponseReceivedEndpoints': [
    {
      'reloadContinuationItemsCommand': {
        'continuationItems': [
          {
            'commentsHeaderRenderer': {
              'sortMenu': {
                'sortFilterSubMenuRenderer': {
                  'subMenuItems': [
                    {
                      'title': _text('Top comments'),
                      'serviceEndpoint': {
                        'continuationCommand': {'token': 'TOP'},
                      },
                    },
                    {
                      'title': _text('Newest first'),
                      'serviceEndpoint': {
                        'continuationCommand': {'token': 'NEW'},
                      },
                    },
                  ],
                },
              },
              'createRenderer': {
                'commentSimpleboxRenderer': {
                  'submitButton': {
                    'buttonRenderer': {
                      'serviceEndpoint': {
                        'createCommentEndpoint': {
                          'createCommentParams': 'CREATE',
                        },
                      },
                    },
                  },
                },
              },
            },
          },
          {
            'commentThreadRenderer': {
              'comment': {'commentRenderer': _legacy('c1', text: 'Jump 1:05')},
              'replies': {
                'commentRepliesRenderer': {
                  'contents': [_token('REPLIES')],
                },
              },
            },
          },
          _token('NEXT'),
        ],
      },
    },
  ],
};

CommentThread _c(
  String id, {
  String? replies,
  String? replyParams,
  Map<String, List<String>>? actions,
  int replyCount = 0,
  int likes = 0,
}) => CommentThread(
  commentId: id,
  authorName: 'Author $id',
  text: 'text $id',
  publishedTimeText: '',
  replyContinuationToken: replies,
  createReplyParams: replyParams,
  replyCount: replyCount,
  likeCount: likes,
  actions:
      actions ??
      {
        'like': ['LIKE_$id'],
        'unlike': ['UNLIKE_$id'],
        'dislike': ['DISLIKE_$id'],
        'undislike': ['UNDISLIKE_$id'],
      },
);

class _Client extends Fake implements InnertubeClient {
  final pages = <String, CommentsPageResult>{};
  final fetched = <String>[];
  final created = <({String text, String params, bool reply})>[];
  final actions = <List<String>>[];
  CommentsPageResult? createResult;
  bool fail = false;
  @override
  bool isAuthenticated = true;

  @override
  Future<CommentsPageResult> fetchComments(String token) async {
    fetched.add(token);
    return pages[token] ?? (throw StateError('missing page $token'));
  }

  @override
  Future<CommentsPageResult> createComment(
    String text,
    String params, {
    bool reply = false,
  }) async {
    if (fail) throw StateError('rejected');
    created.add((text: text, params: params, reply: reply));
    return createResult ?? const CommentsPageResult(threads: []);
  }

  @override
  Future<void> performCommentAction(List<String> actions) async {
    if (fail) throw StateError('rejected');
    this.actions.add(actions);
  }
}

void main() {
  group('CommentsEndpoint', () {
    test('parses threads, sort tokens, composer params and next page', () {
      final page = CommentsEndpoint.parse(_threadPage());
      final c1 = page.threads.single;
      expect(c1.commentId, 'c1');
      expect(c1.text, 'Jump 1:05');
      expect(c1.likeCount, 12);
      expect(c1.replyContinuationToken, 'REPLIES');
      expect(c1.createReplyParams, 'REPLY_c1');
      expect(c1.actions['like'], ['LIKE_c1']);
      expect(c1.actions['unlike'], ['UNLIKE_c1']);
      expect(c1.actions['dislike'], ['DISLIKE_c1']);
      expect(page.nextContinuationToken, 'NEXT');
      expect(page.topSortToken, 'TOP');
      expect(page.newestSortToken, 'NEW');
      expect(page.createCommentParams, 'CREATE');
      expect(page.commentsDisabled, isFalse);
    });

    test('parses standalone reply pages and their continuation', () {
      final page = CommentsEndpoint.parse({
        'onResponseReceivedEndpoints': [
          {
            'appendContinuationItemsAction': {
              'continuationItems': [
                {'commentRenderer': _legacy('r1')},
                {'commentRenderer': _legacy('r2')},
                _token('MORE_REPLIES'),
              ],
            },
          },
        ],
      });
      expect(page.threads.map((c) => c.commentId), ['r1', 'r2']);
      expect(page.nextContinuationToken, 'MORE_REPLIES');
    });

    test('recognises disabled comments and rejects other messages', () {
      final disabled = CommentsEndpoint.parse({
        'onResponseReceivedEndpoints': [
          {
            'reloadContinuationItemsCommand': {
              'continuationItems': [
                {
                  'messageRenderer': {'text': _text('Comments are turned off.')},
                },
              ],
            },
          },
        ],
      });
      expect(disabled.commentsDisabled, isTrue);
      expect(disabled.threads, isEmpty);
      expect(
        () => CommentsEndpoint.parse({
          'onResponseReceivedEndpoints': [
            {
              'reloadContinuationItemsCommand': {
                'continuationItems': [
                  {
                    'messageRenderer': {'text': _text('Something broke')},
                  },
                ],
              },
            },
          ],
        }),
        throwsFormatException,
      );
    });
  });

  group('CommentsNotifier', () {
    late _Client client;
    late CommentsNotifier notifier;
    var signedIn = true;

    setUp(() {
      signedIn = true;
      client = _Client();
      client.pages['A'] = CommentsPageResult(
        threads: [
          _c('c1', replies: 'R1', replyParams: 'RP1', replyCount: 2),
          _c('c2'),
        ],
        nextContinuationToken: 'P2',
        topSortToken: 'TOP',
        newestSortToken: 'NEW',
        createCommentParams: 'CREATE',
      );
      client.pages['P2'] = CommentsPageResult(threads: [_c('c2'), _c('c3')]);
      client.pages['NEW'] = CommentsPageResult(
        threads: [_c('n1')],
        nextContinuationToken: 'NEW2',
      );
      client.pages['TOP'] = CommentsPageResult(threads: [_c('c1')]);
      client.pages['R1'] = CommentsPageResult(
        threads: [_c('r1')],
        nextContinuationToken: 'R2',
      );
      client.pages['R2'] = CommentsPageResult(threads: [_c('r1'), _c('r2')]);
      notifier = CommentsNotifier(client: client, loggedIn: () => signedIn);
    });
    tearDown(() {
      if (notifier.mounted) notifier.dispose();
    });

    Future<void> load() => notifier.loadInitialComments('A', videoId: 'v1');

    test('loadMore appends the next page without duplicates and stops', () async {
      await load();
      expect(notifier.state.comments.map((c) => c.commentId), ['c1', 'c2']);
      await notifier.loadMore();
      expect(notifier.state.comments.map((c) => c.commentId), [
        'c1',
        'c2',
        'c3',
      ]);
      expect(notifier.state.nextContinuationToken, isNull);
      await notifier.loadMore();
      expect(client.fetched, ['A', 'P2']);
    });

    test('Top and Newest sort refetch from their own token', () async {
      await load();
      await notifier.setSort(CommentSort.newest);
      expect(notifier.state.sort, CommentSort.newest);
      expect(notifier.state.comments.map((c) => c.commentId), ['n1']);
      expect(notifier.state.createCommentParams, 'CREATE');
      expect(notifier.state.nextContinuationToken, 'NEW2');
      await notifier.setSort(CommentSort.top);
      expect(client.fetched, ['A', 'NEW', 'TOP']);
      expect(notifier.state.sort, CommentSort.top);
      await notifier.setSort(CommentSort.top);
      expect(client.fetched, hasLength(3));
    });

    test('replies paginate independently of the thread list', () async {
      await load();
      await notifier.loadReplies('c1');
      var page = notifier.state.replies['c1']!;
      expect(page.items.map((c) => c.commentId), ['r1']);
      expect(page.continuationToken, 'R2');
      await notifier.loadMoreReplies('c1');
      page = notifier.state.replies['c1']!;
      expect(page.items.map((c) => c.commentId), ['r1', 'r2']);
      expect(page.continuationToken, isNull);
      expect(page.failed, isFalse);
      await notifier.loadReplies('c1');
      expect(client.fetched, ['A', 'R1', 'R2']);
      expect(notifier.state.comments, hasLength(2));
    });

    test('a failed reply page is retryable and keeps loaded replies', () async {
      await load();
      await notifier.loadReplies('c1');
      client.pages.remove('R2');
      await notifier.loadMoreReplies('c1');
      var page = notifier.state.replies['c1']!;
      expect(page.failed, isTrue);
      expect(page.items.map((c) => c.commentId), ['r1']);
      client.pages['R2'] = CommentsPageResult(threads: [_c('r2')]);
      await notifier.loadMoreReplies('c1');
      page = notifier.state.replies['c1']!;
      expect(page.failed, isFalse);
      expect(page.items.map((c) => c.commentId), ['r1', 'r2']);
    });

    test('timestamps only seek the video the comments belong to', () async {
      await load();
      expect(notifier.state.canSeek('v1'), isTrue);
      expect(notifier.state.canSeek('v2'), isFalse);
      expect(notifier.state.canSeek(null), isFalse);
      await notifier.loadInitialComments(null, videoId: 'v2');
      expect(notifier.state.canSeek('v1'), isFalse);
      expect(notifier.state.canSeek('v2'), isTrue);
    });

    test('signed-out writes ask the user to sign in and never hit the network', () async {
      signedIn = false;
      client.isAuthenticated = false;
      await load();
      expect(await notifier.post('hi'), CommentsNotifier.signIn);
      expect(
        await notifier.post('hi', threadId: 'c1'),
        CommentsNotifier.signIn,
      );
      expect(
        await notifier.vote(notifier.state.comments.first, dislike: false),
        CommentsNotifier.signIn,
      );
      expect(client.created, isEmpty);
      expect(client.actions, isEmpty);
    });

    test('posting a comment sends the composer params and shows it first', () async {
      client.createResult = CommentsPageResult(threads: [_c('new')]);
      await load();
      expect(await notifier.post('  hello  '), isNull);
      expect(client.created.single.params, 'CREATE');
      expect(client.created.single.reply, isFalse);
      expect(client.created.single.text, '  hello  ');
      expect(notifier.state.comments.map((c) => c.commentId), [
        'new',
        'c1',
        'c2',
      ]);
      expect(await notifier.post('   '), CommentsNotifier.rejected);
      expect(client.created, hasLength(1));
    });

    test('a rejected comment is reported and leaves the list unchanged', () async {
      await load();
      client.fail = true;
      expect(await notifier.post('hello'), CommentsNotifier.rejected);
      expect(notifier.state.comments, hasLength(2));
    });

    test('replying uses the thread reply params and bumps the reply count', () async {
      client.createResult = CommentsPageResult(threads: [_c('mine')]);
      await load();
      await notifier.loadReplies('c1');
      expect(await notifier.post('yo', threadId: 'c1'), isNull);
      expect(client.created.single.params, 'RP1');
      expect(client.created.single.reply, isTrue);
      expect(notifier.state.replies['c1']!.items.map((c) => c.commentId), [
        'mine',
        'r1',
      ]);
      expect(notifier.state.comments.first.replyCount, 3);
    });

    test('like and dislike toggle through the YouTube comment actions', () async {
      await load();
      final c1 = notifier.state.comments.first;
      expect(await notifier.vote(c1, dislike: false), isNull);
      expect(client.actions.last, ['LIKE_c1']);
      var current = notifier.state.comments.first;
      expect(current.rating, 'like');
      expect(current.likeCount, 1);

      expect(await notifier.vote(current, dislike: false), isNull);
      expect(client.actions.last, ['UNLIKE_c1']);
      current = notifier.state.comments.first;
      expect(current.rating, isNull);
      expect(current.likeCount, 0);

      expect(await notifier.vote(current, dislike: true), isNull);
      expect(client.actions.last, ['DISLIKE_c1']);
      expect(notifier.state.comments.first.rating, 'dislike');
    });

    test('voting on a reply updates only that reply', () async {
      await load();
      await notifier.loadReplies('c1');
      final reply = notifier.state.replies['c1']!.items.single;
      await notifier.vote(reply, dislike: false, threadId: 'c1');
      expect(client.actions.single, ['LIKE_r1']);
      expect(notifier.state.replies['c1']!.items.single.rating, 'like');
      expect(notifier.state.comments.first.rating, isNull);
    });

    test('a rejected vote keeps the previous rating', () async {
      await load();
      client.fail = true;
      expect(
        await notifier.vote(notifier.state.comments.first, dislike: false),
        CommentsNotifier.rejected,
      );
      expect(notifier.state.comments.first.rating, isNull);
    });
  });

  group('CommentsBottomSheet write actions', () {
    late _Client client;
    setUp(() => client = _Client());

    Future<CommentsNotifier> mount(WidgetTester t, {required bool signedIn}) async {
      final notifier = CommentsNotifier(
        client: client,
        loggedIn: () => signedIn,
      );
      addTearDown(() {
        if (notifier.mounted) notifier.dispose();
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommentsBottomSheet(
              commentCountText: '1',
              comments: [_c('c1', replyParams: 'RP1')],
              actions: notifier,
              onLoadMore: () {},
              onTimestampTap: (_) {},
            ),
          ),
        ),
      );
      return notifier;
    }

    testWidgets('signed out: composer and vote taps prompt for sign-in', (t) async {
      await mount(t, signedIn: false);
      expect(find.text(CommentsNotifier.signIn), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await t.tap(find.byTooltip('Thích'));
      await t.pump();
      expect(find.text(CommentsNotifier.signIn), findsNWidgets(2));
      await t.tap(find.byTooltip('Viết phản hồi'));
      await t.pump();
      expect(client.actions, isEmpty);
      expect(client.created, isEmpty);
    });

    testWidgets('signed in: composer posts and the like tap is sent once', (t) async {
      client.createResult = CommentsPageResult(threads: [_c('new')]);
      final notifier = await mount(t, signedIn: true);
      await notifier.loadInitialComments(null, videoId: 'v1');
      await t.enterText(find.byType(TextField), 'nice');
      await t.tap(find.byTooltip('Gửi'));
      await t.pump();
      expect(client.created, isEmpty, reason: 'create params are missing');
      expect(find.text(CommentsNotifier.rejected), findsOneWidget);

      await t.tap(find.byTooltip('Thích'));
      await t.pump();
      expect(client.actions.single, ['LIKE_c1']);
    });
  });
}
