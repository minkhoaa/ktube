import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/models/user_playlist.dart';
import '../../../core/storage/local_playlists_store.dart';

class UserPlaylistsNotifier extends StateNotifier<List<UserPlaylist>> {
  final LocalPlaylistsStore _store;

  UserPlaylistsNotifier(this._store) : super(const []) {
    loadPlaylists();
  }

  Future<void> loadPlaylists() async {
    state = await _store.getAllPlaylists();
  }

  Future<UserPlaylist> createPlaylist(String title) async {
    final playlist = await _store.createPlaylist(title);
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
