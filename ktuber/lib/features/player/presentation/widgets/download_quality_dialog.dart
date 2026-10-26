import 'package:flutter/material.dart';
import '../../../../core/innertube/models/stream_manifest.dart';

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

  @override
  Widget build(BuildContext context) {
    // Unique video streams by qualityLabel
    final videoOptions = <String, StreamFormat>{};
    for (final s in manifest.progressiveStreams) {
      if (s.qualityLabel != null) videoOptions[s.qualityLabel!] = s;
    }
    for (final s in manifest.videoStreams) {
      if (s.qualityLabel != null && !videoOptions.containsKey(s.qualityLabel)) {
        videoOptions[s.qualityLabel!] = s;
      }
    }

    final audioOptions = manifest.audioStreams;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Tải xuống video',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              Text(
                videoTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              const Divider(color: Colors.white12, height: 24),

              // Video Quality Options
              const Row(
                children: [
                  Icon(Icons.video_collection_outlined, color: Colors.redAccent, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'Định dạng Video (MP4)',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (videoOptions.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Không có luồng video', style: TextStyle(color: Colors.white38)),
                )
              else
                ...videoOptions.values.map(
                  (fmt) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.download_rounded, color: Colors.white70),
                    title: Text(
                      fmt.qualityLabel ?? 'Video',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      _formatBitrate(fmt.bitrate),
                      style: const TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                    trailing: const Icon(Icons.arrow_forward_ios, color: Colors.white30, size: 14),
                    onTap: () {
                      onSelectFormat(fmt, false);
                      Navigator.of(context).pop();
                    },
                  ),
                ),

              const SizedBox(height: 12),
              const Divider(color: Colors.white12),
              const SizedBox(height: 8),

              // Audio Quality Options
              const Row(
                children: [
                  Icon(Icons.audiotrack_outlined, color: Colors.blueAccent, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'Chỉ tải Âm thanh (M4A / MP3)',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (audioOptions.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Không có luồng âm thanh', style: TextStyle(color: Colors.white38)),
                )
              else
                ...audioOptions.map(
                  (fmt) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.music_note, color: Colors.blueAccent),
                    title: Text(
                      fmt.qualityLabel ?? 'Audio M4A',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      _formatBitrate(fmt.bitrate),
                      style: const TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                    trailing: const Icon(Icons.arrow_forward_ios, color: Colors.white30, size: 14),
                    onTap: () {
                      onSelectFormat(fmt, true);
                      Navigator.of(context).pop();
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
