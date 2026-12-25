import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/endpoints/user_library_endpoint.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/playlist_detail.dart';
import '../../../core/innertube/models/user_playlist.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/local_playlists_store.dart';
import '../../player/providers/player_provider.dart';

class UserPlaylistsNotifier extends StateNotifier<List<UserPlaylist>> {
  final LocalPlaylistsStore _store;
  final InnertubeClient? _client;
  int _syncGeneration = 0;
  final Map<String, Future<void>> _inFlightPlaylistSyncs = {};

  UserPlaylistsNotifier(this._store, [this._client]) : super(const []) {
    loadPlaylists();
  }

  bool get _isAuthenticated => _client?.isAuthenticated == true;

  bool isPlaylistLoading(String playlistId) =>
      _inFlightPlaylistSyncs.containsKey(playlistId);

  Future<void> loadPlaylists() async {
    final latest = await _store.getAllPlaylists();
    if (mounted) state = latest;
  }

  /// Syncs Watch Later (`WL`), Liked Videos (`LL`), and all user-created/saved
  /// YouTube playlists (`FEplaylist_aggregation` / `FElibrary`) from the
  /// signed-in Google account.
  Future<void> syncFromYouTube() async {
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    final gen = ++_syncGeneration;
    await loadPlaylists();
    if (!mounted || gen != _syncGeneration || !client.isAuthenticated) return;

    final results = await Future.wait<Object?>([
      client
          .fetchPlaylistPage('WL')
          .then<PlaylistDetail?>((v) => v)
          .catchError((_) => null),
      client
          .fetchPlaylistPage('LL')
          .then<PlaylistDetail?>((v) => v)
          .catchError((_) => null),
      client
          .fetchUserPlaylistsPage()
          .then<List<RemotePlaylistSummary>>((v) => v.items)
          .catchError((_) => const <RemotePlaylistSummary>[]),
    ]);
    if (!mounted || gen != _syncGeneration || !client.isAuthenticated) return;

    final watchLater = results[0] as PlaylistDetail?;
    final likedVideos = results[1] as PlaylistDetail?;
    final userLists = results[2]! as List<RemotePlaylistSummary>;

    if (watchLater != null) {
      await _store.mergeRemotePlaylist(
        _detailToUserPlaylist(
          id: 'watch_later',
          defaultTitle: 'Xem sau',
          remoteId: 'WL',
          isDefault: true,
          detail: watchLater,
        ),
        replaceRemoteVideos: true,
      );
    }

    if (likedVideos != null) {
      await _store.mergeRemotePlaylist(
        _detailToUserPlaylist(
          id: 'liked_videos',
          defaultTitle: 'Video đã thích',
          remoteId: 'LL',
          isDefault: true,
          detail: likedVideos,
        ),
        replaceRemoteVideos: true,
      );
    }

    final keepRemoteIds = <String>{'WL', 'LL'};
    for (final summary in userLists) {
      final remoteId = summary.playlistId;
      keepRemoteIds.add(remoteId);
      final localId = 'yt_$remoteId';
      await _store.mergeRemotePlaylist(
        UserPlaylist(
          id: localId,
          title: summary.title,
          isDefault: false,
          videoIds: const [],
          remoteId: remoteId,
          isRemote: true,
          remoteVideoCount: summary.videoCount,
          thumbnailUrl: summary.thumbnailUrl,
        ),
        replaceRemoteVideos: false,
      );
    }

    if (userLists.isNotEmpty) {
      await _store.pruneStaleRemotePlaylists(keepRemoteIds);
    }

    if (mounted && gen == _syncGeneration) {
      await loadPlaylists();
    }
  }

  /// Loads (or paginates) the video list for a synced YouTube playlist
  /// (`watch_later`, `liked_videos`, or `yt_<PL...>`).
  Future<void> syncPlaylistVideos(
    String playlistId, {
    bool loadMore = false,
  }) async {
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    final current = state.where((p) => p.id == playlistId).firstOrNull;
    final remoteId = current?.effectiveRemoteId;
    if (current == null || remoteId == null || remoteId.isEmpty) return;
    if (loadMore &&
        (current.continuationToken == null ||
            current.continuationToken!.isEmpty)) {
      return;
    }
    final existing = _inFlightPlaylistSyncs[playlistId];
    if (existing != null) return existing;
    final gen = _syncGeneration;
    final future = () async {
      try {
        final detail = await client.fetchPlaylistPage(
          remoteId,
          continuation: loadMore ? current.continuationToken : null,
        );
        if (!mounted || gen != _syncGeneration || !client.isAuthenticated) {
          return;
        }
        await _store.mergeRemotePlaylist(
          _detailToUserPlaylist(
            id: current.id,
            defaultTitle: current.title,
            remoteId: remoteId,
            isDefault: current.isDefault,
            isRemote: current.isRemote,
            detail: detail,
          ),
          replaceRemoteVideos: !loadMore,
        );
        if (mounted && gen == _syncGeneration) {
          await loadPlaylists();
        }
      } catch (_) {
        // Preserve existing cached videos on transient network errors.
      }
    }();
    _inFlightPlaylistSyncs[playlistId] = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightPlaylistSyncs[playlistId], future)) {
        _inFlightPlaylistSyncs.remove(playlistId);
      }
    }
  }

  /// Clears account-synced playlists and remote-only entries on logout while
  /// keeping device-local playlists and local saves intact.
  Future<void> clearRemotePlaylists() async {
    _syncGeneration++;
    _inFlightPlaylistSyncs.clear();
    await _store.clearRemotePlaylists();
    await loadPlaylists();
  }

  static UserPlaylist _detailToUserPlaylist({
    required String id,
    required String defaultTitle,
    required String remoteId,
    required bool isDefault,
    bool isRemote = false,
    required PlaylistDetail detail,
  }) {
    final ids = [for (final v in detail.videos) v.id];
    final entries = {
      for (final v in detail.videos) v.id: PlaylistVideoEntry.fromVideo(v),
    };
    return UserPlaylist(
      id: id,
      title: isDefault
          ? defaultTitle
          : (detail.title.isNotEmpty ? detail.title : defaultTitle),
      isDefault: isDefault,
      videoIds: ids,
      entries: entries,
      remoteId: remoteId,
      isRemote: isRemote,
      remoteVideoCount: detail.parsedVideoCount ?? ids.length,
      thumbnailUrl: detail.thumbnailUrl,
      continuationToken: detail.continuationToken,
      setVideoIds: detail.setVideoIds,
      remoteVideoIds: ids.toSet(),
    );
  }

  UserPlaylist? _find(String playlistId) =>
      state.where((p) => p.id == playlistId).firstOrNull;

  Future<UserPlaylist> createPlaylist(
    String title, {
    String? withVideoId,
    VideoItem? video,
    String privacyStatus = 'PRIVATE',
    bool syncRemote = true,
  }) async {
    final id = withVideoId ?? video?.id;
    String? createdRemoteId;
    if (syncRemote && _isAuthenticated) {
      try {
        createdRemoteId = await _client!.createRemotePlaylist(
          title,
          videoIds: id == null ? const [] : [id],
          privacyStatus: privacyStatus,
        );
      } catch (_) {
        // Offline-first: still create the playlist locally.
      }
    }

    if (createdRemoteId != null && createdRemoteId.isNotEmpty) {
      final remoteList = UserPlaylist(
        id: 'yt_$createdRemoteId',
        title: title.trim(),
        isDefault: false,
        videoIds: id == null ? const [] : [id],
        entries: {
          if (id != null && video != null)
            id: PlaylistVideoEntry.fromVideo(video),
        },
        remoteId: createdRemoteId,
        isRemote: true,
        remoteVideoCount: id == null ? 0 : 1,
        thumbnailUrl: video?.thumbnailUrl,
        remoteVideoIds: id == null ? const {} : {id},
      );
      await _store.mergeRemotePlaylist(remoteList, replaceRemoteVideos: true);
      await loadPlaylists();
      return _find(remoteList.id) ?? remoteList;
    }

    final playlist = await _store.createPlaylist(title);
    // Finish the requested save even if its sheet has since been dismissed.
    if (id != null) {
      await _store.addVideoToPlaylist(playlist.id, id, video: video);
    }
    await loadPlaylists();
    return playlist;
  }

  Future<void> _refreshAfter(Future<void> operation) async {
    await operation;
    await loadPlaylists();
  }

  Future<void> _syncMembershipChange({
    required UserPlaylist? playlist,
    required String videoId,
    required bool added,
  }) async {
    final client = _client;
    if (client == null || !client.isAuthenticated || playlist == null) return;
    final remoteId = playlist.effectiveRemoteId;
    if (remoteId == null || remoteId.isEmpty) return;
    try {
      if (remoteId == 'LL') {
        await client.rateVideo(
          videoId,
          added ? VideoRating.like : VideoRating.removelike,
        );
      } else if (added) {
        await client.addVideoToRemotePlaylist(remoteId, videoId);
      } else {
        await client.removeVideoFromRemotePlaylist(
          remoteId,
          videoId,
          setVideoId: playlist.setVideoIds[videoId],
        );
      }
    } catch (_) {
      // Keep local optimistic update intact when offline or rate-limited.
    }
  }

  Future<void> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
    bool syncRemote = true,
  }) async {
    final before = _find(playlistId);
    final wasPresent = before?.videoIds.contains(videoId) ?? false;
    await _refreshAfter(
      _store.toggleVideoInPlaylist(playlistId, videoId, video: video),
    );
    if (syncRemote) {
      final after = _find(playlistId);
      final nowPresent = after?.videoIds.contains(videoId) ?? !wasPresent;
      unawaited(
        _syncMembershipChange(
          playlist: before ?? after,
          videoId: videoId,
          added: nowPresent,
        ),
      );
    }
  }

  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
    bool syncRemote = true,
  }) async {
    final before = _find(playlistId);
    final alreadyPresent = before?.videoIds.contains(videoId) ?? false;
    await _refreshAfter(
      _store.addVideoToPlaylist(playlistId, videoId, video: video),
    );
    if (syncRemote && !alreadyPresent) {
      unawaited(
        _syncMembershipChange(
          playlist: _find(playlistId) ?? before,
          videoId: videoId,
          added: true,
        ),
      );
    }
  }

  Future<void> renamePlaylist(
    String playlistId,
    String newTitle, {
    bool syncRemote = true,
  }) async {
    final target = _find(playlistId);
    await _refreshAfter(_store.renamePlaylist(playlistId, newTitle));
    final remoteId = target?.remoteId;
    if (syncRemote &&
        _isAuthenticated &&
        remoteId != null &&
        remoteId.isNotEmpty &&
        remoteId != 'WL' &&
        remoteId != 'LL') {
      unawaited(
        _client!.renameRemotePlaylist(remoteId, newTitle).catchError((_) {}),
      );
    }
  }

  Future<void> deletePlaylist(
    String playlistId, {
    bool syncRemote = true,
  }) async {
    final target = _find(playlistId);
    await _refreshAfter(_store.deletePlaylist(playlistId));
    final remoteId = target?.remoteId;
    if (syncRemote &&
        _isAuthenticated &&
        remoteId != null &&
        remoteId.isNotEmpty &&
        remoteId != 'WL' &&
        remoteId != 'LL') {
      unawaited(_client!.deleteRemotePlaylist(remoteId).catchError((_) {}));
    }
  }

  Future<void> removeVideoFromPlaylist(
    String playlistId,
    String videoId, {
    bool syncRemote = true,
  }) async {
    final before = _find(playlistId);
    final wasPresent = before?.videoIds.contains(videoId) ?? false;
    await _refreshAfter(_store.removeVideoFromPlaylist(playlistId, videoId));
    if (syncRemote && wasPresent) {
      unawaited(
        _syncMembershipChange(
          playlist: before,
          videoId: videoId,
          added: false,
        ),
      );
    }
  }

  Future<void> reorderVideos(
    String playlistId,
    int oldIndex,
    int newIndex, {
    bool syncRemote = true,
  }) async {
    final before = _find(playlistId);
    await _refreshAfter(_store.reorderVideos(playlistId, oldIndex, newIndex));
    final remoteId = before?.effectiveRemoteId;
    if (syncRemote &&
        _isAuthenticated &&
        before != null &&
        remoteId != null &&
        remoteId.isNotEmpty &&
        remoteId != 'LL') {
      final after = _find(playlistId);
      if (after != null &&
          newIndex >= 0 &&
          newIndex < after.videoIds.length) {
        final movedVideoId = after.videoIds[newIndex];
        final setVideoId = before.setVideoIds[movedVideoId];
        final predecessorSetId = newIndex > 0
            ? before.setVideoIds[after.videoIds[newIndex - 1]]
            : null;
        if (setVideoId != null && setVideoId.isNotEmpty) {
          unawaited(
            _client!
                .reorderRemotePlaylistVideo(
                  remoteId,
                  setVideoId: setVideoId,
                  movedAfterSetVideoId: predecessorSetId,
                )
                .catchError((_) {}),
          );
        }
      }
    }
  }
}

final userPlaylistsProvider =
    StateNotifierProvider<UserPlaylistsNotifier, List<UserPlaylist>>((ref) {
      return UserPlaylistsNotifier(
        ref.watch(localPlaylistsStoreProvider),
        ref.watch(innertubeClientProvider),
      );
    });
