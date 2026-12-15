import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import '../../core/player/queue_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';

void main() {
  for (final shuffle in [false, true]) {
    testWidgets('playlist keeps its order on completion, shuffle=$shuffle', (
      t,
    ) async {
      final f = QueueFixture();
      final list = PlaylistDetail(
        id: 'list',
        title: 'Mix',
        author: 'Artist',
        videos: [clip('a'), clip('b'), clip('c')],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: f.scope,
          child: MaterialApp(home: PlaylistScreen(initialPlaylist: list)),
        ),
      );
      await t.tap(find.text(shuffle ? 'Trộn bài' : 'Phát tất cả'));
      await t.pump();
      final queue = f.scope.read(playbackQueueProvider);
      expect(queue.isShuffled, shuffle);
      expect(queue.sourceTitle, 'Mix');
      expect(f.scope.read(playerExpandedProvider), isTrue);
      expect(f.current, queue.items.first.video.id);
      for (final entry in queue.items.skip(1)) {
        f.status('completed');
        await t.pump();
        expect(f.current, entry.video.id);
      }
      f.status('completed');
      await t.pump();
      expect(f.scope.read(autoplayCountdownProvider), isNull);
      await t.ensureVisible(find.text('Clip b'));
      await t.tap(find.text('Clip b'));
      await t.pump();
      expect(f.scope.read(playbackQueueProvider).currentIndex, 1);
      expect(f.current, 'b');
    });
  }

  testWidgets('local playlist follows reorder, removal and rename', (t) async {
    final f = QueueFixture();
    final lists = f.scope.read(userPlaylistsProvider.notifier);
    final list = await lists.createPlaylist('Mix', video: clip('a'));
    await lists.addVideoToPlaylist(list.id, 'b', video: clip('b'));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: f.scope,
        child: MaterialApp(home: PlaylistScreen(localPlaylistId: list.id)),
      ),
    );
    await lists.reorderVideos(list.id, 1, 0);
    await lists.renamePlaylist(list.id, 'My mix');
    await t.pump();
    expect(find.text('My mix'), findsWidgets);
    expect(
      t.widget<PlaylistItemTile>(find.byType(PlaylistItemTile).first).video.id,
      'b',
    );
    await lists.removeVideoFromPlaylist(list.id, 'b');
    await t.pump();
    expect(find.text('Clip b'), findsNothing);
  });

  testWidgets(
    'PlaylistScreen renders header with play buttons and video items',
    (tester) async {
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
      expect(find.text('Trộn bài'), findsOneWidget);
      expect(find.byType(PlaylistItemTile), findsOneWidget);

      await tester.tap(find.text('Phát tất cả'));
      expect(playAllTapped, isTrue);
    },
  );
}
