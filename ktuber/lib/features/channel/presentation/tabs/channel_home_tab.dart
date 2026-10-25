import 'package:flutter/material.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../player/presentation/widgets/related_videos_list.dart';

class ChannelHomeTab extends StatelessWidget {
  final List<VideoItem> videos;
  final ValueChanged<VideoItem> onVideoTap;

  const ChannelHomeTab({
    super.key,
    required this.videos,
    required this.onVideoTap,
  });

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24.0),
          child: Text(
            'Kênh này chưa có video trang chủ nổi bật',
            style: TextStyle(color: Colors.white60),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: RelatedVideosList(
        videos: videos,
        onVideoTap: onVideoTap,
      ),
    );
  }
}
