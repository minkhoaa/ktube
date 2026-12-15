import 'package:flutter/material.dart';
import '../../../../core/innertube/models/caption_track.dart';

import 'player_more_options_sheet.dart';

class CaptionSelectorSheet extends StatelessWidget {
  final List<CaptionTrack> tracks;
  final CaptionTrack? selectedTrack;
  final ValueChanged<CaptionTrack?> onSelected;
  const CaptionSelectorSheet({
    super.key,
    required this.tracks,
    required this.selectedTrack,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return PlayerSheet(
      title: 'Phụ đề',
      children: [
        PlayerOption(
          label: 'Tắt phụ đề',
          selected: selectedTrack == null,
          onTap: () {
            onSelected(null);
            Navigator.pop(context);
          },
        ),
        for (final track in tracks)
          PlayerOption(
            label: track.name.isEmpty ? track.languageCode : track.name,
            selected: selectedTrack?.url == track.url,
            onTap: () {
              onSelected(track);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
}
