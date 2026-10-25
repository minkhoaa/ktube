import 'dart:async';
import 'package:media_kit/media_kit.dart';
import '../innertube/models/audio_track.dart';
import '../innertube/models/stream_manifest.dart';
import '../innertube/models/video_item.dart';
import 'player_state.dart';

class KtuberPlayerService {
  Player? _player;
  StreamSubscription? _posSub;
  StreamSubscription? _durSub;
  StreamSubscription? _bufSub;
  StreamSubscription? _playingSub;
  StreamSubscription? _completedSub;

  final void Function(KtuberPlayerState)? onStateChanged;
  KtuberPlayerState _state = const KtuberPlayerState(status: PlaybackStatus.idle);

  KtuberPlayerService({this.onStateChanged});

  KtuberPlayerState get state => _state;
  Player? get player => _player;

  void _updateState(KtuberPlayerState newState) {
    _state = newState;
    onStateChanged?.call(_state);
  }

  void initialize() {
    if (_player != null) return;
    try {
      _player = Player();

      _posSub = _player!.stream.position.listen((pos) {
        _updateState(_state.copyWith(position: pos));
      });

      _durSub = _player!.stream.duration.listen((dur) {
        _updateState(_state.copyWith(duration: dur));
      });

      _bufSub = _player!.stream.buffer.listen((buf) {
        _updateState(_state.copyWith(bufferPosition: buf));
      });

      _playingSub = _player!.stream.playing.listen((playing) {
        if (playing && _state.status != PlaybackStatus.playing) {
          _updateState(_state.copyWith(status: PlaybackStatus.playing));
        } else if (!playing && _state.status == PlaybackStatus.playing) {
          _updateState(_state.copyWith(status: PlaybackStatus.paused));
        }
      });

      _player!.stream.error.listen((err) {
      _updateState(_state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: err.toString(),
      ));
    });

    _completedSub = _player!.stream.completed.listen((completed) {
        if (completed) {
          _updateState(_state.copyWith(status: PlaybackStatus.completed));
        }
      });
    } catch (_) {
      // Safe fallback when native libmpv is unavailable (e.g. headless host tests)
    }
  }

  Future<void> playStream({
    required VideoItem video,
    required StreamManifest manifest,
  }) async {
    initialize();
    _updateState(_state.copyWith(
      status: PlaybackStatus.loading,
      currentVideo: video,
      position: Duration.zero,
    ));

    try {
      // Find Vietnamese audio track if present
      final viTrack = manifest.findVietnameseAudioTrack();
      StreamFormat? chosenAudio;

      if (viTrack != null) {
        for (final audio in manifest.audioStreams) {
          if (audio.audioTrack?.id == viTrack.id) {
            chosenAudio = audio;
            break;
          }
        }
      }

      // Default to highest bitrate audio if Vietnamese not found
      if (chosenAudio == null && manifest.audioStreams.isNotEmpty) {
        manifest.audioStreams.sort((a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0));
        chosenAudio = manifest.audioStreams.first;
      }

      // Pick highest video stream or progressive stream
      StreamFormat? chosenVideo;
      if (manifest.videoStreams.isNotEmpty) {
        manifest.videoStreams.sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
        chosenVideo = manifest.videoStreams.first;
      }

      final headers = {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
        'Referer': 'https://www.youtube.com/',
      };

      Media media;
      if (manifest.progressiveStreams.isNotEmpty) {
        media = Media(
          manifest.progressiveStreams.first.url,
          httpHeaders: headers,
        );
      } else if (chosenVideo != null && chosenAudio != null) {
        media = Media(
          chosenVideo.url,
          httpHeaders: headers,
          extras: {
            '--audio-file': chosenAudio.url,
          },
        );
      } else if (chosenVideo != null) {
        media = Media(chosenVideo.url, httpHeaders: headers);
      } else {
        throw Exception('No playable video formats found');
      }

      final availableTracks = manifest.audioStreams
          .where((s) => s.audioTrack != null)
          .map((s) => s.audioTrack!)
          .toList();

      await _player!.open(media, play: true);
      await _player!.play();
      _updateState(_state.copyWith(
        status: PlaybackStatus.playing,
        selectedAudioTrack: chosenAudio?.audioTrack,
        availableAudioTracks: availableTracks,
        selectedQuality: chosenVideo?.qualityLabel ?? 'Auto',
      ));
    } catch (e) {
      _updateState(_state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: e.toString(),
      ));
    }
  }

  Future<void> pause() async {
    await _player?.pause();
    _updateState(_state.copyWith(status: PlaybackStatus.paused));
  }

  Future<void> resume() async {
    await _player?.play();
    _updateState(_state.copyWith(status: PlaybackStatus.playing));
  }

  Future<void> seek(Duration position) async {
    await _player?.seek(position);
  }

  Future<void> setRate(double rate) async {
    await _player?.setRate(rate);
    _updateState(_state.copyWith(playbackRate: rate));
  }

  void toggleLoop(bool loop) {
    _updateState(_state.copyWith(isLooping: loop));
  }

  Future<void> stop() async {
    await _player?.stop();
    _updateState(const KtuberPlayerState(status: PlaybackStatus.idle));
  }

  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _bufSub?.cancel();
    _playingSub?.cancel();
    _completedSub?.cancel();
    _player?.dispose();
    _player = null;
  }
}
