import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../innertube/models/history_item.dart';
import 'atomic_json_store.dart';

typedef WatchHistory = ({List<HistoryItem> items, bool isPaused});

class WatchHistoryStore {
  WatchHistoryStore({DirectoryProvider? directoryProvider})
    : _store = AtomicJsonStore(
        'watch_history.json',
        directoryProvider: directoryProvider,
        defaults: () => (items: const [], isPaused: false),
        decode: (json) => _newest((
          items: [
            for (final row in json['items'] as List) HistoryItem.fromMap(row),
          ],
          isPaused: json['isPaused'] as bool? ?? false,
        )),
        encode: (history) => {
          'items': [for (final item in history.items) item.toMap()],
          'isPaused': history.isPaused,
        },
      );

  final AtomicJsonStore<WatchHistory> _store;

  static WatchHistory _newest(WatchHistory history) {
    final sorted = [...history.items]
      ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    return (
      items: List.unmodifiable(sorted.take(500)),
      isPaused: history.isPaused,
    );
  }

  Future<WatchHistory> load() => _store.read();

  Future<WatchHistory> update(WatchHistory Function(WatchHistory) change) =>
      _store.update((old) => _newest(change(old)));
}

final watchHistoryStoreProvider = Provider((ref) => WatchHistoryStore());
