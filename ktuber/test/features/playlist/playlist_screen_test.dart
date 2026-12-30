import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/player/presentation/widgets/queue_bottom_sheet.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import '../../core/player/queue_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';

class _BlockedStore extends Fake implements LocalPlaylistsStore {
  final writes = <Completer<void>>[];
  UserPlaylist list = UserPlaylist(
    id: 'p',
    title: 'Mix',
    isDefault: false,
    videoIds: ['a', 'b', 'c'],
  );
  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => [list];
  @override
  Future<void> reorderVideos(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    final gate = Completer<void>();
    writes.add(gate);
    await gate.future;
    final ids = [...list.videoIds];
    ids.insert(newIndex, ids.removeAt(oldIndex));
    list = list.copyWith(videoIds: ids);
  }
}

class _Session extends StateNotifier<AuthState> implements AuthNotifier {
  _Session() : super(const AuthState(isLoggedIn: true, sessionRevision: 1));

  void change({required bool logout}) {
    state = AuthState(isLoggedIn: !logout, sessionRevision: 2);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final logout in [true, false]) {
    testWidgets(
      'retained playlist and queue revoke account snapshots (logout: $logout)',
      (t) async {
        final session = _Session();
        final f = QueueFixture(
          overrides: [authProvider.overrideWith((_) => session)],
        );
        final list = UserPlaylist(
          id: 'yt_PL_A',
          remoteId: 'PL_A',
          isRemote: true,
          isDefault: false,
          title: 'A private list',
          videoIds: ['private'],
          remoteVideoIds: {'private'},
          entries: {'private': PlaylistVideoEntry.fromVideo(clip('private'))},
        );
        await f.scope
            .read(localPlaylistsStoreProvider)
            .mergeRemotePlaylist(list);
        final lists = f.scope.read(userPlaylistsProvider.notifier);
        await lists.loadPlaylists();
        final queue = f.scope.read(playbackQueueProvider.notifier);
        queue.playSingle(clip('public history'));
        await f.player.playPlaylist([
          clip('old private'),
        ], playlistId: 'watch_later');
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: f.scope,
            child: MaterialApp(home: PlaylistScreen.local(list, const {})),
          ),
        );
        expect(find.text('A private list'), findsWidgets);
        await t.tap(find.text('Phát tất cả'));
        await t.pump();
        queue.addToQueue(clip('local'), localPath: '/local');
        queue.toggleShuffle();
        expect(queue.state.current!.ownerKey, session.state.ownerKey);
        expect(
          queue.state.watchedHistoryStack.last.ownerKey,
          session.state.ownerKey,
        );
        final navigator = t.state<NavigatorState>(find.byType(Navigator).first);
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: QueueBottomSheet()),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Clip private'), findsOneWidget);
        expect(find.text('A private list'), findsOneWidget);
        session.change(logout: logout);
        await lists.clearRemotePlaylists();
        await t.pumpAndSettle();
        expect(find.text('Clip private'), findsNothing);
        expect(find.text('A private list'), findsNothing);
        expect(find.text('Clip local'), findsOneWidget);
        expect(queue.state.sourceTitle, isNull);
        expect(queue.state.originalItems.single.localPath, '/local');
        expect(
          queue.state.watchedHistoryStack.single.video.id,
          'public history',
        );
        expect(f.current, isNull);
        navigator.pop();
        await t.pumpAndSettle();
        expect(find.text('A private list'), findsNothing);
        expect(find.text('Clip private'), findsNothing);
        expect(find.text('Không tìm thấy danh sách phát'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'drag order is immediate; queued writes never snap back and failures roll back',
    (t) async {
      final store = _BlockedStore();
      final lists = UserPlaylistsNotifier(store);
      await lists.loadPlaylists();
      await t.pumpWidget(
        ProviderScope(
          overrides: [userPlaylistsProvider.overrideWith((_) => lists)],
          child: const MaterialApp(home: PlaylistScreen(localPlaylistId: 'p')),
        ),
      );
      final sliver = find.byType(SliverReorderableList);
      SliverReorderableList rows() => t.widget<SliverReorderableList>(sliver);
      Key? keyAt(int index) => rows().itemBuilder(t.element(sliver), index).key;
      final dragged = keyAt(0);
      expect(dragged, isNotNull);
      rows().onReorder(0, 3);
      expect(lists.state.single.videoIds, ['b', 'c', 'a']);
      await t.pump();
      expect(
        t
            .widget<PlaylistItemTile>(find.byType(PlaylistItemTile).first)
            .video
            .id,
        'b',
      );
      expect(keyAt(2), dragged);
      final second = lists.reorderVideos('p', 0, 1);
      await t.pump();
      expect(lists.state.single.videoIds, ['c', 'b', 'a']);
      store.writes.single.complete();
      await t.pump();
      expect(lists.state.single.videoIds, ['c', 'b', 'a']);
      expect(store.writes, hasLength(2));
      final failed = expectLater(second, throwsStateError);
      store.writes.last.completeError(StateError('disk full'));
      await failed;
      await t.pump();
      expect(lists.state.single.videoIds, ['b', 'c', 'a']);
      expect(store.list.videoIds, lists.state.single.videoIds);
    },
  );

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
        ProviderScope(
          child: MaterialApp(
            home: PlaylistScreen(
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
