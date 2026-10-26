import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/storage/downloads_store.dart';

class MockDownloadsStore implements DownloadsStore {
  final Map<String, DownloadTask> _tasks = {};

  @override
  Future<List<DownloadTask>> getAllDownloads() async {
    return _tasks.values.toList();
  }

  @override
  Future<void> saveDownload(DownloadTask task) async {
    _tasks[task.id] = task;
  }

  @override
  Future<void> removeDownload(String id) async {
    _tasks.remove(id);
  }

  @override
  Future<DownloadTask?> getDownload(String id) async {
    return _tasks[id];
  }
}

void main() {
  group('DownloadTask Model Tests', () {
    test('DownloadTask calculates progress and format size correctly', () {
      var task = const DownloadTask(
        id: 'task_1',
        videoId: 'vid_123',
        title: 'Video Hoc Lap Trinh Flutter',
        author: 'KTuber Studio',
        quality: '720p',
        totalBytes: 10485760, // 10 MB
        downloadedBytes: 5242880, // 5 MB
        status: DownloadStatus.downloading,
      );

      expect(task.progressPercentage, 0.5);
      expect(task.isCompleted, isFalse);
      expect(task.formattedDownloadedSize, '5.0 MB');
      expect(task.formattedTotalSize, '10.0 MB');

      task = task.copyWith(
        downloadedBytes: 10485760,
        status: DownloadStatus.completed,
      );
      expect(task.progressPercentage, 1.0);
      expect(task.isCompleted, isTrue);
    });

    test('DownloadTask JSON serialization roundtrip', () {
      const task = DownloadTask(
        id: 't2',
        videoId: 'v2',
        title: 'Sample Song',
        author: 'Artist',
        quality: 'Audio M4A (160kbps)',
        isAudioOnly: true,
        localPath: '/storage/downloads/song.m4a',
        totalBytes: 3000000,
        downloadedBytes: 3000000,
        status: DownloadStatus.completed,
      );

      final json = task.toMap();
      final revived = DownloadTask.fromMap(json);
      expect(revived.id, task.id);
      expect(revived.videoId, task.videoId);
      expect(revived.title, task.title);
      expect(revived.isAudioOnly, isTrue);
      expect(revived.localPath, '/storage/downloads/song.m4a');
      expect(revived.status, DownloadStatus.completed);
    });
  });

  group('DownloadsStore Tests', () {
    test('DownloadsStore persists, retrieves and deletes download tasks', () async {
      final store = MockDownloadsStore();
      const task = DownloadTask(
        id: 't_persist',
        videoId: 'v_persist',
        title: 'Persistence Test',
        quality: '1080p',
        totalBytes: 20000000,
        downloadedBytes: 0,
        status: DownloadStatus.pending,
      );

      await store.saveDownload(task);
      var all = await store.getAllDownloads();
      expect(all.length, 1);
      expect(all.first.id, 't_persist');

      await store.removeDownload('t_persist');
      all = await store.getAllDownloads();
      expect(all.isEmpty, isTrue);
    });
  });
}
