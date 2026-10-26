import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/shorts_item.dart';
import '../../../player/providers/player_provider.dart';
import 'shorts_action_bar.dart';

class ShortsVideoCard extends ConsumerStatefulWidget {
  final ShortsItem item;
  final bool isPlaying;
  final bool isCurrent;
  final VoidCallback onTogglePlay;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final VoidCallback onShare;

  const ShortsVideoCard({
    super.key,
    required this.item,
    required this.isPlaying,
    this.isCurrent = true,
    required this.onTogglePlay,
    required this.onLike,
    required this.onComments,
    required this.onShare,
  });

  @override
  ConsumerState<ShortsVideoCard> createState() => _ShortsVideoCardState();
}

class _ShortsVideoCardState extends ConsumerState<ShortsVideoCard> {
  Player? _player;
  VideoController? _videoController;
  bool _showPlayFeedback = false;
  String? _loadedVideoId;
  int _playbackRequest = 0;

  @override
  void initState() {
    super.initState();
    try {
      _player = Player();
      _videoController = VideoController(_player!);
    } catch (_) {
      // Keep the card usable when the native media backend is unavailable.
    }
    _syncPlayback();
  }

  @override
  void didUpdateWidget(covariant ShortsVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPlaying != widget.isPlaying ||
        oldWidget.isCurrent != widget.isCurrent ||
        oldWidget.item.videoId != widget.item.videoId) {
      _syncPlayback();
    }
  }

  void _syncPlayback() {
    final request = ++_playbackRequest;
    if (!widget.isCurrent || !widget.isPlaying) {
      _player?.pause();
      return;
    }
    if (_loadedVideoId == widget.item.videoId) {
      _player?.play();
      return;
    }
    _startPlayback(request, widget.item.videoId);
  }

  Future<void> _startPlayback(int request, String videoId) async {
    try {
      final manifest = await ref.read(innertubeClientProvider).getPlayerManifest(videoId);
      if (!mounted || request != _playbackRequest || !widget.isCurrent || !widget.isPlaying) return;
      final streams = [...manifest.progressiveStreams, ...manifest.videoStreams];
      if (streams.isEmpty || streams.first.url.isEmpty) return;
      final player = _player;
      final controller = _videoController;
      if (player == null || controller == null) return;
      await player.setPlaylistMode(PlaylistMode.loop);
      await player.open(Media(streams.first.url));
      if (!mounted || request != _playbackRequest) return;
      setState(() {
        _loadedVideoId = videoId;
      });
    } catch (_) {
      // A stream may be unavailable; keep the thumbnail visible.
    }
  }

  @override
  void dispose() {
    _playbackRequest++;
    final player = _player;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  void _handleTap() {
    widget.onTogglePlay();
    setState(() {
      _showPlayFeedback = true;
    });
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) {
        setState(() {
          _showPlayFeedback = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Background Thumbnail / Video surface
        GestureDetector(
          onTap: _handleTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            color: Colors.black,
            child: (_loadedVideoId == widget.item.videoId && _videoController != null)
                ? Video(controller: _videoController!, fit: BoxFit.cover)
                : widget.item.thumbnailUrl != null
                ? CachedNetworkImage(
                    imageUrl: widget.item.thumbnailUrl!,
                    fit: BoxFit.cover,
                    errorWidget: (context, url, error) => const Center(
                      child: Icon(Icons.videocam_rounded, color: Colors.white24, size: 64),
                    ),
                  )
                : const Center(
                    child: Icon(Icons.videocam_rounded, color: Colors.white24, size: 64),
                  ),
          ),
        ),

        // Play / Pause pulse animation
        if (_showPlayFeedback)
          Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black45,
              ),
              child: Icon(
                widget.isPlaying ? Icons.play_arrow_rounded : Icons.pause_rounded,
                color: Colors.white,
                size: 54,
              ),
            ),
          ),

        // Dark gradient on bottom for text legibility
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 220,
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.black87, Colors.transparent],
              ),
            ),
          ),
        ),

        // Action Buttons Column on Right
        Positioned(
          right: 12,
          bottom: 24,
          child: ShortsActionBar(
            isLiked: widget.item.isLiked,
            likeCountText: widget.item.likeCountText,
            commentCountText: widget.item.commentCountText,
            onLike: widget.onLike,
            onDislike: () {},
            onComments: widget.onComments,
            onShare: widget.onShare,
          ),
        ),

        // Channel Info & Title on Left
        Positioned(
          left: 16,
          right: 80,
          bottom: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Channel header row
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: Colors.white24,
                    backgroundImage: widget.item.channelAvatarUrl != null
                        ? CachedNetworkImageProvider(widget.item.channelAvatarUrl!)
                        : null,
                    child: widget.item.channelAvatarUrl == null
                        ? const Icon(Icons.person, color: Colors.white, size: 18)
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      widget.item.channelTitle ?? '@kenh',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.redAccent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Text(
                      'Đăng ký',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Title and hashtags
              Text(
                widget.item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                ),
              ),

              // Music/Audio tag
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.music_note_rounded, color: Colors.white70, size: 14),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      widget.item.soundTitle ?? 'Âm thanh gốc',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
