import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../auth/providers/auth_provider.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import 'player_provider.dart';

final videoRatingProvider =
    StateNotifierProvider<VideoRatingNotifier, Set<String>>(
      VideoRatingNotifier.new,
    );

class VideoRatingNotifier extends StateNotifier<Set<String>> {
  final Ref _ref;
  final _pending = <String>{};
  VideoRatingNotifier(this._ref) : super(const {});

  Future<String?> rate(VideoItem video, {required bool dislike}) async {
    final id = video.id;
    if (!_pending.add(id)) return null;
    try {
      final playlists = _ref.read(userPlaylistsProvider.notifier);
      final removingDislike = dislike && state.contains(id);
      final client = _ref.read(innertubeClientProvider);
      final signedIn = _ref.read(authProvider).isLoggedIn;
      if (dislike) {
        await playlists.removeVideoFromPlaylist('liked_videos', id);
      } else {
        await playlists.toggleVideoInPlaylist('liked_videos', id, video: video);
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
