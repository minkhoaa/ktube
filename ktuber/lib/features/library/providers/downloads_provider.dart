import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/download/download_task.dart';
import '../../../core/download/ktuber_downloader_service.dart';
import '../../../core/innertube/models/stream_manifest.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/downloads_store.dart';

class DownloadsState {
  final List<DownloadTask> tasks;
  final bool isLoading;

  const DownloadsState({this.tasks = const [], this.isLoading = false});

  int get downloadedBytes => tasks.fold(
    0,
    (total, task) =>
        total +
        (task.isCompleted && task.hasKnownTotal
            ? task.totalBytes
            : task.downloadedBytes),
  );

  DownloadsState copyWith({List<DownloadTask>? tasks, bool? isLoading}) {
    return DownloadsState(
      tasks: tasks ?? this.tasks,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

class DownloadsNotifier extends StateNotifier<DownloadsState> {
  final Ref _ref;

  DownloadsNotifier(this._ref) : super(const DownloadsState()) {
    loadDownloads();
  }

  Future<DownloadTask> _reconcileInterruptedDownload(DownloadTask task) async {
    var bytes = 0;
    final path = task.localPath;
    if (path != null && path.isNotEmpty) {
      try {
        final finalFile = File(path);
        final finalExists =
            await FileSystemEntity.type(path, followLinks: false) ==
            FileSystemEntityType.file;
        if (task.isAdaptive && finalExists && await finalFile.length() > 0) {
          final bytes = task.hasKnownTotal
              ? task.totalBytes
              : await finalFile.length();
          return task.copyWith(
            status: DownloadStatus.completed,
            totalBytes: bytes,
            downloadedBytes: bytes,
          );
        }
        final parts = [
          for (final suffix in task.partialSuffixes) File('$path$suffix'),
        ];
        if (finalExists && !task.isAdaptive && !await parts.single.exists()) {
          parts[0] = finalFile;
        }
        for (final part in parts) {
          if (await FileSystemEntity.type(part.path, followLinks: false) ==
              FileSystemEntityType.file) {
            bytes += await part.length();
          }
        }
      } on FileSystemException {
        bytes = 0;
      }
    }
    final valid =
        bytes > 0 && (!task.hasKnownTotal || bytes <= task.totalBytes);
    return task.copyWith(
      status: valid ? DownloadStatus.paused : DownloadStatus.failed,
      downloadedBytes: valid ? bytes : 0,
      errorMessage: valid
          ? null
          : 'Tải xuống bị gián đoạn. Không có tệp tạm hợp lệ.',
    );
  }

  Future<void> loadDownloads() async {
    state = state.copyWith(isLoading: true);
    final store = _ref.read(downloadsStoreProvider);
    final service = _ref.read(downloaderServiceProvider);
    final before = {for (final t in state.tasks) t.id: t};
    final tasks = {for (final t in await store.getAllDownloads()) t.id: t};
    if (!mounted) return;
    final interrupted = tasks.values
        .where(
          (task) =>
              (task.status == DownloadStatus.downloading ||
                  task.status == DownloadStatus.pending) &&
              !service.isActive(task.id),
        )
        .toList();
    for (final task in interrupted) {
      final updated = await _reconcileInterruptedDownload(task);
      if (!mounted) return;
      final current = state.tasks.where((t) => t.id == task.id).firstOrNull;
      if (current != before[task.id] || service.isActive(task.id)) continue;
      tasks[task.id] = updated;
      try {
        if (store is LocalDownloadsStore) {
          if (!await store.saveIfCurrent(task, updated)) {
            final latest = await store.getDownload(task.id);
            if (latest == null) {
              tasks.remove(task.id);
            } else {
              tasks[task.id] = latest;
            }
          }
        } else {
          await store.saveDownload(updated);
        }
      } catch (error) {
        debugPrint('Cannot save interrupted download: $error');
      }
    }
    if (!mounted) return;
    for (final id in before.keys) {
      if (!state.tasks.any((t) => t.id == id)) tasks.remove(id);
    }
    for (final current in state.tasks) {
      if (before[current.id] != current) tasks[current.id] = current;
    }
    state = state.copyWith(
      tasks: tasks.values.toList()..sort(DownloadTask.compareNewestFirst),
      isLoading: false,
    );
  }

  Future<void> startDownload({
    required VideoItem video,
    required StreamFormat format,
    required bool isAudioOnly,
    StreamFormat? adaptiveAudio,
    String? replaceId,
  }) async {
    final service = _ref.read(downloaderServiceProvider);
    await service.startDownload(
      video: video,
      format: format,
      isAudioOnly: isAudioOnly,
      adaptiveAudio: adaptiveAudio,
      replaceId: replaceId,
      onProgress: _updateSingleTask,
    );
  }

  void _updateSingleTask(DownloadTask updatedTask) {
    if (!mounted) return;
    final updatedList = List<DownloadTask>.from(state.tasks);
    final index = updatedList.indexWhere((t) => t.id == updatedTask.id);
    if (index >= 0) {
      updatedList[index] = updatedTask;
    } else {
      updatedList.insert(0, updatedTask);
    }
    state = state.copyWith(tasks: updatedList);
    if (updatedTask.isCompleted && updatedTask.replacesId != null) {
      loadDownloads();
    }
  }

  Future<void> pauseDownload(String id) =>
      _ref.read(downloaderServiceProvider).pauseDownload(id);

  Future<void> resumeDownload(String id) => _ref
      .read(downloaderServiceProvider)
      .resumeDownload(id, onProgress: _updateSingleTask);

  Future<void> retryDownload(String id) => _ref
      .read(downloaderServiceProvider)
      .retryDownload(id, onProgress: _updateSingleTask);

  Future<Set<String>> removeDownloads(Set<String> ids) async {
    final failed = <String>{};
    for (final id in ids) {
      if (!mounted) break;
      try {
        await removeDownload(id);
      } catch (_) {
        failed.add(id);
      }
    }
    return failed;
  }

  Future<void> removeDownload(String id) async {
    final store = _ref.read(downloadsStoreProvider);
    await _ref.read(downloaderServiceProvider).cancelDownload(id);
    await store.removeDownload(id);
    if (mounted) {
      state = state.copyWith(
        tasks: state.tasks.where((task) => task.id != id).toList(),
      );
    }
  }
}

final downloadsProvider =
    StateNotifierProvider<DownloadsNotifier, DownloadsState>((ref) {
      return DownloadsNotifier(ref);
    });
