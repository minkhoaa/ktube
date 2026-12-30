import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/innertube/models/watch_next_response.dart';
import '../../auth/providers/auth_provider.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import 'player_provider.dart';

final videoRatingProvider =
    StateNotifierProvider<VideoRatingNotifier, Set<String>>((ref) {
      ref.watch(
        authProvider.select((auth) => (auth.isLoggedIn, auth.sessionRevision)),
      );
      return VideoRatingNotifier(ref);
    });

class VideoRatingNotifier extends StateNotifier<Set<String>> {
  final Ref _ref;
  final _pending = <String>{};
  final _locallyOverridden = <String>{};

  VideoRatingNotifier(this._ref) : super(const {});

  void syncFromWatchNext(
    String videoId,
    RemoteLikeStatus? status, {
    VideoItem? video,
  }) {
    if (!mounted ||
        status == null ||
        videoId.isEmpty ||
        _pending.contains(videoId) ||
        _locallyOverridden.contains(videoId)) {
      return;
    }
    if (!_ref.read(authProvider).isLoggedIn) return;
    final playlists = _ref.read(userPlaylistsProvider.notifier);
    final currentlyLiked = _ref
        .read(userPlaylistsProvider)
        .any((p) => p.id == 'liked_videos' && p.videoIds.contains(videoId));

    switch (status) {
      case RemoteLikeStatus.like:
        if (state.contains(videoId)) {
          state = Set<String>.of(state)..remove(videoId);
        }
        if (!currentlyLiked) {
          unawaited(
            playlists
                .recordRemoteLike(videoId, video: video)
                .catchError((_) {}),
          );
        }
      case RemoteLikeStatus.dislike:
        if (!state.contains(videoId)) {
          state = {...state, videoId};
        }
        if (currentlyLiked) {
          unawaited(
            playlists
                .removeVideoFromPlaylist(
                  'liked_videos',
                  videoId,
                  syncRemote: false,
                )
                .catchError((_) {}),
          );
        }
      case RemoteLikeStatus.indifferent:
        if (state.contains(videoId)) {
          state = Set<String>.of(state)..remove(videoId);
        }
    }
  }

  void clearRemoteState() {
    _locallyOverridden.clear();
    if (mounted && state.isNotEmpty) {
      state = const {};
    }
  }

  Future<String?> rate(VideoItem video, {required bool dislike}) async {
    final id = video.id;
    if (!_pending.add(id)) return null;
    _locallyOverridden.add(id);
    try {
      final playlists = _ref.read(userPlaylistsProvider.notifier);
      final removingDislike = dislike && state.contains(id);
      final client = _ref.read(innertubeClientProvider);
      final signedIn = _ref.read(authProvider).isLoggedIn;
      if (dislike) {
        await playlists.removeVideoFromPlaylist(
          'liked_videos',
          id,
          syncRemote: false,
        );
      } else {
        await playlists.toggleVideoInPlaylist(
          'liked_videos',
          id,
          video: video,
          syncRemote: false,
        );
      }
      if (!mounted) return null;
      final liked = _ref
          .read(userPlaylistsProvider)
          .any((p) => p.id == 'liked_videos' && p.videoIds.contains(id));
      final down = dislike && !removingDislike;
      state = down ? {...state, id} : (Set.of(state)..remove(id));
      if (signedIn && _ref.read(authProvider).isLoggedIn) {
        try {
          await client.rateVideo(
            id,
            liked
                ? VideoRating.like
                : down
                ? VideoRating.dislike
                : VideoRating.removelike,
          );
        } catch (_) {
          return 'Đã lưu trên thiết bị nhưng chưa đồng bộ với YouTube.';
        }
      }
      return null;
    } catch (_) {
      return 'Không thể lưu đánh giá.';
    } finally {
      _pending.remove(id);
    }
  }
}
