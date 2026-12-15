import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'atomic_json_store.dart';

abstract class SearchHistoryStore {
  Future<List<String>> getHistory();
  Future<void> addQuery(String query);
  Future<void> removeQuery(String query);
  Future<void> clearAll();
}

class LocalSearchHistoryStore implements SearchHistoryStore {
  LocalSearchHistoryStore({DirectoryProvider? directoryProvider})
    : _store = AtomicJsonStore(
        'search_history.json',
        directoryProvider: directoryProvider,
        defaults: () => const [],
        decode: (json) => List<String>.from(json as List),
        encode: (items) => items,
      );

  final AtomicJsonStore<List<String>> _store;

  @override
  Future<List<String>> getHistory() async =>
      List.unmodifiable(await _store.read());

  @override
  Future<void> addQuery(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    await _store.update(
      (old) => [clean, ...old.where((q) => q != clean)].take(30).toList(),
    );
  }

  @override
  Future<void> removeQuery(String query) =>
      _store.update((old) => old.where((q) => q != query).toList());

  @override
  Future<void> clearAll() => _store.update((_) => const []);
}

final searchHistoryStoreProvider = Provider<SearchHistoryStore>((ref) {
  return LocalSearchHistoryStore();
});
