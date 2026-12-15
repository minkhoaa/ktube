import 'video_item.dart';

class HistoryItem {
  final VideoItem video;
  final DateTime watchedAt;
  final int positionMs;
  final int durationMs;
  final bool isCompleted;

  const HistoryItem({
    required this.video,
    required this.watchedAt,
    this.positionMs = 0,
    this.durationMs = 0,
    this.isCompleted = false,
  });

  double get watchProgress => isCompleted
      ? 1.0
      : durationMs <= 0
      ? 0.0
      : (positionMs / durationMs).clamp(0.0, 1.0);

  Map<String, dynamic> toMap() => {
    'video': video.toMap(),
    'watchedAt': watchedAt.toIso8601String(),
    'positionMs': positionMs,
    'durationMs': durationMs,
    'isCompleted': isCompleted,
  };

  factory HistoryItem.fromMap(Map<String, dynamic> map) => HistoryItem(
    video: VideoItem.fromMap(map['video'] as Map<String, dynamic>),
    watchedAt: DateTime.parse(map['watchedAt'] as String),
    positionMs: map['positionMs'] as int? ?? 0,
    durationMs: map['durationMs'] as int? ?? 0,
    isCompleted: map['isCompleted'] as bool? ?? false,
  );
}
