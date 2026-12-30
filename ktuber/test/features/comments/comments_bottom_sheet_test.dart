import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/comments/presentation/widgets/comment_tile.dart';

import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/features/comments/providers/comments_provider.dart';

class _CommentActions extends CommentsNotifier {
  _CommentActions() : super(client: InnertubeClient(), loggedIn: () => true);

  final submissions = <String>[];

  @override
  Future<String?> post(
    String text, {
    String? threadId,
    CommentThread? target,
  }) async {
    submissions.add(text);
    return submissions.length == 1
        ? 'Bình luận không hợp lệ.\nVui lòng thử lại.'
        : null;
  }
}

void main() {
  testWidgets('fullscreen comments fit the IME and keep a rejected draft', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(720, 360);
    addTearDown(t.view.reset);
    final actions = _CommentActions();
    addTearDown(actions.dispose);
    var closed = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: YtTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 320,
              height: double.infinity,
              child: CommentsBottomSheet(
                isSidePanel: true,
                commentCountText: '1.5K',
                comments: const [],
                actions: actions,
                onClose: () => closed++,
                onLoadMore: () {},
                onTimestampTap: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    final input = find.byType(TextField);
    final send = find.byTooltip('Gửi');
    final close = find.byTooltip('Đóng bình luận');
    String draft() => t.widget<TextField>(input).controller!.text;

    await t.enterText(input, 'Bản nháp');
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await t.pumpAndSettle();
    expect(draft(), 'Bản nháp');
    expect(send.hitTestable(), findsOneWidget);
    expect(close.hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.tap(send);
    await t.pumpAndSettle();
    expect(
      find.text('Bình luận không hợp lệ.\nVui lòng thử lại.').hitTestable(),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
    expect(draft(), 'Bản nháp');
    expect(send.hitTestable(), findsOneWidget);
    expect(close.hitTestable(), findsOneWidget);

    t.view.resetViewInsets();
    await t.pumpAndSettle();
    expect(draft(), 'Bản nháp');
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await t.pumpAndSettle();
    await t.tap(send);
    await t.pumpAndSettle();
    expect(actions.submissions, ['Bản nháp', 'Bản nháp']);
    expect(draft(), isEmpty);
    await t.tap(close);
    expect(closed, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'CommentsBottomSheet renders list of comments and handles timestamp click',
    (tester) async {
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

      final richTextFinder = find.descendant(
        of: find.byType(CommentTile),
        matching: find.byType(RichText),
      );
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
    },
  );

  testWidgets('CommentTile renders creator badge and replies button', (
    tester,
  ) async {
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
