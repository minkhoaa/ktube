import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../innertube/models/stream_manifest.dart';
import '../innertube/models/video_item.dart';
import '../storage/downloads_store.dart';
import 'download_task.dart';

class KtuberDownloaderService {
  final DownloadsStore _store;
  final http.Client _httpClient;
  final Map<String, StreamSubscription> _activeSubscriptions = {};

  KtuberDownloaderService({
    required DownloadsStore store,
    http.Client? httpClient,
  })  : _store = store,
        _httpClient = httpClient ?? http.Client();

  Future<DownloadTask> startDownload({
    required VideoItem video,
    required StreamFormat format,
    required bool isAudioOnly,
    void Function(DownloadTask)? onProgress,
  }) async {
    final ext = isAudioOnly ? 'm4a' : 'mp4';
    final taskId = 'dl_${video.id}_${format.itag}_${DateTime.now().millisecondsSinceEpoch}';
    final dir = await getApplicationDocumentsDirectory();
    final downloadDir = Directory('${dir.path}/downloads');
    if (!await downloadDir.exists()) {
      await downloadDir.create(recursive: true);
    }
    final filePath = '${downloadDir.path}/${video.id}_${format.itag}.$ext';

    var task = DownloadTask(
      id: taskId,
      videoId: video.id,
      title: video.title,
      author: video.author,
      thumbnailUrl: video.thumbnailUrl,
      quality: format.qualityLabel ?? (isAudioOnly ? 'Audio M4A' : 'Standard'),
      isAudioOnly: isAudioOnly,
      totalBytes: 0,
      downloadedBytes: 0,
      status: DownloadStatus.downloading,
      localPath: filePath,
    );

    await _store.saveDownload(task);
    onProgress?.call(task);

    _executeDownload(
      task: task,
      url: format.url,
      destinationPath: filePath,
      onProgress: onProgress,
    );

    return task;
  }

  void _executeDownload({
    required DownloadTask task,
    required String url,
    required String destinationPath,
    void Function(DownloadTask)? onProgress,
  }) async {
    final file = File(destinationPath);
    final sink = file.openWrite();

    try {
      final request = http.Request('GET', Uri.parse(url));
      request.headers['User-Agent'] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)';
      request.headers['Referer'] = 'https://www.youtube.com/';

      final response = await _httpClient.send(request);
      final totalLength = response.contentLength ?? 0;

      var currentTask = task.copyWith(totalBytes: totalLength);
      await _store.saveDownload(currentTask);
      onProgress?.call(currentTask);

      int received = 0;
      int lastUpdate = DateTime.now().millisecondsSinceEpoch;

      final sub = response.stream.listen(
        (chunk) {
          sink.add(chunk);
          received += chunk.length;

          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastUpdate > 400 || received == totalLength) {
            lastUpdate = now;
            currentTask = currentTask.copyWith(downloadedBytes: received);
            _store.saveDownload(currentTask);
            onProgress?.call(currentTask);
          }
        },
        onDone: () async {
          await sink.flush();
          await sink.close();
          currentTask = currentTask.copyWith(
            downloadedBytes: received,
            totalBytes: totalLength > 0 ? totalLength : received,
            status: DownloadStatus.completed,
          );
          await _store.saveDownload(currentTask);
          onProgress?.call(currentTask);
          _activeSubscriptions.remove(task.id);
        },
        onError: (err) async {
          await sink.close();
          currentTask = currentTask.copyWith(status: DownloadStatus.failed);
          await _store.saveDownload(currentTask);
          onProgress?.call(currentTask);
          _activeSubscriptions.remove(task.id);
        },
        cancelOnError: true,
      );

      _activeSubscriptions[task.id] = sub;
    } catch (_) {
      await sink.close();
      final failedTask = task.copyWith(status: DownloadStatus.failed);
      await _store.saveDownload(failedTask);
      onProgress?.call(failedTask);
    }
  }

  void cancelDownload(String taskId) {
    _activeSubscriptions[taskId]?.cancel();
    _activeSubscriptions.remove(taskId);
  }
}

final downloaderServiceProvider = Provider<KtuberDownloaderService>((ref) {
  final store = ref.watch(downloadsStoreProvider);
  return KtuberDownloaderService(store: store);
});
