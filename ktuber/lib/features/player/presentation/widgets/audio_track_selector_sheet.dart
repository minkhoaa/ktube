import 'package:flutter/material.dart';
import '../../../../core/innertube/models/audio_track.dart';

import 'player_more_options_sheet.dart';

class AudioTrackSelectorSheet extends StatelessWidget {
  final List<AudioTrack> availableTracks;
  final String? selectedTrackId;
  final ValueChanged<AudioTrack> onTrackSelected;

  const AudioTrackSelectorSheet({
    super.key,
    required this.availableTracks,
    this.selectedTrackId,
    required this.onTrackSelected,
  });

  @override
  Widget build(BuildContext context) {
    return PlayerSheet(
      title: 'Bản lồng tiếng / Âm thanh',
      children: [
        if (availableTracks.isEmpty)
          const PlayerOption(label: 'Không có bản âm thanh khác'),
        for (final track in availableTracks)
          PlayerOption(
            label: track.displayName.trim().isEmpty
                ? track.effectiveLanguageCode ?? track.id
                : track.displayName,
            detail: track.isAutoDubbed ? 'Lồng tiếng tự động' : null,
            badge: track.isVietnamese ? 'VI' : null,
            selected: track.id == selectedTrackId,
            onTap: () {
              onTrackSelected(track);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
}
