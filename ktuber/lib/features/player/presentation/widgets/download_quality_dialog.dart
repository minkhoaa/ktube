import 'package:flutter/material.dart';
import '../../../../core/download/ktuber_downloader_service.dart';
import '../../../../core/innertube/models/stream_manifest.dart';

import 'player_more_options_sheet.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../library/providers/downloads_provider.dart';
import '../../providers/player_provider.dart';

Future<void> showDownloadDialog(
  BuildContext context,
  WidgetRef ref,
  VideoItem video,
) async {
  final client = ref.read(innertubeClientProvider);
  try {
    final manifest = video.isShort
        ? await client.getPlayerManifestWithOptions(video.id, isShort: true)
        : await client.getPlayerManifest(video.id);
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => DownloadQualityDialog(
        manifest: manifest,
        videoTitle: video.title,
        onSelectFormat: (format, isAudio) async {
          if (!context.mounted) return;
          try {
            await ref
                .read(downloadsProvider.notifier)
                .startDownload(
                  video: video,
                  format: format,
                  isAudioOnly: isAudio,
                );
          } catch (_) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Không thể bắt đầu tải xuống. Vui lòng thử lại.'),
              ),
            );
            return;
          }
          if (!context.mounted) return;
          final label =
              format.qualityLabel ??
              '.${KtuberDownloaderService.resolveFileExtension(format, isAudioOnly: isAudio)}';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Bắt đầu tải ${video.title} ($label)'),
              backgroundColor: const Color(0xFF212121),
            ),
          );
        },
      ),
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể lấy danh sách tải: $e')),
      );
    }
  }
}

class DownloadQualityDialog extends StatelessWidget {
  final StreamManifest manifest;
  final String videoTitle;
  final void Function(StreamFormat format, bool isAudio) onSelectFormat;

  const DownloadQualityDialog({
    super.key,
    required this.manifest,
    required this.videoTitle,
    required this.onSelectFormat,
  });

  String _formatBitrate(int? bitrate) {
    if (bitrate == null || bitrate <= 0) return '';
    final kbps = bitrate ~/ 1000;
    return '$kbps kbps';
  }

  String _videoOptionLabel(StreamFormat fmt) {
    final ext = KtuberDownloaderService.resolveFileExtension(
      fmt,
      isAudioOnly: false,
    ).toUpperCase();
    final res =
        (fmt.qualityLabel != null && fmt.qualityLabel!.trim().isNotEmpty)
        ? fmt.qualityLabel!.trim()
        : (fmt.height != null && fmt.height! > 0 ? '${fmt.height}p' : 'Video');
    return '$res $ext (Video + Audio)';
  }

  String _audioOptionLabel(StreamFormat fmt) {
    final ext = KtuberDownloaderService.resolveFileExtension(
      fmt,
      isAudioOnly: true,
    );
    final rawLabel = fmt.qualityLabel?.trim();
    if (rawLabel != null && rawLabel.isNotEmpty) {
      if (rawLabel.toLowerCase().contains('.$ext')) {
        return rawLabel;
      }
      return '$rawLabel (.$ext)';
    }
    final trackName = fmt.audioTrack?.displayName.trim();
    if (trackName != null && trackName.isNotEmpty) {
      return '$trackName (.$ext)';
    }
    return 'Audio ${ext.toUpperCase()} (.$ext)';
  }

  String _audioOptionSubtitle(StreamFormat fmt) {
    final ext = KtuberDownloaderService.resolveFileExtension(
      fmt,
      isAudioOnly: true,
    );
    final bitrate = _formatBitrate(fmt.bitrate);
    if (bitrate.isNotEmpty) {
      return '.$ext • $bitrate';
    }
    return '.$ext';
  }

  @override
  Widget build(BuildContext context) {
    // ONLY muxed progressive streams (Video + Audio) — NEVER include adaptive
    // video-only streams which download as silent files.
    final videoOptions = <String, StreamFormat>{};
    for (final s in manifest.progressiveStreams) {
      if (s.url.isEmpty) continue;
      final ext = KtuberDownloaderService.resolveFileExtension(
        s,
        isAudioOnly: false,
      );
      final key =
          '${s.qualityLabel ?? (s.height != null ? '${s.height}p' : 'itag_${s.itag}')}_$ext';
      final existing = videoOptions[key];
      if (existing == null || (s.bitrate ?? 0) > (existing.bitrate ?? 0)) {
        videoOptions[key] = s;
      }
    }
    final sortedVideoOptions = videoOptions.values.toList()
      ..sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));

    final audioOptions =
        manifest.audioStreams.where((s) => s.url.isNotEmpty).toList()
          ..sort((a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0));

    return PlayerSheet(
      title: 'Tải xuống video',
      subtitle: videoTitle,
      children: [
        _header('Video (có âm thanh)'),
        if (sortedVideoOptions.isEmpty)
          const PlayerOption(
            label: 'Không có luồng video kèm âm thanh khả dụng',
          ),
        for (final fmt in sortedVideoOptions)
          PlayerOption(
            icon: Icons.download_rounded,
            label: _videoOptionLabel(fmt),
            detail: _formatBitrate(fmt.bitrate),
            badge: PlayerOption.qualityBadge(_videoOptionLabel(fmt)),
            onTap: () {
              onSelectFormat(fmt, false);
              Navigator.of(context).pop();
            },
          ),
        const Divider(height: 1, color: Color(0x14ffffff)),
        _header('Âm thanh (Audio-only)'),
        if (audioOptions.isEmpty)
          const PlayerOption(label: 'Không có luồng âm thanh'),
        for (final fmt in audioOptions)
          PlayerOption(
            icon: Icons.music_note_rounded,
            label: _audioOptionLabel(fmt),
            detail: _audioOptionSubtitle(fmt),
            onTap: () {
              onSelectFormat(fmt, true);
              Navigator.of(context).pop();
            },
          ),
      ],
    );
  }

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
