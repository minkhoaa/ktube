import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../innertube/innertube_client.dart';
import '../innertube/innertube_context.dart';
import '../innertube/models/stream_manifest.dart';
import '../innertube/models/video_item.dart';
import '../storage/downloads_store.dart';
import 'download_task.dart';

class KtuberDownloaderService {
  /// 2 MB bounded chunks avoid GGC open-ended `Range: bytes=0-` throttling
  /// (0.7 MB/s cap) and HTTP 403 rejections.
  static const int defaultChunkSizeBytes = 2 * 1024 * 1024;
  static final RegExp _rangeParamRegex = RegExp(r'([?&])range=[^&]*');
  static final RegExp _rnParamRegex = RegExp(r'([?&])rn=[^&]*');
  static final RegExp _contentRangeTotalRegex = RegExp(r'/(\d+)$');

  final DownloadsStore _store;
  final http.Client _httpClient;
  final InnertubeClient? _innertubeClient;
  final int _chunkSizeBytes;
  final Future<Directory> Function() _directoryProvider;

  final Map<String, StreamSubscription<List<int>>> _activeSubscriptions = {};
  final Map<String, Completer<void>> _activeCompleters = {};
  final Map<String, Future<void>> _activeFutures = {};
  final Set<String> _cancelledTaskIds = {};
  int _lastTaskMillis = 0;

  KtuberDownloaderService({
    required DownloadsStore store,
    http.Client? httpClient,
    InnertubeClient? innertubeClient,
    int chunkSizeBytes = defaultChunkSizeBytes,
    Future<Directory> Function()? directoryProvider,
  }) : _store = store,
       _httpClient = httpClient ?? http.Client(),
       _innertubeClient = innertubeClient,
       _chunkSizeBytes =
           chunkSizeBytes > 0 ? chunkSizeBytes : defaultChunkSizeBytes,
       _directoryProvider = directoryProvider ?? getApplicationDocumentsDirectory;

  /// Builds a bounded `&range=start-end` URI without mangling percent-encoded
  /// YouTube signature query parameters.
  static Uri buildChunkUri(
    String rawUrl,
    int start,
    int end, {
    int? requestNumber,
  }) {
    var updated = rawUrl;
    if (_rangeParamRegex.hasMatch(updated)) {
      updated = updated.replaceFirstMapped(
        _rangeParamRegex,
        (m) => '${m.group(1)}range=$start-$end',
      );
    } else {
      final sep = updated.contains('?') ? '&' : '?';
      updated = '$updated${sep}range=$start-$end';
    }

    if (requestNumber != null) {
      if (_rnParamRegex.hasMatch(updated)) {
        updated = updated.replaceFirstMapped(
          _rnParamRegex,
          (m) => '${m.group(1)}rn=$requestNumber',
        );
      } else {
        updated = '$updated&rn=$requestNumber';
      }
    }

    return Uri.parse(updated);
  }

  static int? extractContentLengthFromUrl(String url) {
    try {
      final raw = Uri.parse(url).queryParameters['clen'];
      if (raw == null) return null;
      final parsed = int.tryParse(raw);
      return (parsed != null && parsed > 0) ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  static String _userAgentForStreamUrl(String url) {
    try {
      final clientParam = Uri.parse(url).queryParameters['c']?.toUpperCase();
      switch (clientParam) {
        case 'IOS':
          return InnertubeContext.iosUserAgent;
        case 'ANDROID_VR':
          return InnertubeContext.androidVrUserAgent;
        case 'WEB':
          return InnertubeContext.webUserAgent;
      }
    } catch (_) {}
    return InnertubeContext.androidUserAgent;
  }

  static String resolveFileExtension(
    StreamFormat format, {
    required bool isAudioOnly,
  }) {
    final mime = format.mimeType.toLowerCase();
    if (mime.contains('webm')) {
      return 'webm';
    }
    if (isAudioOnly) {
      return 'm4a';
    }
    return 'mp4';
  }

  Future<DownloadTask> startDownload({
    required VideoItem video,
    required StreamFormat format,
    required bool isAudioOnly,
    void Function(DownloadTask)? onProgress,
  }) async {
    final ext = resolveFileExtension(format, isAudioOnly: isAudioOnly);
    final safeVideoId = video.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final started = DateTime.now().toUtc();
    final dir = await _directoryProvider();
    final downloadDir = Directory('${dir.path}/downloads');
    if (!await downloadDir.exists()) {
      await downloadDir.create(recursive: true);
    }
    // A repeated format must never truncate an existing download, including
    // after a restart. Reserve a distinct ID and file before publishing either.
    late String taskId;
    late File output;
    while (true) {
      _lastTaskMillis = math.max(
        started.millisecondsSinceEpoch,
        _lastTaskMillis + 1,
      );
      taskId = 'dl_${safeVideoId}_${format.itag}_$_lastTaskMillis';
      if (await _store.getDownload(taskId) != null) continue;
      output = File('${downloadDir.path}/$taskId.$ext');
      try {
        await output.create(exclusive: true);
        break;
      } on PathExistsException {
        continue;
      }
    }
    final initialTotal =
        format.contentLength ?? extractContentLengthFromUrl(format.url) ?? 0;

    final task = DownloadTask(
      id: taskId,
      videoId: video.id,
      title: video.title,
      author: video.author,
      thumbnailUrl: video.thumbnailUrl,
      quality:
          format.qualityLabel ??
          (isAudioOnly ? 'Audio ${ext.toUpperCase()}' : 'Standard'),
      isAudioOnly: isAudioOnly,
      totalBytes: initialTotal,
      downloadedBytes: 0,
      status: DownloadStatus.downloading,
      localPath: output.path,
      createdAt: started,
    );

    try {
      await _store.saveDownload(task);
    } catch (_) {
      await output.delete().catchError((_) => output);
      rethrow;
    }
    onProgress?.call(task);

    final future = _executeChunkedDownload(
      task: task,
      format: format,
      destinationPath: output.path,
      onProgress: onProgress,
    );
    _activeFutures[taskId] = future;
    unawaited(
      future.whenComplete(() {
        _activeFutures.remove(taskId);
        _activeSubscriptions.remove(taskId);
        _activeCompleters.remove(taskId);
        _cancelledTaskIds.remove(taskId);
      }),
    );

    return task;
  }

  /// Resolves a stream via [InnertubeClient] and downloads it using bounded
  /// 2 MB `&range=start-end` chunks.
  Future<DownloadTask> startDownloadByVideoId({
    required VideoItem video,
    required bool isAudioOnly,
    int? preferredQualityHeight,
    void Function(DownloadTask)? onProgress,
  }) async {
    final ownsClient = _innertubeClient == null;
    final client = _innertubeClient ?? InnertubeClient(httpClient: _httpClient);
    final StreamManifest manifest;
    try {
      manifest = await client.getPlayerManifest(video.id);
    } finally {
      if (ownsClient) {
        client.dispose();
      }
    }

    StreamFormat? selected;
    if (isAudioOnly) {
      final audioCandidates = manifest.audioStreams
          .where((a) => a.url.isNotEmpty)
          .toList();
      final viTrack = manifest.findVietnameseAudioTrack();
      if (viTrack != null) {
        final viMatches = audioCandidates
            .where((a) => a.audioTrack?.id == viTrack.id)
            .toList();
        if (viMatches.isNotEmpty) {
          viMatches.sort((a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0));
          selected = viMatches.first;
        }
      }
      if (selected == null && audioCandidates.isNotEmpty) {
        audioCandidates.sort(
          (a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0),
        );
        selected = audioCandidates.first;
      }
    } else {
      // Only select muxed progressive streams (Video + Audio) — never fall back
      // to adaptive video-only streams which produce silent .mp4 files.
      final candidates = manifest.progressiveStreams
          .where((f) => f.url.isNotEmpty)
          .toList();
      if (candidates.isNotEmpty) {
        candidates.sort((a, b) {
          final byHeight = (b.height ?? 0).compareTo(a.height ?? 0);
          if (byHeight != 0) return byHeight;
          return (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
        });
        if (preferredQualityHeight != null && preferredQualityHeight > 0) {
          selected = candidates.firstWhere(
            (f) => (f.height ?? 0) <= preferredQualityHeight,
            orElse: () => candidates.last,
          );
        } else {
          selected = candidates.first;
        }
      }
    }

    if (selected == null || selected.url.isEmpty) {
      throw Exception('No downloadable format found for ${video.id}');
    }

    return startDownload(
      video: video,
      format: selected,
      isAudioOnly: isAudioOnly,
      onProgress: onProgress,
    );
  }

  /// Awaits completion of an active download task (useful in tests & queues).
  Future<void>? waitForDownload(String taskId) => _activeFutures[taskId];

  Future<void> _executeChunkedDownload({
    required DownloadTask task,
    required StreamFormat format,
    required String destinationPath,
    void Function(DownloadTask)? onProgress,
  }) async {
    final file = File(destinationPath);
    final sink = file.openWrite();

    var currentTask = task;
    var activeUrl = format.url;
    var totalLength = task.totalBytes;
    var offset = 0;
    var requestNumber = 0;
    var hasRefreshedUrl = false;
    var lastUpdateMs = DateTime.now().millisecondsSinceEpoch;

    try {
      while (!_cancelledTaskIds.contains(task.id)) {
        final end =
            totalLength > 0
                ? math.min(offset + _chunkSizeBytes - 1, totalLength - 1)
                : offset + _chunkSizeBytes - 1;
        final expectedChunkLen = end - offset + 1;
        final chunkUri = buildChunkUri(
          activeUrl,
          offset,
          end,
          requestNumber: requestNumber,
        );

        final request = http.Request('GET', chunkUri);
        request.headers['User-Agent'] = _userAgentForStreamUrl(activeUrl);
        request.headers['Accept-Encoding'] = 'identity';

        final response = await _httpClient.send(request);

        if (_cancelledTaskIds.contains(task.id)) {
          await response.stream.drain<void>().catchError((_) {});
          break;
        }

        // Refresh expired URL once on 403/410 when InnertubeClient is available
        if ((response.statusCode == 403 || response.statusCode == 410) &&
            !hasRefreshedUrl &&
            _innertubeClient != null) {
          await response.stream.drain<void>().catchError((_) {});
          hasRefreshedUrl = true;
          final refreshed = await _tryRefreshFormatUrl(
            task.videoId,
            format.itag,
          );
          if (refreshed != null && refreshed.isNotEmpty) {
            activeUrl = refreshed;
            if (totalLength == 0) {
              totalLength = extractContentLengthFromUrl(activeUrl) ?? 0;
            }
            continue;
          }
        }

        if (response.statusCode != 200 && response.statusCode != 206) {
          await response.stream.drain<void>().catchError((_) {});
          throw HttpException(
            'Chunk download failed with HTTP ${response.statusCode}',
            uri: chunkUri,
          );
        }

        // Discover total size from Content-Range header if unknown
        if (totalLength == 0) {
          final contentRange = response.headers['content-range'];
          if (contentRange != null) {
            final match = _contentRangeTotalRegex.firstMatch(contentRange);
            if (match != null) {
              totalLength = int.tryParse(match.group(1)!) ?? 0;
            }
          }
          if (totalLength > 0) {
            currentTask = currentTask.copyWith(totalBytes: totalLength);
            await _store.saveDownload(currentTask);
            if (!_cancelledTaskIds.contains(task.id)) {
              onProgress?.call(currentTask);
            }
          }
        }

        int chunkBytesRead = 0;
        final completer = Completer<void>();
        _activeCompleters[task.id] = completer;

        late final StreamSubscription<List<int>> sub;
        sub = response.stream.listen(
          (chunk) {
            if (_cancelledTaskIds.contains(task.id)) {
              unawaited(sub.cancel());
              if (!completer.isCompleted) completer.complete();
              return;
            }
            sink.add(chunk);
            chunkBytesRead += chunk.length;
            final receivedTotal = offset + chunkBytesRead;

            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (nowMs - lastUpdateMs >= 350 ||
                (totalLength > 0 && receivedTotal >= totalLength)) {
              lastUpdateMs = nowMs;
              currentTask = currentTask.copyWith(
                downloadedBytes: receivedTotal,
                totalBytes: totalLength,
              );
              // Report live progress to UI without overlapping async disk writes;
              // durable storage is awaited cleanly at chunk boundaries & completion.
              onProgress?.call(currentTask);
            }
          },
          onDone: () {
            if (!completer.isCompleted) completer.complete();
          },
          onError: (Object err, StackTrace st) {
            if (!completer.isCompleted) completer.completeError(err, st);
          },
          cancelOnError: true,
        );

        _activeSubscriptions[task.id] = sub;
        if (_cancelledTaskIds.contains(task.id)) {
          _activeSubscriptions.remove(task.id);
          unawaited(sub.cancel());
          if (!completer.isCompleted) completer.complete();
        }
        await completer.future;
        _activeSubscriptions.remove(task.id);
        _activeCompleters.remove(task.id);

        if (_cancelledTaskIds.contains(task.id)) {
          break;
        }

        offset += chunkBytesRead;
        requestNumber++;

        currentTask = currentTask.copyWith(
          downloadedBytes: offset,
          totalBytes: totalLength > 0 ? totalLength : offset,
        );
        await _store.saveDownload(currentTask);
        if (!_cancelledTaskIds.contains(task.id)) onProgress?.call(currentTask);

        // Stop on EOF
        if (chunkBytesRead == 0) break;
        if (totalLength > 0 && offset >= totalLength) break;
        if (totalLength == 0 && chunkBytesRead < expectedChunkLen) break;
      }

      if (!_cancelledTaskIds.contains(task.id)) await sink.flush();
      await sink.close();
      // Cancellation may have arrived during either the flush or close.
      if (_cancelledTaskIds.contains(task.id)) {
        await file.delete().catchError((_) => file);
        return;
      }

      currentTask = currentTask.copyWith(
        downloadedBytes: offset,
        totalBytes: totalLength > 0 ? totalLength : offset,
        status: DownloadStatus.completed,
      );
      await _store.saveDownload(currentTask);
      if (!_cancelledTaskIds.contains(task.id)) onProgress?.call(currentTask);
    } catch (_) {
      await sink.close().catchError((_) {});
      if (await file.exists()) {
        await file.delete().catchError((_) => file);
      }
      if (!_cancelledTaskIds.contains(task.id)) {
        final failedTask = currentTask.copyWith(status: DownloadStatus.failed);
        // A failed registry write may itself have triggered this cleanup.
        try {
          await _store.saveDownload(failedTask);
        } on FileSystemException {
          // Keep the previous registry intact and report failure to the UI.
        }
        if (!_cancelledTaskIds.contains(task.id)) onProgress?.call(failedTask);
      }
    }
  }

  Future<String?> _tryRefreshFormatUrl(String videoId, int itag) async {
    try {
      final manifest = await _innertubeClient!.getPlayerManifestWithOptions(
        videoId,
        forceRefresh: true,
      );
      for (final f in [
        ...manifest.videoStreams,
        ...manifest.audioStreams,
        ...manifest.progressiveStreams,
      ]) {
        if (f.itag == itag && f.url.isNotEmpty) {
          return f.url;
        }
      }
    } catch (_) {}
    return null;
  }

  void cancelDownload(String taskId) {
    _cancelledTaskIds.add(taskId);
    final sub = _activeSubscriptions.remove(taskId);
    if (sub != null) {
      unawaited(sub.cancel());
    }
    final completer = _activeCompleters.remove(taskId);
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}

final downloaderServiceProvider = Provider<KtuberDownloaderService>((ref) {
  final store = ref.watch(downloadsStoreProvider);
  final innertube = InnertubeClient();
  ref.onDispose(innertube.dispose);
  return KtuberDownloaderService(
    store: store,
    innertubeClient: innertube,
  );
});
