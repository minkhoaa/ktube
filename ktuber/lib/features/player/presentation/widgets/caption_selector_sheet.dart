import 'package:flutter/material.dart';
import '../../../../core/innertube/models/caption_track.dart';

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
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      color: Color(0xFF1E1E1E),
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    child: SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Phụ đề',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          ListTile(
            title: const Text(
              'Tắt phụ đề',
              style: TextStyle(color: Colors.white),
            ),
            trailing: selectedTrack == null
                ? const Icon(Icons.check, color: Colors.redAccent)
                : null,
            onTap: () {
              onSelected(null);
              Navigator.pop(context);
            },
          ),
          ...tracks.map(
            (track) => ListTile(
              title: Text(
                track.name.isEmpty ? track.languageCode : track.name,
                style: const TextStyle(color: Colors.white),
              ),
              trailing: selectedTrack?.url == track.url
                  ? const Icon(Icons.check, color: Colors.redAccent)
                  : null,
              onTap: () {
                onSelected(track);
                Navigator.pop(context);
              },
            ),
          ),
        ],
      ),
    ),
  );
}
