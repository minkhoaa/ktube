import 'package:flutter/material.dart';
import 'player_seek_bar.dart';
import '../../../../core/player/player_state.dart';
import '../../../../core/theme/ktuber_icons.dart';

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

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0x85000000),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(
                  KtuberIcons.chevronDown,
                  color: Colors.white,
                  size: 26,
                ),
                onPressed: onCollapse,
              ),
              if (playerState.selectedAudioTrack != null)
                Flexible(
                  child: Chip(
                    label: Text(
                      playerState.selectedAudioTrack!.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                    backgroundColor: Colors.white24,
                  ),
                ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                iconSize: 26,
                icon: const Icon(KtuberIcons.seekBack10, color: Colors.white),
                onPressed: playerState.isSeekable && playerState.durationKnown
                    ? () {
                  final newPos =
                      playerState.position - const Duration(seconds: 10);
                  onSeek(newPos < Duration.zero ? Duration.zero : newPos);
                }
                    : null,
              ),
              const SizedBox(width: 24),
              IconButton(
                iconSize: 48,
                icon: Icon(
                  playerState.isPlaying
                      ? KtuberIcons.pauseCircle
                      : KtuberIcons.playCircle,
                  color: Colors.white,
                ),
                onPressed: onPlayPause,
              ),
              const SizedBox(width: 24),
              IconButton(
                iconSize: 26,
                icon: const Icon(KtuberIcons.seekForward10, color: Colors.white),
                onPressed: playerState.isSeekable && playerState.durationKnown
                    ? () {
                        final newPos =
                            playerState.position + const Duration(seconds: 10);
                        onSeek(
                          newPos > playerState.duration
                              ? playerState.duration
                              : newPos,
                        );
                      }
                    : null,
              ),
            ],
          ),
          PlayerSeekBar(
            position: playerState.position,
            duration: playerState.duration,
            bufferPosition: playerState.bufferPosition,
            onSeek: onSeek,
            isSeekable: playerState.isSeekable,
            durationKnown: playerState.durationKnown,
          ),
        ],
      ),
    );
  }
}
