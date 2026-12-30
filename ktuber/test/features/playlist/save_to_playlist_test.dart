import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/features/playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';

import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';

class _MembershipStore extends Fake implements LocalPlaylistsStore {
  final videos = <String>[];
  var attempts = 0;

  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => [
    UserPlaylist(
      id: 'p',
      title: 'Favorites',
      videoIds: [...videos],
      isDefault: false,
    ),
  ];

  @override
  Future<bool> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) async {
    if (++attempts == 1) throw const FileSystemException('disk full');
    videos.add(videoId);
    return true;
  }
}

void main() {
  testWidgets(
    'membership write error is announced in the open sheet and can be retried',
    (t) async {
      final membership = _MembershipStore();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            localPlaylistsStoreProvider.overrideWithValue(membership),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    useRootNavigator: true,
                    isScrollControlled: true,
                    builder: (_) =>
                        const SaveToPlaylistBottomSheet(videoId: 'video'),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      await t.tap(find.text('Favorites'));
      await t.pumpAndSettle();

      final sheet = find.byType(SaveToPlaylistBottomSheet);
      final error = find.descendant(
        of: sheet,
        matching: find.text(
          'Không thể lưu vào danh sách phát. Vui lòng thử lại.',
        ),
      );
      expect(sheet, findsOneWidget);
      expect(error.hitTestable(), findsOneWidget);
      expect(t.getSemantics(error), isSemantics(isLiveRegion: true));
      expect(find.byType(SnackBar), findsNothing);
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );

      await t.tap(find.text('Favorites'));
      await t.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(error, findsNothing);
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      expect(membership.videos, ['video']);
    },
  );

  late Directory directory;
  late JsonPlaylistsStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('playlists_test');
    store = JsonPlaylistsStore(directoryProvider: () async => directory);
  });

  tearDown(() async => directory.delete(recursive: true));

  test(
    'store initializes defaults and persists playlist video membership',
    () async {
      final initial = await store.getAllPlaylists();
      expect(initial.map((playlist) => playlist.id), [
        'watch_later',
        'liked_videos',
      ]);
      final created = await store.createPlaylist('  Favourites  ');
      expect(created.title, 'Favourites');
      await store.addVideoToPlaylist(created.id, 'video-1');
      expect(await store.isVideoInPlaylist(created.id, 'video-1'), isTrue);

      final reopened = JsonPlaylistsStore(
        directoryProvider: () async => directory,
      );
      expect((await reopened.getAllPlaylists()).last.videoIds, ['video-1']);
      await reopened.removeVideoFromPlaylist(created.id, 'video-1');
      expect(await reopened.isVideoInPlaylist(created.id, 'video-1'), isFalse);
    },
  );

  test('provider creates playlist and toggles video membership', () async {
    final container = ProviderContainer(
      overrides: [localPlaylistsStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(userPlaylistsProvider.notifier);
    await notifier.loadPlaylists();
    final playlist = await notifier.createPlaylist('Queue');
    await notifier.toggleVideoInPlaylist(playlist.id, 'video-2');
    expect(container.read(userPlaylistsProvider).last.videoIds, ['video-2']);
    await notifier.toggleVideoInPlaylist(playlist.id, 'video-2');
    expect(container.read(userPlaylistsProvider).last.videoIds, isEmpty);
  });

  testWidgets('bottom sheet creates playlist and adds current video', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localPlaylistsStoreProvider.overrideWithValue(store)],
          child: const MaterialApp(
            home: Scaffold(body: SaveToPlaylistBottomSheet(videoId: 'video-3')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Tạo danh sách phát mới'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'New list');
      await tester.pump();
      await tester.tap(find.byTooltip('Tạo'));
      await Future.delayed(const Duration(milliseconds: 100));
      await tester.pump();
      final playlist = (await store.getAllPlaylists()).last;
      expect(playlist.title, 'New list');
      expect(playlist.videoIds, ['video-3']);
    });
  });
}
