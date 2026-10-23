import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../providers/player_provider.dart';
import 'widgets/player_controls.dart';

class VideoPlayerView extends ConsumerStatefulWidget {
  final VoidCallback onCollapse;

  const VideoPlayerView({super.key, required this.onCollapse});

  @override
  ConsumerState<VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends ConsumerState<VideoPlayerView> {
  VideoController? _videoController;

  @override
  void initState() {
    super.initState();
    final playerService = ref.read(playerServiceProvider);
    if (playerService.player != null) {
      _videoController = VideoController(playerService.player!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerProvider);
    final video = playerState.currentVideo;

    return Container(
      color: const Color(0xFF0F0F0F),
      child: SafeArea(
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_videoController != null)
                    Video(controller: _videoController!)
                  else
                    Container(color: Colors.black),
                  PlayerControls(
                    playerState: playerState,
                    onCollapse: widget.onCollapse,
                    onPlayPause: () {
                      if (playerState.isPlaying) {
                        ref.read(playerProvider.notifier).pause();
                      } else {
                        ref.read(playerProvider.notifier).resume();
                      }
                    },
                    onSeek: (pos) => ref.read(playerProvider.notifier).seek(pos),
                  ),
                ],
              ),
            ),
            if (video != null)
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      video.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const CircleAvatar(
                          backgroundColor: Colors.red,
                          radius: 18,
                          child: Icon(Icons.person, color: Colors.white),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                video.author,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (video.viewCount != null)
                                Text(
                                  video.viewCount!,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            shape: const StadiumBorder(),
                          ),
                          onPressed: () {},
                          child: const Text('Đăng ký'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
