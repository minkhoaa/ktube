import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/player_provider.dart';
import 'video_player_view.dart';

class MiniplayerView extends ConsumerStatefulWidget {
  const MiniplayerView({super.key});

  @override
  ConsumerState<MiniplayerView> createState() => _MiniplayerViewState();
}

class _MiniplayerViewState extends ConsumerState<MiniplayerView> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerProvider);
    final video = playerState.currentVideo;

    if (video == null && playerState.isIdle) {
      return const SizedBox.shrink();
    }

    if (_isExpanded) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        child: VideoPlayerView(
          onCollapse: () => setState(() => _isExpanded = false),
        ),
      );
    }

    return GestureDetector(
      onTap: () => setState(() => _isExpanded = true),
      child: Container(
        height: 64,
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF212121),
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 6,
              offset: Offset(0, -2),
            ),
          ],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(8),
                bottomLeft: Radius.circular(8),
              ),
              child: Container(
                width: 90,
                height: 64,
                color: Colors.black54,
                child: const Icon(Icons.play_circle_fill, color: Colors.red, size: 36),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video?.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    video?.author ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(
                playerState.isPlaying ? Icons.pause : Icons.play_arrow,
                color: Colors.white,
              ),
              onPressed: () {
                if (playerState.isPlaying) {
                  ref.read(playerProvider.notifier).pause();
                } else {
                  ref.read(playerProvider.notifier).resume();
                }
              },
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white70),
              onPressed: () => ref.read(playerProvider.notifier).stop(),
            ),
          ],
        ),
      ),
    );
  }
}
