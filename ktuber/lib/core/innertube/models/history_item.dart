import 'video_item.dart';

class HistoryItem {
  final VideoItem video;
  final DateTime watchedAt;
  final int positionMs;
  final int durationMs;
  final bool isCompleted;
  final String? feedbackToken;
  final bool isRemote;

  const HistoryItem({
    required this.video,
    required this.watchedAt,
    this.positionMs = 0,
    this.durationMs = 0,
    this.isCompleted = false,
    this.feedbackToken,
    this.isRemote = false,
  });

  double get watchProgress => isCompleted
      ? 1.0
      : durationMs <= 0
      ? 0.0
      : (positionMs / durationMs).clamp(0.0, 1.0);

  HistoryItem copyWith({
    VideoItem? video,
    DateTime? watchedAt,
    int? positionMs,
    int? durationMs,
    bool? isCompleted,
    String? feedbackToken,
    bool clearFeedbackToken = false,
    bool? isRemote,
  }) => HistoryItem(
    video: video ?? this.video,
    watchedAt: watchedAt ?? this.watchedAt,
    positionMs: positionMs ?? this.positionMs,
    durationMs: durationMs ?? this.durationMs,
    isCompleted: isCompleted ?? this.isCompleted,
    feedbackToken: clearFeedbackToken
        ? null
        : (feedbackToken ?? this.feedbackToken),
    isRemote: isRemote ?? this.isRemote,
  );

  Map<String, dynamic> toMap() => {
    'video': video.toMap(),
    'watchedAt': watchedAt.toIso8601String(),
    'positionMs': positionMs,
    'durationMs': durationMs,
    'isCompleted': isCompleted,
    if (feedbackToken != null && feedbackToken!.isNotEmpty)
      'feedbackToken': feedbackToken,
    if (isRemote) 'isRemote': true,
  };

  factory HistoryItem.fromMap(Map<String, dynamic> map) => HistoryItem(
    video: VideoItem.fromMap(map['video'] as Map<String, dynamic>),
    watchedAt: DateTime.parse(map['watchedAt'] as String),
    positionMs: map['positionMs'] as int? ?? 0,
    durationMs: map['durationMs'] as int? ?? 0,
    isCompleted: map['isCompleted'] as bool? ?? false,
    feedbackToken: map['feedbackToken'] as String?,
    isRemote: map['isRemote'] == true,
  );
}
