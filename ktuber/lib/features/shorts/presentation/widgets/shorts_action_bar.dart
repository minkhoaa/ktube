import 'package:flutter/material.dart';

class ShortsActionBar extends StatelessWidget {
  final bool isLiked;
  final String? likeCountText;
  final String? commentCountText;
  final VoidCallback onLike;
  final VoidCallback onDislike;
  final VoidCallback onComments;
  final VoidCallback onShare;

  const ShortsActionBar({
    super.key,
    required this.isLiked,
    this.likeCountText,
    this.commentCountText,
    required this.onLike,
    required this.onDislike,
    required this.onComments,
    required this.onShare,
  });

  Widget _buildActionButton({
    required IconData icon,
    required String? label,
    required VoidCallback onTap,
    Color color = Colors.white,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          iconSize: 32,
          icon: Icon(icon, color: color),
          onPressed: onTap,
        ),
        if (label != null && label.isNotEmpty)
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Like
        _buildActionButton(
          icon: isLiked ? Icons.thumb_up_rounded : Icons.thumb_up_alt_outlined,
          label: likeCountText ?? 'Thích',
          color: isLiked ? Colors.redAccent : Colors.white,
          onTap: onLike,
        ),
        const SizedBox(height: 16),

        // Dislike
        _buildActionButton(
          icon: Icons.thumb_down_alt_outlined,
          label: 'Không thích',
          onTap: onDislike,
        ),
        const SizedBox(height: 16),

        // Comments
        _buildActionButton(
          icon: Icons.comment_rounded,
          label: commentCountText ?? 'Bình luận',
          onTap: onComments,
        ),
        const SizedBox(height: 16),

        // Share
        _buildActionButton(
          icon: Icons.share_rounded,
          label: 'Chia sẻ',
          onTap: onShare,
        ),
        const SizedBox(height: 20),

        // Spinning Disc Vinyl icon
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black87,
            border: Border.all(color: Colors.white38, width: 2),
          ),
          child: const Center(
            child: Icon(Icons.music_note_rounded, color: Colors.white, size: 20),
          ),
        ),
      ],
    );
  }
}
