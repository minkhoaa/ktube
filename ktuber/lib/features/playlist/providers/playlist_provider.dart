import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/playlist_detail.dart';
import '../../player/providers/player_provider.dart';

class PlaylistState {
  final PlaylistDetail? playlist;
  final bool isLoading;
  final String? errorMessage;

  const PlaylistState({
    this.playlist,
    this.isLoading = false,
    this.errorMessage,
  });

  PlaylistState copyWith({
    PlaylistDetail? playlist,
    bool? isLoading,
    String? errorMessage,
  }) {
    return PlaylistState(
      playlist: playlist ?? this.playlist,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class PlaylistNotifier extends StateNotifier<PlaylistState> {
  final InnertubeClient _client;

  PlaylistNotifier({required InnertubeClient client})
      : _client = client,
        super(const PlaylistState());

  Future<void> loadPlaylist(String playlistId) async {
    state = state.copyWith(isLoading: true);
    try {
      final detail = await _client.fetchPlaylist(playlistId);
      state = state.copyWith(playlist: detail, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }
}

final playlistProvider = StateNotifierProvider.family<PlaylistNotifier, PlaylistState, String>((ref, playlistId) {
  final client = ref.watch(innertubeClientProvider);
  final notifier = PlaylistNotifier(client: client);
  notifier.loadPlaylist(playlistId);
  return notifier;
});
