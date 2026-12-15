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

class _Transfer {
  _Transfer(this.task, this.onProgress, {this.restart = false});

  DownloadTask task;
  final void Function(DownloadTask)? onProgress;
  final bool restart;
  final done = Completer<void>();
  Completer<void>? abort;
  bool stopped = false;
  StreamIterator<List<int>>? body;
  bool running = false;
  bool ready = false;
  bool cancelled = false;

  void interrupt() {
    stopped = true;
    abort?.complete();
    abort = null;
    unawaited(body?.cancel());
  }
}

class KtuberDownloaderService {
  /// 2 MB bounded chunks avoid GGC open-ended `Range: bytes=0-` throttling
  /// (0.7 MB/s cap) and HTTP 403 rejections.
  static const int defaultChunkSizeBytes = 2 * 1024 * 1024;
  static final RegExp _rangeParamRegex = RegExp(r'([?&])range=[^&]*');
  static final RegExp _rnParamRegex = RegExp(r'([?&])rn=[^&]*');
  static final _range = RegExp(
    r'^bytes (\d+)-(\d+)/(\d+)$',
    caseSensitive: false,
  );
  static const _timeout = Duration(seconds: 30);

  final DownloadsStore _store;
  final http.Client _httpClient;
  final InnertubeClient? _innertubeClient;
  final int _chunkSizeBytes;
  final Future<Directory> Function() _directoryProvider;

  final _jobs = <String, _Transfer>{};
  final _formats = <String, StreamFormat>{};
  int _running = 0;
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
       _chunkSizeBytes = chunkSizeBytes > 0
           ? chunkSizeBytes
           : defaultChunkSizeBytes,
       _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory;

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
    if (await FileSystemEntity.isLink(downloadDir.path)) {
      throw const FileSystemException('Invalid download directory');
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
        if (await FileSystemEntity.type(output.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          continue;
        }
        await File('${output.path}.part').create(exclusive: true);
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
      itag: format.itag,
      audioTrackId: format.audioTrack?.id,
      localPath: output.path,
      createdAt: started,
    );

    _formats[taskId] = format;
    try {
      return await _enqueue(_Transfer(task, onProgress));
    } catch (_) {
      _formats.remove(taskId);
      final part = File('${output.path}.part');
      await part.delete().catchError((_) => part);
      rethrow;
    }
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
      manifest = await client.getPlayerManifest(video.id).timeout(_timeout);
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

  bool isActive(String taskId) => _jobs.containsKey(taskId);

  Future<void>? waitForDownload(String taskId) => _jobs[taskId]?.done.future;

  Future<DownloadTask> _enqueue(_Transfer job) async {
    final id = job.task.id;
    if (isActive(id)) throw StateError('Download is already active');
    _jobs[id] = job;
    job.running = _running < 2;
    if (job.running) _running++;
    final initial = job.task = job.task.copyWith(
      status: job.running ? DownloadStatus.downloading : DownloadStatus.pending,
    );
    try {
      await _store.saveDownload(initial);
    } catch (_) {
      _finish(job);
      rethrow;
    }
    job.onProgress?.call(initial);
    job.ready = true;
    if (job.running) {
      unawaited(_run(job));
    } else {
      _pump();
    }
    return initial;
  }

  void _pump() {
    for (final job in _jobs.values) {
      if (!job.ready || job.running) continue;
      if (_running >= 2 && !job.stopped) continue;
      job.running = true;
      _running++;
      unawaited(_run(job));
    }
  }

  void _finish(_Transfer job) {
    if (job.running) _running--;
    _jobs.remove(job.task.id);
    job.done.complete();
    _pump();
  }

  Future<void> pauseDownload(String taskId) async {
    final job = _jobs[taskId];
    if (job == null) return;
    job.interrupt();
    _pump();
    await job.done.future;
  }

  Future<void> cancelDownload(String taskId) async {
    _formats.remove(taskId);
    final job = _jobs[taskId];
    if (job == null) return;
    job.cancelled = true;
    job.interrupt();
    _pump();
    await job.done.future;
  }

  Future<void> resumeDownload(
    String taskId, {
    void Function(DownloadTask)? onProgress,
  }) => _restart(taskId, false, onProgress);

  Future<void> retryDownload(
    String taskId, {
    void Function(DownloadTask)? onProgress,
  }) => _restart(taskId, true, onProgress);

  Future<void> _restart(
    String id,
    bool retry,
    void Function(DownloadTask)? onProgress,
  ) async {
    final task = await _store.getDownload(id);
    if (task == null || isActive(id)) return;
    if (retry
        ? !(task.status == DownloadStatus.failed || task.isCompleted)
        : task.status != DownloadStatus.paused) {
      return;
    }
    final dir = await _directoryProvider();
    final root = Directory('${dir.path}/downloads');
    await root.create(recursive: true);
    final target = task.localPath;
    if (await FileSystemEntity.isLink(root.path) ||
        !RegExp(r'^[\w-]+$').hasMatch(id)) {
      throw const FileSystemException('Invalid download path');
    }
    // Never append to an arbitrary registry path or a shared legacy file.
    final owned =
        target != null &&
        File(target).parent.path == root.path &&
        RegExp(r'^[\w-]+\.(mp4|webm|m4a)$').hasMatch(target.split('/').last);
    if (!retry && !owned) {
      throw const FileSystemException('Invalid partial file');
    }
    final path = owned
        ? target
        : '${root.path}/$id.${task.isAudioOnly ? 'm4a' : 'mp4'}';
    final part = File('$path.part');
    final finalFile = File(path);
    if (await FileSystemEntity.isLink(part.path) ||
        await FileSystemEntity.isLink(path)) {
      throw const FileSystemException('Invalid download link');
    }
    if ((await _store.getAllDownloads()).any(
      (other) =>
          other.id != id &&
          (other.localPath == path || other.localPath == part.path),
    )) {
      throw const FileSystemException('Shared download path');
    }
    if (await finalFile.exists()) {
      if (retry || await part.exists()) {
        throw const FileSystemException('Download path in use');
      }
      // Before .part files, interrupted transfers wrote directly to the target.
      await finalFile.rename(part.path);
    }
    final offset = retry || !await part.exists() ? 0 : await part.length();
    if (task.totalBytes > 0 && offset > task.totalBytes) {
      throw const FileSystemException('Partial file exceeds expected length');
    }
    await _enqueue(
      _Transfer(
        task.copyWith(localPath: path, downloadedBytes: offset),
        onProgress,
        restart: retry,
      ),
    );
  }

  Future<void> _publish(
    _Transfer job,
    DownloadStatus status, {
    String? error,
  }) async {
    job.task = job.task.copyWith(status: status, errorMessage: error);
    await _store.saveDownload(job.task);
    if (!job.cancelled) job.onProgress?.call(job.task);
  }

  Future<void> _run(_Transfer job) async {
    final id = job.task.id;
    final file = File('${job.task.localPath}.part');
    try {
      if (!job.stopped && job.task.status == DownloadStatus.pending) {
        await _publish(job, DownloadStatus.downloading);
      }
      if (!job.stopped) {
        final format = _formats[id] ?? await _refresh(job.task);
        if (!job.stopped) {
          _formats[id] = format;
          await _download(job, file, format);
        }
      }
      if (job.cancelled) return;
      if (job.stopped) {
        final length = await file.exists() ? await file.length() : 0;
        job.task = job.task.copyWith(downloadedBytes: length);
        await _publish(job, DownloadStatus.paused);
        return;
      }
      final expected = job.task.totalBytes;
      if (expected <= 0 || await file.length() != expected) {
        throw const HttpException('Độ dài tệp không khớp.');
      }
      if (job.cancelled) return;
      if (await File(job.task.localPath!).exists()) {
        throw const FileSystemException('Download path in use');
      }
      final target = await file.rename(job.task.localPath!);
      try {
        await _publish(job, DownloadStatus.completed);
        _formats.remove(id);
      } catch (_) {
        // A failed registry commit must not strand a target blocking retry.
        await target.rename(file.path);
        rethrow;
      }
    } catch (error) {
      if (job.cancelled) return;
      final message = switch (error) {
        TimeoutException() => 'Kết nối quá thời gian chờ.',
        HttpException() => error.message,
        FileSystemException() => 'Không thể lưu tệp tải xuống.',
        _ => 'Tải thất bại. Vui lòng thử lại.',
      };
      try {
        await _publish(job, DownloadStatus.failed, error: message);
      } catch (_) {
        // A failed registry write can itself have caused the transfer failure.
        if (!job.cancelled) job.onProgress?.call(job.task);
      }
    } finally {
      if (job.cancelled) await file.delete().catchError((_) => file);
      _finish(job);
    }
  }

  Future<StreamFormat> _refresh(DownloadTask task) async {
    final client = _innertubeClient ?? InnertubeClient(httpClient: _httpClient);
    final StreamManifest manifest;
    try {
      manifest = await client
          .getPlayerManifestWithOptions(task.videoId, forceRefresh: true)
          .timeout(_timeout);
    } finally {
      if (_innertubeClient == null) client.dispose();
    }
    final match = RegExp(r'^dl_.+_(\d+)_\d+$').firstMatch(task.id);
    final itag = task.itag ?? int.tryParse(match?[1] ?? '');
    final formats = task.isAudioOnly
        ? manifest.audioStreams
        : manifest.progressiveStreams;
    for (final format in formats) {
      if (format.url.isEmpty) continue;
      if (itag != null
          ? format.itag != itag
          : task.downloadedBytes != 0 ||
                (!task.isAudioOnly && format.qualityLabel != task.quality)) {
        continue;
      }
      if (task.audioTrackId != null &&
          format.audioTrack?.id != task.audioTrackId) {
        continue;
      }
      return format;
    }
    throw const HttpException('Không tìm thấy định dạng tải xuống.');
  }

  Future<http.StreamedResponse?> _send(
    _Transfer job,
    Uri uri,
    String url,
  ) async {
    final abort = job.abort = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      uri,
      abortTrigger: abort.future,
    );
    request.headers['User-Agent'] = _userAgentForStreamUrl(url);
    request.headers['Accept-Encoding'] = 'identity';
    // Some clients do not implement AbortableRequest. Stop waiting for their
    // headers too, and close late responses without consuming their bodies.
    final response = _httpClient.send(request).then((response) async {
      if (abort.isCompleted) {
        await response.stream.listen(null).cancel();
        return null;
      }
      return response;
    });
    try {
      return await Future.any([
        response,
        abort.future.then((_) => null),
      ]).timeout(_timeout);
    } on TimeoutException {
      if (!abort.isCompleted) abort.complete();
      rethrow;
    } on http.RequestAbortedException {
      if (!job.stopped) rethrow;
      return null;
    } finally {
      job.abort = null;
    }
  }

  static ({int total, int? expected}) _validateResponse(
    http.StreamedResponse response, int start, int end, int total,
  ) {
    if (response.statusCode == 200 && start == 0) {
      return (total: total, expected: total > 0 ? total : response.contentLength);
    }
    if (response.statusCode != 206) {
      throw HttpException('Phản hồi HTTP ${response.statusCode} không hợp lệ.');
    }
    final range = _range.firstMatch(response.headers['content-range'] ?? '');
    if (range == null) {
      throw const HttpException('Thiếu Content-Range hợp lệ.');
    }
    final first = int.parse(range[1]!);
    final last = int.parse(range[2]!);
    final size = int.parse(range[3]!);
    if (first != start || last < first || last > end || last >= size ||
        (total > 0 && size != total)) {
      throw const HttpException('Content-Range không khớp.');
    }
    return (total: size, expected: last - first + 1);
  }

  Future<void> _download(_Transfer job, File file, StreamFormat format) async {
    var url = format.url;
    var total = job.task.totalBytes;
    void useFormat(StreamFormat selected) {
      final length =
          selected.contentLength ??
          extractContentLengthFromUrl(selected.url) ??
          0;
      if (length > 0) {
        if (total > 0 && length != total && job.task.downloadedBytes > 0) {
          throw const HttpException('Độ dài luồng đã thay đổi.');
        }
        total = length;
      }
      job.task = job.task.copyWith(
        itag: selected.itag,
        audioTrackId: selected.audioTrack?.id,
        totalBytes: total,
      );
      url = selected.url;
    }

    useFormat(format);
    final output = await file.open(
      mode: job.restart ? FileMode.write : FileMode.append,
    );
    try {
      var offset = await output.length();
      if (offset != job.task.downloadedBytes || (total > 0 && offset > total)) {
        throw const FileSystemException('Partial file changed');
      }
      var number = 0;
      var retries = 0;
      var refreshed = false;
      var checkpoint = offset;
      final clock = Stopwatch()..start();
      var savedAt = 0;
      var reportedAt = -350;
      while (!job.stopped && (total <= 0 || offset < total)) {
        final start = offset;
        final end = total > 0
            ? math.min(start + _chunkSizeBytes, total) - 1
            : start + _chunkSizeBytes - 1;
        final uri = buildChunkUri(url, start, end, requestNumber: number++);
        final response = await _send(job, uri, url);
        if (response == null) return;
        try {
          if (job.stopped) return;
          final code = response.statusCode;
          if ((code == 403 || code == 410) &&
              !refreshed &&
              (_innertubeClient != null || job.restart)) {
            refreshed = true;
            useFormat(await _refresh(job.task));
            continue;
          }
          final range = _validateResponse(response, start, end, total);
          total = range.total;
          final expected = range.expected;
          final body = job.body = StreamIterator(
            response.stream.timeout(_timeout),
          );
          while (!job.stopped && await body.moveNext()) {
            final bytes = body.current;
            if (job.stopped) return;
            if (bytes.isEmpty) continue;
            if (expected != null && offset + bytes.length > start + expected) {
              await output.truncate(start);
              job.task = job.task.copyWith(downloadedBytes: start);
              throw const HttpException('Dữ liệu vượt quá phạm vi yêu cầu.');
            }
            await output.writeFrom(bytes);
            offset += bytes.length;
            job.task = job.task.copyWith(
              downloadedBytes: offset,
              totalBytes: total,
            );
            final now = clock.elapsedMilliseconds;
            if (now - reportedAt >= 350 || offset == total) {
              reportedAt = now;
              job.onProgress?.call(job.task);
            }
            if (offset - checkpoint >= 8 * 1024 * 1024 ||
                now - savedAt >= 5000) {
              await output.flush();
              await _store.saveDownload(job.task);
              checkpoint = offset;
              savedAt = now;
            }
          }
          if (job.stopped) return;
          final count = offset - start;
          final firstChunk = code == 200 && total > count && count == end + 1;
          if (count == 0 ||
              (!firstChunk && expected != null && count < expected)) {
            // An incomplete response cannot prove the requested range. Retry
            // from its original boundary, never by appending an HTTP 200.
            await output.truncate(start);
            await output.setPosition(start);
            offset = start;
            job.task = job.task.copyWith(downloadedBytes: start);
            if (++retries > 2) {
              throw const HttpException('Tải xuống kết thúc quá sớm.');
            }
            continue;
          }
          retries = 0;
          // An exact bounded response without a total may only be chunk one.
          if (total <= 0 && count != end - start + 1) total = offset;
          job.task = job.task.copyWith(totalBytes: total);
        } finally {
          final body = job.body;
          job.body = null;
          if (body == null) {
            await response.stream.listen(null).cancel();
          } else {
            await body.cancel();
          }
        }
      }
      await output.flush();
    } finally {
      await output.close();
    }
  }
}

final downloaderServiceProvider = Provider<KtuberDownloaderService>((ref) {
  final store = ref.watch(downloadsStoreProvider);
  final innertube = InnertubeClient();
  ref.onDispose(innertube.dispose);
  return KtuberDownloaderService(store: store, innertubeClient: innertube);
});
