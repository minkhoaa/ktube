import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/download/download_option.dart';
import '../../../../core/download/ktuber_downloader_service.dart';
import '../../../../core/download/download_task.dart';
import '../../../../core/innertube/models/stream_manifest.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../library/providers/downloads_provider.dart';
import '../../../settings/providers/settings_provider.dart';
import '../../providers/player_provider.dart';
import 'player_more_options_sheet.dart';

enum _DuplicateChoice { play, replace, keepBoth }

Future<void> showDownloadDialog(BuildContext context, VideoItem video) async {
  final scope = ProviderScope.containerOf(context, listen: false);
  Future<(StreamManifest, int)> loadFormats() async {
    final sdkFuture = KtuberDownloaderService.androidSdk();
    final manifestFuture = () async {
      final cached = await scope
          .read(playerServiceProvider)
          .getCachedManifestFormats(video.id);
      if (cached != null) return cached;
      final client = scope.read(innertubeClientProvider);
      return video.isShort
          ? client.getPlayerManifestWithOptions(video.id, isShort: true)
          : client.getPlayerManifest(video.id);
    }();
    final results = await Future.wait([manifestFuture, sdkFuture]);
    return (results[0] as StreamManifest, results[1] as int);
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
            final downloadedKeys = {
              for (final task in scope.read(downloadsProvider).tasks)
                if (task.videoId == video.id && task.isCompleted)
                  ?task.streamIdentity,
            };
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
              downloadedKeys: downloadedKeys,
              onSelectOption: (option) => Navigator.pop(sheetContext, option),
            );
          },
        ),
      ),
    );
    if (option == null || !context.mounted) return;
    final duplicate = await scope
        .read(downloaderServiceProvider)
        .findCompletedDuplicate(videoId: video.id, option: option);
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
        (_DuplicateChoice.play, KtuberIcons.play, 'Phát bản đã tải'),
        (_DuplicateChoice.replace, KtuberIcons.refresh, 'Tải lại / Ghi đè'),
        (_DuplicateChoice.keepBoth, KtuberIcons.copy, 'Tải thêm bản mới'),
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
  final Set<DownloadStreamIdentity> downloadedKeys;

  const DownloadQualityDialog({
    super.key,
    required this.manifest,
    required this.videoTitle,
    required this.onSelectOption,
    this.preferVietnamese = true,
    this.preferredAudioTrackId,
    this.androidSdk = 24,
    this.downloadedKeys = const {},
  });

  static DownloadStreamIdentity optionKey(DownloadOption option) =>
      option.streamIdentity;

  String _formatOptionLabel(DownloadOption option) {
    final format = option.format;
    if (!option.isAudioOnly) {
      return '${option.quality} ${option.extension.toUpperCase()} (Video + Audio)';
    }
    final track = format.audioTrack?.displayName;
    final label = track?.isNotEmpty == true ? track : option.quality;
    return '$label (.${option.extension})';
  }

  String? _formatOptionDetail(DownloadOption option) {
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
    final p = context.palette;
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
        _buildSectionHeader('Video (có âm thanh)', p),
        if (videos.isEmpty)
          const PlayerOption(
            label: 'Không có luồng video kèm âm thanh khả dụng',
          ),
        for (final option in videos) _buildOptionRow(option),
        Divider(height: 1, color: p.hairline),
        _buildSectionHeader('Âm thanh (Audio-only)', p),
        if (audio.isEmpty) const PlayerOption(label: 'Không có luồng âm thanh'),
        for (final option in audio) _buildOptionRow(option),
      ],
    );
  }

  Widget _buildOptionRow(DownloadOption option) {
    final downloaded = downloadedKeys.contains(optionKey(option));
    return PlayerOption(
      icon: downloaded
          ? KtuberIcons.downloadDone
          : option.isAudioOnly
          ? KtuberIcons.music
          : KtuberIcons.download,
      label: _formatOptionLabel(option),
      detail: _formatOptionDetail(option),
      badge: downloaded
          ? 'Đã tải'
          : option.isAudioOnly
          ? null
          : PlayerOption.qualityBadge(option.quality),
      onTap: () => onSelectOption(option),
    );
  }

  Widget _buildSectionHeader(String label, KtuberPalette p) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: TextStyle(
          color: p.inkPrimary,
          fontWeight: FontWeight.bold,
          fontSize: 14,
        ),
      ),
    ),
  );
}
