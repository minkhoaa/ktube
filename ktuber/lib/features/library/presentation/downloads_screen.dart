import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/download/download_task.dart';
import '../../../core/innertube/models/video_item.dart';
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
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasTotal = task.totalBytes > 0;
    final progress = task.progressPercentage;
    final size = task.formattedDownloadedSize;
    final available = task.isCompleted && task.localPath?.isNotEmpty == true;
    final detail = switch (task.status) {
      DownloadStatus.downloading =>
        hasTotal
            ? '${(progress * 100).toInt()}% · $size / ${task.formattedTotalSize}'
            : 'Đang tải · $size',
      DownloadStatus.failed => 'Tải thất bại',
      DownloadStatus.pending => 'Đang chờ',
      DownloadStatus.paused => 'Đã tạm dừng · $size',
      DownloadStatus.completed =>
        !available
            ? 'Thiếu đường dẫn tệp'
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
              onTap: !available
                  ? null
                  : () {
                      final video = VideoItem(
                        id: task.videoId,
                        title: task.title,
                        author: task.author,
                        duration: '',
                        thumbnailUrl: task.thumbnailUrl ?? '',
                      );
                      openWatch(context, ref, video, localPath: task.localPath!);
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
          IconButton(
            tooltip: 'Xóa bản tải xuống',
            icon: const Icon(Icons.delete_outline, color: libraryMuted),
            onPressed: () async {
              final remove = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  scrollable: true,
                  title: const Text('Xóa bản tải xuống?'),
                  content: Text(task.title),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Hủy'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Xóa'),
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
    );
  }
}
