import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';

void main() {
  testWidgets('PlaylistScreen renders header with play buttons and video items', (tester) async {
    const mockPlaylist = PlaylistDetail(
      id: 'PL_1',
      title: 'Top Hits 2026',
      author: 'Spotify Clone',
      videoCountText: '20 video',
      videos: [
        VideoItem(
          id: 'pv_1',
          title: 'Hit Song 1',
          author: 'Singer A',
          duration: '03:30',
          thumbnailUrl: 'https://thumb.jpg',
        ),
      ],
    );

    bool playAllTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaylistScreen(
            initialPlaylist: mockPlaylist,
            onPlayAll: () => playAllTapped = true,
          ),
        ),
      ),
    );

    expect(find.text('Top Hits 2026'), findsWidgets);
    expect(find.text('Phát tất cả'), findsOneWidget);
    expect(find.text('Phát xáo trộn'), findsOneWidget);
    expect(find.byType(PlaylistItemTile), findsOneWidget);

    await tester.tap(find.text('Phát tất cả'));
    expect(playAllTapped, isTrue);
  });
}
