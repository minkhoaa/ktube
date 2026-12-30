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

  Future<bool> saveIfCurrent(DownloadTask expected, DownloadTask next) async {
    if (expected.id != next.id) throw ArgumentError('Download ID changed');
    var current = true;
    await _store.update((old) {
      final row = old[expected.id];
      current =
          row != null &&
          row.status == expected.status &&
          row.localPath == expected.localPath &&
          row.downloadedBytes == expected.downloadedBytes;
      return current ? {...old, next.id: next} : old;
    }, canCommit: () => current);
    return current;
  }

  @override
  Future<void> removeDownload(String id) async {
    DownloadTask? removed;
    await _store.update(
      (old) {
        removed = old[id];
        return {...old}..remove(id);
      },
      afterCommit: (registry, next) async {
        final target = removed?.localPath;
        if (target == null || target.isEmpty) return;
        final owner = path.join(registry.parent.path, 'downloads');
        if (!path.equals(path.dirname(target), owner) ||
            path.normalize(target) != target ||
            await FileSystemEntity.isLink(owner)) {
          return;
        }
        for (final name in [
          target,
          for (final suffix in removed!.partialSuffixes) '$target$suffix',
          '$target.artwork',
          if (removed!.isAdaptive) '$target.mux.part',
        ]) {
          if (next.values.any(
            (t) =>
                t.localPath != null &&
                (path.equals(t.localPath!, name) ||
                    t.partialSuffixes.any(
                      (suffix) => path.equals('${t.localPath}$suffix', name),
                    ) ||
                    path.equals('${t.localPath}.artwork', name)),
          )) {
            continue;
          }
          try {
            await File(name).delete();
          } on PathNotFoundException {
            continue;
          }
        }
      },
    );
  }
}

final downloadsStoreProvider = Provider<DownloadsStore>((ref) {
  return LocalDownloadsStore();
});
