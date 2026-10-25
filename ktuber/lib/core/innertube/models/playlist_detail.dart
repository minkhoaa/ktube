import 'video_item.dart';

class PlaylistDetail {
  final String id;
  final String title;
  final String author;
  final String? videoCountText;
  final String? thumbnailUrl;
  final List<VideoItem> videos;

  const PlaylistDetail({
    required this.id,
    required this.title,
    required this.author,
    this.videoCountText,
    this.thumbnailUrl,
    this.videos = const [],
  });
}
