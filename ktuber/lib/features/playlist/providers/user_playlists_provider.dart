import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/models/user_playlist.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/local_playlists_store.dart';

class UserPlaylistsNotifier extends StateNotifier<List<UserPlaylist>> {
  final LocalPlaylistsStore _store;

  UserPlaylistsNotifier(this._store) : super(const []) {
    loadPlaylists();
  }

  Future<void> loadPlaylists() async {
    final latest = await _store.getAllPlaylists();
    if (mounted) state = latest;
  }

  Future<UserPlaylist> createPlaylist(
    String title, {
    String? withVideoId,
    VideoItem? video,
  }) async {
    final playlist = await _store.createPlaylist(title);
    // Finish the requested save even if its sheet has since been dismissed.
    final id = withVideoId ?? video?.id;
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

  Future<void> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) => _refreshAfter(
    _store.toggleVideoInPlaylist(playlistId, videoId, video: video),
  );

  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) => _refreshAfter(
    _store.addVideoToPlaylist(playlistId, videoId, video: video),
  );

  Future<void> renamePlaylist(String playlistId, String newTitle) =>
      _refreshAfter(_store.renamePlaylist(playlistId, newTitle));

  Future<void> deletePlaylist(String playlistId) =>
      _refreshAfter(_store.deletePlaylist(playlistId));

  Future<void> removeVideoFromPlaylist(String playlistId, String videoId) =>
      _refreshAfter(_store.removeVideoFromPlaylist(playlistId, videoId));

  Future<void> reorderVideos(String playlistId, int oldIndex, int newIndex) =>
      _refreshAfter(_store.reorderVideos(playlistId, oldIndex, newIndex));
}

final userPlaylistsProvider =
    StateNotifierProvider<UserPlaylistsNotifier, List<UserPlaylist>>((ref) {
      return UserPlaylistsNotifier(ref.watch(localPlaylistsStoreProvider));
    });
