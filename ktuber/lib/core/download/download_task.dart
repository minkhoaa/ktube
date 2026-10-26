enum DownloadStatus {
  pending,
  downloading,
  paused,
  completed,
  failed,
}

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
  final DateTime createdAt;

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
    DateTime? createdAt,
  }) : createdAt = createdAt ?? const _DefaultDateTime();

  double get progressPercentage {
    if (totalBytes <= 0) return 0.0;
    final p = downloadedBytes / totalBytes;
    return p > 1.0 ? 1.0 : (p < 0.0 ? 0.0 : p);
  }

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
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory DownloadTask.fromMap(Map<String, dynamic> map) {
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
      createdAt: map['createdAt'] != null ? DateTime.tryParse(map['createdAt'] as String) : null,
    );
  }
}

class _DefaultDateTime implements DateTime {
  const _DefaultDateTime();
  @override
  dynamic noSuchMethod(Invocation invocation) => DateTime.now();
  @override
  String toIso8601String() => DateTime.now().toIso8601String();
}
