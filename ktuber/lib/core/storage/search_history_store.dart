import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

abstract class SearchHistoryStore {
  Future<List<String>> getHistory();
  Future<void> addQuery(String query);
  Future<void> removeQuery(String query);
  Future<void> clearAll();
}

class LocalSearchHistoryStore implements SearchHistoryStore {
  static const String _fileName = 'search_history.json';
  static const int _maxItems = 30;
  List<String>? _memoryCache;

  Future<File> _getFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  @override
  Future<List<String>> getHistory() async {
    if (_memoryCache != null) return List.unmodifiable(_memoryCache!);
    try {
      final file = await _getFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        final list = (jsonDecode(content) as List).cast<String>();
        _memoryCache = list;
        return List.unmodifiable(_memoryCache!);
      }
    } catch (_) {}
    _memoryCache = [];
    return [];
  }

  @override
  Future<void> addQuery(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;

    final history = (await getHistory()).toList();
    history.remove(clean);
    history.insert(0, clean);

    if (history.length > _maxItems) {
      history.removeRange(_maxItems, history.length);
    }
    _memoryCache = history;

    try {
      final file = await _getFile();
      await file.writeAsString(jsonEncode(history));
    } catch (_) {}
  }

  @override
  Future<void> removeQuery(String query) async {
    final history = (await getHistory()).toList();
    history.remove(query);
    _memoryCache = history;

    try {
      final file = await _getFile();
      await file.writeAsString(jsonEncode(history));
    } catch (_) {}
  }

  @override
  Future<void> clearAll() async {
    _memoryCache = [];
    try {
      final file = await _getFile();
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

final searchHistoryStoreProvider = Provider<SearchHistoryStore>((ref) {
  return LocalSearchHistoryStore();
});
