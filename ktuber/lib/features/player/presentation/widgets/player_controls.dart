import 'package:flutter/material.dart';
import '../../../../core/player/player_state.dart';

class PlayerControls extends StatelessWidget {
  final KtuberPlayerState playerState;
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onCollapse;

  const PlayerControls({
    super.key,
    required this.playerState,
    required this.onPlayPause,
    required this.onSeek,
    required this.onCollapse,
  });

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black45,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white, size: 30),
                onPressed: onCollapse,
              ),
              if (playerState.selectedAudioTrack != null)
                Chip(
                  label: Text(
                    playerState.selectedAudioTrack!.displayName,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  backgroundColor: Colors.white24,
                ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                iconSize: 36,
                icon: const Icon(Icons.replay_10, color: Colors.white),
                onPressed: () {
                  final newPos = playerState.position - const Duration(seconds: 10);
                  onSeek(newPos < Duration.zero ? Duration.zero : newPos);
                },
              ),
              const SizedBox(width: 24),
              IconButton(
                iconSize: 56,
                icon: Icon(
                  playerState.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                  color: Colors.white,
                ),
                onPressed: onPlayPause,
              ),
              const SizedBox(width: 24),
              IconButton(
                iconSize: 36,
                icon: const Icon(Icons.forward_10, color: Colors.white),
                onPressed: () {
                  final newPos = playerState.position + const Duration(seconds: 10);
                  onSeek(newPos > playerState.duration ? playerState.duration : newPos);
                },
              ),
            ],
          ),
          Column(
            children: [
              Slider(
                value: playerState.progress,
                activeColor: Colors.red,
                inactiveColor: Colors.white24,
                onChanged: (val) {
                  final target = Duration(
                    milliseconds: (val * playerState.duration.inMilliseconds).toInt(),
                  );
                  onSeek(target);
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _formatDuration(playerState.position),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  Text(
                    _formatDuration(playerState.duration),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
