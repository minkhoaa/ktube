import 'package:flutter/material.dart';
import '../../../../core/innertube/models/audio_track.dart';

class PlayerMoreOptionsSheet extends StatelessWidget {
  final String? currentQuality;
  final AudioTrack? currentAudioTrack;
  final double currentSpeed;
  final bool isLooping;
  final String? sleepTimerRemainingText;
  final VoidCallback onSelectQuality;
  final VoidCallback onSelectAudioTrack;
  final VoidCallback onSelectCaptions;
  final String captionLabel;
  final ValueChanged<double> onSelectSpeed;
  final ValueChanged<bool> onToggleLoop;
  final VoidCallback onSetSleepTimer;

  const PlayerMoreOptionsSheet({
    super.key,
    this.currentQuality,
    this.currentAudioTrack,
    required this.currentSpeed,
    required this.isLooping,
    this.sleepTimerRemainingText,
    required this.onSelectQuality,
    required this.onSelectAudioTrack,
    this.onSelectCaptions = _noop,
    this.captionLabel = 'Tắt',
    required this.onSelectSpeed,
    required this.onToggleLoop,
    required this.onSetSleepTimer,
  });

  static void _noop() {}

  void _showSpeedPicker(BuildContext context) {
    const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1E1E1E),
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16.0),
                child: Text(
                  'Tốc độ phát',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const Divider(color: Colors.white12, height: 1),
              ...speeds.map(
                (s) => ListTile(
                  title: Text(
                    s == 1.0 ? 'Chuẩn' : '${s}x',
                    style: TextStyle(
                      color: s == currentSpeed
                          ? Colors.redAccent
                          : Colors.white,
                    ),
                  ),
                  trailing: s == currentSpeed
                      ? const Icon(Icons.check, color: Colors.redAccent)
                      : null,
                  onTap: () {
                    onSelectSpeed(s);
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Text(
                    'Tùy chọn trình phát',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),

            // Quality
            ListTile(
              leading: const Icon(Icons.tune_rounded, color: Colors.white),
              title: const Text(
                'Chất lượng',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                currentQuality ?? 'Tự động',
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white54,
              ),
              onTap: onSelectQuality,
            ),

            // Audio Track
            ListTile(
              leading: const Icon(
                Icons.audiotrack_rounded,
                color: Colors.white,
              ),
              title: const Text(
                'Bản lồng tiếng / Âm thanh',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                currentAudioTrack?.displayName ?? 'Mặc định',
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white54,
              ),
              onTap: onSelectAudioTrack,
            ),

            ListTile(
              leading: const Icon(
                Icons.closed_caption_rounded,
                color: Colors.white,
              ),
              title: const Text(
                'Phụ đề (CC)',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                captionLabel,
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white54,
              ),
              onTap: onSelectCaptions,
            ),

            // Playback Speed
            ListTile(
              leading: const Icon(Icons.speed_rounded, color: Colors.white),
              title: const Text(
                'Tốc độ phát',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                currentSpeed == 1.0 ? 'Chuẩn' : '${currentSpeed}x',
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white54,
              ),
              onTap: () => _showSpeedPicker(context),
            ),

            // Sleep Timer
            ListTile(
              leading: const Icon(Icons.bedtime_outlined, color: Colors.white),
              title: const Text(
                'Hẹn giờ tắt nhạc',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                sleepTimerRemainingText ?? 'Tắt',
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white54,
              ),
              onTap: onSetSleepTimer,
            ),

            // Loop Video Switch
            SwitchListTile(
              secondary: const Icon(Icons.repeat_rounded, color: Colors.white),
              title: const Text(
                'Phát lặp lại video',
                style: TextStyle(color: Colors.white),
              ),
              value: isLooping,
              activeColor: Colors.redAccent,
              onChanged: onToggleLoop,
            ),
          ],
        ),
      ),
    );
  }
}
