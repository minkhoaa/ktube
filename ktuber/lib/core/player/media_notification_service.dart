import 'package:flutter_riverpod/flutter_riverpod.dart';

class MediaNotificationService {
  String? _title;
  String? _author;
  String? _thumbnailUrl;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _isPlaying = false;
  bool _isActive = false;

  bool get isActive => _isActive;
  bool get isPlaying => _isPlaying;
  String? get currentTitle => _title;
  String? get currentAuthor => _author;
  String? get currentThumbnailUrl => _thumbnailUrl;
  Duration get currentDuration => _duration;
  Duration get currentPosition => _position;

  void updateMetadata({
    required String title,
    required String author,
    String? thumbnailUrl,
    Duration? duration,
  }) {
    _title = title;
    _author = author;
    _thumbnailUrl = thumbnailUrl;
    if (duration != null) _duration = duration;
    _isActive = true;
  }

  void updatePlaybackState({
    required bool isPlaying,
    Duration? position,
  }) {
    _isPlaying = isPlaying;
    if (position != null) _position = position;
  }

  void stop() {
    _isActive = false;
    _isPlaying = false;
    _title = null;
    _author = null;
  }
}

final mediaNotificationServiceProvider = Provider<MediaNotificationService>((ref) {
  return MediaNotificationService();
});
