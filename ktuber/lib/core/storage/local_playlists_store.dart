import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../innertube/models/user_playlist.dart';
import '../innertube/models/video_item.dart';
import 'atomic_json_store.dart';

extension PlaylistOrdering on UserPlaylist {
  UserPlaylist reordered(int from, int to) {
    final ids = [...videoIds];
    ids.insert(to, ids.removeAt(from));
    return copyWith(videoIds: ids);
  }
}

extension LocalPlaylistMembership on UserPlaylist {
  UserPlaylist withoutRemoteEntries() {
    if (!isDefault && !isRemote && remoteVideoIds.isEmpty) return this;
    final ids = videoIds.where((id) => !remoteVideoIds.contains(id)).toList();
    return copyWith(
      videoIds: ids,
      entries: {
        for (final id in ids)
          if (entries.containsKey(id)) id: entries[id]!,
      },
      clearRemoteVideoCount: true,
      clearThumbnailUrl: true,
      clearContinuationToken: true,
      setVideoIds: const {},
      remoteVideoIds: const {},
    );
  }
}

abstract class LocalPlaylistsStore {
  Future<List<UserPlaylist>> getAllPlaylists();
  Future<UserPlaylist> createPlaylist(
    String title, {
    bool Function()? canCommit,
    String? withVideoId,
    VideoItem? video,
  });
  Future<void> renamePlaylist(String playlistId, String newTitle);
  Future<void> deletePlaylist(String playlistId);
  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  });
  Future<bool> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  });
  Future<void> removeVideoFromPlaylist(String playlistId, String videoId);
  Future<void> reorderVideos(String playlistId, int oldIndex, int newIndex);
  Future<bool> isVideoInPlaylist(String playlistId, String videoId);

  Future<void> mergeRemotePlaylist(
    UserPlaylist remotePlaylist, {
    bool replaceRemoteVideos = false,
    bool Function()? canCommit,
  }) async {}

  Future<List<UserPlaylist>> reconcileRemotePlaylists(
    List<UserPlaylist> updates, {
    required bool Function() canCommit,
    Set<String> replaceVideosFor = const {},
    Set<String> authoritativeCursors = const {},
    Set<String>? keepRemoteIds,
  });

  Future<void> pruneStaleRemotePlaylists(Set<String> keepRemoteIds) async {}

  Future<void> clearRemotePlaylists() async {}

  Future<void> clearForeignCursors(String country);

  Future<void> updatePlaylistMetadata(
    String playlistId,
    UserPlaylist Function(UserPlaylist current) transform,
  ) async {}
}

class JsonPlaylistsStore implements LocalPlaylistsStore {
  JsonPlaylistsStore({DirectoryProvider? directoryProvider})
    : _store = AtomicJsonStore(
        'playlists_registry.json',
        directoryProvider: directoryProvider,
        defaults: _createDefaultPlaylists,
        decode: (json) => {
          ..._createDefaultPlaylists(),
          for (final row in json as List)
            row['id'] as String: UserPlaylist.fromMap(row),
        },
        encode: (lists) => [for (final list in lists.values) list.toMap()],
      );

  final AtomicJsonStore<Map<String, UserPlaylist>> _store;

  AtomicJsonReplacement backupReplacement(List<Object?> rows) =>
      _store.replacement(rows);

  static Map<String, UserPlaylist> _createDefaultPlaylists() => {
    for (final entry in const {
      'watch_later': 'Xem sau',
      'liked_videos': 'Video đã thích',
    }.entries)
      entry.key: UserPlaylist(
        id: entry.key,
        title: entry.value,
        isDefault: true,
        videoIds: const [],
        remoteId: entry.key == 'watch_later' ? 'WL' : 'LL',
      ),
  };

  @override
  Future<List<UserPlaylist>> getAllPlaylists() async =>
      List.unmodifiable((await _store.read()).values);

  String _normalizePlaylistTitle(String title) {
    if (title.trim().isEmpty) {
      throw ArgumentError('Playlist title cannot be empty');
    }
    return title.trim();
  }

  @override
  Future<UserPlaylist> createPlaylist(
    String title, {
    bool Function()? canCommit,
    String? withVideoId,
    VideoItem? video,
  }) async {
    UserPlaylist? created;
    final committed = await _store.update((lists) {
      var playlist = UserPlaylist(
        id: 'playlist_${DateTime.now().microsecondsSinceEpoch}',
        title: _normalizePlaylistTitle(title),
        isDefault: false,
        videoIds: const [],
      );
      if (withVideoId != null) {
        playlist = _addVideoEntry(playlist, withVideoId, video);
      }
      created = playlist;
      return {...lists, playlist.id: playlist};
    }, canCommit: canCommit);
    if (created == null || !identical(committed[created!.id], created)) {
      throw StateError('Playlist creation cancelled');
    }
    return created!;
  }

  Future<void> _updatePlaylistById(
    String id,
    UserPlaylist? Function(UserPlaylist) change,
  ) => _store.update((lists) {
    final list = lists[id];
    if (list == null) throw ArgumentError('Unknown playlist: $id');
    final updated = change(list);
    if (list.isDefault && (updated == null || updated.title != list.title)) {
      throw ArgumentError('Cannot change a default playlist');
    }
    if (updated == null) return {...lists}..remove(id);
    return {...lists, id: updated.copyWith(updatedAt: DateTime.now())};
  });

  @override
  Future<void> renamePlaylist(String playlistId, String newTitle) =>
      _updatePlaylistById(
        playlistId,
        (list) => list.copyWith(title: _normalizePlaylistTitle(newTitle)),
      );

  @override
  Future<void> deletePlaylist(String playlistId) =>
      _updatePlaylistById(playlistId, (_) => null);

  UserPlaylist _addVideoEntry(UserPlaylist list, String id, VideoItem? video) {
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
      remoteVideoIds: {...list.remoteVideoIds}..remove(id),
    );
  }

  UserPlaylist _removeVideoEntry(UserPlaylist list, String id) => list.copyWith(
    videoIds: [...list.videoIds]..remove(id),
    entries: {...list.entries}..remove(id),
    setVideoIds: {...list.setVideoIds}..remove(id),
    remoteVideoIds: {...list.remoteVideoIds}..remove(id),
    remoteVideoCount:
        list.remoteVideoCount != null && list.remoteVideoCount! > 0
        ? list.remoteVideoCount! - 1
        : list.remoteVideoCount,
  );

  @override
  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) => _updatePlaylistById(
    playlistId,
    (list) => _addVideoEntry(list, videoId, video),
  );

  @override
  Future<bool> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) async {
    late bool nowPresent;
    await _updatePlaylistById(playlistId, (list) {
      nowPresent = !list.videoIds.contains(videoId);
      return nowPresent
          ? _addVideoEntry(list, videoId, video)
          : _removeVideoEntry(list, videoId);
    });
    return nowPresent;
  }

  @override
  Future<void> removeVideoFromPlaylist(String playlistId, String videoId) =>
      _updatePlaylistById(
        playlistId,
        (list) => _removeVideoEntry(list, videoId),
      );

  @override
  Future<void> reorderVideos(String playlistId, int oldIndex, int newIndex) =>
      _updatePlaylistById(
        playlistId,
        (list) => list.reordered(oldIndex, newIndex),
      );

  @override
  Future<bool> isVideoInPlaylist(String playlistId, String videoId) async =>
      (await _store.read())[playlistId]?.videoIds.contains(videoId) ?? false;

  @override
  Future<void> mergeRemotePlaylist(
    UserPlaylist remotePlaylist, {
    bool replaceRemoteVideos = false,
    bool Function()? canCommit,
  }) async {
    await reconcileRemotePlaylists(
      [remotePlaylist],
      canCommit: canCommit ?? () => true,
      replaceVideosFor: {if (replaceRemoteVideos) remotePlaylist.id},
    );
  }

  @override
  Future<List<UserPlaylist>> reconcileRemotePlaylists(
    List<UserPlaylist> updates, {
    required bool Function() canCommit,
    Set<String> replaceVideosFor = const {},
    Set<String> authoritativeCursors = const {},
    Set<String>? keepRemoteIds,
  }) async {
    final committed = await _store.update((lists) {
      final next = {...lists};
      for (final remote in updates) {
        final existing = next[remote.id];
        next[remote.id] = existing == null
            ? remote
            : _mergeRemotePlaylist(
                existing,
                remote,
                replaceVideosFor.contains(remote.id),
                authoritativeCursor: authoritativeCursors.contains(remote.id),
              );
      }
      if (keepRemoteIds != null) {
        next.removeWhere(
          (_, list) =>
              !list.isDefault &&
              list.isRemote &&
              list.remoteId != null &&
              !keepRemoteIds.contains(list.remoteId) &&
              list.videoIds.every(list.remoteVideoIds.contains),
        );
      }
      return next;
    }, canCommit: canCommit);
    return List.unmodifiable(committed.values);
  }

  UserPlaylist _mergeRemotePlaylist(
    UserPlaylist existing,
    UserPlaylist remote,
    bool replace, {
    required bool authoritativeCursor,
  }) {
    final local = existing.videoIds.toSet()..removeAll(existing.remoteVideoIds);
    final ids = replace
        ? {...remote.videoIds, ...local}
        : {...existing.videoIds, ...remote.videoIds};
    final remoteOnly = {
      if (!replace) ...existing.remoteVideoIds,
      ...remote.videoIds,
    }..removeAll(local);
    return existing.copyWith(
      title: existing.isDefault ? existing.title : remote.title,
      videoIds: ids.toList(),
      entries: {
        for (final entry in existing.entries.entries)
          if (ids.contains(entry.key)) entry.key: entry.value,
        ...remote.entries,
      },
      updatedAt: DateTime.now(),
      remoteId: remote.remoteId,
      isRemote: existing.isDefault ? existing.isRemote : remote.isRemote,
      remoteVideoCount: remote.remoteVideoCount,
      thumbnailUrl: remote.thumbnailUrl,
      continuationToken: remote.continuationToken,
      continuationCountry: remote.continuationCountry,
      clearContinuationToken:
          (replace || authoritativeCursor) && remote.continuationToken == null,
      setVideoIds: {
        if (!replace) ...existing.setVideoIds,
        ...remote.setVideoIds,
      },
      remoteVideoIds: remoteOnly,
    );
  }

  @override
  Future<void> pruneStaleRemotePlaylists(Set<String> keepRemoteIds) async {
    await reconcileRemotePlaylists(
      const [],
      keepRemoteIds: keepRemoteIds,
      canCommit: () => true,
    );
  }

  @override
  Future<void> clearForeignCursors(String country) => _store.update(
    (lists) => {
      for (final list in lists.values)
        list.id:
            list.continuationToken != null &&
                list.continuationCountry != country
            ? list.copyWith(clearContinuationToken: true)
            : list,
    },
  );

  @override
  Future<void> clearRemotePlaylists() => _store.update((lists) {
    final next = <String, UserPlaylist>{};
    for (final entry in lists.entries) {
      final list = entry.value;
      final local = list.withoutRemoteEntries();
      if (!list.isDefault && list.isRemote) {
        if (local.videoIds.isNotEmpty) {
          final id =
              'playlist_${DateTime.now().microsecondsSinceEpoch}_${next.length}';
          next[id] = UserPlaylist(
            id: id,
            title: 'Video đã lưu trên thiết bị',
            isDefault: false,
            videoIds: local.videoIds,
            entries: local.entries,
          );
        }
      } else {
        next[entry.key] = local;
      }
    }
    return {..._createDefaultPlaylists(), ...next};
  });

  @override
  Future<void> updatePlaylistMetadata(
    String playlistId,
    UserPlaylist Function(UserPlaylist current) transform,
  ) => _store.update((lists) {
    final current = lists[playlistId];
    if (current == null) return lists;
    return {...lists, playlistId: transform(current)};
  });
}

final localPlaylistsStoreProvider = Provider<LocalPlaylistsStore>(
  (ref) => JsonPlaylistsStore(),
);
