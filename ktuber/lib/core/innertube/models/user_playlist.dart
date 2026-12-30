import 'video_item.dart';

class PlaylistVideoEntry extends VideoItem {
  final DateTime addedAt;

  PlaylistVideoEntry.fromVideo(VideoItem video, {DateTime? addedAt})
    : addedAt = addedAt ?? DateTime.now(),
      super(
        isShort: video.isShort,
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
  final String? remoteId;
  final bool isRemote;
  final int? remoteVideoCount;
  final String? thumbnailUrl;
  final String? continuationToken;
  final String? continuationCountry;
  final Map<String, String> setVideoIds;
  final Set<String> remoteVideoIds;

  int get videoCount =>
      remoteVideoCount != null && remoteVideoCount! > videoIds.length
      ? remoteVideoCount!
      : videoIds.length;

  String? get effectiveRemoteId =>
      remoteId ??
      (id == 'watch_later'
          ? 'WL'
          : id == 'liked_videos'
          ? 'LL'
          : null);

  UserPlaylist({
    required this.id,
    required this.title,
    required this.isDefault,
    required List<String> videoIds,
    Map<String, PlaylistVideoEntry> entries = const {},
    DateTime? updatedAt,
    this.remoteId,
    this.isRemote = false,
    this.remoteVideoCount,
    this.thumbnailUrl,
    this.continuationToken,
    this.continuationCountry,
    Map<String, String> setVideoIds = const {},
    Set<String> remoteVideoIds = const {},
  }) : videoIds = List.unmodifiable(videoIds),
       entries = Map.unmodifiable(entries),
       updatedAt = updatedAt ?? DateTime.now(),
       setVideoIds = Map.unmodifiable(setVideoIds),
       remoteVideoIds = Set.unmodifiable(remoteVideoIds);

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
      remoteId: map['remoteId'] as String?,
      isRemote: map['isRemote'] == true,
      remoteVideoCount: map['remoteVideoCount'] as int?,
      thumbnailUrl: map['thumbnailUrl'] as String?,
      continuationToken: map['continuationToken'] as String?,
      continuationCountry: map['continuationCountry'] as String?,
      setVideoIds: {
        for (final entry in (map['setVideoIds'] as Map? ?? const {}).entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      },
      remoteVideoIds: {
        for (final vid in map['remoteVideoIds'] as List? ?? const [])
          if (vid is String) vid,
      },
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'title': title,
    'isDefault': isDefault,
    'videoIds': videoIds,
    'entries': [for (final entry in entries.values) entry.toMap()],
    'updatedAt': updatedAt.toIso8601String(),
    if (remoteId != null && remoteId!.isNotEmpty) 'remoteId': remoteId,
    if (isRemote) 'isRemote': true,
    if (remoteVideoCount != null) 'remoteVideoCount': remoteVideoCount,
    if (thumbnailUrl != null && thumbnailUrl!.isNotEmpty)
      'thumbnailUrl': thumbnailUrl,
    if (continuationToken != null && continuationToken!.isNotEmpty)
      'continuationToken': continuationToken,
    if (continuationToken != null && continuationCountry != null)
      'continuationCountry': continuationCountry,
    if (setVideoIds.isNotEmpty) 'setVideoIds': setVideoIds,
    if (remoteVideoIds.isNotEmpty) 'remoteVideoIds': remoteVideoIds.toList(),
  };

  UserPlaylist copyWith({
    String? title,
    List<String>? videoIds,
    Map<String, PlaylistVideoEntry>? entries,
    DateTime? updatedAt,
    String? remoteId,
    bool clearRemoteId = false,
    bool? isRemote,
    int? remoteVideoCount,
    bool clearRemoteVideoCount = false,
    String? thumbnailUrl,
    bool clearThumbnailUrl = false,
    String? continuationToken,
    String? continuationCountry,
    bool clearContinuationToken = false,
    Map<String, String>? setVideoIds,
    Set<String>? remoteVideoIds,
  }) => UserPlaylist(
    id: id,
    title: title ?? this.title,
    isDefault: isDefault,
    videoIds: videoIds ?? this.videoIds,
    entries: entries ?? this.entries,
    updatedAt: updatedAt ?? this.updatedAt,
    remoteId: clearRemoteId ? null : (remoteId ?? this.remoteId),
    isRemote: isRemote ?? this.isRemote,
    remoteVideoCount: clearRemoteVideoCount
        ? null
        : (remoteVideoCount ?? this.remoteVideoCount),
    thumbnailUrl: clearThumbnailUrl
        ? null
        : (thumbnailUrl ?? this.thumbnailUrl),
    continuationToken: clearContinuationToken
        ? null
        : (continuationToken ?? this.continuationToken),
    continuationCountry: clearContinuationToken
        ? null
        : (continuationToken == null
              ? this.continuationCountry
              : continuationCountry),
    setVideoIds: setVideoIds ?? this.setVideoIds,
    remoteVideoIds: remoteVideoIds ?? this.remoteVideoIds,
  );
}
