import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';

void main() {
  testWidgets('ChannelScreen renders banner, avatar, title, and tabs', (tester) async {
    const channel = ChannelDetail(
      channelId: 'UC_test',
      title: 'Kenh Chuyen Nghiep',
      subscriberCountText: '1.2M nguoi dang ky',
      videosCountText: '250 video',
      description: 'Mo ta kenh chi tiet',
      uploadVideos: [
        VideoItem(
          id: 'cv_1',
          title: 'Video Kenh 1',
          author: 'Kenh Chuyen Nghiep',
          duration: '12:30',
          thumbnailUrl: 'https://thumb.jpg',
        ),
      ],
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ChannelScreen(
              initialChannel: channel,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Kenh Chuyen Nghiep'), findsWidgets);
    expect(find.text('1.2M nguoi dang ky'), findsOneWidget);
    expect(find.text('Trang chủ'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Giới thiệu'), findsOneWidget);

    // Switch to Video tab
    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    expect(find.text('Video Kenh 1'), findsOneWidget);
  });
}
