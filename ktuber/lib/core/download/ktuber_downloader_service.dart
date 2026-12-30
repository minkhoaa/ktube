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
  final _preparing = <String, Object>{};
  final _formats = <String, DownloadOption>{};
  final _replacements = <String>{};
  final AdaptiveMux _muxAdaptiveTracks;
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
       _muxAdaptiveTracks = mux ?? _invokeNativeAdaptiveMux,
       _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory;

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

  static Future<void> _invokeNativeAdaptiveMux(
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
    required DownloadOption option,
  }) async {
    final identity = option.streamIdentity;
    final tasks = (await _store.getAllDownloads()).toList();
    for (final task in tasks..sort(DownloadTask.compareNewestFirst)) {
      final path = task.localPath;
      if (task.isCompleted &&
          task.videoId == videoId &&
          task.streamIdentity == identity &&
          path != null &&
          await File(path).exists()) {
        return task;
      }
    }
    return null;
  }

  static int _resolveFormatByteLength(StreamFormat format) =>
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
    if (replaceId != null &&
        (isActive(replaceId) || !_replacements.add(replaceId))) {
      throw StateError('Download replacement is already active');
    }
    final owner = Object();
    try {
      if (replaceId != null) {
        _preparing[replaceId] = owner;
        final old = await _store.getDownload(replaceId);
        if (old == null ||
            !old.isCompleted ||
            old.videoId != video.id ||
            old.streamIdentity != option.streamIdentity) {
          throw StateError('Invalid download replacement');
        }
      }
      return await _reserveDownload(
        video,
        option,
        replaceId,
        onProgress,
        owner,
      );
    } catch (_) {
      _replacements.remove(replaceId);
      rethrow;
    } finally {
      if (replaceId != null && _preparing[replaceId] == owner) {
        _preparing.remove(replaceId);
      }
    }
  }

  Future<DownloadTask> _reserveDownload(
    VideoItem video,
    DownloadOption option,
    String? replaceId,
    void Function(DownloadTask)? onProgress,
    Object owner,
  ) async {
    final format = option.format;
    final audio = option.audio;
    final ext = option.extension;
    final identity = option.streamIdentity;
    final safeVideoId = video.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final started = DateTime.now().toUtc();
    while (true) {
      _lastTaskMillis = math.max(
        started.millisecondsSinceEpoch,
        _lastTaskMillis + 1,
      );
      final taskId = 'dl_${safeVideoId}_${format.itag}_$_lastTaskMillis';
      if (isActive(taskId)) continue;
      _preparing[taskId] = owner;
      void checkOwner() {
        if (_preparing[taskId] != owner ||
            replaceId != null && _preparing[replaceId] != owner) {
          throw StateError('Download cancelled');
        }
      }

      try {
        final dir = await _directoryProvider();
        checkOwner();
        final downloadDir = Directory('${dir.path}/downloads');
        if (!await downloadDir.exists()) {
          await downloadDir.create(recursive: true);
        }
        if (await FileSystemEntity.isLink(downloadDir.path)) {
          throw const FileSystemException('Invalid download directory');
        }
        final existing = await _store.getDownload(taskId);
        checkOwner();
        if (existing != null) continue;
        final output = File('${downloadDir.path}/$taskId.$ext');
        final partialPaths = [
          '.part',
          '.video.part',
          '.audio.part',
          '.mux.part',
          '.artwork',
        ];
        if (await _entityExists(output.path) ||
            (await Future.wait(
              partialPaths.map((s) => _entityExists('${output.path}$s')),
            )).any((exists) => exists)) {
          checkOwner();
          continue;
        }
        final part = File(
          '${output.path}${audio == null ? '.part' : '.video.part'}',
        );
        try {
          await part.create(exclusive: true);
        } on PathExistsException {
          checkOwner();
          continue;
        }
        final videoLength = _resolveFormatByteLength(format);
        final audioLength = audio == null
            ? 0
            : _resolveFormatByteLength(audio);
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
          videoItag: identity.videoItag,
          audioItag: identity.audioItag,
          audioTrackId: identity.audioTrackId,
          audioBitrate: identity.audioBitrate,
          adaptiveAudioItag: audio?.itag,
          videoTotalBytes: audio == null ? null : videoLength,
          audioTotalBytes: audio == null ? null : audioLength,
          replacesId: replaceId,
          localPath: output.path,
          createdAt: started,
        );

        try {
          checkOwner();
          _preparing.remove(taskId);
          if (replaceId != null) _preparing.remove(replaceId);
          _formats[taskId] = option;
          return await _enqueueTransfer(_Transfer(task, onProgress));
        } catch (_) {
          _formats.remove(taskId);
          await part.delete().catchError((_) => part);
          rethrow;
        }
      } finally {
        if (_preparing[taskId] == owner) _preparing.remove(taskId);
      }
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

  bool isActive(String taskId) =>
      _preparing.containsKey(taskId) || _jobs.containsKey(taskId);

  Future<void>? waitForDownload(String taskId) => _jobs[taskId]?.done.future;

  Future<DownloadTask> _enqueueTransfer(
    _Transfer job, {
    DownloadTask? expected,
  }) async {
    final id = job.task.id;
    if (isActive(id)) throw StateError('Download is already active');
    _jobs[id] = job;
    job.running = _running < 2;
    if (job.running) _running++;
    final initial = job.task = job.task.copyWith(
      status: job.running ? DownloadStatus.downloading : DownloadStatus.pending,
    );
    try {
      final store = _store;
      if (expected != null && store is LocalDownloadsStore) {
        if (!await store.saveIfCurrent(expected, initial)) {
          _completeTransfer(job);
          return initial;
        }
      } else {
        await store.saveDownload(initial);
      }
    } catch (_) {
      _completeTransfer(job);
      rethrow;
    }
    if (Platform.isAndroid && !job.stopped) {
      job.foreground = await _invokeForegroundNotification(
        job,
        'startDownloadForeground',
      );
    }
    _notifyTransferProgress(job);
    job.ready = true;
    if (job.running) {
      unawaited(_executeTransfer(job));
    } else {
      _dispatchQueuedTransfers();
    }
    return initial;
  }

  void _dispatchQueuedTransfers() {
    for (final job in _jobs.values) {
      if (!job.ready || job.running) continue;
      if (_running >= 2 && !job.stopped) continue;
      job.running = true;
      _running++;
      unawaited(_executeTransfer(job));
    }
  }

  void _completeTransfer(_Transfer job) {
    if (job.running) _running--;
    _jobs.remove(job.task.id);
    _replacements.remove(job.task.replacesId);
    job.done.complete();
    _dispatchQueuedTransfers();
  }

  Future<void> pauseDownload(String taskId) async {
    final job = _jobs[taskId];
    if (job == null) return;
    job.interrupt();
    _dispatchQueuedTransfers();
    await job.done.future;
  }

  Future<void> cancelDownload(String taskId) async {
    _preparing.remove(taskId);
    _formats.remove(taskId);
    final job = _jobs[taskId];
    if (job == null) return;
    job.cancelled = true;
    job.interrupt();
    _dispatchQueuedTransfers();
    await job.done.future;
  }

  Future<void> resumeDownload(
    String taskId, {
    void Function(DownloadTask)? onProgress,
  }) => _restartDownload(taskId, false, onProgress);

  Future<void> retryDownload(
    String taskId, {
    void Function(DownloadTask)? onProgress,
  }) => _restartDownload(taskId, true, onProgress);

  Future<void> _restartDownload(
    String id,
    bool retry,
    void Function(DownloadTask)? onProgress,
  ) async {
    if (isActive(id)) return;
    final owner = _preparing[id] = Object();
    try {
      final task = await _store.getDownload(id);
      if (task == null || _preparing[id] != owner) return;
      if (retry
          ? !(task.status == DownloadStatus.failed || task.isCompleted)
          : task.status != DownloadStatus.paused) {
        return;
      }
      final dir = await _directoryProvider();
      if (_preparing[id] != owner) return;
      final root = Directory('${dir.path}/downloads');
      await root.create(recursive: true);
      final target = task.localPath;
      if (await FileSystemEntity.isLink(root.path) ||
          !RegExp(r'^[\w-]+$').hasMatch(id)) {
        throw const FileSystemException('Invalid download path');
      }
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
        if (_preparing[id] != owner) return;
        await finalFile.rename(parts.single.path);
      }
      final offset = retry ? 0 : await _sumPartialFileBytes(parts);
      if (task.hasKnownTotal && offset > task.totalBytes) {
        throw const FileSystemException('Partial file exceeds expected length');
      }
      if (_preparing[id] != owner) return;
      if (_store is! LocalDownloadsStore) {
        final latest = await _store.getDownload(id);
        if (_preparing[id] != owner ||
            latest == null ||
            latest.status != task.status ||
            latest.localPath != task.localPath) {
          return;
        }
      }
      _preparing.remove(id);
      final replacesId = task.replacesId;
      if (replacesId != null && !_replacements.add(replacesId)) return;
      try {
        await _enqueueTransfer(
          _Transfer(
            task.copyWith(localPath: path, downloadedBytes: offset),
            onProgress,
            restart: retry,
          ),
          expected: task,
        );
      } catch (_) {
        _replacements.remove(replacesId);
        rethrow;
      }
    } finally {
      if (_preparing[id] == owner) _preparing.remove(id);
    }
  }

  Future<bool> _invokeForegroundNotification(
    _Transfer job,
    String method,
  ) async {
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

  void _notifyTransferProgress(_Transfer job) {
    if (job.cancelled) return;
    job.onProgress?.call(job.task);
    if (job.foreground) {
      unawaited(
        _invokeForegroundNotification(job, 'updateDownloadNotification'),
      );
    }
  }

  Future<void> _persistTransferStatus(
    _Transfer job,
    DownloadStatus status, {
    String? error,
  }) async {
    job.task = job.task.copyWith(status: status, errorMessage: error);
    await _store.saveDownload(job.task);
    _notifyTransferProgress(job);
  }

  static Future<int> _readPartialFileLength(File file) async =>
      await file.exists() ? await file.length() : 0;

  static Future<int> _sumPartialFileBytes(List<File> files) async =>
      (await Future.wait(
        files.map(_readPartialFileLength),
      )).fold<int>(0, (sum, n) => sum + n);

  Future<void> _executeTransfer(_Transfer job) async {
    final task = job.task;
    final id = task.id;
    final target = File(task.localPath!);
    final parts = task.partialSuffixes
        .map((suffix) => File('${target.path}$suffix'))
        .toList();
    var finalized = false;
    try {
      if (!job.stopped && task.status == DownloadStatus.pending) {
        await _persistTransferStatus(job, DownloadStatus.downloading);
      }
      if (!job.stopped) {
        final option = _formats[id] ?? await _refreshDownloadOption(task);
        if (!job.stopped) {
          _formats[id] = option;
          final audio = option.audio;
          if (job.restart) {
            for (final file in parts) {
              await file.writeAsBytes(const []);
            }
          }
          await _downloadStreamToFile(
            job,
            parts.first,
            option.format,
            otherBytes: audio == null
                ? 0
                : await _readPartialFileLength(parts.last),
          );
          if (audio != null && !job.stopped) {
            await _downloadStreamToFile(
              job,
              parts.last,
              _formats[id]?.audio ?? audio,
              adaptiveAudio: true,
              otherBytes: await _readPartialFileLength(parts.first),
            );
          }
        }
      }
      if (job.cancelled) return;
      if (job.stopped) {
        job.task = job.task.copyWith(
          downloadedBytes: await _sumPartialFileBytes(parts),
        );
        await _persistTransferStatus(job, DownloadStatus.paused);
        return;
      }
      final expected = job.task.totalBytes;
      if (expected <= 0 || await _sumPartialFileBytes(parts) != expected) {
        throw const HttpException('Độ dài tệp không khớp.');
      }
      if (await target.exists()) {
        throw const FileSystemException('Download path in use');
      }
      if (job.stopped) {
        if (!job.cancelled) {
          await _persistTransferStatus(job, DownloadStatus.paused);
        }
        return;
      }

      if (task.isAdaptive) {
        final staging = File('${target.path}.mux.part');
        if (await _entityExists(staging.path)) await staging.delete();
        if (job.cancelled) return;
        await _muxAdaptiveTracks(parts.first.path, parts.last.path, target.path);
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
        if (task.isAdaptive) {
          _formats.remove(id);
          _notifyTransferProgress(job);
          return;
        }
        await target.rename(parts.first.path);
        rethrow;
      }
      _formats.remove(id);
      if (task.replacesId case final oldId? when !job.cancelled) {
        try {
          final original = await _store.getDownload(oldId);
          if (!job.cancelled &&
              original != null &&
              original.isCompleted &&
              original.videoId == task.videoId &&
              task.streamIdentity != null &&
              original.streamIdentity == task.streamIdentity) {
            await _store.removeDownload(oldId);
          }
        } catch (_) {}
      }
      _notifyTransferProgress(job);
    } catch (error) {
      if (job.cancelled) return;
      final message = switch (error) {
        TimeoutException() => 'Kết nối quá thời gian chờ.',
        HttpException() => error.message,
        FileSystemException() => 'Không thể lưu tệp tải xuống.',
        _ => 'Tải thất bại. Vui lòng thử lại.',
      };
      try {
        await _persistTransferStatus(job, DownloadStatus.failed, error: message);
      } catch (_) {
        _notifyTransferProgress(job);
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
      if (job.foreground) {
        await _invokeForegroundNotification(job, 'stopDownloadForeground');
      }
      _completeTransfer(job);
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
    } finally {
      client.close();
    }
  }

  Future<DownloadOption> _refreshDownloadOption(DownloadTask task) async {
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
    final itag =
        (task.isAudioOnly ? task.audioItag : task.videoItag) ??
        task.itag ??
        int.tryParse(match?[1] ?? '');
    final identity = task.streamIdentity;
    final option =
        DownloadOption.refreshCandidates(
          manifest,
          isAudioOnly: task.isAudioOnly,
          itag: itag,
          adaptiveAudioItag: task.isAdaptive
              ? task.audioItag ?? task.adaptiveAudioItag
              : null,
        ).where((candidate) {
          final actual = candidate.streamIdentity;
          if (identity != null) return actual == identity;

          if (itag == null &&
              (task.downloadedBytes != 0 ||
                  candidate.quality != task.quality)) {
            return false;
          }
          return (task.audioTrackId == null ||
                  task.audioTrackId == actual.audioTrackId) &&
              (task.audioBitrate == null ||
                  task.audioBitrate == actual.audioBitrate);
        }).singleOrNull;
    if (option == null) {
      throw const HttpException('Không tìm thấy định dạng tải xuống.');
    }
    return option;
  }

  Future<http.StreamedResponse?> _sendChunkRequest(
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

  static ({int total, int? expected}) _validateChunkResponse(
    http.StreamedResponse response,
    int start,
    int end,
    int total,
  ) {
    if (response.statusCode == 200 && start == 0) {
      return (
        total: total,
        expected: total > 0 ? total : response.contentLength,
      );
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
    if (first != start ||
        last < first ||
        last > end ||
        last >= size ||
        (total > 0 && size != total)) {
      throw const HttpException('Content-Range không khớp.');
    }
    return (total: size, expected: last - first + 1);
  }

  Future<void> _downloadStreamToFile(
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
    var offset = await _readPartialFileLength(file);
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
      final length = _resolveFormatByteLength(selected);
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
        final response = await _sendChunkRequest(job, uri, url);
        if (response == null) return;
        try {
          if (job.stopped) return;
          final code = response.statusCode;
          if ((code == 403 || code == 410) &&
              !refreshed &&
              (_innertubeClient != null || job.restart)) {
            refreshed = true;
            final fresh = await _refreshDownloadOption(job.task);
            _formats[job.task.id] = fresh;
            useFormat(adaptiveAudio ? fresh.audio! : fresh.format);
            continue;
          }
          final range = _validateChunkResponse(response, start, end, total);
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
              _notifyTransferProgress(job);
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
