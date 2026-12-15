import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/comments/presentation/widgets/comment_tile.dart';

void main() {
  testWidgets('CommentsBottomSheet renders list of comments and handles timestamp click', (tester) async {
    final mockComments = [
      const CommentThread(
        commentId: 'c_1',
        authorName: 'User Test',
        authorAvatarUrl: null,
        text: 'Đoạn nhạc hay nhất ở 01:30 nghe mãi không chán!',
        publishedTimeText: '2 hours ago',
        likeCount: 42,
        replyCount: 3,
        isChannelOwner: false,
        replyContinuationToken: 'reply_tok_1',
      ),
    ];

    Duration? seekDuration;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentsBottomSheet(
            commentCountText: '1.5K',
            comments: mockComments,
            isLoading: false,
            onSortChanged: (sort) {},
            onLoadMore: () {},
            onTimestampTap: (duration) => seekDuration = duration,
          ),
        ),
      ),
    );

    expect(find.byType(CommentTile), findsOneWidget);
    expect(find.text('User Test'), findsOneWidget);
    expect(find.text('Bình luận'), findsOneWidget);
    expect(find.text('1.5K'), findsOneWidget);

    // Trigger timestamp 01:30 recognizer
    final richTextFinder = find.descendant(of: find.byType(CommentTile), matching: find.byType(RichText));
    final richTexts = tester.widgetList<RichText>(richTextFinder);
    for (final rt in richTexts) {
      final span = rt.text as TextSpan;
      if (span.children != null) {
        for (final child in span.children!) {
          if (child is TextSpan && child.text == '01:30') {
            (child.recognizer as TapGestureRecognizer?)?.onTap?.call();
            break;
          }
        }
      }
    }
    expect(seekDuration, equals(const Duration(minutes: 1, seconds: 30)));
  });

  testWidgets('CommentTile renders creator badge and replies button', (tester) async {
    bool repliesExpanded = false;
    const ownerComment = CommentThread(
      commentId: 'c_2',
      authorName: 'Channel Creator',
      authorAvatarUrl: null,
      text: 'Cảm ơn mọi người đã ủng hộ video mới!',
      publishedTimeText: '1 day ago',
      likeCount: 500,
      replyCount: 12,
      isChannelOwner: true,
      replyContinuationToken: 'token_reply_12',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentTile(
            comment: ownerComment,
            onTimestampTap: (_) {},
            onToggleReplies: () => repliesExpanded = true,
          ),
        ),
      ),
    );

    expect(find.text('Channel Creator'), findsOneWidget);
    expect(find.text('12 phản hồi'), findsOneWidget);

    await tester.tap(find.text('12 phản hồi'));
    expect(repliesExpanded, isTrue);
  });
}
