import 'download_option.dart';

enum DownloadStatus { pending, downloading, paused, completed, failed }

class DownloadTask {
  final String id;
  final String videoId;
  final String title;
  final String author;
  final String? thumbnailUrl;
  final String quality;
  final bool isAudioOnly;
  final int totalBytes;
  final int downloadedBytes;
  final DownloadStatus status;
  final String? localPath;
  final int? itag;
  final int? videoItag;
  final int? audioItag;
  final String? audioTrackId;
  final int? audioBitrate;
  final int? adaptiveAudioItag;
  final int? videoTotalBytes;
  final int? audioTotalBytes;
  final String? replacesId;
  final String? errorMessage;
  final DateTime? _createdAt;

  const DownloadTask({
    required this.id,
    required this.videoId,
    required this.title,
    this.author = '',
    this.thumbnailUrl,
    required this.quality,
    this.isAudioOnly = false,
    this.totalBytes = 0,
    this.downloadedBytes = 0,
    this.status = DownloadStatus.pending,
    this.localPath,
    this.itag,
    this.videoItag,
    this.audioItag,
    this.audioTrackId,
    this.audioBitrate,
    this.adaptiveAudioItag,
    this.videoTotalBytes,
    this.audioTotalBytes,
    this.replacesId,
    this.errorMessage,
    DateTime? createdAt,
  }) : _createdAt = createdAt;

  static final _taskId = RegExp(
    r'^dl_([a-zA-Z0-9_-]+)_[0-9]+_([1-9][0-9]{12})$',
  );
  static final _unsafeVideoChar = RegExp(r'[^a-zA-Z0-9_-]');

  DateTime? get createdAt {
    if (_createdAt != null) return _createdAt;
    final match = _taskId.firstMatch(id);
    if (match == null ||
        match[1] != videoId.replaceAll(_unsafeVideoChar, '_')) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(
      int.parse(match[2]!),
      isUtc: true,
    );
  }

  static int compareNewestFirst(DownloadTask a, DownloadTask b) {
    final left = a.createdAt;
    final right = b.createdAt;
    if (left == null && right != null) return 1;
    if (left != null && right == null) return -1;
    if (left != null && right != null) {
      final order = right.compareTo(left);
      if (order != 0) return order;
    }
    return a.id.compareTo(b.id);
  }

  bool get hasKnownTotal =>
      totalBytes > 0 &&
      (!isAdaptive || (videoTotalBytes ?? 0) > 0 && (audioTotalBytes ?? 0) > 0);

  double get progressPercentage {
    if (!hasKnownTotal) return 0.0;
    final p = downloadedBytes / totalBytes;
    return p > 1.0 ? 1.0 : (p < 0.0 ? 0.0 : p);
  }

  bool get isAdaptive =>
      !isAudioOnly && (adaptiveAudioItag != null || audioItag != null);

  DownloadStreamIdentity? get streamIdentity {
    final hasVideo = (videoItag ?? 0) > 0;
    final hasAudio = (audioItag ?? 0) > 0;
    if (isAudioOnly
        ? !hasAudio || videoItag != null
        : !hasVideo || (isAdaptive && !hasAudio)) {
      return null;
    }
    return (
      videoItag: videoItag,
      audioItag: audioItag,
      audioTrackId: audioTrackId,
      audioBitrate: audioBitrate,
    );
  }

  List<String> get partialSuffixes =>
      isAdaptive ? const ['.video.part', '.audio.part'] : const ['.part'];

  bool get isCompleted => status == DownloadStatus.completed;

  String get formattedDownloadedSize => _formatBytes(downloadedBytes);
  String get formattedTotalSize => _formatBytes(totalBytes);

  static String _formatBytes(int bytes) {
    if (bytes >= 1073741824) {
      return '${(bytes / 1073741824).toStringAsFixed(1)} GB';
    } else if (bytes >= 1048576) {
      return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    } else if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  DownloadTask copyWith({
    String? id,
    String? videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    String? quality,
    bool? isAudioOnly,
    int? totalBytes,
    int? downloadedBytes,
    DownloadStatus? status,
    String? localPath,
    int? itag,
    int? videoItag,
    int? audioItag,
    String? audioTrackId,
    int? audioBitrate,
    int? adaptiveAudioItag,
    int? videoTotalBytes,
    int? audioTotalBytes,
    String? replacesId,
    String? errorMessage,
    DateTime? createdAt,
  }) {
    return DownloadTask(
      id: id ?? this.id,
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      author: author ?? this.author,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      quality: quality ?? this.quality,
      isAudioOnly: isAudioOnly ?? this.isAudioOnly,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      status: status ?? this.status,
      localPath: localPath ?? this.localPath,
      itag: itag ?? this.itag,
      videoItag: videoItag ?? this.videoItag,
      audioItag: audioItag ?? this.audioItag,
      audioTrackId: audioTrackId ?? this.audioTrackId,
      audioBitrate: audioBitrate ?? this.audioBitrate,
      adaptiveAudioItag: adaptiveAudioItag ?? this.adaptiveAudioItag,
      videoTotalBytes: videoTotalBytes ?? this.videoTotalBytes,
      audioTotalBytes: audioTotalBytes ?? this.audioTotalBytes,
      replacesId: replacesId ?? this.replacesId,
      errorMessage: errorMessage ?? (status == null ? this.errorMessage : null),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'videoId': videoId,
      'title': title,
      'author': author,
      'thumbnailUrl': thumbnailUrl,
      'quality': quality,
      'isAudioOnly': isAudioOnly,
      'totalBytes': totalBytes,
      'downloadedBytes': downloadedBytes,
      'status': status.name,
      'localPath': localPath,
      'itag': itag,
      'videoItag': videoItag,
      'audioItag': audioItag,
      'audioTrackId': audioTrackId,
      'audioBitrate': audioBitrate,
      'adaptiveAudioItag': adaptiveAudioItag,
      'videoTotalBytes': videoTotalBytes,
      'audioTotalBytes': audioTotalBytes,
      'replacesId': replacesId,
      'errorMessage': errorMessage,
      'createdAt': createdAt?.toIso8601String(),
    };
  }

  factory DownloadTask.fromMap(Map<String, dynamic> map) {
    final timestamp = map['createdAt'];
    return DownloadTask(
      id: map['id'] as String? ?? '',
      videoId: map['videoId'] as String? ?? '',
      title: map['title'] as String? ?? '',
      author: map['author'] as String? ?? '',
      thumbnailUrl: map['thumbnailUrl'] as String?,
      quality: map['quality'] as String? ?? '',
      isAudioOnly: map['isAudioOnly'] as bool? ?? false,
      totalBytes: map['totalBytes'] as int? ?? 0,
      downloadedBytes: map['downloadedBytes'] as int? ?? 0,
      status: DownloadStatus.values.firstWhere(
        (e) => e.name == map['status'],
        orElse: () => DownloadStatus.pending,
      ),
      localPath: map['localPath'] as String?,
      itag: map['itag'] as int?,
      videoItag: map['videoItag'] as int?,
      audioItag: map['audioItag'] as int?,
      audioTrackId: map['audioTrackId'] as String?,
      audioBitrate: map['audioBitrate'] as int?,
      adaptiveAudioItag: map['adaptiveAudioItag'] as int?,
      videoTotalBytes: map['videoTotalBytes'] as int?,
      audioTotalBytes: map['audioTotalBytes'] as int?,
      replacesId: map['replacesId'] as String?,
      errorMessage: map['errorMessage'] as String?,
      createdAt: timestamp is String ? DateTime.tryParse(timestamp) : null,
    );
  }
}
