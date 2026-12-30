import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../innertube/models/video_item.dart';

enum QueueSourceType { single, playlist, downloads, history, custom }

enum QueueRepeatMode { off, one, all }

class QueueEntry {
  final VideoItem video;
  final String? localPath;
  final String? playlistTitle;
  final (int, String?)? ownerKey;
  final bool isAudioOnly;

  const QueueEntry({
    required this.video,
    this.localPath,
    this.playlistTitle,
    this.ownerKey,
    this.isAudioOnly = false,
  });
}

class LinkedPlaylistCursor {
  final String playlistId;
  final String continuationToken;
  final String country;
  final Object session;
  final int loadedCount;

  const LinkedPlaylistCursor({
    required this.playlistId,
    required this.continuationToken,
    required this.country,
    required this.session,
    required this.loadedCount,
  });
}

class PlaybackQueueState {
  final List<QueueEntry> items;
  final int currentIndex;
  final QueueSourceType sourceType;
  final String? sourceTitle;
  final (int, String?)? sourceOwnerKey;
  final LinkedPlaylistCursor? linkedPlaylist;
  final QueueRepeatMode repeatMode;
  final bool isShuffled;
  final List<QueueEntry> originalItems;
  final List<QueueEntry> watchedHistoryStack;

  const PlaybackQueueState._({
    this.items = const [],
    this.currentIndex = -1,
    this.sourceType = QueueSourceType.single,
    this.sourceTitle,
    this.sourceOwnerKey,
    this.linkedPlaylist,
    this.repeatMode = QueueRepeatMode.off,
    this.isShuffled = false,
    this.originalItems = const [],
    this.watchedHistoryStack = const [],
  });

  QueueEntry? get current => currentIndex < 0 ? null : items[currentIndex];
  bool get needsLinkedPage =>
      linkedPlaylist != null && currentIndex + 1 == items.length;
  bool get hasNext => needsLinkedPage || nextIndex != null;
  int? get nextIndex {
    if (items.isEmpty || needsLinkedPage) return null;
    if (currentIndex + 1 < items.length) return currentIndex + 1;
    return repeatMode == QueueRepeatMode.all ? 0 : null;
  }
}

class PlaybackQueueNotifier extends StateNotifier<PlaybackQueueState> {
  PlaybackQueueNotifier() : super(const PlaybackQueueState._());

  void _updateQueueState({
    List<QueueEntry>? items,
    int? index,
    List<QueueEntry>? original,
    bool? shuffled,
    QueueRepeatMode? repeat,
    QueueSourceType? source,
    LinkedPlaylistCursor? cursor,
    bool clearCursor = false,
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
      sourceOwnerKey: state.sourceOwnerKey,
      linkedPlaylist: clearCursor ? null : cursor ?? state.linkedPlaylist,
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
    LinkedPlaylistCursor? linkedPlaylist,
  }) {
    if (entries.isEmpty) return clear();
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
                ownerKey: e.ownerKey,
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
      linkedPlaylist: linkedPlaylist,
      sourceOwnerKey: sourceType == QueueSourceType.playlist
          ? original.first.ownerKey
          : null,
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

  void clearLinkedPlaylist() {
    if (state.linkedPlaylist != null) _updateQueueState(clearCursor: true);
  }

  void appendLinkedPage(List<VideoItem> videos, LinkedPlaylistCursor? next) {
    final entries = [
      for (final video in videos)
        QueueEntry(
          video: video,
          playlistTitle: state.sourceTitle,
          ownerKey: state.sourceOwnerKey,
        ),
    ];
    _updateQueueState(
      items: [...state.items, ...entries],
      original: state.isShuffled ? [...state.originalItems, ...entries] : null,
      cursor: next,
      clearCursor: next == null,
    );
  }

  void playNext(VideoItem video, {String? localPath}) =>
      _insertQueueEntry(QueueEntry(video: video, localPath: localPath), next: true);

  void addToQueue(VideoItem video, {String? localPath}) =>
      _insertQueueEntry(QueueEntry(video: video, localPath: localPath), next: false);

  QueueEntry playNowPreservingQueue(VideoItem video) {
    final current = state.current;
    if (current == null) {
      playSingle(video);
      return state.current!;
    }
    if (current.video.id == video.id) return current;

    final nextIndex = state.currentIndex + 1;
    final existing = state.items
        .skip(nextIndex)
        .where((entry) => entry.video.id == video.id)
        .firstOrNull;
    final entry = existing ?? QueueEntry(video: video);

    List<QueueEntry> placeAfterCurrent(List<QueueEntry> items) {
      final order = [...items]..remove(entry);
      return order..insert(order.indexOf(current) + 1, entry);
    }

    _updateQueueState(
      items: placeAfterCurrent(state.items),
      clearCursor: existing == null,
      index: nextIndex,
      original: state.isShuffled
          ? placeAfterCurrent(state.originalItems)
          : null,
      repeat: state.repeatMode == QueueRepeatMode.one
          ? QueueRepeatMode.off
          : null,
      source: state.sourceType == QueueSourceType.single
          ? QueueSourceType.custom
          : null,
    );
    return entry;
  }

  void _insertQueueEntry(QueueEntry entry, {required bool next}) {
    List<QueueEntry> insert(List<QueueEntry> order) => [...order]
      ..insert(
        next && state.current != null
            ? order.indexOf(state.current!) + 1
            : order.length,
        entry,
      );
    _updateQueueState(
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
    _updateQueueState(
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

  void reorder(int oldIndex, int newIndex) {
    final items = [...state.items];
    if (oldIndex < 0 ||
        oldIndex >= items.length ||
        newIndex < 0 ||
        newIndex >= items.length) {
      return;
    }
    items.insert(newIndex, items.removeAt(oldIndex));
    _updateQueueState(items: items, index: items.indexOf(state.current!));
  }

  void toggleShuffle() {
    final current = state.current;
    if (current == null) return;
    if (state.isShuffled) {
      _updateQueueState(
        items: state.originalItems,
        index: state.originalItems.indexOf(current),
        shuffled: false,
      );
    } else {
      final rest = [...state.items]
        ..removeAt(state.currentIndex)
        ..shuffle();
      _updateQueueState(items: [current, ...rest], index: 0, shuffled: true);
    }
  }

  void cycleRepeatMode() => setRepeatMode(
    QueueRepeatMode.values[(state.repeatMode.index + 1) %
        QueueRepeatMode.values.length],
  );
  void setRepeatMode(QueueRepeatMode mode) => _updateQueueState(repeat: mode);

  QueueEntry? jumpTo(int index) {
    if (index < 0 || index >= state.items.length) return null;
    _updateQueueState(
      index: index,
      repeat:
          index != state.currentIndex && state.repeatMode == QueueRepeatMode.one
          ? QueueRepeatMode.off
          : null,
    );
    return state.current;
  }

  QueueEntry? peekNextEntry() {
    final index = state.nextIndex;
    return index == null ? null : state.items[index];
  }

  QueueEntry? nextEntry() {
    final index = state.nextIndex;
    return index == null ? null : jumpTo(index);
  }

  QueueEntry? previousEntry() {
    if (state.currentIndex > 0) return jumpTo(state.currentIndex - 1);
    if (state.repeatMode == QueueRepeatMode.all && state.items.length > 1) {
      return jumpTo(state.items.length - 1);
    }
    if (state.watchedHistoryStack.isEmpty) return null;
    if (state.sourceType == QueueSourceType.playlist ||
        state.items.length > 1) {
      return null;
    }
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

  bool retainOwner((int, String?)? active) {
    bool keep(QueueEntry e) => e.ownerKey == null || e.ownerKey == active;
    final dropSource =
        state.sourceOwnerKey != null && state.sourceOwnerKey != active;
    final items = state.items.where(keep).toList();
    final history = state.watchedHistoryStack.where(keep).toList();
    if (!dropSource &&
        items.length == state.items.length &&
        history.length == state.watchedHistoryStack.length) {
      return false;
    }

    final current = state.current;
    final revoked = current != null && !keep(current);
    state = PlaybackQueueState._(
      items: List.unmodifiable(items),
      currentIndex: items.isEmpty
          ? -1
          : revoked
          ? 0
          : items.indexOf(current!),
      originalItems: List.unmodifiable(state.originalItems.where(keep)),
      watchedHistoryStack: List.unmodifiable(history),
      sourceType: items.isEmpty
          ? QueueSourceType.single
          : dropSource
          ? QueueSourceType.custom
          : state.sourceType,
      sourceTitle: dropSource ? null : state.sourceTitle,
      sourceOwnerKey: dropSource ? null : state.sourceOwnerKey,
      linkedPlaylist: dropSource ? null : state.linkedPlaylist,
      isShuffled: items.isNotEmpty && state.isShuffled,
      repeatMode: revoked ? QueueRepeatMode.off : state.repeatMode,
    );
    return revoked;
  }

  void clear() => state = const PlaybackQueueState._();
}

final playbackQueueProvider =
    StateNotifierProvider<PlaybackQueueNotifier, PlaybackQueueState>(
      (ref) => PlaybackQueueNotifier(),
    );
