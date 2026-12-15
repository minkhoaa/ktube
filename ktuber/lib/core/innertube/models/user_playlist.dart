import 'video_item.dart';

class PlaylistVideoEntry extends VideoItem {
  final DateTime addedAt;

  PlaylistVideoEntry.fromVideo(VideoItem video, {DateTime? addedAt})
    : addedAt = addedAt ?? DateTime.now(),
      super(
        id: video.id,
        title: video.title,
        author: video.author,
        duration: video.duration,
        thumbnailUrl: video.thumbnailUrl,
        viewCount: video.viewCount,
        publishedTime: video.publishedTime,
        channelId: video.channelId,
        channelAvatarUrl: video.channelAvatarUrl,
      );

  factory PlaylistVideoEntry.fromMap(Map<String, dynamic> map) =>
      PlaylistVideoEntry.fromVideo(
        VideoItem.fromMap(map),
        addedAt: DateTime.parse(map['addedAt'] as String),
      );

  @override
  Map<String, dynamic> toMap() => {
    ...super.toMap(),
    'addedAt': addedAt.toIso8601String(),
  };
}

class UserPlaylist {
  final String id;
  final String title;
  final bool isDefault;
  final List<String> videoIds;
  final Map<String, PlaylistVideoEntry> entries;
  final DateTime updatedAt;
  int get videoCount => videoIds.length;

  UserPlaylist({
    required this.id,
    required this.title,
    required this.isDefault,
    required List<String> videoIds,
    Map<String, PlaylistVideoEntry> entries = const {},
    DateTime? updatedAt,
  }) : videoIds = List.unmodifiable(videoIds),
       entries = Map.unmodifiable(entries),
       updatedAt = updatedAt ?? DateTime.now();

  factory UserPlaylist.fromMap(Map<String, dynamic> map) {
    final id = map['id'] as String;
    return UserPlaylist(
      id: id,
      title: map['title'] as String,
      isDefault:
          id == 'watch_later' ||
          id == 'liked_videos' ||
          (map['isDefault'] as bool? ?? false),
      videoIds: List<String>.from(map['videoIds'] as List),
      entries: {
        for (final row in map['entries'] as List? ?? [])
          row['id'] as String: PlaylistVideoEntry.fromMap(row),
      },
      updatedAt: DateTime.tryParse(map['updatedAt'] as String? ?? ''),
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'title': title,
    'isDefault': isDefault,
    'videoIds': videoIds,
    'entries': [for (final entry in entries.values) entry.toMap()],
    'updatedAt': updatedAt.toIso8601String(),
  };

  UserPlaylist copyWith({
    String? title,
    List<String>? videoIds,
    Map<String, PlaylistVideoEntry>? entries,
    DateTime? updatedAt,
  }) => UserPlaylist(
    id: id,
    title: title ?? this.title,
    isDefault: isDefault,
    videoIds: videoIds ?? this.videoIds,
    entries: entries ?? this.entries,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}
