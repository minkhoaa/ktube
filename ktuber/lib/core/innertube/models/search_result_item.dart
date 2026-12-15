import 'video_item.dart';

enum SearchResultType { video, channel, playlist, short }

class SearchResultItem {
  final SearchResultType type;
  final String id;
  final String title;
  final String thumbnailUrl;
  final String subtitle;
  final String? videoCount;
  final VideoItem? video;

  const SearchResultItem({
    required this.type,
    required this.id,
    required this.title,
    this.thumbnailUrl = '',
    this.subtitle = '',
    this.videoCount,
    this.video,
  });

  factory SearchResultItem.fromVideo(VideoItem video) => SearchResultItem(
    type: video.isShort ? SearchResultType.short : SearchResultType.video,
    id: video.id,
    title: video.title,
    thumbnailUrl: video.thumbnailUrl,
    subtitle: video.author,
    video: video,
  );

  Object get key => (type, id);
}
