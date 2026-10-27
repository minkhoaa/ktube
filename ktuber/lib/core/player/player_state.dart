import '../innertube/models/video_item.dart';
import '../innertube/models/audio_track.dart';
import '../innertube/models/watch_next_response.dart';
import '../innertube/models/caption_track.dart';

enum PlaybackStatus { idle, loading, playing, paused, completed, error }

class KtuberPlayerState {
  final PlaybackStatus status;
  final VideoItem? currentVideo;
  final Duration position;
  final Duration duration;
  final Duration bufferPosition;
  final double playbackRate;
  final bool isLooping;
  final String? errorMessage;
  final String? selectedQuality;
  final AudioTrack? selectedAudioTrack;
  final List<AudioTrack> availableAudioTracks;
  final WatchNextResponse? watchNextData;
  final List<CaptionTrack> captionTracks;
  final CaptionTrack? selectedCaptionTrack;
  final List<CaptionLine> captionLines;

  const KtuberPlayerState({
    required this.status,
    this.currentVideo,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.bufferPosition = Duration.zero,
    this.playbackRate = 1.0,
    this.isLooping = false,
    this.errorMessage,
    this.selectedQuality,
    this.selectedAudioTrack,
    this.availableAudioTracks = const [],
    this.watchNextData,
    this.captionTracks = const [],
    this.selectedCaptionTrack,
    this.captionLines = const [],
  });

  bool get isPlaying => status == PlaybackStatus.playing;
  bool get isLoading => status == PlaybackStatus.loading;
  bool get isIdle => status == PlaybackStatus.idle;

  double get progress {
    if (duration.inMilliseconds <= 0) return 0.0;
    final val = position.inMilliseconds / duration.inMilliseconds;
    return val.clamp(0.0, 1.0);
  }

  KtuberPlayerState copyWith({
    PlaybackStatus? status,
    VideoItem? currentVideo,
    Duration? position,
    Duration? duration,
    Duration? bufferPosition,
    double? playbackRate,
    bool? isLooping,
    String? errorMessage,
    String? selectedQuality,
    AudioTrack? selectedAudioTrack,
    List<AudioTrack>? availableAudioTracks,
    WatchNextResponse? watchNextData,
    List<CaptionTrack>? captionTracks,
    CaptionTrack? selectedCaptionTrack,
    bool clearSelectedCaptionTrack = false,
    List<CaptionLine>? captionLines,
  }) {
    return KtuberPlayerState(
      status: status ?? this.status,
      currentVideo: currentVideo ?? this.currentVideo,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferPosition: bufferPosition ?? this.bufferPosition,
      playbackRate: playbackRate ?? this.playbackRate,
      isLooping: isLooping ?? this.isLooping,
      errorMessage: errorMessage ?? this.errorMessage,
      selectedQuality: selectedQuality ?? this.selectedQuality,
      selectedAudioTrack: selectedAudioTrack ?? this.selectedAudioTrack,
      availableAudioTracks: availableAudioTracks ?? this.availableAudioTracks,
      watchNextData: watchNextData ?? this.watchNextData,
      captionTracks: captionTracks ?? this.captionTracks,
      selectedCaptionTrack: clearSelectedCaptionTrack
          ? null
          : (selectedCaptionTrack ?? this.selectedCaptionTrack),
      captionLines: captionLines ?? this.captionLines,
    );
  }
}
