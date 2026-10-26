import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/download/download_task.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';
import '../providers/downloads_provider.dart';

class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadsProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: const Text(
          'Video đã tải xuống',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: state.isLoading && state.tasks.isEmpty
          ? const Center(child: CircularProgressIndicator(color: Colors.red))
          : state.tasks.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.download_for_offline_outlined, size: 72, color: Colors.white24),
                      SizedBox(height: 16),
                      Text(
                        'Chưa có video tải xuống',
                        style: TextStyle(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Các video tải về sẽ xuất hiện ở đây và phát offline',
                        style: TextStyle(color: Colors.white38, fontSize: 13),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  itemCount: state.tasks.length,
                  separatorBuilder: (context, index) => const Divider(color: Colors.white12, height: 1),
                  itemBuilder: (context, index) {
                    final task = state.tasks[index];
                    return _buildDownloadItem(context, ref, task);
                  },
                ),
    );
  }

  Widget _buildDownloadItem(BuildContext context, WidgetRef ref, DownloadTask task) {
    final isDownloading = task.status == DownloadStatus.downloading;
    final percentInt = (task.progressPercentage * 100).toInt();

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: Container(
        width: 60,
        height: 48,
        decoration: BoxDecoration(
          color: const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Center(
          child: Icon(
            task.isAudioOnly ? Icons.music_note : Icons.video_file_outlined,
            color: task.isAudioOnly ? Colors.blueAccent : Colors.redAccent,
            size: 28,
          ),
        ),
      ),
      title: Text(
        task.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white12,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  task.quality,
                  style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(width: 8),
              if (isDownloading)
                Text(
                  '$percentInt% • ${task.formattedDownloadedSize} / ${task.formattedTotalSize}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                )
              else if (task.isCompleted)
                Text(
                  task.formattedTotalSize,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                )
              else if (task.status == DownloadStatus.failed)
                const Text(
                  'Tải thất bại',
                  style: TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
            ],
          ),
          if (isDownloading) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: task.progressPercentage > 0 ? task.progressPercentage : null,
              backgroundColor: Colors.white12,
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.red),
              minHeight: 4,
            ),
          ],
        ],
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline, color: Colors.white38),
        onPressed: () {
          ref.read(downloadsProvider.notifier).removeDownload(task.id);
        },
      ),
      onTap: task.isCompleted && task.localPath != null
          ? () {
              // Play offline video
              final video = VideoItem(
                id: task.videoId,
                title: task.title,
                author: task.author,
                duration: '',
                thumbnailUrl: task.thumbnailUrl ?? '',
              );
              ref.read(playerProvider.notifier).playOfflineVideo(
                video: video,
                localPath: task.localPath!,
              );
              ref.read(playerExpandedProvider.notifier).state = true;
            }
          : null,
    );
  }
}
