import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/player/playback_queue.dart';
import '../../providers/player_provider.dart';

void enqueueVideo(BuildContext context, VideoItem video, {required bool next}) {
  final scope = ProviderScope.containerOf(context, listen: false);
  final player = scope.read(playerProvider.notifier);
  final empty = scope.read(playbackQueueProvider).items.isEmpty;
  final queue = scope.read(playbackQueueProvider.notifier);
  if (next) {
    queue.playNext(video);
  } else {
    queue.addToQueue(video);
  }
  if (empty) player.jumpToQueueItem(0);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        next ? 'Phát tiếp theo: ${video.title}' : 'Đã thêm vào danh sách chờ',
      ),
    ),
  );
}

class QueueBar extends ConsumerWidget {
  const QueueBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = ref.watch(playbackQueueProvider);
    if (order.items.isEmpty) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.queue_music),
      title: Text(
        order.sourceTitle ?? 'Danh sách chờ',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text('${order.currentIndex + 1} / ${order.items.length}'),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        builder: (_) => const QueueBottomSheet(),
      ),
    );
  }
}

class QueueBottomSheet extends ConsumerWidget {
  const QueueBottomSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = ref.watch(playbackQueueProvider);
    final queue = ref.read(playbackQueueProvider.notifier);
    final player = ref.read(playerProvider.notifier);
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  order.sourceTitle ?? 'Danh sách chờ',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text('${order.currentIndex + 1} / ${order.items.length}'),
              IconButton(
                tooltip: order.isShuffled ? 'Tắt trộn bài' : 'Trộn bài',
                onPressed: queue.toggleShuffle,
                color: order.isShuffled
                    ? Theme.of(context).colorScheme.primary
                    : null,
                isSelected: order.isShuffled,
                icon: const Icon(Icons.shuffle),
              ),
              IconButton(
                tooltip: switch (order.repeatMode) {
                  QueueRepeatMode.off => 'Lặp lại: Tắt',
                  QueueRepeatMode.one => 'Lặp lại: Một video',
                  QueueRepeatMode.all => 'Lặp lại: Tất cả',
                },
                color: order.repeatMode != QueueRepeatMode.off
                    ? Theme.of(context).colorScheme.primary
                    : null,
                onPressed: queue.cycleRepeatMode,
                isSelected: order.repeatMode != QueueRepeatMode.off,
                icon: Icon(
                  order.repeatMode == QueueRepeatMode.one
                      ? Icons.repeat_one
                      : Icons.repeat,
                ),
              ),
            ],
          ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: order.items.length,
              onReorder: (from, to) =>
                  queue.reorder(from, to > from ? to - 1 : to),
              itemBuilder: (context, i) {
                final item = order.items[i];
                return ListTile(
                  key: ObjectKey(item),
                  selected: order.currentIndex == i,
                  leading: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_handle),
                  ),
                  title: Text(
                    item.video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => player.jumpToQueueItem(i),
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Xóa khỏi danh sách chờ',
                    onPressed: () {
                      player.removeQueueItem(i);
                      if (order.items.length == 1) Navigator.pop(context);
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
