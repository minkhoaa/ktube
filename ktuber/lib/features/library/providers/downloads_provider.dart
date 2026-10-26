import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/download/download_task.dart';
import '../../../core/download/ktuber_downloader_service.dart';
import '../../../core/innertube/models/stream_manifest.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/downloads_store.dart';

class DownloadsState {
  final List<DownloadTask> tasks;
  final bool isLoading;

  const DownloadsState({
    this.tasks = const [],
    this.isLoading = false,
  });

  DownloadsState copyWith({
    List<DownloadTask>? tasks,
    bool? isLoading,
  }) {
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

  Future<void> loadDownloads() async {
    state = state.copyWith(isLoading: true);
    final store = _ref.read(downloadsStoreProvider);
    final all = await store.getAllDownloads();
    state = state.copyWith(tasks: all, isLoading: false);
  }

  Future<void> startDownload({
    required VideoItem video,
    required StreamFormat format,
    required bool isAudioOnly,
  }) async {
    final service = _ref.read(downloaderServiceProvider);
    await service.startDownload(
      video: video,
      format: format,
      isAudioOnly: isAudioOnly,
      onProgress: (task) {
        _updateSingleTask(task);
      },
    );
    await loadDownloads();
  }

  void _updateSingleTask(DownloadTask updatedTask) {
    final updatedList = List<DownloadTask>.from(state.tasks);
    final index = updatedList.indexWhere((t) => t.id == updatedTask.id);
    if (index >= 0) {
      updatedList[index] = updatedTask;
    } else {
      updatedList.insert(0, updatedTask);
    }
    state = state.copyWith(tasks: updatedList);
  }

  Future<void> removeDownload(String id) async {
    final service = _ref.read(downloaderServiceProvider);
    service.cancelDownload(id);
    final store = _ref.read(downloadsStoreProvider);
    await store.removeDownload(id);
    await loadDownloads();
  }
}

final downloadsProvider = StateNotifierProvider<DownloadsNotifier, DownloadsState>((ref) {
  return DownloadsNotifier(ref);
});
