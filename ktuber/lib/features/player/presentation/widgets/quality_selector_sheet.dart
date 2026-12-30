import 'package:flutter/material.dart';

import 'player_more_options_sheet.dart';

class QualitySelectorSheet extends StatelessWidget {
  final List<String> availableQualities;
  final String? selectedQuality;
  final int activeVideoHeight;

  static String qualityLabel(
    String quality,
    int height, {
    required bool selected,
  }) => quality == 'Auto' && selected && height > 0
      ? 'Tự động (${height}p)'
      : quality;
  final ValueChanged<String> onQualitySelected;

  const QualitySelectorSheet({
    super.key,
    required this.availableQualities,
    this.selectedQuality,
    this.activeVideoHeight = 0,
    required this.onQualitySelected,
  });

  @override
  Widget build(BuildContext context) {
    return PlayerSheet(
      title: 'Chất lượng video',
      children: [
        if (availableQualities.isEmpty)
          const PlayerOption(label: 'Không có chất lượng khác'),
        for (final quality in availableQualities)
          PlayerOption(
            label: qualityLabel(
              quality,
              activeVideoHeight,
              selected: quality == selectedQuality,
            ),
            badge: PlayerOption.qualityBadge(quality),
            selected: quality == selectedQuality,
            onTap: () {
              onQualitySelected(quality);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
}
