import 'dart:async';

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
