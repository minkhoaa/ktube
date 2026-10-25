import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/player/presentation/widgets/related_videos_list.dart';

void main() {
  testWidgets('RelatedVideosList displays related video cards and triggers onVideoTap', (tester) async {
    final mockVideos = [
      const VideoItem(
        id: 'rel_1',
        title: 'Video Đề Xuất 1',
        author: 'Kênh A',
        thumbnailUrl: 'https://thumb1.jpg',
        duration: '10:00',
        viewCount: '100K lượt xem',
      ),
      const VideoItem(
        id: 'rel_2',
        title: 'Video Đề Xuất 2',
        author: 'Kênh B',
        thumbnailUrl: 'https://thumb2.jpg',
        duration: '05:30',
        viewCount: '50K lượt xem',
      ),
    ];

    VideoItem? selectedVideo;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RelatedVideosList(
            videos: mockVideos,
            onVideoTap: (video) => selectedVideo = video,
          ),
        ),
      ),
    );

    expect(find.text('Video Đề Xuất 1'), findsOneWidget);
    expect(find.text('Video Đề Xuất 2'), findsOneWidget);
    expect(find.text('Kênh A • 100K lượt xem'), findsOneWidget);

    await tester.tap(find.text('Video Đề Xuất 1'));
    expect(selectedVideo?.id, equals('rel_1'));
  });
}
