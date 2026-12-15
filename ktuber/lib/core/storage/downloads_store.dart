import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../download/download_task.dart';
import 'atomic_json_store.dart';

abstract class DownloadsStore {
  Future<List<DownloadTask>> getAllDownloads();
  Future<DownloadTask?> getDownload(String id);
  Future<void> saveDownload(DownloadTask task);
  Future<void> removeDownload(String id);
}

class LocalDownloadsStore implements DownloadsStore {
  LocalDownloadsStore({DirectoryProvider? directoryProvider})
    : _store = AtomicJsonStore(
        'downloads_registry.json',
        directoryProvider: directoryProvider,
        defaults: () => {},
        decode: (json) => {
          for (final row in json as List)
            row['id'] as String: DownloadTask.fromMap(
              row as Map<String, dynamic>,
            ),
        },
        encode: (tasks) => [for (final task in tasks.values) task.toMap()],
      );

  final AtomicJsonStore<Map<String, DownloadTask>> _store;

  @override
  Future<List<DownloadTask>> getAllDownloads() async =>
      (await _store.read()).values.toList()
        ..sort(DownloadTask.compareNewestFirst);

  @override
  Future<DownloadTask?> getDownload(String id) async =>
      (await _store.read())[id];

  @override
  Future<void> saveDownload(DownloadTask task) =>
      _store.update((old) => {...old, task.id: task});

  @override
  Future<void> removeDownload(String id) async {
    String? removed;
    await _store.update(
      (old) {
        removed = old[id]?.localPath;
        return {...old}..remove(id);
      },
      afterCommit: (registry, next) async {
        // Only unlink owned media after commit, while still holding the lock.
        final target = removed;
        if (target == null || target.isEmpty) return;
        final owner = path.join(registry.parent.path, 'downloads');
        if (!path.equals(path.dirname(target), owner) ||
            path.normalize(target) != target ||
            await FileSystemEntity.isLink(owner)) {
          return;
        }
        for (final name in [target, '$target.part']) {
          // Older versions shared a file between tasks.
          if (next.values.any(
            (t) =>
                t.localPath != null &&
                (path.equals(t.localPath!, name) ||
                    path.equals('${t.localPath}.part', name)),
          )) {
            continue;
          }
          try {
            await File(name).delete();
          } on PathNotFoundException {
            // Already removed by cancellation, or never finalized.
          }
        }
      },
    );
  }
}

final downloadsStoreProvider = Provider<DownloadsStore>((ref) {
  return LocalDownloadsStore();
});
