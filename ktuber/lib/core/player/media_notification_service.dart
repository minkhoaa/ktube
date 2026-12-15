import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'player_state.dart';

/// Tracks active media metadata and bridges optional notification/MediaSession
/// updates to the native Android Media3 `MediaSessionService`.
///
/// Primary MediaSession metadata is already passed atomically in `:media-engine`
/// `playVideo` calls; this service keeps Flutter state synchronized and forwards
/// updates cleanly when invoked directly, gracefully ignoring missing plugins.
class MediaNotificationService {
  static const MethodChannel _defaultChannel = MethodChannel(
    'com.ktuber/system_player',
  );

  final MethodChannel _channel;

  String? _title;
  String? _author;
  String? _thumbnailUrl;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _isPlaying = false;
  bool _isActive = false;

  MediaNotificationService({MethodChannel? channel})
    : _channel = channel ?? _defaultChannel;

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
    _notifyNative('updateMediaMetadata', {
      'title': title,
      'author': author,
      'thumbnailUrl': thumbnailUrl,
      'durationMs': _duration.inMilliseconds,
    });
  }

  void updatePlaybackState({
    required bool isPlaying,
    Duration? position,
  }) {
    _isPlaying = isPlaying;
    if (position != null) _position = position;
    _notifyNative('updateMediaPlaybackState', {
      'isPlaying': isPlaying,
      'positionMs': _position.inMilliseconds,
    });
  }

  void syncFromPlayerState(KtuberPlayerState state) {
    final video = state.currentVideo;
    if (state.status == PlaybackStatus.idle || video == null) {
      if (_isActive) stop();
      return;
    }
    if (_title != video.title ||
        _author != video.author ||
        _thumbnailUrl != video.thumbnailUrl ||
        _duration != state.duration) {
      updateMetadata(
        title: video.title,
        author: video.author,
        thumbnailUrl: video.thumbnailUrl,
        duration: state.duration,
      );
    }
    updatePlaybackState(
      isPlaying: state.isPlaying,
      position: state.position,
    );
  }

  void stop() {
    _isActive = false;
    _isPlaying = false;
    _title = null;
    _author = null;
    _thumbnailUrl = null;
    _duration = Duration.zero;
    _position = Duration.zero;
    _notifyNative('stopMediaNotification', const <String, dynamic>{});
  }

  void _notifyNative(String method, Map<String, dynamic> args) {
    try {
      _channel.invokeMethod<void>(method, args).catchError((_) {});
    } catch (_) {
      // Ignore in headless tests or when native MediaSessionService manages
      // notifications directly from `:media-engine`.
    }
  }
}

final mediaNotificationServiceProvider = Provider<MediaNotificationService>((
  ref,
) {
  return MediaNotificationService();
});
