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
  final bool isAudioOnlyMode;
  final bool isOffline;
  final String? localUri;
  final String? errorMessage;
  final String? selectedQuality;
  final AudioTrack? selectedAudioTrack;
  final List<AudioTrack> availableAudioTracks;
  final WatchNextResponse? watchNextData;
  final List<CaptionTrack> captionTracks;
  final CaptionTrack? selectedCaptionTrack;
  final List<CaptionLine> captionLines;
  final ({CaptionTrack track, String message})? captionError;
  final int? textureId;
  final bool isFirstFrameRendered;
  final List<String> availableQualities;
  final int videoWidth;
  final int videoHeight;
  final Map<String, dynamic>? lastTelemetry;

  const KtuberPlayerState({
    required this.status,
    this.currentVideo,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.bufferPosition = Duration.zero,
    this.playbackRate = 1.0,
    this.isLooping = false,
    this.isAudioOnlyMode = false,
    this.isOffline = false,
    this.localUri,
    this.errorMessage,
    this.selectedQuality,
    this.selectedAudioTrack,
    this.availableAudioTracks = const [],
    this.watchNextData,
    this.captionTracks = const [],
    this.selectedCaptionTrack,
    this.captionLines = const [],
    this.captionError,
    this.textureId,
    this.isFirstFrameRendered = false,
    this.availableQualities = const [],
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.lastTelemetry,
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
    bool? isAudioOnlyMode,
    bool? isOffline,
    String? localUri,
    String? errorMessage,
    String? selectedQuality,
    AudioTrack? selectedAudioTrack,
    List<AudioTrack>? availableAudioTracks,
    WatchNextResponse? watchNextData,
    List<CaptionTrack>? captionTracks,
    CaptionTrack? selectedCaptionTrack,
    List<CaptionLine>? captionLines,
    ({CaptionTrack track, String message})? captionError,
    int? textureId,
    bool? isFirstFrameRendered,
    List<String>? availableQualities,
    int? videoWidth,
    int? videoHeight,
    Map<String, dynamic>? lastTelemetry,
    bool clearSelectedCaptionTrack = false,
    bool clearWatchNextData = false,
    bool clearErrorMessage = false,
    bool clearCurrentVideo = false,
    bool clearTextureId = false,
    bool clearSelectedQuality = false,
    bool clearSelectedAudioTrack = false,
    bool clearLastTelemetry = false,
  }) {
    return KtuberPlayerState(
      status: status ?? this.status,
      currentVideo:
          clearCurrentVideo ? null : (currentVideo ?? this.currentVideo),
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferPosition: bufferPosition ?? this.bufferPosition,
      playbackRate: playbackRate ?? this.playbackRate,
      isLooping: isLooping ?? this.isLooping,
      isAudioOnlyMode: isAudioOnlyMode ?? this.isAudioOnlyMode,
      isOffline: isOffline ?? this.isOffline,
      localUri: isOffline == false ? null : (localUri ?? this.localUri),
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      selectedQuality:
          clearSelectedQuality ? null : (selectedQuality ?? this.selectedQuality),
      selectedAudioTrack:
          clearSelectedAudioTrack
              ? null
              : (selectedAudioTrack ?? this.selectedAudioTrack),
      availableAudioTracks: availableAudioTracks ?? this.availableAudioTracks,
      watchNextData:
          clearWatchNextData ? null : (watchNextData ?? this.watchNextData),
      captionTracks: captionTracks ?? this.captionTracks,
      selectedCaptionTrack:
          clearSelectedCaptionTrack
              ? null
              : (selectedCaptionTrack ?? this.selectedCaptionTrack),
      captionLines: captionLines ?? this.captionLines,
      captionError:
          captionError ?? (captionLines == null ? this.captionError : null),
      textureId: clearTextureId ? null : (textureId ?? this.textureId),
      isFirstFrameRendered: isFirstFrameRendered ?? this.isFirstFrameRendered,
      availableQualities: availableQualities ?? this.availableQualities,
      videoWidth: videoWidth ?? this.videoWidth,
      videoHeight: videoHeight ?? this.videoHeight,
      lastTelemetry:
          clearLastTelemetry ? null : (lastTelemetry ?? this.lastTelemetry),
    );
  }
}
