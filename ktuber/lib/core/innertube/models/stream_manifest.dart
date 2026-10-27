import 'audio_track.dart';
import 'caption_track.dart';

class StreamFormat {
  final int itag;
  final String url;
  final String mimeType;
  final int? width;
  final int? height;
  final String? qualityLabel;
  final int? bitrate;
  final AudioTrack? audioTrack;

  const StreamFormat({
    required this.itag,
    required this.url,
    required this.mimeType,
    this.width,
    this.height,
    this.qualityLabel,
    this.bitrate,
    this.audioTrack,
  });

  bool get isVideo => mimeType.startsWith('video/');
  bool get isAudio => mimeType.startsWith('audio/');

  factory StreamFormat.fromJson(Map<String, dynamic> json) {
    AudioTrack? track;
    if (json.containsKey('audioTrack') &&
        json['audioTrack'] is Map<String, dynamic>) {
      track = AudioTrack.fromJson(json['audioTrack'] as Map<String, dynamic>);
    }
    return StreamFormat(
      itag: json['itag'] as int? ?? 0,
      url: json['url'] as String? ?? json['signatureCipher'] as String? ?? '',
      mimeType: json['mimeType'] as String? ?? '',
      width: json['width'] as int?,
      height: json['height'] as int?,
      qualityLabel: json['qualityLabel'] as String?,
      bitrate: json['bitrate'] as int?,
      audioTrack: track,
    );
  }
}

class StreamManifest {
  final String videoId;
  final List<StreamFormat> videoStreams;
  final List<StreamFormat> audioStreams;
  final List<StreamFormat> progressiveStreams;
  final List<CaptionTrack> captionTracks;

  const StreamManifest({
    required this.videoId,
    required this.videoStreams,
    required this.audioStreams,
    required this.progressiveStreams,
    this.captionTracks = const [],
  });

  AudioTrack? findVietnameseAudioTrack() {
    for (final stream in audioStreams) {
      if (stream.audioTrack != null && stream.audioTrack!.isVietnamese) {
        return stream.audioTrack;
      }
    }
    return null;
  }
}
