import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/models/user_playlist.dart';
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
  }) async {
    final playlist = await _store.createPlaylist(title);
    // Finish the requested save even if its sheet has since been dismissed.
    if (withVideoId != null) {
      await _store.addVideoToPlaylist(playlist.id, withVideoId);
    }
    await loadPlaylists();
    return playlist;
  }

  Future<void> toggleVideoInPlaylist(String playlistId, String videoId) async {
    if (await _store.isVideoInPlaylist(playlistId, videoId)) {
      await _store.removeVideoFromPlaylist(playlistId, videoId);
    } else {
      await _store.addVideoToPlaylist(playlistId, videoId);
    }
    await loadPlaylists();
  }
}

final userPlaylistsProvider =
    StateNotifierProvider<UserPlaylistsNotifier, List<UserPlaylist>>((ref) {
      return UserPlaylistsNotifier(ref.watch(localPlaylistsStoreProvider));
    });
