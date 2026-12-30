import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/player/playback_queue.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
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
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          leading: Icon(KtuberIcons.queue, color: p.inkPrimary, size: 20),
          title: Text(
            order.sourceTitle ?? 'Danh sách chờ',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          trailing: Text(
            '${order.currentIndex + 1} / ${order.items.length}',
            style: TextStyle(
              color: p.inkSecondary,
              fontSize: 13,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          onTap: () => showModalBottomSheet<void>(
            context: context,
            useRootNavigator: true,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: Colors.transparent,
            builder: (_) => const QueueBottomSheet(),
          ),
        ),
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
    final p = context.palette;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      child: KtuberBottomSheetFrame(
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    order.sourceTitle ?? 'Danh sách chờ',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.inkPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.25,
                    ),
                  ),
                ),
                Text(
                  '${order.currentIndex + 1} / ${order.items.length}',
                  style: TextStyle(
                    color: p.inkSecondary,
                    fontSize: 13,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                IconButton(
                  tooltip: order.isShuffled ? 'Tắt trộn bài' : 'Trộn bài',
                  onPressed: queue.toggleShuffle,
                  color: order.isShuffled ? p.navActiveIcon : p.inkSecondary,
                  isSelected: order.isShuffled,
                  icon: const Icon(KtuberIcons.shuffle),
                ),
                IconButton(
                  tooltip: switch (order.repeatMode) {
                    QueueRepeatMode.off => 'Lặp lại: Tắt',
                    QueueRepeatMode.one => 'Lặp lại: Một video',
                    QueueRepeatMode.all => 'Lặp lại: Tất cả',
                  },
                  color: order.repeatMode != QueueRepeatMode.off
                      ? p.navActiveIcon
                      : p.inkSecondary,
                  onPressed: queue.cycleRepeatMode,
                  isSelected: order.repeatMode != QueueRepeatMode.off,
                  icon: Icon(
                    order.repeatMode == QueueRepeatMode.one
                        ? KtuberIcons.repeatOne
                        : KtuberIcons.repeat,
                  ),
                ),
              ],
            ),
            Divider(height: 1, thickness: 0.5, color: p.hairline),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: order.items.length,
                onReorder: (from, to) =>
                    queue.reorder(from, to > from ? to - 1 : to),
                itemBuilder: (context, i) {
                  final item = order.items[i];
                  final isSelected = order.currentIndex == i;
                  return ListTile(
                    key: ObjectKey(item),
                    selected: isSelected,
                    selectedTileColor: p.actionTonalBg,
                    leading: ReorderableDragStartListener(
                      index: i,
                      child: Icon(
                        KtuberIcons.dragHandle,
                        color: p.inkSecondary,
                      ),
                    ),
                    title: Text(
                      item.video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isSelected ? p.navActiveIcon : p.inkPrimary,
                        fontWeight: isSelected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    onTap: () => player.jumpToQueueItem(i),
                    trailing: IconButton(
                      icon: Icon(KtuberIcons.close, color: p.inkSecondary),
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
      ),
    );
  }
}
