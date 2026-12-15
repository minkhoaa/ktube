import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../innertube/models/user_playlist.dart';
import '../innertube/models/video_item.dart';
import 'atomic_json_store.dart';

abstract class LocalPlaylistsStore {
  Future<List<UserPlaylist>> getAllPlaylists();
  Future<UserPlaylist> createPlaylist(String title);
  Future<void> renamePlaylist(String playlistId, String newTitle);
  Future<void> deletePlaylist(String playlistId);
  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  });
  Future<void> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  });
  Future<void> removeVideoFromPlaylist(String playlistId, String videoId);
  Future<void> reorderVideos(String playlistId, int oldIndex, int newIndex);
  Future<bool> isVideoInPlaylist(String playlistId, String videoId);
}

class JsonPlaylistsStore implements LocalPlaylistsStore {
  JsonPlaylistsStore({DirectoryProvider? directoryProvider})
    : _store = AtomicJsonStore(
        'playlists_registry.json',
        directoryProvider: directoryProvider,
        defaults: _defaults,
        decode: (json) => {
          ..._defaults(),
          for (final row in json as List)
            row['id'] as String: UserPlaylist.fromMap(row),
        },
        encode: (lists) => [for (final list in lists.values) list.toMap()],
      );

  final AtomicJsonStore<Map<String, UserPlaylist>> _store;

  static Map<String, UserPlaylist> _defaults() => {
    for (final entry in const {
      'watch_later': 'Xem sau',
      'liked_videos': 'Video đã thích',
    }.entries)
      entry.key: UserPlaylist(
        id: entry.key,
        title: entry.value,
        isDefault: true,
        videoIds: const [],
      ),
  };

  @override
  Future<List<UserPlaylist>> getAllPlaylists() async =>
      List.unmodifiable((await _store.read()).values);

  String _title(String title) {
    if (title.trim().isEmpty) {
      throw ArgumentError('Playlist title cannot be empty');
    }
    return title.trim();
  }

  @override
  Future<UserPlaylist> createPlaylist(String title) async {
    late UserPlaylist playlist;
    await _store.update((lists) {
      playlist = UserPlaylist(
        id: 'playlist_${DateTime.now().microsecondsSinceEpoch}',
        title: _title(title),
        isDefault: false,
        videoIds: const [],
      );
      return {...lists, playlist.id: playlist};
    });
    return playlist;
  }

  Future<void> _edit(String id, UserPlaylist? Function(UserPlaylist) change) =>
      _store.update((lists) {
        final list = lists[id];
        if (list == null) throw ArgumentError('Unknown playlist: $id');
        final updated = change(list);
        if (list.isDefault &&
            (updated == null || updated.title != list.title)) {
          throw ArgumentError('Cannot change a default playlist');
        }
        if (updated == null) return {...lists}..remove(id);
        return {...lists, id: updated.copyWith(updatedAt: DateTime.now())};
      });

  @override
  Future<void> renamePlaylist(String playlistId, String newTitle) =>
      _edit(playlistId, (list) => list.copyWith(title: _title(newTitle)));

  @override
  Future<void> deletePlaylist(String playlistId) =>
      _edit(playlistId, (_) => null);

  UserPlaylist _add(UserPlaylist list, String id, VideoItem? video) {
    if (video != null && video.id != id) {
      throw ArgumentError('Video ID mismatch');
    }
    return list.copyWith(
      videoIds: list.videoIds.contains(id)
          ? list.videoIds
          : [...list.videoIds, id],
      entries: {
        ...list.entries,
        if (video != null)
          id: PlaylistVideoEntry.fromVideo(
            video,
            addedAt: list.entries[id]?.addedAt,
          ),
      },
    );
  }

  UserPlaylist _remove(UserPlaylist list, String id) => list.copyWith(
    videoIds: [...list.videoIds]..remove(id),
    entries: {...list.entries}..remove(id),
  );

  @override
  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) => _edit(playlistId, (list) => _add(list, videoId, video));

  @override
  Future<void> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) => _edit(
    playlistId,
    (list) => list.videoIds.contains(videoId)
        ? _remove(list, videoId)
        : _add(list, videoId, video),
  );

  @override
  Future<void> removeVideoFromPlaylist(String playlistId, String videoId) =>
      _edit(playlistId, (list) => _remove(list, videoId));

  @override
  Future<void> reorderVideos(String playlistId, int oldIndex, int newIndex) =>
      _edit(playlistId, (list) {
        final ids = [...list.videoIds];
        final moved = ids.removeAt(oldIndex);
        ids.insert(newIndex, moved);
        return list.copyWith(videoIds: ids);
      });

  @override
  Future<bool> isVideoInPlaylist(String playlistId, String videoId) async =>
      (await _store.read())[playlistId]?.videoIds.contains(videoId) ?? false;
}

final localPlaylistsStoreProvider = Provider<LocalPlaylistsStore>(
  (ref) => JsonPlaylistsStore(),
);
