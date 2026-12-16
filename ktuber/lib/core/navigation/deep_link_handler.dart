import 'dart:async';

import '../innertube/models/video_item.dart';

enum YouTubeLinkType { video, shorts, channel, playlist }

class YouTubeLink {
  final YouTubeLinkType type;
  final String id;
  final Duration start;
  final String? playlistId;
  final VideoItem? shortVideo;

  const YouTubeLink(
    this.type,
    this.id, {
    this.start = Duration.zero,
    this.playlistId,
    this.shortVideo,
  });
}

class DeepLinkHandler {
  final _links = StreamController<YouTubeLink>.broadcast();
  Stream<YouTubeLink> get links => _links.stream;

  void receive(Object? raw) {
    if (raw is! String || _links.isClosed) return;
    final link = parseYouTubeUrl(raw);
    if (link != null) open(link);
  }

  void open(YouTubeLink link) {
    if (!_links.isClosed) _links.add(link);
  }

  void dispose() => _links.close();
}

final _url = RegExp(
  r'''(?:^|[\s(<\["'])(?:https?://)?((?:(?:www\.|m\.)?youtube\.com|youtu\.be)/[^\s<>"']+)''',
  caseSensitive: false,
);
final _id = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');
final _handle = RegExp(r'^@[\p{L}\p{N}\p{M}_.-]{1,100}$', unicode: true);

YouTubeLink? parseYouTubeUrl(String raw) {
  for (final match in _url.allMatches(raw)) {
    final text = match[1]!.replaceFirst(RegExp(r'[.,!;:)\]]+$'), '');
    try {
      final uri = Uri.parse('https://$text');
      final path = uri.pathSegments;
      if (path.isEmpty) continue;
      final query = uri.queryParameters;
      final list = query['list'];
      final playlist = list != null && _id.hasMatch(list) ? list : null;
      final first = path.first;
      final second = path.elementAtOrNull(1);
      String? video;
      if (uri.host == 'youtu.be') {
        video = first;
      } else if (first == 'watch') {
        video = query['v'];
      } else if (first == 'live' || first == 'embed' || first == 'shorts') {
        video = second;
      } else if (first == 'playlist' && playlist != null) {
        return YouTubeLink(YouTubeLinkType.playlist, playlist);
      } else if (first == 'channel' &&
          second != null &&
          second.length > 2 &&
          second.startsWith('UC') &&
          _id.hasMatch(second)) {
        return YouTubeLink(YouTubeLinkType.channel, second);
      } else if (_handle.hasMatch(first)) {
        return YouTubeLink(YouTubeLinkType.channel, first);
      }
      if (video != null && video.length == 11 && _id.hasMatch(video)) {
        return YouTubeLink(
          first == 'shorts' ? YouTubeLinkType.shorts : YouTubeLinkType.video,
          video,
          start: _timestamp(query['t']),
          playlistId: playlist,
        );
      }
    } on FormatException {
      // Shared text can contain malformed percent-encoded URLs.
    }
  }
  return null;
}

Duration _timestamp(String? value) {
  if (value == null) return Duration.zero;
  final seconds = RegExp(r'^\d{1,9}$').hasMatch(value)
      ? int.parse(value)
      : null;
  if (seconds != null) return Duration(seconds: seconds);
  final parts = RegExp(
    r'^(?:(\d{1,5})h)?(?:(\d{1,5})m)?(?:(\d{1,5})s)?$',
  ).firstMatch(value);
  if (parts == null) return Duration.zero;
  return Duration(
    hours: int.parse(parts[1] ?? '0'),
    minutes: int.parse(parts[2] ?? '0'),
    seconds: int.parse(parts[3] ?? '0'),
  );
}
