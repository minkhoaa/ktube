import 'audio_track.dart';
import 'caption_track.dart';

class ByteRange {
  final int start;
  final int end;

  const ByteRange({required this.start, required this.end});

  int get length => end >= start ? (end - start + 1) : 0;

  static int? _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static ByteRange? tryFromJson(dynamic json) {
    if (json is! Map) return null;
    final start = _parseInt(json['start']);
    final end = _parseInt(json['end']);
    if (start == null || end == null || start < 0 || end < start) return null;
    return ByteRange(start: start, end: end);
  }

  factory ByteRange.fromJson(Map<String, dynamic> json) {
    final start = _parseInt(json['start']) ?? 0;
    final end = _parseInt(json['end']) ?? 0;
    return ByteRange(start: start, end: end);
  }

  Map<String, dynamic> toJson() => {'start': start, 'end': end};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ByteRange &&
          runtimeType == other.runtimeType &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'ByteRange($start-$end)';
}

class StreamFormat {
  static final RegExp _codecsRegex = RegExp(r'codecs="([^"]+)"');

  final int itag;
  final String url;
  final String? signatureCipher;
  final String mimeType;
  final String codecs;
  final int? width;
  final int? height;
  final int? fps;
  final String? qualityLabel;
  final int? bitrate;
  final int? averageBitrate;
  final int? contentLength;
  final int? approxDurationMs;
  final ByteRange? initRange;
  final ByteRange? indexRange;
  final AudioTrack? audioTrack;

  const StreamFormat({
    required this.itag,
    required this.url,
    this.signatureCipher,
    required this.mimeType,
    this.codecs = '',
    this.width,
    this.height,
    this.fps,
    this.qualityLabel,
    this.bitrate,
    this.averageBitrate,
    this.contentLength,
    this.approxDurationMs,
    this.initRange,
    this.indexRange,
    this.audioTrack,
  });

  bool get isVideo => mimeType.startsWith('video/');
  bool get isAudio => mimeType.startsWith('audio/');
  bool get hasDirectUrl {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        !uri.queryParameters.containsKey('s');
  }

  static int? _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String extractCodecs(String mimeType) {
    final match = _codecsRegex.firstMatch(mimeType);
    return match?.group(1) ?? '';
  }

  factory StreamFormat.fromJson(Map<String, dynamic> json) {
    AudioTrack? track;
    final rawTrack = json['audioTrack'];
    if (rawTrack is Map) {
      track = AudioTrack.fromJson(Map<String, dynamic>.from(rawTrack));
    }

    final mimeType = json['mimeType'] as String? ?? '';
    final explicitCodecs = json['codecs'] as String?;
    final codecs =
        (explicitCodecs != null && explicitCodecs.isNotEmpty)
            ? explicitCodecs
            : extractCodecs(mimeType);

    final height = _parseInt(json['height']);
    final explicitQuality = json['qualityLabel'] as String?;
    final qualityLabel =
        (explicitQuality != null && explicitQuality.isNotEmpty)
            ? explicitQuality
            : (height != null && height > 0 ? '${height}p' : null);

    return StreamFormat(
      itag: _parseInt(json['itag']) ?? 0,
      url: json['url'] as String? ?? '',
      signatureCipher: json['signatureCipher'] as String? ?? json['cipher'] as String?,
      mimeType: mimeType,
      codecs: codecs,
      width: _parseInt(json['width']),
      height: height,
      fps: _parseInt(json['fps']),
      qualityLabel: qualityLabel,
      bitrate: _parseInt(json['bitrate']),
      averageBitrate: _parseInt(json['averageBitrate']),
      contentLength: _parseInt(json['contentLength']),
      approxDurationMs: _parseInt(json['approxDurationMs']),
      initRange: ByteRange.tryFromJson(json['initRange']),
      indexRange: ByteRange.tryFromJson(json['indexRange']),
      audioTrack: track,
    );
  }

  StreamFormat copyWith({
    int? itag,
    String? url,
    String? mimeType,
    String? codecs,
    int? width,
    int? height,
    int? fps,
    String? qualityLabel,
    int? bitrate,
    int? averageBitrate,
    int? contentLength,
    int? approxDurationMs,
    ByteRange? initRange,
    ByteRange? indexRange,
    AudioTrack? audioTrack,
  }) {
    return StreamFormat(
      itag: itag ?? this.itag,
      url: url ?? this.url,
      signatureCipher: signatureCipher,
      mimeType: mimeType ?? this.mimeType,
      codecs: codecs ?? this.codecs,
      width: width ?? this.width,
      height: height ?? this.height,
      fps: fps ?? this.fps,
      qualityLabel: qualityLabel ?? this.qualityLabel,
      bitrate: bitrate ?? this.bitrate,
      averageBitrate: averageBitrate ?? this.averageBitrate,
      contentLength: contentLength ?? this.contentLength,
      approxDurationMs: approxDurationMs ?? this.approxDurationMs,
      initRange: initRange ?? this.initRange,
      indexRange: indexRange ?? this.indexRange,
      audioTrack: audioTrack ?? this.audioTrack,
    );
  }
}

class StreamManifest {
  static const Duration defaultExpirySafetyMargin = Duration(minutes: 15);

  final String videoId;
  final String? title;
  final int? approxDurationMs;
  final bool isLive;
  final String? clientUsed;
  final int profileRevision;
  final String? hlsManifestUrl;
  final String? dashManifestUrl;
  final String? serverAbrStreamingUrl;
  final List<StreamFormat> videoStreams;
  final List<StreamFormat> audioStreams;
  final List<StreamFormat> progressiveStreams;
  final List<CaptionTrack> captionTracks;
  final String? storyboardSpec;
  final DateTime? fetchedAt;
  final DateTime? expiresAt;

  const StreamManifest({
    required this.videoId,
    required this.videoStreams,
    required this.audioStreams,
    required this.progressiveStreams,
    this.captionTracks = const [],
    this.storyboardSpec,
    this.title,
    this.approxDurationMs,
    this.isLive = false,
    this.clientUsed,
    this.profileRevision = 0,
    this.hlsManifestUrl,
    this.dashManifestUrl,
    this.serverAbrStreamingUrl,
    this.fetchedAt,
    this.expiresAt,
  });

  Duration get duration => Duration(milliseconds: approxDurationMs ?? 0);

  bool get hasPlayableStreams =>
      videoStreams.any((s) => s.hasDirectUrl) ||
      audioStreams.any((s) => s.hasDirectUrl) ||
      progressiveStreams.any((s) => s.hasDirectUrl) ||
      (hlsManifestUrl != null && hlsManifestUrl!.isNotEmpty) ||
      (dashManifestUrl != null && dashManifestUrl!.isNotEmpty);

  static DateTime? extractExpiryFromUrl(String url) {
    if (url.isEmpty) return null;
    try {
      final uri = Uri.parse(url);
      final rawExpire = uri.queryParameters['expire'];
      if (rawExpire == null) return null;
      final seconds = int.tryParse(rawExpire);
      if (seconds == null || seconds <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    } catch (_) {
      return null;
    }
  }

  static DateTime? extractEarliestExpiry(Iterable<StreamFormat> formats) {
    DateTime? earliest;
    for (final f in formats) {
      final exp = extractExpiryFromUrl(f.url);
      if (exp != null && (earliest == null || exp.isBefore(earliest))) {
        earliest = exp;
      }
    }
    return earliest;
  }

  bool isExpiredAt(
    DateTime now, {
    Duration safetyMargin = defaultExpirySafetyMargin,
  }) {
    final expiry =
        expiresAt ??
        extractEarliestExpiry([
          ...videoStreams,
          ...audioStreams,
          ...progressiveStreams,
        ]);
    if (expiry == null) return false;
    final cutoff = expiry.subtract(safetyMargin);
    return !now.toUtc().isBefore(cutoff.toUtc());
  }

  bool get isExpired => isExpiredAt(DateTime.now());

  AudioTrack? findVietnameseAudioTrack() {
    AudioTrack? fallbackAutoDubbed;
    for (final stream in audioStreams) {
      final track = stream.audioTrack;
      if (track != null && track.isVietnamese) {
        if (!track.isAutoDubbed) {
          return track;
        }
        fallbackAutoDubbed ??= track;
      }
    }
    return fallbackAutoDubbed;
  }

  List<AudioTrack> get uniqueAudioTracks {
    final seen = <String>{};
    final result = <AudioTrack>[];
    for (final stream in audioStreams) {
      final track = stream.audioTrack;
      if (track == null) continue;
      final key = track.id.isNotEmpty ? track.id : track.displayName;
      if (seen.add(key)) {
        result.add(track);
      }
    }
    return result;
  }

  List<String> get availableQualities {
    final heights = <int>{};
    for (final s in videoStreams) {
      if (s.height != null && s.height! > 0) {
        heights.add(s.height!);
      }
    }
    for (final s in progressiveStreams) {
      if (s.height != null && s.height! > 0) {
        heights.add(s.height!);
      }
    }
    final sorted = heights.toList()..sort((a, b) => b.compareTo(a));
    if (sorted.isEmpty) return const ['Auto'];
    return ['Auto', ...sorted.map((h) => '${h}p')];
  }
}
