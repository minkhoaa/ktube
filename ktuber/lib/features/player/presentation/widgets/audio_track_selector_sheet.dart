import 'package:flutter/material.dart';
import '../../../../core/innertube/models/audio_track.dart';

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
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Text(
                'Bản lồng tiếng / Âm thanh',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: availableTracks.length,
                itemBuilder: (context, index) {
                  final track = availableTracks[index];
                  final isSelected = track.id == selectedTrackId;
                  return ListTile(
                    title: Text(
                      track.displayName,
                      style: TextStyle(
                        color: isSelected ? Colors.redAccent : Colors.white,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    subtitle: track.isVietnamese
                        ? const Text(
                            'Ưu tiên tiếng Việt',
                            style: TextStyle(color: Colors.white60, fontSize: 12),
                          )
                        : null,
                    trailing: isSelected
                        ? const Icon(Icons.check_rounded, color: Colors.redAccent)
                        : null,
                    onTap: () {
                      onTrackSelected(track);
                      Navigator.pop(context);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
