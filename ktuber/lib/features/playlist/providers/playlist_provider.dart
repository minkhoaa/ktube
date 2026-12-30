import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/playlist_detail.dart';
import '../../../core/player/playback_queue.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/incognito_mode_provider.dart';
import '../../player/providers/player_provider.dart';

extension LinkedPlaylistSelection on PlaylistDetail {
  int? linkedIndex(int? requested, String? videoId) {
    if (requested != null &&
        requested >= 0 &&
        requested < videos.length &&
        (videoId == null || videos[requested].id == videoId)) {
      return requested;
    }
    if (videoId == null) return null;
    final match = videos.indexWhere((video) => video.id == videoId);
    return match < 0 ? null : match;
  }
}

class PlaylistState {
  final PlaylistDetail? playlist;
  final bool isLoading, isLoadingMore;
  final String? errorMessage;

  const PlaylistState({
    this.playlist,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.errorMessage,
  });
}

class PlaylistNotifier extends StateNotifier<PlaylistState> {
  final InnertubeClient _client;
  final _consumed = <String>{};
  Object _generation = Object();
  (int, int)? _context;

  PlaylistNotifier({required InnertubeClient client})
    : _client = client,
      super(const PlaylistState());

  (int, int)? get _identity {
    try {
      return (_client.identityEpoch, _client.regionRevision);
    } catch (_) {
      return null;
    }
  }

  bool _isCurrentGeneration(Object generation) =>
      mounted && generation == _generation && _context == _identity;

  LinkedPlaylistCursor? cursorFor(PlaylistDetail list, String country) {
    final token = list.continuationToken;
    if (token == null || token.isEmpty) return null;
    return LinkedPlaylistCursor(
      playlistId: list.id,
      continuationToken: token,
      country: country,
      session: _generation,
      loadedCount: list.videos.length,
    );
  }

  bool ownsCursor(LinkedPlaylistCursor cursor) =>
      _isCurrentGeneration(cursor.session) &&
      state.playlist?.id == cursor.playlistId &&
      (state.playlist?.continuationToken == cursor.continuationToken ||
          _consumed.contains(cursor.continuationToken));

  Future<void>? _pending;

  Future<PlaylistDetail?> resolveLink({
    int? index,
    String? videoId,
    required bool Function() stillCurrent,
    bool retryFailedPage = false,
  }) async {
    final generation = _generation;
    const pageLimit = 50;
    var pages = 0;
    while (_isCurrentGeneration(generation) && stillCurrent()) {
      if (state.isLoading || state.isLoadingMore) {
        await _pending;
        retryFailedPage = false;
        continue;
      }
      final list = state.playlist;
      if (list == null) return null;
      final match = list.linkedIndex(index, videoId);
      final reachedIndex = index == null || index < list.videos.length;
      final needsNext = videoId != null && match == list.videos.length - 1;
      if ((reachedIndex && match != null && !needsNext) ||
          list.continuationToken?.isNotEmpty != true ||
          (state.errorMessage != null && !retryFailedPage) ||
          pages++ >= pageLimit) {
        return list;
      }
      retryFailedPage = false;
      await loadMore();
    }
    return null;
  }

  Future<void> loadPlaylist(String playlistId) =>
      _pending = _loadPlaylist(playlistId);

  Future<void> _loadPlaylist(String playlistId) async {
    final generation = _generation = Object();
    _context = _identity;
    _consumed.clear();
    state = const PlaylistState(isLoading: true);
    try {
      final detail = await _client.fetchPlaylist(playlistId);
      if (_isCurrentGeneration(generation)) {
        state = PlaylistState(playlist: detail);
      }
    } catch (e) {
      if (_isCurrentGeneration(generation)) {
        state = PlaylistState(errorMessage: e.toString());
      }
    }
  }

  Future<void> loadMore() {
    if (state.isLoading || state.isLoadingMore) return Future.value();
    return _pending = _loadMore();
  }

  Future<void> _loadMore() async {
    final generation = _generation;
    if (!_isCurrentGeneration(generation)) return;
    final list = state.playlist;
    final token = list?.continuationToken;
    if (list == null ||
        token == null ||
        token.isEmpty ||
        _consumed.contains(token)) {
      return;
    }
    state = PlaylistState(playlist: list, isLoadingMore: true);
    try {
      final page = await _client.fetchPlaylistPage(
        list.id,
        continuation: token,
      );
      if (!_isCurrentGeneration(generation)) return;
      _consumed.add(token);
      final next = page.continuationToken;
      state = PlaylistState(
        playlist: PlaylistDetail(
          id: list.id,
          title: list.title,
          author: list.author,
          videoCountText: list.videoCountText,
          thumbnailUrl: list.thumbnailUrl ?? page.thumbnailUrl,
          videos: [...list.videos, ...page.videos],
          setVideoIds: {...list.setVideoIds, ...page.setVideoIds},
          continuationToken: _consumed.contains(next) ? null : next,
        ),
      );
    } catch (e) {
      if (_isCurrentGeneration(generation)) {
        state = PlaylistState(playlist: list, errorMessage: e.toString());
      }
    }
  }
}

final playlistProvider =
    StateNotifierProvider.family<PlaylistNotifier, PlaylistState, String>((
      ref,
      playlistId,
    ) {
      ref.watch(
        authProvider.select(
          (a) => (a.isLoggedIn, a.sessionRevision, a.activePageId),
        ),
      );
      ref.watch(incognitoModeProvider);
      final client = ref.watch(innertubeClientProvider);
      final notifier = PlaylistNotifier(client: client);
      ref.listen(
        requestCountryProvider,
        (_, _) => notifier.loadPlaylist(playlistId),
      );
      notifier.loadPlaylist(playlistId);
      return notifier;
    });
