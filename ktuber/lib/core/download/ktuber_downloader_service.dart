import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../innertube/innertube_client.dart';
import '../innertube/innertube_context.dart';
import '../innertube/models/stream_manifest.dart';
import '../innertube/models/video_item.dart';
import '../storage/downloads_store.dart';
import 'download_option.dart';
import 'download_task.dart';

typedef AdaptiveMux =
    Future<void> Function(
      String videoPath,
      String audioPath,
      String outputPath,
    );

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
  bool foreground = false;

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
  static const channel = MethodChannel('com.ktuber/downloader');

  final DownloadsStore _store;
  final http.Client _httpClient;
  final InnertubeClient? _innertubeClient;
  final int _chunkSizeBytes;
  final Future<Directory> Function() _directoryProvider;

  final _jobs = <String, _Transfer>{};
  final _formats = <String, DownloadOption>{};
  final _replacements = <String>{};
  final AdaptiveMux _mux;
  int _running = 0;
  int _lastTaskMillis = 0;

  KtuberDownloaderService({
    required DownloadsStore store,
    http.Client? httpClient,
    InnertubeClient? innertubeClient,
    int chunkSizeBytes = defaultChunkSizeBytes,
    Future<Directory> Function()? directoryProvider,
    AdaptiveMux? mux,
  }) : _store = store,
       _httpClient = httpClient ?? http.Client(),
       _innertubeClient = innertubeClient,
       _chunkSizeBytes = chunkSizeBytes > 0
           ? chunkSizeBytes
           : defaultChunkSizeBytes,
       _mux = mux ?? _nativeMux,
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
  }) => DownloadOption(format, isAudioOnly: isAudioOnly).extension;

  static Future<int> androidSdk() async {
    if (!Platform.isAndroid) return 24;
    try {
      return await channel.invokeMethod<int>('getAndroidSdk') ?? 24;
    } on MissingPluginException {
      return 24;
    } on PlatformException {
      return 24;
    }
  }

  static Future<void> _nativeMux(
    String videoPath,
    String audioPath,
    String outputPath,
  ) async {
    try {
      await channel.invokeMethod<void>('muxAdaptiveTracks', {
        'videoPath': videoPath,
        'audioPath': audioPath,
        'outputPath': outputPath,
      });
    } on MissingPluginException {
      throw const HttpException(
        'Thiết bị không hỗ trợ ghép video và âm thanh.',
      );
    } on PlatformException {
      throw const HttpException('Không thể ghép video và âm thanh.');
    }
  }

  Future<DownloadTask?> findCompletedDuplicate({
    required String videoId,
    required String quality,
    required bool isAudioOnly,
  }) async {
    final tasks = (await _store.getAllDownloads()).toList();
    for (final task in tasks..sort(DownloadTask.compareNewestFirst)) {
      final path = task.localPath;
      if (task.isCompleted &&
          task.videoId == videoId &&
          task.quality == quality &&
          task.isAudioOnly == isAudioOnly &&
          path != null &&
          await File(path).exists()) {
        return task;
      }
    }
    return null;
  }

  static int _formatLength(StreamFormat format) =>
      format.contentLength ?? extractContentLengthFromUrl(format.url) ?? 0;

  Future<DownloadTask> startDownload({
    required VideoItem video,
    required StreamFormat format,
    required bool isAudioOnly,
    StreamFormat? adaptiveAudio,
    String? replaceId,
    void Function(DownloadTask)? onProgress,
  }) async {
    final option = DownloadOption(
      format,
      isAudioOnly: isAudioOnly,
      audio: adaptiveAudio,
    );
    if (!format.hasDirectUrl ||
        adaptiveAudio != null &&
            (isAudioOnly ||
                !format.isVideo ||
                !adaptiveAudio.isAudio ||
                !adaptiveAudio.hasDirectUrl)) {
      throw const HttpException('Định dạng tải xuống không hợp lệ.');
    }
    if (replaceId != null && !_replacements.add(replaceId)) {
      throw StateError('Download replacement is already active');
    }
    try {
      if (replaceId != null) {
        final old = await _store.getDownload(replaceId);
        if (old == null ||
            !old.isCompleted ||
            old.videoId != video.id ||
            old.quality != option.quality ||
            old.isAudioOnly != isAudioOnly) {
          throw StateError('Invalid download replacement');
        }
      }
      return await _reserveDownload(video, option, replaceId, onProgress);
    } catch (_) {
      _replacements.remove(replaceId);
      rethrow;
    }
  }

  Future<DownloadTask> _reserveDownload(
    VideoItem video,
    DownloadOption option,
    String? replaceId,
    void Function(DownloadTask)? onProgress,
  ) async {
    final format = option.format;
    final audio = option.audio;
    final ext = option.extension;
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
    // Reserve a new file for every attempt, including replacements.
    late String taskId;
    late File output;
    late File part;
    while (true) {
      _lastTaskMillis = math.max(
        started.millisecondsSinceEpoch,
        _lastTaskMillis + 1,
      );
      taskId = 'dl_${safeVideoId}_${format.itag}_$_lastTaskMillis';
      if (await _store.getDownload(taskId) != null) continue;
      output = File('${downloadDir.path}/$taskId.$ext');
      final partialPaths = [
        '.part', '.video.part', '.audio.part', '.mux.part', '.artwork',
      ];
      if (await _entityExists(output.path) ||
          (await Future.wait(
            partialPaths.map((s) => _entityExists('${output.path}$s')),
          )).any((exists) => exists)) {
        continue;
      }
      part = File('${output.path}${audio == null ? '.part' : '.video.part'}');
      try {
        await part.create(exclusive: true);
        break;
      } on PathExistsException {
        continue;
      }
    }
    final videoLength = _formatLength(format);
    final audioLength = audio == null ? 0 : _formatLength(audio);
    final task = DownloadTask(
      id: taskId,
      videoId: video.id,
      title: video.title,
      author: video.author,
      thumbnailUrl: video.thumbnailUrl,
      quality: option.quality,
      isAudioOnly: option.isAudioOnly,
      totalBytes: videoLength + audioLength,
      itag: format.itag,
      audioTrackId: audio == null
          ? format.audioTrack?.id
          : audio.audioTrack?.id,
      adaptiveAudioItag: audio?.itag,
      videoTotalBytes: audio == null ? null : videoLength,
      audioTotalBytes: audio == null ? null : audioLength,
      replacesId: replaceId,
      localPath: output.path,
      createdAt: started,
    );

    _formats[taskId] = option;
    try {
      return await _enqueue(_Transfer(task, onProgress));
    } catch (_) {
      _formats.remove(taskId);
      await part.delete().catchError((_) => part);
      rethrow;
    }
  }

  static Future<bool> _entityExists(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) !=
      FileSystemEntityType.notFound;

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
      if (ownsClient) client.dispose();
    }

    final options = DownloadOption.fromManifest(
      manifest,
      androidSdk: await androidSdk(),
    ).where((option) => option.isAudioOnly == isAudioOnly).toList();
    if (options.isEmpty) {
      throw Exception('No downloadable format found for ${video.id}');
    }
    final selected = !isAudioOnly && (preferredQualityHeight ?? 0) > 0
        ? options.firstWhere(
            (option) => (option.format.height ?? 0) <= preferredQualityHeight!,
            orElse: () => options.last,
          )
        : options.first;
    return startDownload(
      video: video,
      format: selected.format,
      isAudioOnly: isAudioOnly,
      adaptiveAudio: selected.audio,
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
    if (Platform.isAndroid && !job.stopped) {
      // Register queued items too, so promotion never needs a background FGS start.
      job.foreground = await _foreground(job, 'startDownloadForeground');
    }
    _report(job);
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
    _replacements.remove(job.task.replacesId);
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
    final parts = task.partialSuffixes
        .map((suffix) => File('$path$suffix'))
        .toList();
    final finalFile = File(path);
    if (await FileSystemEntity.isLink(path) ||
        (await Future.wait(
          parts.map((file) => FileSystemEntity.isLink(file.path)),
        )).any((isLink) => isLink)) {
      throw const FileSystemException('Invalid download link');
    }
    if ((await _store.getAllDownloads()).any(
      (other) =>
          other.id != id &&
          (other.localPath == path ||
              parts.any((part) => other.localPath == part.path)),
    )) {
      throw const FileSystemException('Shared download path');
    }
    if (await finalFile.exists()) {
      if (retry || task.isAdaptive || await parts.single.exists()) {
        throw const FileSystemException('Download path in use');
      }
      // Before .part files, interrupted transfers wrote directly to the target.
      await finalFile.rename(parts.single.path);
    }
    final offset = retry ? 0 : await _partialBytes(parts);
    if (task.hasKnownTotal && offset > task.totalBytes) {
      throw const FileSystemException('Partial file exceeds expected length');
    }
    if (isActive(id)) return;
    final replacesId = task.replacesId;
    if (replacesId != null && !_replacements.add(replacesId)) return;
    try {
      await _enqueue(
        _Transfer(
          task.copyWith(localPath: path, downloadedBytes: offset),
          onProgress,
          restart: retry,
        ),
      );
    } catch (_) {
      _replacements.remove(replacesId);
      rethrow;
    }
  }

  Future<bool> _foreground(_Transfer job, String method) async {
    try {
      final task = job.task;
      await channel.invokeMethod<void>(method, {
        'id': task.id,
        'title': task.title,
        'percent': !task.hasKnownTotal
            ? null
            : (task.progressPercentage * 100).floor(),
        'status': job.cancelled ? null : task.status.name,
      });
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> pauseForegroundDownloads() async {
    await Future.wait(_jobs.keys.toList().map(pauseDownload));
  }

  void _report(_Transfer job) {
    if (job.cancelled) return;
    job.onProgress?.call(job.task);
    if (job.foreground) {
      unawaited(_foreground(job, 'updateDownloadNotification'));
    }
  }

  Future<void> _publish(
    _Transfer job,
    DownloadStatus status, {
    String? error,
  }) async {
    job.task = job.task.copyWith(status: status, errorMessage: error);
    await _store.saveDownload(job.task);
    _report(job);
  }

  static Future<int> _partLength(File file) async =>
      await file.exists() ? await file.length() : 0;

  static Future<int> _partialBytes(List<File> files) async =>
      (await Future.wait(
        files.map(_partLength),
      )).fold<int>(0, (sum, n) => sum + n);

  Future<void> _run(_Transfer job) async {
    final task = job.task;
    final id = task.id;
    final target = File(task.localPath!);
    final parts = task.partialSuffixes
        .map((suffix) => File('${target.path}$suffix'))
        .toList();
    var finalized = false;
    try {
      if (!job.stopped && task.status == DownloadStatus.pending) {
        await _publish(job, DownloadStatus.downloading);
      }
      if (!job.stopped) {
        final option = _formats[id] ?? await _refresh(task);
        if (!job.stopped) {
          _formats[id] = option;
          final audio = option.audio;
          // Reset both tracks before retrying either, so pause cannot keep
          // the restarted video paired with leftover audio from the old attempt.
          if (job.restart) {
            for (final file in parts) {
              await file.writeAsBytes(const []);
            }
          }
          await _download(
            job,
            parts.first,
            option.format,
            otherBytes: audio == null ? 0 : await _partLength(parts.last),
          );
          if (audio != null && !job.stopped) {
            await _download(
              job,
              parts.last,
              _formats[id]?.audio ?? audio,
              adaptiveAudio: true,
              otherBytes: await _partLength(parts.first),
            );
          }
        }
      }
      if (job.cancelled) return;
      if (job.stopped) {
        job.task = job.task.copyWith(
          downloadedBytes: await _partialBytes(parts),
        );
        await _publish(job, DownloadStatus.paused);
        return;
      }
      final expected = job.task.totalBytes;
      if (expected <= 0 || await _partialBytes(parts) != expected) {
        throw const HttpException('Độ dài tệp không khớp.');
      }
      if (await target.exists()) {
        throw const FileSystemException('Download path in use');
      }
      if (job.stopped) {
        if (!job.cancelled) await _publish(job, DownloadStatus.paused);
        return;
      }

      // Finalization is atomic. Pause waits for it, and cancel can discard its output.
      if (task.isAdaptive) {
        final staging = File('${target.path}.mux.part');
        if (await _entityExists(staging.path)) await staging.delete();
        if (job.cancelled) return;
        await _mux(parts.first.path, parts.last.path, target.path);
        if (!await target.exists() || await target.length() <= 0) {
          throw const HttpException('Tệp đã ghép không hợp lệ.');
        }
      } else {
        await parts.first.rename(target.path);
      }
      finalized = true;
      if (job.cancelled) return;
      if (task.isAudioOnly && Platform.isAndroid) await _saveArtwork(task);
      if (job.cancelled) return;
      try {
        job.task = job.task.copyWith(status: DownloadStatus.completed);
        await _store.saveDownload(job.task);
      } catch (_) {
        // Roll back a failed registry commit so retry can reserve the target.
        if (task.isAdaptive) {
          await target.delete();
        } else {
          await target.rename(parts.first.path);
        }
        rethrow;
      }
      _formats.remove(id);
      if (task.replacesId case final oldId? when !job.cancelled) {
        try {
          await _store.removeDownload(oldId);
        } catch (_) {
          // The new download is committed even if removing the original fails.
        }
      }
      _report(job);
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
        _report(job);
      }
    } finally {
      if (job.cancelled) {
        _formats.remove(id);
        for (final file in [
          ...parts,
          if (task.isAdaptive) File('${target.path}.mux.part'),
          if (task.isAudioOnly) File('${target.path}.artwork'),
          if (finalized) target,
        ]) {
          await file.delete().catchError((_) => file);
        }
      }
      if (job.foreground) await _foreground(job, 'stopDownloadForeground');
      _finish(job);
    }
  }

  Future<void> _saveArtwork(DownloadTask task) async {
    final url = Uri.tryParse(task.thumbnailUrl ?? '');
    if (url == null || url.scheme != 'https' || url.host.isEmpty) return;
    final client = http.Client();
    try {
      final response = await client
          .get(url)
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200 &&
          response.bodyBytes.length <= 2 * 1024 * 1024) {
        await File(
          '${task.localPath}.artwork',
        ).writeAsBytes(response.bodyBytes);
      }
    } catch (_) {
      // Artwork is optional and should never fail the media download.
    } finally {
      client.close();
    }
  }

  Future<DownloadOption> _refresh(DownloadTask task) async {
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
    final formats = task.isAdaptive
        ? manifest.videoStreams
        : task.isAudioOnly
        ? manifest.audioStreams
        : manifest.progressiveStreams;
    bool matchesAudio(StreamFormat format) =>
        task.audioTrackId == null || format.audioTrack?.id == task.audioTrackId;
    final format = formats.where((format) {
      if (!format.hasDirectUrl) return false;
      if (itag != null
          ? format.itag != itag
          : task.downloadedBytes != 0 ||
                (!task.isAudioOnly && format.qualityLabel != task.quality)) {
        return false;
      }
      return task.isAdaptive || matchesAudio(format);
    }).firstOrNull;
    final audio = task.isAdaptive
        ? manifest.audioStreams
              .where(
                (audio) =>
                    audio.hasDirectUrl &&
                    audio.itag == task.adaptiveAudioItag &&
                    matchesAudio(audio),
              )
              .firstOrNull
        : null;
    if (format == null || task.isAdaptive && audio == null) {
      throw const HttpException('Không tìm thấy định dạng tải xuống.');
    }
    return DownloadOption(format, isAudioOnly: task.isAudioOnly, audio: audio);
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

  Future<void> _download(
    _Transfer job,
    File file,
    StreamFormat format, {
    required int otherBytes,
    bool adaptiveAudio = false,
  }) async {
    final adaptive = job.task.isAdaptive;
    final otherTotal = adaptive
        ? (adaptiveAudio
                  ? job.task.videoTotalBytes
                  : job.task.audioTotalBytes) ??
              0
        : 0;
    var total = adaptive
        ? (adaptiveAudio
                  ? job.task.audioTotalBytes
                  : job.task.videoTotalBytes) ??
              0
        : job.task.totalBytes;
    var url = format.url;
    var offset = await _partLength(file);
    void updateProgress() {
      job.task = job.task.copyWith(
        itag: adaptiveAudio ? null : format.itag,
        audioTrackId: !adaptive || adaptiveAudio ? format.audioTrack?.id : null,
        downloadedBytes: otherBytes + offset,
        totalBytes: otherTotal + total,
        videoTotalBytes: adaptive && !adaptiveAudio ? total : null,
        audioTotalBytes: adaptiveAudio ? total : null,
      );
    }

    void useFormat(StreamFormat selected) {
      final length = _formatLength(selected);
      if (length > 0) {
        if (total > 0 && length != total && offset > 0) {
          throw const HttpException('Độ dài luồng đã thay đổi.');
        }
        total = length;
      }
      url = selected.url;
      format = selected;
      updateProgress();
    }

    useFormat(format);
    if (await FileSystemEntity.isLink(file.path)) {
      throw const FileSystemException('Invalid partial download link');
    }
    final output = await file.open(mode: FileMode.append);
    try {
      if (await output.length() != offset || (total > 0 && offset > total)) {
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
            final fresh = await _refresh(job.task);
            _formats[job.task.id] = fresh;
            useFormat(adaptiveAudio ? fresh.audio! : fresh.format);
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
              offset = start;
              updateProgress();
              throw const HttpException('Dữ liệu vượt quá phạm vi yêu cầu.');
            }
            await output.writeFrom(bytes);
            offset += bytes.length;
            updateProgress();
            final now = clock.elapsedMilliseconds;
            if (now - reportedAt >= 350 || offset == total) {
              reportedAt = now;
              _report(job);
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
            updateProgress();
            if (++retries > 2) {
              throw const HttpException('Tải xuống kết thúc quá sớm.');
            }
            continue;
          }
          retries = 0;
          // An exact bounded response without a total may only be chunk one.
          if (total <= 0 && count != end - start + 1) total = offset;
          updateProgress();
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
    if (!job.stopped && (total <= 0 || offset != total)) {
      throw const HttpException('Độ dài tệp không khớp.');
    }
  }
}

final downloaderServiceProvider = Provider<KtuberDownloaderService>((ref) {
  final store = ref.watch(downloadsStoreProvider);
  final innertube = InnertubeClient();
  ref.onDispose(innertube.dispose);
  final service = KtuberDownloaderService(
    store: store,
    innertubeClient: innertube,
  );
  if (Platform.isAndroid) {
    KtuberDownloaderService.channel.setMethodCallHandler((call) async {
      if (call.method == 'pauseForegroundDownloads') {
        await service.pauseForegroundDownloads();
      }
    });
    ref.onDispose(
      () => KtuberDownloaderService.channel.setMethodCallHandler(null),
    );
  }
  return service;
});
