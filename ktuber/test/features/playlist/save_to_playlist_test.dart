import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/features/playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';

void main() {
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
