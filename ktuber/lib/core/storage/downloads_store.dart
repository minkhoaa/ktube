import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  Map<String, DownloadTask>? _memoryCache;

  Future<File> _getFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<void> _ensureLoaded() async {
    if (_memoryCache != null) return;
    try {
      final file = await _getFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        final List list = jsonDecode(content) as List;
        _memoryCache = {
          for (final item in list)
            (item['id'] as String): DownloadTask.fromMap(item as Map<String, dynamic>)
        };
        return;
      }
    } catch (_) {}
    _memoryCache = {};
  }

  Future<void> _persist() async {
    if (_memoryCache == null) return;
    try {
      final file = await _getFile();
      final list = _memoryCache!.values.map((t) => t.toMap()).toList();
      await file.writeAsString(jsonEncode(list));
    } catch (_) {}
  }

  @override
  Future<List<DownloadTask>> getAllDownloads() async {
    await _ensureLoaded();
    final list = _memoryCache!.values.toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  Future<DownloadTask?> getDownload(String id) async {
    await _ensureLoaded();
    return _memoryCache![id];
  }

  @override
  Future<void> saveDownload(DownloadTask task) async {
    await _ensureLoaded();
    _memoryCache![task.id] = task;
    await _persist();
  }

  @override
  Future<void> removeDownload(String id) async {
    await _ensureLoaded();
    final removed = _memoryCache!.remove(id);
    if (removed != null && removed.localPath != null) {
      try {
        final file = File(removed.localPath!);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    await _persist();
  }
}

final downloadsStoreProvider = Provider<DownloadsStore>((ref) {
  return LocalDownloadsStore();
});
