import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/comments/presentation/widgets/comment_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/core/innertube/endpoints/comments_endpoint.dart';
import 'package:ktuber/features/comments/providers/comments_provider.dart';

CommentThread _comment(String id) => CommentThread(
  commentId: id,
  authorName: id,
  text: id,
  publishedTimeText: '',
);

class _Client extends Fake implements InnertubeClient {
  final requests = <String>[];
  final replies = <Completer<List<CommentThread>>>[];
  @override
  Future<CommentsPageResult> fetchComments(String token) {
    requests.add(token);
    final reply = Completer<List<CommentThread>>();
    replies.add(reply);
    return reply.future.then((rows) => CommentsPageResult(threads: rows));
  }
}

class _Disabled extends Fake implements InnertubeClient {
  int calls = 0;

  @override
  Future<CommentsPageResult> fetchComments(String token) async {
    calls++;
    return const CommentsPageResult(threads: [], commentsDisabled: true);
  }
}

void main() {
  late CommentsNotifier notifier;
  late _Client client;
  setUp(() {
    client = _Client();
    notifier = CommentsNotifier(client: client);
  });
  tearDown(() {
    if (notifier.mounted) notifier.dispose();
  });

  test('disabled metadata never dispatches even with a valid token', () async {
    await notifier.loadInitialComments(
      'valid',
      videoId: 'v',
      commentsDisabled: true,
    );
    expect(notifier.state.matchesRequest('v', 'valid', true), isTrue);
    expect(notifier.state.commentsDisabled, isTrue);
    expect(client.requests, isEmpty);
  });

  for (final fullscreen in [false, true]) {
    testWidgets('endpoint disabled stays resolved (fullscreen: $fullscreen)', (
      t,
    ) async {
      final endpoint = _Disabled();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            commentsProvider.overrideWith(
              (_) => CommentsNotifier(client: endpoint, loggedIn: () => false),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => fullscreen
                    ? FullscreenCommentsPanel(
                        videoId: 'v',
                        token: 'valid',
                        disabled: false,
                        count: 1,
                        activeVideoId: () => 'v',
                        seek: (_) {},
                        onClose: () {},
                      )
                    : TextButton(
                        onPressed: () => showVideoComments(
                          context,
                          ref,
                          videoId: 'v',
                          token: 'valid',
                          disabled: false,
                          count: 1,
                          activeVideoId: () => 'v',
                          seek: (_) {},
                        ),
                        child: const Text('open'),
                      ),
              ),
            ),
          ),
        ),
      );
      if (!fullscreen) await t.tap(find.text('open'));
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 60));
      }
      expect(endpoint.calls, 1);
      expect(find.textContaining('đã bị tắt'), findsOneWidget);
    });
  }

  testWidgets(
    '200 replies are lazy and preserve the expanded draft offscreen',
    (t) async {
      final actions = CommentsNotifier(client: client, loggedIn: () => true);
      addTearDown(actions.dispose);
      const parent = CommentThread(
        commentId: 'root',
        authorName: 'root',
        text: 'post',
        publishedTimeText: '',
        replyCount: 200,
      );
      final load = actions.loadInitialComments('a');
      client.replies.single.complete([parent]);
      await load;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommentsBottomSheet(
              commentCountText: '1',
              comments: const [parent],
              actions: actions,
              replies: {
                'root': ReplyPage(
                  items: List.generate(200, (i) => _comment('row$i')),
                ),
              },
              onLoadMore: () {},
              onTimestampTap: (_) {},
            ),
          ),
        ),
      );
      await t.tap(find.text('200 phản hồi'));
      await t.pumpAndSettle();
      expect(
        find.byType(CommentTile).evaluate().length,
        inInclusiveRange(2, 20),
      );
      await t.enterText(find.byType(TextField).first, 'draft');
      FocusManager.instance.primaryFocus?.unfocus();
      final scroll = t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(4000);
      await t.pumpAndSettle();
      expect(
        find.byType(CommentTile, skipOffstage: false).evaluate().length,
        lessThan(20),
      );
      scroll.jumpTo(0);
      await t.pumpAndSettle();
      expect(find.text('draft'), findsOneWidget);
      expect(find.text('row0'), findsWidgets);
    },
  );

  test('new token hides old rows before the next frame', () async {
    final a = notifier.loadInitialComments('A');
    client.replies.single.complete([_comment('a')]);
    await a;
    final b = notifier.loadInitialComments('B');
    final loading = notifier.state;
    client.replies.last.complete([_comment('b')]);
    await b;
    expect(loading.comments, isEmpty);
    expect(loading.continuationToken, 'B');
    expect(loading.isLoading, isTrue);
  });

  test(
    'A → B → A: old success and failure cannot replace the newest rows',
    () async {
      final first = notifier.loadInitialComments('A');
      final second = notifier.loadInitialComments('B');
      final third = notifier.loadInitialComments('A');
      client.replies[2].complete([_comment('fresh')]);
      await third;
      client.replies[0].complete([_comment('stale')]);
      client.replies[1].completeError(StateError('superseded'));
      await Future.wait([first, second]);
      expect(notifier.state.comments.single.commentId, 'fresh');
      expect(notifier.state.errorMessage, isNull);
    },
  );

  test('clear while loading never restores old comments', () async {
    final a = notifier.loadInitialComments('A');
    await notifier.loadInitialComments(null);
    client.replies.single.complete([_comment('a')]);
    await a;
    expect(notifier.state.comments, isEmpty);
    expect(notifier.state.continuationToken, isNull);
  });

  test('scroll never reuses the initial page token as a next page', () async {
    final a = notifier.loadInitialComments('A');
    client.replies.single.complete([_comment('a')]);
    await a;
    for (var i = 0; i < 2; i++) {
      final more = notifier.loadMore();
      if (!client.replies.last.isCompleted) {
        client.replies.last.complete([_comment('a')]);
      }
      await more;
    }
    expect(client.requests, ['A']);
    expect(notifier.state.comments, hasLength(1));
    expect(notifier.state.continuationToken, 'A');
    final refresh = notifier.loadInitialComments('A');
    client.replies.last.complete([_comment('fresh')]);
    await refresh;
    expect(notifier.state.comments.single.commentId, 'fresh');
  });

  test(
    'retry clears old error; late completion after dispose is safe',
    () async {
      final failed = notifier.loadInitialComments('A');
      client.replies.single.completeError(StateError('offline'));
      await failed;
      expect(notifier.state.errorMessage, isNotNull);
      final retry = notifier.loadInitialComments('A');
      client.replies.last.complete([_comment('fresh')]);
      await retry;
      expect(notifier.state.errorMessage, isNull);
      final late = notifier.loadInitialComments('B');
      notifier.dispose();
      client.replies.last.complete([_comment('late')]);
      await late;
    },
  );
}
