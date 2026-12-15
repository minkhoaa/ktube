import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/download/download_task.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/player/playback_queue.dart';
import '../../player/providers/player_provider.dart';
import '../../player/presentation/watch_navigation.dart';
import '../providers/downloads_provider.dart';
import 'widgets/library_media.dart';

class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadsProvider);
    final now = DateTime.now();
    String dayOf(DownloadTask task) {
      final stamp = task.createdAt;
      return stamp == null ? 'Không rõ ngày' : libraryDay(stamp, now);
    }

    return Scaffold(
      backgroundColor: const Color(0xff0f0f0f),
      appBar: AppBar(
        backgroundColor: const Color(0xff0f0f0f),
        title: const Text(
          'Video đã tải xuống',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: state.tasks.isEmpty
            ? (state.isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: Color(0xffff0033),
                      ),
                    )
                  : const Center(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.all(24),
                        child: Column(
                          children: [
                            Icon(
                              Icons.download_for_offline_outlined,
                              size: 64,
                              color: libraryMuted,
                            ),
                            SizedBox(height: 16),
                            Text(
                              'Chưa có video tải xuống',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Các video tải về sẽ xuất hiện ở đây và phát offline',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: libraryMuted,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ))
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 24),
                itemCount: state.tasks.length,
                itemBuilder: (context, i) {
                  final task = state.tasks[i];
                  final day = dayOf(task);
                  final showDay = i == 0 || dayOf(state.tasks[i - 1]) != day;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showDay)
                        Padding(
                          padding: const EdgeInsets.only(top: 16, bottom: 6),
                          child: Text(
                            day,
                            style: mediaDigits.copyWith(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      _DownloadRow(task: task, key: ValueKey(task.id)),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

class _DownloadRow extends ConsumerWidget {
  const _DownloadRow({super.key, required this.task});
  final DownloadTask task;

  void _play(BuildContext context, WidgetRef ref) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final entries = <QueueEntry>[];
    var start = -1;
    for (final download in ref.read(downloadsProvider).tasks) {
      final path = download.localPath;
      if (!download.isCompleted || path == null || !File(path).existsSync()) {
        continue;
      }
      if (download.id == task.id) start = entries.length;
      entries.add(
        QueueEntry(
          localPath: path,
          isAudioOnly: download.isAudioOnly,
          video: VideoItem(
            id: download.videoId,
            title: download.title,
            author: download.author,
            duration: '',
            thumbnailUrl: download.thumbnailUrl ?? '',
          ),
        ),
      );
    }
    if (start < 0) return;
    if (entries.length == 1) {
      openWatch(
        context,
        ref,
        entries.single.video,
        localPath: entries.single.localPath,
        isAudioOnly: entries.single.isAudioOnly,
      );
      return;
    }
    ref
        .read(playerProvider.notifier)
        .playQueue(
          entries,
          startIndex: start,
          source: QueueSourceType.downloads,
          title: 'Video đã tải xuống',
        );
    ref.read(playerExpandedProvider.notifier).state = true;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasTotal = task.hasKnownTotal;
    final progress = task.progressPercentage;
    final size = task.formattedDownloadedSize;
    final notifier = ref.read(downloadsProvider.notifier);
    final path = task.localPath;
    bool exists() => path != null && path.isNotEmpty && File(path).existsSync();
    final missing = task.isCompleted && !exists();
    final cancel =
        task.status == DownloadStatus.pending ||
        task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.paused;

    Future<void> run(Future<void> Function(String) action) async {
      try {
        await action(task.id);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Không thể cập nhật bản tải xuống. Vui lòng thử lại.',
              ),
            ),
          );
        }
      }
    }

    final action = switch (task.status) {
      DownloadStatus.downloading => (
        'Tạm dừng',
        Icons.pause,
        notifier.pauseDownload,
      ),
      DownloadStatus.paused => (
        'Tiếp tục',
        Icons.play_arrow,
        notifier.resumeDownload,
      ),
      DownloadStatus.failed => (
        'Thử lại',
        Icons.refresh,
        notifier.retryDownload,
      ),
      DownloadStatus.completed when missing => (
        'Tải lại',
        Icons.download,
        notifier.retryDownload,
      ),
      _ => null,
    };
    final detail = switch (task.status) {
      DownloadStatus.downloading =>
        hasTotal
            ? '${(progress * 100).toInt()}% · $size / ${task.formattedTotalSize}'
            : 'Đang tải · $size',
      DownloadStatus.failed => task.errorMessage ?? 'Tải thất bại',
      DownloadStatus.pending => 'Đang chờ',
      DownloadStatus.paused => 'Đã tạm dừng · $size',
      DownloadStatus.completed =>
        missing
            ? 'Không tìm thấy tệp đã tải.'
            : hasTotal
            ? task.formattedTotalSize
            : size,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: InkWell(
              onTap: !task.isCompleted
                  ? null
                  : () {
                      if (!exists()) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: const Text('Không tìm thấy tệp đã tải.'),
                            action: SnackBarAction(
                              label: 'Tải lại',
                              onPressed: () => run(notifier.retryDownload),
                            ),
                          ),
                        );
                        return;
                      }
                      _play(context, ref);
                    },
              child: LibraryMediaRow(
                title: task.title,
                author: task.author,
                detail: detail,
                thumbnail: LibraryThumbnail(
                  url: task.thumbnailUrl,
                  badge: task.quality,
                  fallback: task.isAudioOnly
                      ? Icons.music_note
                      : Icons.video_file_outlined,
                  progress: task.status == DownloadStatus.downloading
                      ? LinearProgressIndicator(
                          value: hasTotal ? progress : null,
                          minHeight: 3,
                          backgroundColor: Colors.white24,
                          color: const Color(0xffff0033),
                        )
                      : null,
                ),
              ),
            ),
          ),
          Column(
            children: [
              if (action != null)
                IconButton(
                  tooltip: action.$1,
                  icon: Icon(action.$2, color: libraryMuted),
                  onPressed: () => run(action.$3),
                ),
              IconButton(
                tooltip: cancel ? 'Hủy tải xuống' : 'Xóa bản tải xuống',
                icon: Icon(
                  cancel ? Icons.close : Icons.delete_outline,
                  color: libraryMuted,
                ),
                onPressed: () async {
                  final remove = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      scrollable: true,
                      title: Text(
                        cancel ? 'Hủy tải xuống?' : 'Xóa bản tải xuống?',
                      ),
                      content: Text(task.title),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: Text(cancel ? 'Không' : 'Hủy'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: Text(cancel ? 'Hủy tải xuống' : 'Xóa'),
                        ),
                      ],
                    ),
                  );
                  if (context.mounted && remove == true) {
                    try {
                      await ref
                          .read(downloadsProvider.notifier)
                          .removeDownload(task.id);
                    } catch (_) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Không thể xóa bản tải xuống. Vui lòng thử lại.',
                          ),
                        ),
                      );
                    }
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
