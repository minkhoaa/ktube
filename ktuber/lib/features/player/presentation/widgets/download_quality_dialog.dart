import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/download/download_option.dart';
import '../../../../core/download/ktuber_downloader_service.dart';
import '../../../../core/download/download_task.dart';
import '../../../../core/innertube/models/stream_manifest.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../library/providers/downloads_provider.dart';
import '../../../settings/providers/settings_provider.dart';
import '../../providers/player_provider.dart';
import 'player_more_options_sheet.dart';

enum _DuplicateChoice { play, replace, keepBoth }

Future<void> showDownloadDialog(BuildContext context, VideoItem video) async {
  final scope = ProviderScope.containerOf(context, listen: false);
  Future<(StreamManifest, int)> loadFormats() async {
    final cached = await scope
        .read(playerServiceProvider)
        .getCachedManifestFormats(video.id);
    final client = cached == null ? scope.read(innertubeClientProvider) : null;
    final manifest =
        cached ??
        (video.isShort
            ? await client!.getPlayerManifestWithOptions(
                video.id,
                isShort: true,
              )
            : await client!.getPlayerManifest(video.id));
    return (manifest, await KtuberDownloaderService.androidSdk());
  }

  var request = loadFormats();
  try {
    final option = await showModalBottomSheet<DownloadOption>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, update) => FutureBuilder(
          future: request,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return PlayerSheet(
                title: 'Không thể tải danh sách định dạng',
                children: [
                  PlayerOption(
                    label: 'Thử lại',
                    onTap: () => update(() => request = loadFormats()),
                  ),
                ],
              );
            }
            final data = snapshot.data;
            if (data == null) {
              return const PlayerSheet(
                title: 'Tải xuống video',
                children: [
                  Padding(
                    padding: EdgeInsets.all(24),
                    child: LinearProgressIndicator(
                      semanticsLabel: 'Đang tải các định dạng',
                    ),
                  ),
                ],
              );
            }
            final (manifest, sdk) = data;
            final playing = scope.read(playerProvider);
            return DownloadQualityDialog(
              manifest: manifest,
              videoTitle: video.title,
              preferVietnamese: scope
                  .read(settingsProvider)
                  .prioritizeVietnameseDub,
              preferredAudioTrackId: playing.currentVideo?.id == video.id
                  ? playing.selectedAudioTrack?.id
                  : null,
              androidSdk: sdk,
              onSelectOption: (option) => Navigator.pop(sheetContext, option),
            );
          },
        ),
      ),
    );
    if (option == null || !context.mounted) return;
    final duplicate = await scope
        .read(downloaderServiceProvider)
        .findCompletedDuplicate(
          videoId: video.id,
          quality: option.quality,
          isAudioOnly: option.isAudioOnly,
        );
    if (!context.mounted) return;
    String? replaceId;
    if (duplicate != null) {
      final choice = await _showDuplicateChoice(context, duplicate);
      if (choice == null || !context.mounted) return;
      if (choice == _DuplicateChoice.play) {
        scope
            .read(playerProvider.notifier)
            .playOfflineVideo(
              video: video,
              localPath: duplicate.localPath,
              isAudioOnly: duplicate.isAudioOnly,
            );
        scope.read(playerExpandedProvider.notifier).state = true;
        return;
      }
      if (choice == _DuplicateChoice.replace) replaceId = duplicate.id;
    }
    await scope
        .read(downloadsProvider.notifier)
        .startDownload(
          video: video,
          format: option.format,
          isAudioOnly: option.isAudioOnly,
          adaptiveAudio: option.audio,
          replaceId: replaceId,
        );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Bắt đầu tải ${video.title} (${option.quality})')),
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể bắt đầu tải xuống. Vui lòng thử lại.'),
        ),
      );
    }
  }
}

Future<_DuplicateChoice?> _showDuplicateChoice(
  BuildContext context,
  DownloadTask task,
) => showModalBottomSheet<_DuplicateChoice>(
  context: context,
  backgroundColor: Colors.transparent,
  builder: (sheetContext) => PlayerSheet(
    title: 'Video đã có trong mục tải xuống',
    subtitle: '${task.title} · ${task.quality}',
    children: [
      for (final (choice, icon, label) in const [
        (_DuplicateChoice.play, Icons.play_arrow_rounded, 'Phát bản đã tải'),
        (_DuplicateChoice.replace, Icons.refresh_rounded, 'Tải lại / Ghi đè'),
        (_DuplicateChoice.keepBoth, Icons.copy_rounded, 'Tải thêm bản mới'),
      ])
        PlayerOption(
          icon: icon,
          label: label,
          onTap: () => Navigator.pop(sheetContext, choice),
        ),
    ],
  ),
);

class DownloadQualityDialog extends StatelessWidget {
  final StreamManifest manifest;
  final String videoTitle;
  final ValueChanged<DownloadOption> onSelectOption;
  final bool preferVietnamese;
  final String? preferredAudioTrackId;
  final int androidSdk;

  const DownloadQualityDialog({
    super.key,
    required this.manifest,
    required this.videoTitle,
    required this.onSelectOption,
    this.preferVietnamese = true,
    this.preferredAudioTrackId,
    this.androidSdk = 24,
  });

  String _label(DownloadOption option) {
    final format = option.format;
    if (!option.isAudioOnly) {
      return '${option.quality} ${option.extension.toUpperCase()} (Video + Audio)';
    }
    final track = format.audioTrack?.displayName;
    final label = track?.isNotEmpty == true ? track : option.quality;
    return '$label (.${option.extension})';
  }

  String? _detail(DownloadOption option) {
    final bitrate = option.format.bitrate ?? 0;
    final bytes = option.estimatedBytes(manifest.approxDurationMs ?? 0);
    final details = [
      if (option.audio case final audio?)
        audio.audioTrack?.displayName ??
            'Âm thanh ${option.extension == 'mp4' ? 'AAC' : 'Opus'}',
      if (option.audio == null && bitrate > 0) '${bitrate ~/ 1000} kbps',
      if (bytes != null) '≈ ${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
    ];
    return details.isEmpty ? null : details.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final options = DownloadOption.fromManifest(
      manifest,
      preferVietnamese: preferVietnamese,
      preferredAudioTrackId: preferredAudioTrackId,
      androidSdk: androidSdk,
    );
    final videos = options.where((option) => !option.isAudioOnly);
    final audio = options.where((option) => option.isAudioOnly);
    return PlayerSheet(
      title: 'Tải xuống video',
      subtitle: videoTitle,
      children: [
        _header('Video (có âm thanh)'),
        if (videos.isEmpty)
          const PlayerOption(
            label: 'Không có luồng video kèm âm thanh khả dụng',
          ),
        for (final option in videos) _row(option),
        const Divider(height: 1, color: Color(0x14ffffff)),
        _header('Âm thanh (Audio-only)'),
        if (audio.isEmpty) const PlayerOption(label: 'Không có luồng âm thanh'),
        for (final option in audio) _row(option),
      ],
    );
  }

  Widget _row(DownloadOption option) => PlayerOption(
    icon: option.isAudioOnly
        ? Icons.music_note_rounded
        : Icons.download_rounded,
    label: _label(option),
    detail: _detail(option),
    badge: option.isAudioOnly
        ? null
        : PlayerOption.qualityBadge(option.quality),
    onTap: () => onSelectOption(option),
  );

  Widget _header(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: const TextStyle(
          color: Color(0xfff1f1f1),
          fontWeight: FontWeight.bold,
          fontSize: 14,
        ),
      ),
    ),
  );
}
