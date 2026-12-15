import 'package:flutter/material.dart';
import '../../../../core/innertube/models/caption_track.dart';

import 'player_more_options_sheet.dart';

class CaptionSelectorSheet extends StatelessWidget {
  final List<CaptionTrack> tracks;
  final CaptionTrack? selectedTrack;
  final double captionFontScale;
  final ValueChanged<double>? onFontScale;
  final ValueChanged<CaptionTrack?> onSelected;
  const CaptionSelectorSheet({
    super.key,
    required this.tracks,
    required this.selectedTrack,
    required this.onSelected,
    this.captionFontScale = 1,
    this.onFontScale,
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
        if (onFontScale != null)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            children: [
              for (final (scale, label) in const [
                (0.85, 'Nhỏ'),
                (1.0, 'Vừa'),
                (1.25, 'Lớn'),
                (1.5, 'Rất lớn'),
              ])
                ChoiceChip(
                  label: Text('$label ${scale}x'),
                  selected: captionFontScale == scale,
                  onSelected: (_) => onFontScale!(scale),
                ),
            ],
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
