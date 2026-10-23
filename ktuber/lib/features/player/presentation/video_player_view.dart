import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../feed/presentation/widgets/video_card.dart';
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
  List<VideoItem> _relatedVideos = [];
  String? _lastVideoId;
  bool _showControls = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _startHideTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _startHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() {
      _showControls = !_showControls;
    });
    if (_showControls) {
      _startHideTimer();
    }
  }

  void _checkAndLoadRelated(String videoId) async {
    if (_lastVideoId == videoId) return;
    _lastVideoId = videoId;
    final client = ref.read(innertubeClientProvider);
    final related = await client.getRelatedVideos(videoId);
    if (mounted) {
      setState(() {
        _relatedVideos = related;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final playerService = ref.watch(playerServiceProvider);
    final playerState = ref.watch(playerProvider);
    final video = playerState.currentVideo;

    if (playerService.player != null && _videoController == null) {
      _videoController = VideoController(playerService.player!);
    }

    if (video != null) {
      _checkAndLoadRelated(video.id);
    }

    return Container(
      color: const Color(0xFF0F0F0F),
      child: SafeArea(
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleControls,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_videoController != null)
                      Video(controller: _videoController!)
                    else
                      Container(color: Colors.black),
                    AnimatedOpacity(
                      opacity: _showControls ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 250),
                      child: IgnorePointer(
                        ignoring: !_showControls,
                        child: PlayerControls(
                          playerState: playerState,
                          onCollapse: widget.onCollapse,
                          onPlayPause: () {
                            _startHideTimer();
                            if (playerState.isPlaying) {
                              ref.read(playerProvider.notifier).pause();
                            } else {
                              ref.read(playerProvider.notifier).resume();
                            }
                          },
                          onSeek: (pos) {
                            _startHideTimer();
                            ref.read(playerProvider.notifier).seek(pos);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (video != null)
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        video.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          height: 1.3,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          const CircleAvatar(
                            backgroundColor: Colors.red,
                            radius: 18,
                            child: Icon(Icons.person, color: Colors.white, size: 20),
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
                                    fontSize: 14,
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
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () {},
                            child: const Text('Đăng ký', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          _buildActionButton(Icons.thumb_up_alt_outlined, 'Thích'),
                          const SizedBox(width: 8),
                          _buildActionButton(Icons.thumb_down_alt_outlined, 'Không thích'),
                          const SizedBox(width: 8),
                          _buildActionButton(Icons.share_outlined, 'Chia sẻ'),
                          const SizedBox(width: 8),
                          _buildActionButton(Icons.bookmark_border, 'Lưu'),
                        ],
                      ),
                    ),
                    const Divider(color: Colors.white12, height: 24),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Text(
                        'Video liên quan',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_relatedVideos.isNotEmpty)
                      ..._relatedVideos.map((rel) => VideoCard(
                            video: rel,
                            onTap: () {
                              ref.read(playerProvider.notifier).playVideo(rel);
                            },
                          ))
                    else
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: CircularProgressIndicator(color: Colors.red, strokeWidth: 2),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF272727),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.white, size: 18),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
        ],
      ),
    );
  }
}
