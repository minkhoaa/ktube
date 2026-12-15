import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';

const video = VideoItem(
  id: 'vid',
  title: 'Test playlist track',
  author: 'Tác giả',
  duration: '1:30:00',
  thumbnailUrl: '',
);
const root = CommentThread(
  commentId: 'root',
  authorName: 'Tên người dùng đủ dài để vượt chiều ngang màn hình điện thoại',
  text: 'Vào 01:30 nhé',
  publishedTimeText: '12 ngày trước',
  isChannelOwner: true,
  likeCount: 460,
  replyCount: 14,
  replyContinuationToken: 'reply-token',
);

Future<void> layout(
  WidgetTester tester,
  Widget child, {
  double width = 320,
  double height = 720,
  double scale = 1.3,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  await tester.binding.setSurfaceSize(Size(width, height));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, height),
            textScaler: TextScaler.linear(scale),
            padding: padding,
          ),
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('Playlist: cutout never hides the title or steals the menu tap', (
    t,
  ) async {
    var plays = 0;
    await layout(
      t,
      SafeArea(
        child: ListView(
          children: [
            PlaylistItemTile(index: 3, video: video, onTap: () => plays++),
          ],
        ),
      ),
      width: 240,
      padding: const EdgeInsets.only(left: 48),
      scale: 1.6,
    );
    expect(t.takeException(), isNull);
    expect(t.getSize(find.text(video.title)).width, greaterThan(48));
    expect(
      t.getSize(find.byType(ClipRRect).first).aspectRatio,
      closeTo(16 / 9, .001),
    );
    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    expect(plays, 0);
    Navigator.of(t.element(find.text('Lưu vào danh sách phát'))).pop();
    await t.pumpAndSettle();
    await t.tap(find.text(video.title));
    expect(plays, 1);
  });

  testWidgets(
    'Channel: description opens a visible About section in landscape',
    (t) async {
      await layout(
        t,
        const ChannelScreen(
          initialChannel: ChannelDetail(
            channelId: '@user',
            title: 'Channel',
            description: 'Mô tả đầy đủ',
            videosCountText: '410 video',
            uploadVideos: [video],
          ),
        ),
        width: 640,
        height: 240,
        scale: 1.6,
      );
      expect(find.text('Shorts', skipOffstage: false), findsOneWidget);
      expect(find.text('Danh sách phát', skipOffstage: false), findsOneWidget);
      expect(find.text(video.title), findsNothing);
      await t.tap(find.text('Mô tả đầy đủ'));
      await t.pumpAndSettle();
      expect(find.text('Mô tả đầy đủ').hitTestable(), findsOneWidget);
      expect(find.text('Mô tả kênh').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Comments: a shallow inset sheet keeps a usable scroll viewport',
    (t) async {
      await layout(
        t,
        CommentsBottomSheet(
          commentCountText: '1.234.567',
          comments: const [],
          commentsDisabled: true,
          onLoadMore: () {},
          onTimestampTap: (_) {},
        ),
        width: 320,
        height: 160,
        scale: 2,
        padding: const EdgeInsets.only(bottom: 24),
      );
      expect(t.takeException(), isNull);
      expect(
        t.getSize(find.byType(CustomScrollView)).height,
        greaterThanOrEqualTo(48),
      );
      expect(find.byTooltip('Đóng bình luận').hitTestable(), findsOneWidget);
      expect(find.text('1.234.567'), findsOneWidget);
    },
  );

  testWidgets(
    'Replies: keyboard expansion announces state without duplicate loads',
    (t) async {
      var attempts = 0;
      await layout(
        t,
        CommentsBottomSheet(
          commentCountText: '',
          comments: const [root],
          onLoadMore: () {},
          onTimestampTap: (_) {},
          onLoadReplies: (_) async {
            attempts++;
            return const [];
          },
        ),
      );
      final toggle = find.text('14 phản hồi');
      expect(
        t.getSemantics(toggle),
        isSemantics(isExpanded: false, hasTapAction: true),
      );
      // Vote and reply actions precede the toggle in traversal order.
      for (var i = 0; i < 8; i++) {
        if (Focus.of(t.element(toggle)).hasPrimaryFocus) break;
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
      }
      expect(Focus.of(t.element(toggle)).hasPrimaryFocus, isTrue);
      for (final opened in [true, false, true]) {
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        expect(t.getSemantics(toggle), isSemantics(isExpanded: opened));
      }
      expect(attempts, 1);
    },
  );

  testWidgets(
    'Channel: 72dp avatar, count and description link on narrow screens',
    (tester) async {
      await layout(
        tester,
        const ChannelScreen(
          initialChannel: ChannelDetail(
            channelId: 'UCchannel',
            title: 'Tên dài của kênh',
            subscriberCountText: '1 Tr người đăng ký',
            videosCountText: '410 video',
            description: 'Nội dung kênh',
          ),
        ),
      );
      expect(tester.getSize(find.byType(CircleAvatar)).width, 72);
      expect(find.text('410 video'), findsOneWidget);
      await tester.tap(find.text('Nội dung kênh'));
      await tester.pumpAndSettle();
      expect(find.text('Mô tả kênh'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Playlist: 16:9 cover, equal and reachable actions', (
    tester,
  ) async {
    var shuffle = 0;
    await layout(
      tester,
      PlaylistScreen(
        initialPlaylist: const PlaylistDetail(
          id: 'pl',
          title: 'A',
          author: 'B',
          videos: [video],
        ),
        onShuffle: () => shuffle++,
      ),
      width: 360,
    );
    final cover = tester.getSize(find.byType(ClipRRect).first);
    expect(cover.width / cover.height, closeTo(16 / 9, .001));
    expect(
      tester.getSize(find.byType(FilledButton).first),
      tester.getSize(find.byType(FilledButton).last),
    );
    expect(
      tester.getSize(find.byType(FilledButton).first).height,
      greaterThanOrEqualTo(44),
    );
    await tester.tap(find.text('Trộn bài'));
    await tester.pump();
    expect(shuffle, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'Playlist: menu never plays or prefetches; tapping thumb still does',
    (tester) async {
      int down = 0, play = 0;
      await layout(
        tester,
        PlaylistItemTile(
          index: 1,
          video: video,
          onTap: () => play++,
          onPointerDown: () => down++,
        ),
      );
      expect(tester.getSize(find.byType(ClipRRect).first), const Size(128, 72));
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      expect(down, 0);
      expect(play, 0);
      expect(find.text('Lưu vào danh sách phát'), findsOneWidget);
      Navigator.of(tester.element(find.text('Lưu vào danh sách phát'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text(video.title));
      expect(down, 1);
      expect(play, 1);
    },
  );
  testWidgets(
    'Replies really load by token, reuse results and forward timestamp taps',
    (tester) async {
      Duration? sought;
      final requests = <String>[];
      await layout(
        tester,
        CommentsBottomSheet(
          commentCountText: '',
          comments: const [root],
          onLoadMore: () {},
          onTimestampTap: (value) => sought = value,
          onLoadReplies: (token) async {
            requests.add(token);
            return const [
              CommentThread(
                commentId: 'reply-1',
                authorName: 'Am',
                text: '02:15',
                publishedTimeText: '1 phút',
              ),
            ];
          },
        ),
      );
      final expand = find.text('14 phản hồi');
      expect(requests, isEmpty);
      expect(
        tester.widget<ChoiceChip>(find.byType(ChoiceChip).last).onSelected,
        isNull,
      );
      await tester.tap(expand);
      await tester.pumpAndSettle();
      final reply = find.text('02:15', findRichText: true);
      await tester.ensureVisible(reply);
      await tester.pumpAndSettle();
      await tester.tap(reply);
      await tester.pumpAndSettle();
      expect(sought, const Duration(minutes: 2, seconds: 15));
      await tester.ensureVisible(expand);
      await tester.pumpAndSettle();
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(reply, findsNothing);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(reply, findsOneWidget);
      expect(requests, ['reply-token']);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Replies missing or failed cannot fabricate records and allow retry',
    (tester) async {
      int calls = 0;
      await layout(
        tester,
        CommentsBottomSheet(
          commentCountText: '',
          comments: const [root],
          onLoadMore: () {},
          onTimestampTap: (_) {},
          onLoadReplies: (token) async {
            calls++;
            throw StateError('offline');
          },
        ),
      );
      await tester.tap(find.text('14 phản hồi'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa thể hiển thị phản hồi.'), findsOneWidget);
      await tester.ensureVisible(find.text('Thử lại'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Comments: long owner, sort chips and time fit at 320dp x1.3', (
    tester,
  ) async {
    String? policy;
    await layout(
      tester,
      CommentsBottomSheet(
        commentCountText: '1.234.567',
        comments: const [root],
        onSortChanged: (value) => policy = value,
        onLoadMore: () {},
        onTimestampTap: (_) {},
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(CircleAvatar)).width, 28);
    await tester.ensureVisible(find.text('Mới nhất'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mới nhất'));
    await tester.pumpAndSettle();
    expect(policy, 'newest');
    expect(find.text('14 phản hồi'), findsOneWidget);
  });
  testWidgets(
    'Comments: disabled and shallow modal remains scrollable without overflows',
    (tester) async {
      await layout(
        tester,
        CommentsBottomSheet(
          commentCountText: '',
          comments: const [],
          commentsDisabled: true,
          onSortChanged: (_) {},
          onLoadMore: () {},
          onTimestampTap: (_) {},
        ),
        width: 360,
        height: 160,
      );
      expect(
        find.text('Tính năng bình luận đã bị tắt cho video này.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
