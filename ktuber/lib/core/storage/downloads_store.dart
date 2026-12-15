import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import '../download/download_task.dart';

abstract class DownloadsStore {
  Future<List<DownloadTask>> getAllDownloads();
  Future<DownloadTask?> getDownload(String id);
  Future<void> saveDownload(DownloadTask task);
  Future<void> removeDownload(String id);
}

class LocalDownloadsStore implements DownloadsStore {
  static const String _fileName = 'downloads_registry.json';
  Map<String, DownloadTask> _memoryCache = {};
  File? _registry;
  bool _unreadable = false;
  // One app registry per isolate. A replacement provider may overlap the old
  // one; invalidate its cached snapshot after any successful durable commit.
  static Future<void>? _pending;
  static int _version = 0;
  int? _snapshotVersion;

  Future<void> _load() async {
    try {
      _unreadable = false;
      final dir = await getApplicationDocumentsDirectory();
      final file = _registry = File('${dir.path}/$_fileName');
      if (!await file.exists()) {
        _memoryCache = {};
        return;
      }
      final list = jsonDecode(await file.readAsString()) as List;
      _memoryCache = {
        for (final row in list)
          row['id'] as String: DownloadTask.fromMap(
            row as Map<String, dynamic>,
          ),
      };
    } on MissingPluginException {
      // Preserve in-memory behavior where no platform directory is available.
      _registry = null;
    } catch (_) {
      // Never replace an unreadable registry with an empty one.
      _unreadable = true;
    }
  }

  // The downloader writes progress while other tasks start or are removed.
  // Serialize the whole read-modify-commit sequence, not just the file write.
  Future<T> _serial<T>(FutureOr<T> Function() operation) async {
    final prior = _pending;
    final done = Completer<void>();
    _pending = done.future;
    try {
      if (prior != null) await prior;
      if (_snapshotVersion != _version) {
        await _load();
        _snapshotVersion = _version;
      }
      return await operation();
    } finally {
      if (identical(_pending, done.future)) _pending = null;
      done.complete();
    }
  }

  Future<void> _commit(Map<String, DownloadTask> next) async {
    if (_unreadable) {
      throw const FileSystemException('Unreadable downloads registry');
    }
    final file = _registry;
    if (file != null) {
      final data = jsonEncode(next.values.map((t) => t.toMap()).toList());
      final temp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await temp.create(exclusive: true);
      try {
        await temp.writeAsString(data, flush: true);
        await temp.rename(file.path);
        _snapshotVersion = ++_version;
      } catch (_) {
        await temp.delete().catchError((_) => temp);
        rethrow;
      }
    }
    _memoryCache = next;
  }

  @override
  Future<List<DownloadTask>> getAllDownloads() => _serial(() {
    final list = _memoryCache.values.toList();
    list.sort(DownloadTask.compareNewestFirst);
    return list;
  });

  @override
  Future<DownloadTask?> getDownload(String id) =>
      _serial(() => _memoryCache[id]);

  @override
  Future<void> saveDownload(DownloadTask task) =>
      _serial(() => _commit({..._memoryCache, task.id: task}));

  @override
  Future<void> removeDownload(String id) => _serial(() async {
    final next = {..._memoryCache};
    final removed = next.remove(id);
    if (removed == null) return;
    // Commit first. A failed registry write must not destroy playable media.
    await _commit(next);
    final target = removed.localPath;
    if (target == null || target.isEmpty || _registry == null) return;
    final owner = path.join(_registry!.parent.path, 'downloads');
    if (!path.equals(path.dirname(target), owner) ||
        path.normalize(target) != target ||
        await FileSystemEntity.isLink(owner)) {
      return;
    }
    // Old versions reused one path for all tasks of a video and format.
    if (next.values.any(
      (other) =>
          other.localPath != null && path.equals(other.localPath!, target),
    )) {
      return;
    }
    try {
      await File(target).delete();
    } on FileSystemException {
      // An active cancellation may have already removed the partial file.
    }
  });
}

final downloadsStoreProvider = Provider<DownloadsStore>((ref) {
  return LocalDownloadsStore();
});
