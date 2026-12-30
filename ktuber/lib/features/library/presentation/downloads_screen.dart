import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/download/download_task.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/player/playback_queue.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/dock_snackbar.dart';
import '../../../core/theme/yt_theme.dart';
import '../../player/providers/player_provider.dart';
import '../../player/presentation/watch_navigation.dart';
import '../providers/downloads_provider.dart';
import 'widgets/library_media.dart';

enum _DownloadFilter {
  all('Tất cả'),
  video('Video'),
  audio('Chỉ âm thanh');

  const _DownloadFilter(this.label);
  final String label;
}

class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  static const routeName = '/downloads';

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  _DownloadFilter _filter = _DownloadFilter.all;
  final _selected = <String>{};
  bool _selecting = false;
  bool _deleting = false;

  void _toggleDownloadSelection(String id) {
    if (_deleting) return;
    setState(() {
      _selecting = true;
      if (!_selected.add(id)) _selected.remove(id);
    });
  }

  Future<void> _deleteSelected(Set<String> ids) async {
    if (_deleting || ids.isEmpty) return;
    setState(() => _deleting = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Xóa các bản tải xuống?'),
          content: Text('Sẽ xóa ${ids.length} mục đã chọn trên thiết bị này.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Hủy'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Xóa'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final failed = await ref
          .read(downloadsProvider.notifier)
          .removeDownloads(ids);
      if (!mounted) return;
      setState(() {
        _selected
          ..clear()
          ..addAll(failed);
        _selecting = failed.isNotEmpty;
      });
      if (failed.isNotEmpty) {
        showDockAwareSnackBar(
          context,
          const Text('Không thể xóa một số bản tải xuống. Vui lòng thử lại.'),
        );
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _playAllAudio() {
    if (ModalRoute.of(context)?.isCurrent == false ||
        ref.read(playerExpandedProvider)) {
      return;
    }
    final entries = ref
        .read(downloadsProvider)
        .tasks
        .where((task) => task.isAudioOnly)
        .map(_buildOfflineQueueEntry)
        .nonNulls
        .toList();
    if (entries.isEmpty) {
      showDockAwareSnackBar(
        context,
        const Text('Không tìm thấy tệp âm thanh đã tải.'),
      );
      return;
    }
    ref
        .read(playerProvider.notifier)
        .playQueue(
          entries,
          source: QueueSourceType.downloads,
          title: 'Âm thanh đã tải xuống',
        );
    ref.read(playerExpandedProvider.notifier).state = true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(downloadsProvider);
    final tasks = state.tasks
        .where(
          (task) => switch (_filter) {
            _DownloadFilter.all => true,
            _DownloadFilter.video => !task.isAudioOnly,
            _DownloadFilter.audio => task.isAudioOnly,
          },
        )
        .toList();
    final selected = state.tasks
        .where((task) => _selected.contains(task.id))
        .map((task) => task.id)
        .toSet();
    final hasAudio = state.tasks.any(
      (task) => task.isCompleted && task.isAudioOnly,
    );
    final bytes = state.downloadedBytes;
    final size = bytes >= 1073741824
        ? '${(bytes / 1073741824).toStringAsFixed(2)} GB'
        : '${(bytes / 1048576).toStringAsFixed(2)} MB';
    final now = DateTime.now();
    String dayOf(DownloadTask task) {
      final stamp = task.createdAt;
      return stamp == null ? 'Không rõ ngày' : libraryDay(stamp, now);
    }

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        title: Text(
          _selecting ? 'Đã chọn ${selected.length}' : 'Video đã tải xuống',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.inkPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          if (_selecting)
            IconButton(
              tooltip: 'Xóa mục đã chọn',
              icon: const Icon(KtuberIcons.delete),
              onPressed: _deleting || selected.isEmpty
                  ? null
                  : () => _deleteSelected(selected),
            ),
          if (state.tasks.isNotEmpty || _selecting)
            IconButton(
              tooltip: _selecting ? 'Thoát chọn' : 'Chọn nhiều mục',
              icon: Icon(_selecting ? KtuberIcons.close : Icons.checklist),
              onPressed: _deleting
                  ? null
                  : () => setState(() {
                      _selecting = !_selecting;
                      _selected.clear();
                    }),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: state.tasks.isEmpty
            ? (state.isLoading
                  ? Center(child: CircularProgressIndicator(color: p.actionBg))
                  : Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: p.surfaceTonal,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                KtuberIcons.download,
                                size: 32,
                                color: p.inkSecondary,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Chưa có video tải xuống',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: p.inkPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Các video tải về sẽ xuất hiện ở đây và phát offline',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: p.inkSecondary,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '0 mục · $size',
                              style: mediaDigits.copyWith(
                                color: p.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ))
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 24),
                itemCount: 1 + (tasks.isEmpty ? 1 : tasks.length),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${state.tasks.length} mục · $size',
                          style: mediaDigits.copyWith(color: p.inkSecondary),
                        ),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final filter in _DownloadFilter.values)
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    end: 8,
                                  ),
                                  child: FilterChip(
                                    label: Text(filter.label),
                                    selected: filter == _filter,
                                    onSelected: (_) =>
                                        setState(() => _filter = filter),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (hasAudio && !_selecting)
                          TextButton.icon(
                            onPressed: _playAllAudio,
                            icon: const Icon(KtuberIcons.play),
                            label: const Text('Phát tất cả âm thanh'),
                          ),
                      ],
                    );
                  }
                  if (tasks.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Không có bản tải xuống phù hợp'),
                    );
                  }
                  final i = index - 1;
                  final task = tasks[i];
                  final day = dayOf(task);
                  final showDay = i == 0 || dayOf(tasks[i - 1]) != day;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showDay)
                        Padding(
                          padding: const EdgeInsets.only(top: 16, bottom: 6),
                          child: Text(
                            day,
                            style: mediaDigits.copyWith(
                              color: p.inkPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.25,
                            ),
                          ),
                        ),
                      _DownloadRow(
                        task: task,
                        key: ValueKey(task.id),
                        selecting: _selecting,
                        selected: selected.contains(task.id),
                        onSelect: () => _toggleDownloadSelection(task.id),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

QueueEntry? _buildOfflineQueueEntry(DownloadTask task) {
  final path = task.localPath;
  if (!task.isCompleted || path == null || !File(path).existsSync()) {
    return null;
  }
  return QueueEntry(
    localPath: path,
    isAudioOnly: task.isAudioOnly,
    video: VideoItem(
      id: task.videoId,
      title: task.title,
      author: task.author,
      duration: '',
      thumbnailUrl: task.thumbnailUrl ?? '',
    ),
  );
}

class _DownloadRow extends ConsumerWidget {
  const _DownloadRow({
    super.key,
    required this.task,
    required this.selecting,
    required this.selected,
    required this.onSelect,
  });
  final DownloadTask task;
  final bool selecting, selected;
  final VoidCallback onSelect;

  void _playDownloadedMedia(BuildContext context, WidgetRef ref) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final entries = <QueueEntry>[];
    var start = -1;
    for (final download in ref.read(downloadsProvider).tasks) {
      final entry = _buildOfflineQueueEntry(download);
      if (entry == null) continue;
      if (download.id == task.id) start = entries.length;
      entries.add(entry);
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
    final p = context.palette;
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
        KtuberIcons.pause,
        notifier.pauseDownload,
      ),
      DownloadStatus.paused => (
        'Tiếp tục',
        KtuberIcons.play,
        notifier.resumeDownload,
      ),
      DownloadStatus.failed => (
        'Thử lại',
        KtuberIcons.refresh,
        notifier.retryDownload,
      ),
      DownloadStatus.completed when missing => (
        'Tải lại',
        KtuberIcons.download,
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
              onLongPress: onSelect,
              onTap: selecting
                  ? onSelect
                  : !task.isCompleted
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
                      _playDownloadedMedia(context, ref);
                    },
              child: LibraryMediaRow(
                title: task.title,
                author: task.author,
                detail: detail,
                thumbnail: LibraryThumbnail(
                  url: task.thumbnailUrl,
                  badge: task.quality,
                  fallback: task.isAudioOnly
                      ? KtuberIcons.music
                      : KtuberIcons.videoFile,
                  progress: task.status == DownloadStatus.downloading
                      ? LinearProgressIndicator(
                          value: hasTotal ? progress : null,
                          minHeight: 3,
                          backgroundColor: p.surfaceTonal,
                          color: p.actionBg,
                        )
                      : null,
                ),
              ),
            ),
          ),
          if (selecting)
            Checkbox(
              value: selected,
              onChanged: (_) => onSelect(),
              semanticLabel: task.title,
            )
          else
            Column(
              children: [
                if (action != null)
                  IconButton(
                    tooltip: action.$1,
                    icon: Icon(action.$2, color: p.inkSecondary),
                    onPressed: () => run(action.$3),
                  ),
                IconButton(
                  tooltip: cancel ? 'Hủy tải xuống' : 'Xóa bản tải xuống',
                  icon: Icon(
                    cancel ? KtuberIcons.close : KtuberIcons.delete,
                    color: p.inkSecondary,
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
                            style: TextButton.styleFrom(
                              foregroundColor: p.danger,
                            ),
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
