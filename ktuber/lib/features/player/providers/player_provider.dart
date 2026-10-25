import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/innertube/models/audio_track.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../../core/player/player_state.dart';

final innertubeClientProvider = Provider<InnertubeClient>((ref) {
  return InnertubeClient();
});

final playerServiceProvider = Provider<KtuberPlayerService>((ref) {
  final service = KtuberPlayerService();
  ref.onDispose(() => service.dispose());
  return service;
});

class PlayerNotifier extends StateNotifier<KtuberPlayerState> {
  final KtuberPlayerService _playerService;
  final InnertubeClient _innertubeClient;
  Timer? _sleepTimer;

  PlayerNotifier({
    required KtuberPlayerService playerService,
    required InnertubeClient innertubeClient,
  })  : _playerService = playerService,
        _innertubeClient = innertubeClient,
        super(const KtuberPlayerState(status: PlaybackStatus.idle)) {
    _playerService.initialize();
  }

  Future<void> playVideo(VideoItem video) async {
    state = state.copyWith(
      status: PlaybackStatus.loading,
      currentVideo: video,
      position: Duration.zero,
    );
    try {
      final manifest = await _innertubeClient.getPlayerManifest(video.id);
      await _playerService.playStream(video: video, manifest: manifest);
      state = _playerService.state;
    } catch (e) {
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: e.toString(),
      );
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

final playerProvider = StateNotifierProvider<PlayerNotifier, KtuberPlayerState>((ref) {
  final playerService = ref.watch(playerServiceProvider);
  final innertubeClient = ref.watch(innertubeClientProvider);
  return PlayerNotifier(
    playerService: playerService,
    innertubeClient: innertubeClient,
  );
});

final playerExpandedProvider = StateProvider<bool>((ref) => false);
