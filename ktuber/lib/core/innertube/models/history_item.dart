import 'video_item.dart';

class HistoryItem {
  final VideoItem video;
  final DateTime watchedAt;

  const HistoryItem({
    required this.video,
    required this.watchedAt,
  });
}
