import '../innertube/models/stream_manifest.dart';

typedef DownloadStreamIdentity = ({
  int? videoItag,
  int? audioItag,
  String? audioTrackId,
  int? audioBitrate,
});

class DownloadOption {
  const DownloadOption(this.format, {this.isAudioOnly = false, this.audio});

  final StreamFormat format;
  final bool isAudioOnly;
  final StreamFormat? audio;

  DownloadStreamIdentity get streamIdentity {
    final audioFormat = isAudioOnly ? format : audio;
    return (
      videoItag: isAudioOnly ? null : format.itag,
      audioItag: audioFormat?.itag,
      audioTrackId: (audioFormat ?? format).audioTrack?.id,
      audioBitrate: audioFormat?.bitrate ?? audioFormat?.averageBitrate,
    );
  }

  static Iterable<DownloadOption> refreshCandidates(
    StreamManifest manifest, {
    required bool isAudioOnly,
    required int? itag,
    required int? adaptiveAudioItag,
  }) sync* {
    final formats = isAudioOnly
        ? manifest.audioStreams
        : adaptiveAudioItag == null
        ? manifest.progressiveStreams
        : manifest.videoStreams;
    for (final format in formats) {
      if (!format.hasDirectUrl || itag != null && format.itag != itag) continue;
      if (adaptiveAudioItag == null) {
        yield DownloadOption(format, isAudioOnly: isAudioOnly);
      } else {
        for (final audio in manifest.audioStreams) {
          if (audio.hasDirectUrl && audio.itag == adaptiveAudioItag) {
            yield DownloadOption(format, audio: audio);
          }
        }
      }
    }
  }

  String get extension {
    if (format.mimeType.toLowerCase().contains('webm')) return 'webm';
    return isAudioOnly ? 'm4a' : 'mp4';
  }

  String get quality {
    final label = format.qualityLabel?.trim();
    if (audio != null && format.height != null) return '${format.height}p';
    if (label != null && label.isNotEmpty) return label;
    if (isAudioOnly) return 'Audio ${extension.toUpperCase()}';
    return format.height == null ? 'Standard' : '${format.height}p';
  }

  int? estimatedBytes(int durationMs) {
    final first = _estimateFormatBytes(format, durationMs);
    final second = audio == null
        ? 0
        : _estimateFormatBytes(audio!, durationMs);
    return first == null || second == null ? null : first + second;
  }

  static int? _estimateFormatBytes(StreamFormat format, int durationMs) {
    final length =
        format.contentLength ??
        int.tryParse(Uri.tryParse(format.url)?.queryParameters['clen'] ?? '');
    if (length != null && length > 0) return length;
    final bitrate = format.averageBitrate ?? format.bitrate ?? 0;
    final duration = format.approxDurationMs ?? durationMs;
    return bitrate > 0 && duration > 0 ? bitrate * duration ~/ 8000 : null;
  }

  static List<DownloadOption> fromManifest(
    StreamManifest manifest, {
    bool preferVietnamese = true,
    String? preferredAudioTrackId,
    int androidSdk = 24,
  }) {
    int audioRank(StreamFormat format) {
      final track = format.audioTrack;
      if (preferredAudioTrackId != null && track?.id == preferredAudioTrackId) {
        return 4;
      }
      if (preferVietnamese && track?.isVietnamese == true) {
        return track!.isAutoDubbed ? 2 : 3;
      }
      return track?.isDefault == true ? 1 : 0;
    }

    int byBitrate(StreamFormat a, StreamFormat b) =>
        (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
    final audio = manifest.audioStreams.where((a) => a.hasDirectUrl).toList()
      ..sort((a, b) {
        final rank = audioRank(b).compareTo(audioRank(a));
        return rank == 0 ? byBitrate(a, b) : rank;
      });

    String codecs(StreamFormat format) =>
        (format.codecs.isEmpty
                ? StreamFormat.extractCodecs(format.mimeType)
                : format.codecs)
            .toLowerCase();

    final mp4Audio = audio.where((a) {
      final codec = codecs(a);
      return a.mimeType.startsWith('audio/mp4') &&
          (codec.isEmpty || codec.startsWith('mp4a.40'));
    }).firstOrNull;
    final opusAudio = audio
        .where(
          (a) => a.mimeType.startsWith('audio/webm') && codecs(a) == 'opus',
        )
        .firstOrNull;

    int videoRank(StreamFormat format) {
      final codec = codecs(format);
      if (format.mimeType.startsWith('video/mp4') && mp4Audio != null) {
        if (codec.startsWith('avc1') || codec.startsWith('avc3')) return 4;
        if (codec.startsWith('hev1') || codec.startsWith('hvc1')) return 3;
        if (androidSdk >= 34 && codec.startsWith('av01')) return 2;
      }
      if (androidSdk >= 29 &&
          opusAudio != null &&
          format.mimeType.startsWith('video/webm') &&
          (codec.startsWith('vp9') || codec.startsWith('vp09'))) {
        return 1;
      }
      return 0;
    }

    final adaptive = <int, StreamFormat>{};
    for (final format in manifest.videoStreams) {
      final height = format.height;
      if (!format.hasDirectUrl || height == null || height < 720) continue;
      final rank = videoRank(format);
      if (rank == 0) continue;
      final existing = adaptive[height];
      if (existing == null ||
          rank > videoRank(existing) ||
          rank == videoRank(existing) && byBitrate(format, existing) < 0) {
        adaptive[height] = format;
      }
    }
    final progressive = <(String, String), DownloadOption>{};
    for (final format in manifest.progressiveStreams) {
      if (!format.hasDirectUrl) continue;
      final option = DownloadOption(format);
      final key = (option.quality, option.extension);
      final existing = progressive[key];
      if (existing == null || byBitrate(format, existing.format) < 0) {
        progressive[key] = option;
      }
    }
    return [
      ...[
        for (final format in adaptive.values)
          DownloadOption(
            format,
            audio: format.mimeType.startsWith('video/mp4')
                ? mp4Audio
                : opusAudio,
          ),
        ...progressive.values,
      ]..sort((a, b) => (b.format.height ?? 0).compareTo(a.format.height ?? 0)),
      for (final format in audio) DownloadOption(format, isAudioOnly: true),
    ];
  }
}
