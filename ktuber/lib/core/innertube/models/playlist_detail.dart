import 'video_item.dart';

class PlaylistDetail {
  final String id;
  final String title;
  final String author;
  final String? videoCountText;
  final String? thumbnailUrl;
  final List<VideoItem> videos;
  final String? continuationToken;
  final Map<String, String> setVideoIds;

  const PlaylistDetail({
    required this.id,
    required this.title,
    required this.author,
    this.videoCountText,
    this.thumbnailUrl,
    this.videos = const [],
    this.continuationToken,
    this.setVideoIds = const {},
  });

  int? get parsedVideoCount {
    final text = videoCountText;
    if (text == null || text.trim().isEmpty) return null;
    final digits = RegExp(r'[\d.,]+').firstMatch(text)?.group(0);
    if (digits == null) return null;
    return int.tryParse(digits.replaceAll(RegExp(r'[^0-9]'), ''));
  }
}
