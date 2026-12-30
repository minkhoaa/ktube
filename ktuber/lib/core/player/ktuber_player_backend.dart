import 'package:flutter/services.dart';
import '../innertube/models/audio_track.dart';
import '../innertube/models/caption_track.dart';

typedef WatchAttemptOptions = ({
  bool privatePlayback,
  int networkRetries,
  String? audioLanguage,
  bool fixedQuality,
});

class BackendActiveSnapshot {
  final bool privatePlayback;
  final int networkRetries;
  final int? playGeneration;
  final int? textureId;
  final String videoId;
  final String title;
  final String author;
  final String thumbnailUrl;
  final String status;
  final bool? playWhenReady;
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
  final String requestedRole;
  final String resolvedLifecycle;
  final bool isDynamic;
  final bool isSeekable;
  final bool isLiveDvrEnabled;
  final bool durationKnown;
  final int? liveOffsetMs;
  final int? defaultPositionMs;
  final int windowRevision;
  final int sourceAttemptId;
  final int surfaceEpoch;
  final String? errorCode;
  final Map<String, dynamic>? diagnostic;
  final List<CaptionTrack> captionTracks;
  final String? storyboardSpec;

  const BackendActiveSnapshot({
    this.privatePlayback = false,
    this.networkRetries = 0,
    this.playGeneration,
    this.textureId,
    required this.videoId,
    this.title = '',
    this.author = '',
    this.thumbnailUrl = '',
    this.status = 'idle',
    this.playWhenReady,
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
    this.requestedRole = 'watch',
    this.resolvedLifecycle = 'UNKNOWN',
    this.isDynamic = false,
    this.isSeekable = true,
    this.isLiveDvrEnabled = false,
    this.durationKnown = true,
    this.liveOffsetMs,
    this.defaultPositionMs,
    this.windowRevision = 0,
    this.sourceAttemptId = 0,
    this.surfaceEpoch = 0,
    this.errorCode,
    this.diagnostic,
    this.captionTracks = const [],
    this.storyboardSpec,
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
  final String? storyboardSpec;
  final String? clientUsed;
  final String? protocol;
  final int? textureId;
  final bool preDecodedHit;
  final bool standbyBufferingHit;
  final bool firstFrameRendered;
  final bool isPlaying;
  final Map<String, dynamic>? telemetry;
  final int? playbackState;
  final int width;
  final int height;
  final String slot;
  final String requestedRole;
  final String resolvedLifecycle;
  final bool isLive;
  final bool isDynamic;
  final bool isSeekable;
  final bool isLiveDvrEnabled;
  final bool durationKnown;
  final int? liveOffsetMs;
  final int? defaultPositionMs;
  final int windowRevision;
  final int sourceAttemptId;
  final int surfaceEpoch;
  final String? errorCode;

  const BackendPlayResult({
    this.playGeneration,
    required this.videoId,
    this.durationMs = 0,
    this.selectedQuality,
    this.selectedAudioTrackId,
    this.availableQualities = const [],
    this.availableAudioTracks = const [],
    this.captionTracks = const [],
    this.storyboardSpec,
    this.clientUsed,
    this.protocol,
    this.textureId,
    this.preDecodedHit = false,
    this.standbyBufferingHit = false,
    this.firstFrameRendered = false,
    this.isPlaying = false,
    this.telemetry,
    this.playbackState,
    this.width = 0,
    this.height = 0,
    this.slot = 'main',
    this.requestedRole = 'watch',
    this.resolvedLifecycle = 'UNKNOWN',
    this.isLive = false,
    this.isDynamic = false,
    this.isSeekable = true,
    this.isLiveDvrEnabled = false,
    this.durationKnown = true,
    this.liveOffsetMs,
    this.defaultPositionMs,
    this.windowRevision = 0,
    this.sourceAttemptId = 0,
    this.surfaceEpoch = 0,
    this.errorCode,
  });
}

typedef PlayVideoResult = BackendPlayResult;

enum PlaybackOutcomeKind {
  accepted,
  superseded,
  rejected,
  unavailable,
  disconnected,
  timedOut,
  failed,
}

class PlaybackCommandOutcome {
  final PlaybackOutcomeKind kind;
  final String? code;
  final String? message;
  final String? videoId;
  final int? playGeneration;
  final int? sourceAttemptId;
  final Map<String, dynamic>? payload;

  final BackendPlayResult? playResult;

  final bool authoritativeCapabilities;

  const PlaybackCommandOutcome(
    this.kind, {
    this.code,
    this.message,
    this.videoId,
    this.playGeneration,
    this.sourceAttemptId,
    this.payload,
    this.playResult,
    this.authoritativeCapabilities = false,
  });

  bool get isAccepted => kind == PlaybackOutcomeKind.accepted;
  bool get isSuperseded => kind == PlaybackOutcomeKind.superseded;
  bool get isDisconnected => kind == PlaybackOutcomeKind.disconnected;
}

typedef PlayVideoOutcome = PlaybackCommandOutcome;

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

abstract class KtuberPlayerBackend {
  static const String mainSlot = 'main';
  static const String shortsSlot = 'shorts';
  static const String shortsNextSlot = 'shorts_next';

  Stream<BackendPlayerEvent> get events;

  Future<BackendInitResult> initialize(String slot);

  Future<void> markWatchPrivate(String videoId, int? playGeneration) async {}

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
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  });

  Future<bool> preloadShorts(
    List<String> videoIds, {
    bool preferVietnameseAudio = true,
  });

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
    bool forceRefresh = false,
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

  Future<PlaybackCommandOutcome> playVideoWithOutcome({
    WatchAttemptOptions? options,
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
  }) async {
    try {
      final result = await playVideo(
        slot: slot,
        videoId: videoId,
        role: role,
        title: title,
        author: author,
        thumbnailUrl: thumbnailUrl,
        preferredQualityHeight: preferredQualityHeight,
        preferVietnameseAudio: preferVietnameseAudio,
        autoPlay: autoPlay,
        loop: loop,
        forceRefresh: forceRefresh,
        startPositionMs: startPositionMs,
        localUri: localUri,
        isAudioOnly: isAudioOnly,
      );
      if (result == null) {
        return PlaybackCommandOutcome(
          PlaybackOutcomeKind.superseded,
          videoId: videoId,
        );
      }
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.accepted,
        videoId: result.videoId,
        playGeneration: result.playGeneration,
        sourceAttemptId: result.sourceAttemptId,
        code: result.errorCode,
        playResult: result,
        payload: {
          'slot': result.slot,
          'videoId': result.videoId,
          'durationMs': result.durationMs,
          'playGeneration': result.playGeneration,
          'sourceAttemptId': result.sourceAttemptId,
          'requestedRole': result.requestedRole,
          'resolvedLifecycle': result.resolvedLifecycle,
          'isLive': result.isLive,
          'isDynamic': result.isDynamic,
          'isSeekable': result.isSeekable,
          'isLiveDvrEnabled': result.isLiveDvrEnabled,
          'durationKnown': result.durationKnown,
          'liveOffsetMs': result.liveOffsetMs,
          'defaultPositionMs': result.defaultPositionMs,
          'windowRevision': result.windowRevision,
          'surfaceEpoch': result.surfaceEpoch,
          if (result.errorCode != null) 'errorCode': result.errorCode,
        },
      );
    } catch (e) {
      return PlaybackCommandOutcome(
        PlaybackOutcomeKind.failed,
        code: e is PlatformException ? e.code : null,
        payload: e is PlatformException && e.details is Map
            ? {'diagnostic': e.details}
            : null,
        message: e is PlatformException ? e.message : e.toString(),
        videoId: videoId,
      );
    }
  }

  Future<bool> pause(String slot);

  Future<bool> resume(String slot);

  Future<bool> stop(String slot);

  Future<bool> seekTo(String slot, int positionMs);

  Future<bool> previewSeek(
    String videoId,
    int generation,
    int? positionMs,
  ) async => false;

  Future<bool> seekToLiveEdge(String slot) async => false;

  Future<bool> resetPlaybackIdentityContext() async => true;

  Future<bool> setContentCountry(String country) async => false;

  Future<bool> applyRemoteClientConfig(String rawJson) async => false;

  Future<bool> resetRemoteClientConfig() async => false;

  Future<BackendActiveSnapshot?> getSlotSnapshot(String slot) async => null;

  Future<bool> setPlaybackRate(String slot, double rate);

  Future<bool> setLooping(String slot, bool looping);

  Future<bool> setVolume(String slot, double volume);

  Future<bool> setQuality(String slot, int maxHeight, {bool fixedMode = false});

  Future<bool> setAudioTrack(
    String slot, {
    String? languageCode,
    String? trackId,
  });

  Future<bool> setAudioOnlyMode(String slot, bool enabled);

  Future<Map<String, dynamic>> setEqualizer(
    String slot,
    List<double> gainsDb, {
    int bassBoostStrength = 0,
    int virtualizerStrength = 0,
  });

  Future<Map<String, dynamic>> setAudioEffects(
    String slot,
    List<double> gainsDb, {
    int bassBoostStrength = 0,
    int virtualizerStrength = 0,
    int loudnessGainMb = 0,
  }) => setEqualizer(
    slot,
    gainsDb,
    bassBoostStrength: bassBoostStrength,
    virtualizerStrength: virtualizerStrength,
  );

  Future<bool> setSkipSilence(String slot, bool enabled) async => false;

  Future<Map<String, dynamic>> getTelemetry(String slot);

  Future<bool> disposeSlot(String slot);

  Future<void> dispose();
}
