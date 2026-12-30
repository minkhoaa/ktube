import 'package:flutter/material.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../player/presentation/widgets/related_videos_list.dart';

class ChannelVideosTab extends StatelessWidget {
  final List<VideoItem> videos;
  final ValueChanged<VideoItem> onVideoTap;
  final ValueChanged<VideoItem>? onVideoPointerDown;

  const ChannelVideosTab({
    super.key,
    required this.videos,
    required this.onVideoTap,
    this.onVideoPointerDown,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (videos.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Text(
            'Kênh này chưa tải lên video nào',
            style: TextStyle(color: p.inkSecondary),
          ),
        ),
      );
    }

    return RelatedVideosList(
      videos: videos,
      onVideoTap: onVideoTap,
      onVideoPointerDown: onVideoPointerDown,
    );
  }
}
