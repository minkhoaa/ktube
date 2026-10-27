import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/innertube/models/audio_track.dart';
import '../../../core/innertube/models/caption_track.dart';
import '../../../core/innertube/models/stream_manifest.dart';
import '../../../core/innertube/models/watch_next_response.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../../core/player/player_state.dart';
import '../../history/providers/history_provider.dart';

final innertubeClientProvider = Provider<InnertubeClient>((ref) {
  return InnertubeClient();
});

final ktuberPlayerServiceProvider = Provider<KtuberPlayerService>((ref) {
  final service = KtuberPlayerService();
  ref.onDispose(() => service.dispose());
  return service;
});

final playerServiceProvider = ktuberPlayerServiceProvider;

class PlayerNotifier extends StateNotifier<KtuberPlayerState> {
  final KtuberPlayerService _playerService;
  final InnertubeClient _innertubeClient;
  final Ref _ref;
  Timer? _sleepTimer;

  PlayerNotifier({
    required KtuberPlayerService playerService,
    required InnertubeClient innertubeClient,
    required Ref ref,
  }) : _playerService = playerService,
       _innertubeClient = innertubeClient,
       _ref = ref,
       super(const KtuberPlayerState(status: PlaybackStatus.idle)) {
    _playerService.initialize();
    _playerService.onStateChanged = (serviceState) {
      state = state.copyWith(
        status: serviceState.status,
        position: serviceState.position,
        duration: serviceState.duration,
        bufferPosition: serviceState.bufferPosition,
        selectedQuality: serviceState.selectedQuality ?? state.selectedQuality,
        selectedAudioTrack:
            serviceState.selectedAudioTrack ?? state.selectedAudioTrack,
        availableAudioTracks: serviceState.availableAudioTracks.isNotEmpty
            ? serviceState.availableAudioTracks
            : state.availableAudioTracks,
      );

      if (serviceState.status == PlaybackStatus.completed) {
        handlePlaybackCompleted();
      }
    };
  }

  Future<void> playOfflineVideo({
    required VideoItem video,
    required String localPath,
  }) async {
    state = state.copyWith(status: PlaybackStatus.loading, currentVideo: video);
    await _playerService.playOfflineFile(video: video, filePath: localPath);
    state = _playerService.state;
  }

  Future<void> playVideo(VideoItem video) async {
    print('[KTUBER_PLAY] playVideo called for ${video.id} (${video.title})');
    state = state.copyWith(
      status: PlaybackStatus.loading,
      currentVideo: video,
      position: Duration.zero,
    );
    try {
      final manifestFuture = _innertubeClient.getPlayerManifest(video.id);
      final watchNextFuture = _innertubeClient.fetchWatchNext(video.id);
      final results = await Future.wait([manifestFuture, watchNextFuture]);
      final manifest = results[0] as StreamManifest;
      final watchNext = results[1] as WatchNextResponse;
      print(
        '[KTUBER_PLAY] Fetched manifest! Video: ${manifest.videoStreams.length}, Audio: ${manifest.audioStreams.length}, Progressive: ${manifest.progressiveStreams.length}',
      );

      await _playerService.playStream(video: video, manifest: manifest);
      if (_playerService.state.status != PlaybackStatus.error) {
        _ref.read(historyProvider.notifier).recordHistory(video);
      }
      state = _playerService.state.copyWith(
        watchNextData: watchNext,
        captionTracks: manifest.captionTracks,
        captionLines: const [],
        selectedCaptionTrack: null,
      );
    } catch (e, st) {
      print('[KTUBER_PLAY] playVideo error: $e\n$st');
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> selectCaptionTrack(CaptionTrack? track) async {
    if (track == null) {
      state = state.copyWith(
        clearSelectedCaptionTrack: true,
        captionLines: const [],
      );
      return;
    }
    try {
      final lines = await _innertubeClient.fetchCaptionLines(track.url);
      state = state.copyWith(selectedCaptionTrack: track, captionLines: lines);
    } catch (_) {
      state = state.copyWith(
        clearSelectedCaptionTrack: true,
        captionLines: const [],
      );
    }
  }

  void handlePlaybackCompleted() {
    if (state.isLooping) {
      seek(Duration.zero);
      resume();
    } else if (state.watchNextData != null &&
        state.watchNextData!.relatedVideos.isNotEmpty) {
      playVideo(state.watchNextData!.relatedVideos.first);
    }
  }

  Future<void> pause() async {
    await _playerService.pause();
    state = _playerService.state;
  }

  Future<void> resume() async {
    await _playerService.resume();
    state = _playerService.state;
  }

  Future<void> seek(Duration pos) async {
    await _playerService.seek(pos);
    state = state.copyWith(position: pos);
  }

  Future<void> setSpeed(double speed) async {
    await _playerService.setRate(speed);
    state = state.copyWith(playbackRate: speed);
  }

  void toggleLoop(bool loop) {
    _playerService.toggleLoop(loop);
    state = state.copyWith(isLooping: loop);
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    if (duration != null) {
      _sleepTimer = Timer(duration, () {
        pause();
      });
    }
  }

  Future<void> setQuality(String quality) async {
    state = state.copyWith(selectedQuality: quality);
  }

  Future<void> setAudioTrack(AudioTrack track) async {
    state = state.copyWith(selectedAudioTrack: track);
  }

  Future<void> stop() async {
    _sleepTimer?.cancel();
    await _playerService.stop();
    state = const KtuberPlayerState(status: PlaybackStatus.idle);
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    super.dispose();
  }
}

final playerProvider = StateNotifierProvider<PlayerNotifier, KtuberPlayerState>(
  (ref) {
    final playerService = ref.watch(playerServiceProvider);
    final innertubeClient = ref.watch(innertubeClientProvider);
    return PlayerNotifier(
      playerService: playerService,
      innertubeClient: innertubeClient,
      ref: ref,
    );
  },
);

final playerExpandedProvider = StateProvider<bool>((ref) => false);
