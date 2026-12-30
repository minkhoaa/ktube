import 'package:flutter/material.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';

class ChannelAboutTab extends StatelessWidget {
  final String? description;
  final String? subscriberCountText;
  final String? videosCountText;

  const ChannelAboutTab({
    super.key,
    this.description,
    this.subscriberCountText,
    this.videosCountText,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mô tả kênh',
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            description != null && description!.isNotEmpty
                ? description!
                : 'Không có mô tả nào cho kênh này.',
            style: TextStyle(
              color: p.inkSecondary,
              fontSize: 14,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          Divider(color: p.hairline),
          const SizedBox(height: 12),
          Text(
            'Thông tin thêm',
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          if (subscriberCountText != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    KtuberIcons.people,
                    color: p.inkSecondary,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      subscriberCountText!,
                      style: TextStyle(color: p.inkPrimary),
                    ),
                  ),
                ],
              ),
            ),
          if (videosCountText != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    KtuberIcons.library,
                    color: p.inkSecondary,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      videosCountText!,
                      style: TextStyle(color: p.inkPrimary),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
