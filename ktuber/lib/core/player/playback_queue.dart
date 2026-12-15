import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../innertube/models/video_item.dart';

enum QueueSourceType { single, playlist, downloads, history, custom }

enum QueueRepeatMode { off, one, all }

class QueueEntry {
  final VideoItem video;
  final String? localPath;
  final String? playlistTitle;
  final bool isAudioOnly;

  const QueueEntry({
    required this.video,
    this.localPath,
    this.playlistTitle,
    this.isAudioOnly = false,
  });
}

class PlaybackQueueState {
  final List<QueueEntry> items;
  final int currentIndex;
  final QueueSourceType sourceType;
  final String? sourceTitle;
  final QueueRepeatMode repeatMode;
  final bool isShuffled;
  final List<QueueEntry> originalItems;
  final List<QueueEntry> watchedHistoryStack;

  const PlaybackQueueState._({
    this.items = const [],
    this.currentIndex = -1,
    this.sourceType = QueueSourceType.single,
    this.sourceTitle,
    this.repeatMode = QueueRepeatMode.off,
    this.isShuffled = false,
    this.originalItems = const [],
    this.watchedHistoryStack = const [],
  });

  QueueEntry? get current => currentIndex < 0 ? null : items[currentIndex];
  bool get hasNext =>
      items.isNotEmpty &&
      (currentIndex + 1 < items.length || repeatMode == QueueRepeatMode.all);
}

class PlaybackQueueNotifier extends StateNotifier<PlaybackQueueState> {
  PlaybackQueueNotifier() : super(const PlaybackQueueState._());

  void _update({
    List<QueueEntry>? items,
    int? index,
    List<QueueEntry>? original,
    bool? shuffled,
    QueueRepeatMode? repeat,
    QueueSourceType? source,
  }) {
    final order = items == null
        ? state.items
        : List<QueueEntry>.unmodifiable(items);
    final isShuffled = shuffled ?? state.isShuffled;
    state = PlaybackQueueState._(
      items: order,
      currentIndex: index ?? state.currentIndex,
      sourceType: source ?? state.sourceType,
      sourceTitle: state.sourceTitle,
      repeatMode: repeat ?? state.repeatMode,
      isShuffled: isShuffled,
      originalItems: !isShuffled
          ? order
          : original == null
          ? state.originalItems
          : List.unmodifiable(original),
      watchedHistoryStack: state.watchedHistoryStack,
    );
  }

  void playSingle(
    VideoItem video, {
    String? localPath,
    bool isAudioOnly = false,
  }) => playList([
    QueueEntry(video: video, localPath: localPath, isAudioOnly: isAudioOnly),
  ], sourceType: QueueSourceType.single);

  void playList(
    List<QueueEntry> entries, {
    int startIndex = 0,
    bool shuffle = false,
    QueueSourceType sourceType = QueueSourceType.playlist,
    String? sourceTitle,
  }) {
    if (entries.isEmpty) return clear();
    // Each occurrence needs its own identity, even when a video appears twice.
    final seen = <QueueEntry>{};
    final original = List<QueueEntry>.unmodifiable(
      entries.map(
        (e) => seen.add(e)
            ? e
            : QueueEntry(
                video: e.video,
                localPath: e.localPath,
                isAudioOnly: e.isAudioOnly,
                playlistTitle: e.playlistTitle,
              ),
      ),
    );
    final items = shuffle
        ? List<QueueEntry>.unmodifiable([...original]..shuffle())
        : original;
    final index = startIndex.clamp(0, items.length - 1);
    final previous = state.current;
    final history = [...state.watchedHistoryStack];
    if (previous != null && previous.video.id != items[index].video.id) {
      history.add(previous);
      if (history.length > 50) history.removeAt(0);
    }
    state = PlaybackQueueState._(
      items: items,
      currentIndex: index,
      sourceType: sourceType,
      sourceTitle: sourceTitle,
      isShuffled: shuffle,
      originalItems: original,
      watchedHistoryStack: List.unmodifiable(history),
      repeatMode:
          previous?.video.id == items[index].video.id ||
              state.repeatMode == QueueRepeatMode.all
          ? state.repeatMode
          : QueueRepeatMode.off,
    );
  }

  void playNext(VideoItem video, {String? localPath}) =>
      _insert(QueueEntry(video: video, localPath: localPath), next: true);

  void addToQueue(VideoItem video, {String? localPath}) =>
      _insert(QueueEntry(video: video, localPath: localPath), next: false);

  void _insert(QueueEntry entry, {required bool next}) {
    List<QueueEntry> insert(List<QueueEntry> order) => [...order]
      ..insert(
        next && state.current != null
            ? order.indexOf(state.current!) + 1
            : order.length,
        entry,
      );
    _update(
      items: insert(state.items),
      index: state.items.isEmpty ? 0 : null,
      original: state.isShuffled ? insert(state.originalItems) : null,
      source: state.sourceType == QueueSourceType.single
          ? QueueSourceType.custom
          : null,
    );
  }

  void removeAt(int index) {
    if (index < 0 || index >= state.items.length) return;
    if (state.items.length == 1) return clear();
    final items = [...state.items]..removeAt(index);
    final current = state.currentIndex;
    _update(
      items: items,
      index: index < current || current == items.length ? current - 1 : current,
      repeat: current == index && state.repeatMode == QueueRepeatMode.one
          ? QueueRepeatMode.off
          : null,
      original: state.isShuffled
          ? ([...state.originalItems]..remove(state.items[index]))
          : null,
    );
  }

  /// Both indices refer to final item positions, not insertion gaps.
  void reorder(int oldIndex, int newIndex) {
    final items = [...state.items];
    if (oldIndex < 0 ||
        oldIndex >= items.length ||
        newIndex < 0 ||
        newIndex >= items.length) {
      return;
    }
    items.insert(newIndex, items.removeAt(oldIndex));
    _update(items: items, index: items.indexOf(state.current!));
  }

  void toggleShuffle() {
    final current = state.current;
    if (current == null) return;
    if (state.isShuffled) {
      _update(
        items: state.originalItems,
        index: state.originalItems.indexOf(current),
        shuffled: false,
      );
    } else {
      final rest = [...state.items]
        ..removeAt(state.currentIndex)
        ..shuffle();
      _update(items: [current, ...rest], index: 0, shuffled: true);
    }
  }

  void cycleRepeatMode() => setRepeatMode(
    QueueRepeatMode.values[(state.repeatMode.index + 1) %
        QueueRepeatMode.values.length],
  );
  void setRepeatMode(QueueRepeatMode mode) => _update(repeat: mode);

  QueueEntry? jumpTo(int index) {
    if (index < 0 || index >= state.items.length) return null;
    _update(
      index: index,
      repeat:
          index != state.currentIndex && state.repeatMode == QueueRepeatMode.one
          ? QueueRepeatMode.off
          : null,
    );
    return state.current;
  }

  int? get _nextIndex =>
      state.hasNext ? (state.currentIndex + 1) % state.items.length : null;

  QueueEntry? peekNextEntry() {
    final index = _nextIndex;
    return index == null ? null : state.items[index];
  }

  QueueEntry? nextEntry() {
    final index = _nextIndex;
    return index == null ? null : jumpTo(index);
  }

  QueueEntry? previousEntry() {
    if (state.currentIndex > 0) return jumpTo(state.currentIndex - 1);
    if (state.watchedHistoryStack.isEmpty) return null;
    final history = [...state.watchedHistoryStack];
    final items = List<QueueEntry>.unmodifiable([history.removeLast()]);
    state = PlaybackQueueState._(
      items: items,
      originalItems: items,
      currentIndex: 0,
      watchedHistoryStack: List.unmodifiable(history),
      repeatMode: state.repeatMode == QueueRepeatMode.all
          ? QueueRepeatMode.all
          : QueueRepeatMode.off,
    );
    return state.current;
  }

  void clear() => state = const PlaybackQueueState._();
}

final playbackQueueProvider =
    StateNotifierProvider<PlaybackQueueNotifier, PlaybackQueueState>(
      (ref) => PlaybackQueueNotifier(),
    );
