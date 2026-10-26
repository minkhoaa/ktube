import 'dart:async';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../innertube/models/stream_manifest.dart';
import '../innertube/models/video_item.dart';
import 'player_state.dart';

class KtuberPlayerService {
  Player? _player;
  VideoController? _videoController;
  StreamSubscription? _posSub;
  StreamSubscription? _durSub;
  StreamSubscription? _bufSub;
  StreamSubscription? _playingSub;
  StreamSubscription? _completedSub;

  void Function(KtuberPlayerState)? onStateChanged;
  KtuberPlayerState _state = const KtuberPlayerState(status: PlaybackStatus.idle);
  List<double>? _pendingGains;
  bool _pendingEqEnabled = false;

  KtuberPlayerService({this.onStateChanged});

  KtuberPlayerState get state => _state;
  Player? get player => _player;
  VideoController? get videoController => _videoController;

  void _updateState(KtuberPlayerState newState) {
    _state = newState;
    onStateChanged?.call(_state);
  }

  void initialize() {
    if (_player != null) return;
    try {
      _player = Player();
      _player!.stream.log.listen((log) => print('[MPV_LOG] ${log.prefix}: ${log.text}'));
      _player!.stream.error.listen((err) => print('[MPV_ERR] $err'));
      try {
        _videoController = VideoController(_player!);
      } catch (e) {
        print('[KTUBER_ERR] VideoController creation error: $e');
      }

      if (_pendingGains != null) {
        setEqualizer(_pendingGains!, _pendingEqEnabled);
      }

      _posSub = _player!.stream.position.listen((pos) {
        print('[POS_DEBUG] ${pos.inSeconds}s');
        _updateState(_state.copyWith(position: pos));
      });

      _durSub = _player!.stream.duration.listen((dur) {
        print('[DUR_DEBUG] ${dur.inSeconds}s');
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

  Future<void> playOfflineFile({
    required VideoItem video,
    required String filePath,
  }) async {
    initialize();
    _updateState(_state.copyWith(
      status: PlaybackStatus.loading,
      currentVideo: video,
      position: Duration.zero,
    ));

    try {
      final media = Media('file://$filePath');
      await _player!.open(media, play: true);
      await _player!.setVolume(100.0);
      await _player!.play();
      _updateState(_state.copyWith(
        status: PlaybackStatus.playing,
        currentVideo: video,
        selectedQuality: 'Offline',
      ));
    } catch (e) {
      _updateState(_state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: e.toString(),
      ));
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

      print('[KTUBER_PLAY] Progressive streams count: ${manifest.progressiveStreams.length}');
      print('[KTUBER_PLAY] Video-only streams count: ${manifest.videoStreams.length}');
      print('[KTUBER_PLAY] Audio-only streams count: ${manifest.audioStreams.length}');

      Media media;
      if (manifest.progressiveStreams.isNotEmpty) {
        manifest.progressiveStreams.sort((a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0));
        final prog = manifest.progressiveStreams.first;
        print('[KTUBER_PLAY] Playing progressive stream (video + audio): ${prog.url}');
        media = Media(
          prog.url,
          httpHeaders: headers,
        );
        await _player!.open(media, play: true);
      } else if (chosenVideo != null && chosenAudio != null) {
        print('[KTUBER_PLAY] Playing adaptive video: ${chosenVideo.url.substring(0, 60)}...');
        print('[KTUBER_PLAY] Attaching external audio: ${chosenAudio.url.substring(0, 60)}...');
        media = Media(
          chosenVideo.url,
          httpHeaders: headers,
        );
        await _player!.open(media, play: true);
        try {
          await _player!.setAudioTrack(AudioTrack.uri(chosenAudio.url));
        } catch (e) {
          print('[KTUBER_PLAY] setAudioTrack error: $e');
        }
      } else if (chosenVideo != null) {
        print('[KTUBER_PLAY] Playing video only: ${chosenVideo.url.substring(0, 60)}...');
        media = Media(chosenVideo.url, httpHeaders: headers);
        await _player!.open(media, play: true);
      } else if (chosenAudio != null) {
        print('[KTUBER_PLAY] Playing audio only: ${chosenAudio.url.substring(0, 60)}...');
        media = Media(chosenAudio.url, httpHeaders: headers);
        await _player!.open(media, play: true);
      } else {
        throw Exception('No playable video formats found');
      }

      final availableTracks = manifest.audioStreams
          .where((s) => s.audioTrack != null)
          .map((s) => s.audioTrack!)
          .toList();

      await _player!.open(media, play: true);
      await _player!.setVolume(100.0);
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

  static String buildEqualizerFilter(List<double> gains) {
    const frequencies = [60, 230, 910, 3600, 14000];
    if (gains.length != frequencies.length) {
      throw ArgumentError.value(gains.length, 'gains.length', 'Expected five equalizer gains');
    }
    final filters = List.generate(
      frequencies.length,
      (index) => 'equalizer=f=${frequencies[index]}:g=${gains[index]}:w=1:t=q',
    );
    return 'lavfi=[${filters.join(',')}]';
  }

  Future<void> setEqualizer(List<double> gains, bool isEnabled) async {
    _pendingGains = List.unmodifiable(gains);
    _pendingEqEnabled = isEnabled;
    await (_player?.platform as dynamic)?.command([
      'set_property',
      'af',
      isEnabled ? buildEqualizerFilter(gains) : '',
    ]);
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
