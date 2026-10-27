class UserPlaylist {
  final String id;
  final String title;
  final bool isDefault;
  final int videoCount;
  final List<String> videoIds;
  final DateTime updatedAt;

  UserPlaylist({
    required this.id,
    required this.title,
    required this.isDefault,
    required List<String> videoIds,
    DateTime? updatedAt,
  }) : videoIds = List.unmodifiable(videoIds),
       videoCount = videoIds.length,
       updatedAt = updatedAt ?? DateTime.now();

  UserPlaylist copyWith({List<String>? videoIds, DateTime? updatedAt}) =>
      UserPlaylist(
        id: id,
        title: title,
        isDefault: isDefault,
        videoIds: videoIds ?? this.videoIds,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}
