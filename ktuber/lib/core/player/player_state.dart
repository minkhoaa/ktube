import '../innertube/models/video_item.dart';
import '../innertube/models/audio_track.dart';
import '../innertube/models/watch_next_response.dart';
import '../innertube/models/caption_track.dart';
import 'playback_diagnostics.dart';
import 'sponsor_block_service.dart';

enum PlaybackStatus { idle, loading, playing, paused, completed, error }

class LiveTimelineMetrics {
  static const Duration liveEdgeTolerance = Duration(seconds: 6);

  static bool isWithinLiveEdge(Duration position, Duration liveEdge) =>
      position >= liveEdge - liveEdgeTolerance;

  static const int minImplicitDvrWindowMs = 45000;

  final bool isLive;
  final bool hasDvr;
  final bool isAtLiveEdge;
  final bool canJumpToLive;
  final Duration liveEdge;
  final Duration behindLive;
  final double displayFraction;
  final double bufferFraction;

  const LiveTimelineMetrics({
    required this.isLive,
    required this.hasDvr,
    required this.isAtLiveEdge,
    required this.canJumpToLive,
    required this.liveEdge,
    required this.behindLive,
    required this.displayFraction,
    required this.bufferFraction,
  });

  factory LiveTimelineMetrics.compute({
    required bool isLive,
    required Duration position,
    required Duration duration,
    required Duration bufferPosition,
    required bool isSeekable,
    required bool durationKnown,
    bool isLiveDvrEnabled = false,
    int? defaultPositionMs,
    int? liveOffsetMs,
  }) {
    final durMs = durationKnown && duration.inMilliseconds > 0
        ? duration.inMilliseconds
        : 0;
    final posMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    final bufMs = bufferPosition.inMilliseconds < 0
        ? 0
        : bufferPosition.inMilliseconds;

    if (!isLive) {
      final canScrub = durMs > 0 && isSeekable && durationKnown;
      final frac = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;
      final bufFrac = durMs > 0 ? (bufMs / durMs).clamp(frac, 1.0) : 0.0;
      return LiveTimelineMetrics(
        isLive: false,
        hasDvr: canScrub,
        isAtLiveEdge: false,
        canJumpToLive: false,
        liveEdge: Duration(milliseconds: durMs),
        behindLive: Duration.zero,
        displayFraction: frac,
        bufferFraction: bufFrac,
      );
    }

    if (durMs <= 0) {
      final offsetBehind = liveOffsetMs != null && liveOffsetMs > 25000
          ? liveOffsetMs
          : 0;
      final atLive = offsetBehind == 0;
      return LiveTimelineMetrics(
        isLive: true,
        hasDvr: false,
        isAtLiveEdge: atLive,
        canJumpToLive: !atLive,
        liveEdge: Duration.zero,
        behindLive: Duration(milliseconds: offsetBehind),
        displayFraction: 1.0,
        bufferFraction: 1.0,
      );
    }

    final isShortSlidingWindow =
        defaultPositionMs != null &&
        defaultPositionMs <= 5000 &&
        !isLiveDvrEnabled &&
        durMs < 60000;

    if (isShortSlidingWindow) {
      final offsetBehind = liveOffsetMs != null && liveOffsetMs > 25000
          ? liveOffsetMs
          : 0;
      final atLive = offsetBehind == 0;
      return LiveTimelineMetrics(
        isLive: true,
        hasDvr: false,
        isAtLiveEdge: atLive,
        canJumpToLive: !atLive,
        liveEdge: Duration(milliseconds: durMs),
        behindLive: Duration(milliseconds: offsetBehind),
        displayFraction: 1.0,
        bufferFraction: 1.0,
      );
    }

    final clampedPosMs = posMs.clamp(0, durMs);
    final int liveEdgeMs;
    if (defaultPositionMs != null && defaultPositionMs > 0) {
      final rawDefault = defaultPositionMs.clamp(0, durMs);
      liveEdgeMs = clampedPosMs > rawDefault ? clampedPosMs : rawDefault;
    } else {
      liveEdgeMs = durMs;
    }

    final bool hasDvr;
    if (!isSeekable || !durationKnown || liveEdgeMs <= 0) {
      hasDvr = false;
    } else if (isLiveDvrEnabled) {
      hasDvr = liveEdgeMs >= 10000;
    } else if (defaultPositionMs != null) {
      hasDvr = liveEdgeMs >= minImplicitDvrWindowMs;
    } else {
      hasDvr = liveEdgeMs > 0;
    }

    final behindMs = (liveEdgeMs - clampedPosMs).clamp(0, liveEdgeMs);
    final atLive = isWithinLiveEdge(
      Duration(milliseconds: clampedPosMs),
      Duration(milliseconds: liveEdgeMs),
    );
    final canJump = !atLive;

    final double displayFrac;
    final double bufFrac;
    if (!hasDvr || atLive) {
      displayFrac = 1.0;
      bufFrac = 1.0;
    } else {
      displayFrac = (clampedPosMs / liveEdgeMs).clamp(0.0, 1.0);
      bufFrac = (bufMs / liveEdgeMs).clamp(displayFrac, 1.0);
    }

    return LiveTimelineMetrics(
      isLive: true,
      hasDvr: hasDvr,
      isAtLiveEdge: atLive,
      canJumpToLive: canJump,
      liveEdge: Duration(milliseconds: liveEdgeMs),
      behindLive: atLive ? Duration.zero : Duration(milliseconds: behindMs),
      displayFraction: displayFrac,
      bufferFraction: bufFrac,
    );
  }
}

class KtuberPlayerState {
  final PlaybackStatus status;
  final bool playWhenReady;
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
  final List<CaptionTrack>? _captionTracks;
  List<CaptionTrack> get captionTracks => _captionTracks ?? const [];
  bool get hasCaptionMetadata => _captionTracks != null;

  final bool awaitingCaptionTracks;
  final CaptionTrack? selectedCaptionTrack;
  final List<CaptionLine> captionLines;
  final CaptionTrack? secondaryCaptionTrack;
  final List<CaptionLine> secondaryCaptionLines;
  final bool secondaryCaptionLoading;
  final bool secondaryCaptionError;
  final Duration? abLoopStart;
  final Duration? abLoopEnd;
  final List<SponsorSegment> sponsorSegments;
  final SponsorSegment? sponsorSkipOffer;
  final SponsorSegment? sponsorUndo;
  final String? storyboardSpec;
  final bool storyboardRevoked;
  final ({CaptionTrack track, String message})? captionError;
  final int? textureId;
  final bool isFirstFrameRendered;
  final List<String> availableQualities;
  final int videoWidth;
  final int videoHeight;
  final Map<String, dynamic>? lastTelemetry;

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
  final String? lastErrorCode;
  final PlaybackDiagnostic? lastDiagnostic;

  const KtuberPlayerState({
    required this.status,
    bool? playWhenReady,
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
    List<CaptionTrack>? captionTracks,
    this.awaitingCaptionTracks = false,
    this.selectedCaptionTrack,
    this.captionLines = const [],
    this.secondaryCaptionTrack,
    this.secondaryCaptionLines = const [],
    this.secondaryCaptionLoading = false,
    this.secondaryCaptionError = false,
    this.abLoopStart,
    this.abLoopEnd,
    this.sponsorSegments = const [],
    this.sponsorSkipOffer,
    this.sponsorUndo,
    this.storyboardSpec,
    this.storyboardRevoked = false,
    this.captionError,
    this.textureId,
    this.isFirstFrameRendered = false,
    this.availableQualities = const [],
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.lastTelemetry,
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
    this.lastErrorCode,
    this.lastDiagnostic,
  }) : _captionTracks = captionTracks,
       playWhenReady =
           playWhenReady ??
           (status == PlaybackStatus.playing ||
               status == PlaybackStatus.loading);

  bool get isPlaying => status == PlaybackStatus.playing;
  bool get isLoading => status == PlaybackStatus.loading;
  bool get intendsToPlay => isPlaying || (isLoading && playWhenReady);
  bool get isIdle => status == PlaybackStatus.idle;

  bool get showsLiveBadge =>
      isLive ||
      (resolvedLifecycle == 'LIVE_ACTIVE') ||
      (resolvedLifecycle == 'UNKNOWN' && currentVideo?.isLive == true);

  LiveTimelineMetrics get liveTimeline => LiveTimelineMetrics.compute(
    isLive: !isOffline && showsLiveBadge,
    position: position,
    duration: duration,
    bufferPosition: bufferPosition,
    isSeekable: isSeekable,
    durationKnown: durationKnown,
    isLiveDvrEnabled: isLiveDvrEnabled,
    defaultPositionMs: defaultPositionMs,
    liveOffsetMs: liveOffsetMs,
  );

  double get progress => liveTimeline.displayFraction;

  KtuberPlayerState copyWith({
    PlaybackStatus? status,
    bool? playWhenReady,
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
    bool? awaitingCaptionTracks,
    CaptionTrack? selectedCaptionTrack,
    List<CaptionLine>? captionLines,
    CaptionTrack? secondaryCaptionTrack,
    List<CaptionLine>? secondaryCaptionLines,
    bool? secondaryCaptionLoading,
    bool? secondaryCaptionError,
    bool clearSecondaryCaption = false,
    Duration? abLoopStart,
    Duration? abLoopEnd,
    bool clearAbLoop = false,
    List<SponsorSegment>? sponsorSegments,
    SponsorSegment? sponsorSkipOffer,
    SponsorSegment? sponsorUndo,
    bool clearSponsorOffer = false,
    bool clearSponsorUndo = false,
    String? storyboardSpec,
    bool clearStoryboardSpec = false,
    ({CaptionTrack track, String message})? captionError,
    int? textureId,
    bool? isFirstFrameRendered,
    List<String>? availableQualities,
    int? videoWidth,
    int? videoHeight,
    Map<String, dynamic>? lastTelemetry,
    String? requestedRole,
    String? resolvedLifecycle,
    bool? isLive,
    bool? isDynamic,
    bool? isSeekable,
    bool? isLiveDvrEnabled,
    bool? durationKnown,
    int? liveOffsetMs,
    int? defaultPositionMs,
    int? windowRevision,
    int? sourceAttemptId,
    int? surfaceEpoch,
    String? lastErrorCode,
    PlaybackDiagnostic? lastDiagnostic,
    bool clearSelectedCaptionTrack = false,
    bool clearWatchNextData = false,
    bool clearErrorMessage = false,
    bool clearCurrentVideo = false,
    bool clearTextureId = false,
    bool clearSelectedQuality = false,
    bool clearSelectedAudioTrack = false,
    bool clearLastTelemetry = false,
    bool clearLiveOffsetMs = false,
    bool clearDefaultPositionMs = false,
    bool clearLastErrorCode = false,
    bool clearLastDiagnostic = false,
  }) {
    return KtuberPlayerState(
      status: status ?? this.status,
      playWhenReady:
          playWhenReady ??
          (status == null || status == this.status ? this.playWhenReady : null),
      currentVideo: clearCurrentVideo
          ? null
          : (currentVideo ?? this.currentVideo),
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferPosition: bufferPosition ?? this.bufferPosition,
      playbackRate: playbackRate ?? this.playbackRate,
      isLooping: isLooping ?? this.isLooping,
      isAudioOnlyMode: isAudioOnlyMode ?? this.isAudioOnlyMode,
      isOffline: isOffline ?? this.isOffline,
      localUri: isOffline == false ? null : (localUri ?? this.localUri),
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      selectedQuality: clearSelectedQuality
          ? null
          : (selectedQuality ?? this.selectedQuality),
      selectedAudioTrack: clearSelectedAudioTrack
          ? null
          : (selectedAudioTrack ?? this.selectedAudioTrack),
      availableAudioTracks: availableAudioTracks ?? this.availableAudioTracks,
      watchNextData: clearWatchNextData
          ? null
          : (watchNextData ?? this.watchNextData),
      captionTracks: captionTracks ?? _captionTracks,
      awaitingCaptionTracks:
          awaitingCaptionTracks ??
          (captionTracks == null && this.awaitingCaptionTracks),
      selectedCaptionTrack: clearSelectedCaptionTrack
          ? null
          : (selectedCaptionTrack ?? this.selectedCaptionTrack),
      captionLines: captionLines ?? this.captionLines,
      secondaryCaptionTrack: clearSecondaryCaption || clearSelectedCaptionTrack
          ? null
          : secondaryCaptionTrack ?? this.secondaryCaptionTrack,
      secondaryCaptionLines: clearSecondaryCaption || clearSelectedCaptionTrack
          ? const []
          : secondaryCaptionLines ?? this.secondaryCaptionLines,
      secondaryCaptionLoading:
          !clearSecondaryCaption &&
          !clearSelectedCaptionTrack &&
          (secondaryCaptionLoading ?? this.secondaryCaptionLoading),
      secondaryCaptionError:
          !clearSecondaryCaption &&
          !clearSelectedCaptionTrack &&
          (secondaryCaptionError ?? this.secondaryCaptionError),
      abLoopStart: clearAbLoop || isLive == true
          ? null
          : abLoopStart ?? this.abLoopStart,
      abLoopEnd: clearAbLoop || isLive == true
          ? null
          : abLoopEnd ?? this.abLoopEnd,
      sponsorSegments: sponsorSegments ?? this.sponsorSegments,
      sponsorSkipOffer: clearSponsorOffer
          ? null
          : sponsorSkipOffer ?? this.sponsorSkipOffer,
      sponsorUndo: clearSponsorUndo ? null : sponsorUndo ?? this.sponsorUndo,
      storyboardRevoked:
          clearStoryboardSpec || (storyboardSpec == null && storyboardRevoked),
      storyboardSpec: clearStoryboardSpec
          ? null
          : (storyboardSpec ?? this.storyboardSpec),
      captionError:
          captionError ?? (captionLines == null ? this.captionError : null),
      textureId: clearTextureId ? null : (textureId ?? this.textureId),
      isFirstFrameRendered: isFirstFrameRendered ?? this.isFirstFrameRendered,
      availableQualities: availableQualities ?? this.availableQualities,
      videoWidth: videoWidth ?? this.videoWidth,
      videoHeight: videoHeight ?? this.videoHeight,
      lastTelemetry: clearLastTelemetry
          ? null
          : (lastTelemetry ?? this.lastTelemetry),
      requestedRole: requestedRole ?? this.requestedRole,
      resolvedLifecycle: resolvedLifecycle ?? this.resolvedLifecycle,
      isLive: isLive ?? this.isLive,
      isDynamic: isDynamic ?? this.isDynamic,
      isSeekable: isSeekable ?? this.isSeekable,
      isLiveDvrEnabled: isLiveDvrEnabled ?? this.isLiveDvrEnabled,
      durationKnown: durationKnown ?? this.durationKnown,
      liveOffsetMs: clearLiveOffsetMs
          ? null
          : (liveOffsetMs ?? this.liveOffsetMs),
      defaultPositionMs: clearDefaultPositionMs
          ? null
          : (defaultPositionMs ?? this.defaultPositionMs),
      windowRevision: windowRevision ?? this.windowRevision,
      sourceAttemptId: sourceAttemptId ?? this.sourceAttemptId,
      surfaceEpoch: surfaceEpoch ?? this.surfaceEpoch,
      lastErrorCode: clearLastErrorCode
          ? null
          : (lastErrorCode ?? this.lastErrorCode),
      lastDiagnostic: clearLastDiagnostic
          ? null
          : (lastDiagnostic ?? this.lastDiagnostic),
    );
  }
}
