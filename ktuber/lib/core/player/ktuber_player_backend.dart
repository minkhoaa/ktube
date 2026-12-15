import '../innertube/models/audio_track.dart';
import '../innertube/models/caption_track.dart';

class BackendActiveSnapshot {
  final int? playGeneration;
  final String videoId;
  final String title;
  final String author;
  final String thumbnailUrl;
  final String status;
  final String? errorMessage;
  final double playbackRate;
  final bool isLooping;
  final bool isOffline;
  final bool isAudioOnly;
  final String? localUri;
  final bool isLive;
  final int positionMs;
  final int durationMs;
  final int width;
  final int height;
  final String? selectedQuality;
  final String? selectedAudioTrackId;
  final List<String> availableQualities;
  final List<AudioTrack> availableAudioTracks;
  final bool isFirstFrameRendered;

  const BackendActiveSnapshot({
    this.playGeneration,
    required this.videoId,
    this.title = '',
    this.author = '',
    this.thumbnailUrl = '',
    this.status = 'idle',
    this.errorMessage,
    this.playbackRate = 1.0,
    this.isLooping = false,
    this.isOffline = false,
    this.isAudioOnly = false,
    this.localUri,
    this.isLive = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.selectedQuality,
    this.selectedAudioTrackId,
    this.availableQualities = const [],
    this.availableAudioTracks = const [],
    this.isFirstFrameRendered = false,
  });
}

class BackendInitResult {
  final int? textureId;
  final String transport;
  final bool hwAv1;
  final bool hwVp9;
  final BackendActiveSnapshot? activeSnapshot;

  const BackendInitResult({
    this.textureId,
    this.transport = 'unknown',
    this.hwAv1 = false,
    this.hwVp9 = false,
    this.activeSnapshot,
  });
}

class PreparedShortResult {
  final int? playGeneration;
  final int? textureId;
  final String videoId;
  final bool alreadyReady;

  const PreparedShortResult({
    this.playGeneration,
    this.textureId,
    required this.videoId,
    this.alreadyReady = false,
  });
}

class BackendPlayResult {
  final int? playGeneration;
  final String videoId;
  final int durationMs;
  final String? selectedQuality;
  final String? selectedAudioTrackId;
  final List<String> availableQualities;
  final List<AudioTrack> availableAudioTracks;
  final List<CaptionTrack> captionTracks;
  final String? clientUsed;
  final String? protocol;
  final int? textureId;
  final bool preDecodedHit;
  final bool standbyBufferingHit;
  final bool firstFrameRendered;
  final int? playbackState;
  final int width;
  final int height;

  const BackendPlayResult({
    this.playGeneration,
    required this.videoId,
    this.durationMs = 0,
    this.selectedQuality,
    this.selectedAudioTrackId,
    this.availableQualities = const [],
    this.availableAudioTracks = const [],
    this.captionTracks = const [],
    this.clientUsed,
    this.protocol,
    this.textureId,
    this.preDecodedHit = false,
    this.standbyBufferingHit = false,
    this.firstFrameRendered = false,
    this.playbackState,
    this.width = 0,
    this.height = 0,
  });
}

typedef PlayVideoResult = BackendPlayResult;

class BackendPlayerEvent {
  final String slot;
  final String type;
  final Map<String, dynamic> data;

  String? get videoId => data['videoId'] as String?;
  int? get playGeneration => (data['playGeneration'] as num?)?.toInt();

  const BackendPlayerEvent({
    required this.slot,
    required this.type,
    required this.data,
  });
}

/// Cross-platform abstract player backend interface.
///
/// Android uses [AndroidMedia3Backend] bridging to Kotlin `:media-engine`
/// over MethodChannel/EventChannel. Future platforms (iOS `AVPlayer`, Desktop)
/// and unit tests can plug in alternative implementations cleanly.
abstract class KtuberPlayerBackend {
  static const String mainSlot = 'main';
  static const String shortsSlot = 'shorts';
  static const String shortsNextSlot = 'shorts_next';

  Stream<BackendPlayerEvent> get events;

  Future<BackendInitResult> initialize(String slot);

  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  });

  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  });

  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true});

  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  });

  Future<PlayVideoResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
  });

  Future<BackendPlayResult?> playVideo({
    required String slot,
    required String videoId,
    String role = 'watch',
    String? title,
    String? author,
    String? thumbnailUrl,
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    bool autoPlay = true,
    bool loop = false,
    bool forceRefresh = false,
    int startPositionMs = 0,
    String? localUri,
    bool isAudioOnly = false,
  });

  Future<bool> pause(String slot);

  Future<bool> resume(String slot);

  Future<bool> stop(String slot);

  Future<bool> seekTo(String slot, int positionMs);

  Future<bool> setPlaybackRate(String slot, double rate);

  Future<bool> setLooping(String slot, bool looping);

  Future<bool> setVolume(String slot, double volume);

  Future<bool> setQuality(String slot, int maxHeight);

  Future<bool> setAudioTrack(
    String slot, {
    String? languageCode,
    String? trackId,
  });

  Future<bool> setAudioOnlyMode(String slot, bool enabled);

  Future<Map<String, dynamic>> setEqualizer(String slot, List<double> gainsDb, {int bassBoostStrength = 0, int virtualizerStrength = 0});

  Future<Map<String, dynamic>> getTelemetry(String slot);

  Future<bool> disposeSlot(String slot);

  Future<void> dispose();
}
