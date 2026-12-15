import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

class ShortsActionBar extends StatelessWidget {
  final String? thumbnailUrl;
  final bool isLiked, isDisliked;
  final String? likeCountText;
  final String? commentCountText;
  final VoidCallback onLike;
  final VoidCallback onDislike;
  final VoidCallback onComments;
  final VoidCallback onShare;

  const ShortsActionBar({
    super.key,
    this.thumbnailUrl,
    required this.isLiked,
    this.isDisliked = false,
    this.likeCountText,
    this.commentCountText,
    required this.onLike,
    required this.onDislike,
    required this.onComments,
    required this.onShare,
  });

  static const _shadow = [
    Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
  ];
  Widget _action(
    IconData icon,
    String label,
    VoidCallback onTap, {
    String? count,
    bool? selected,
  }) {
    final caption = count == null || count.trim().isEmpty ? label : count;
    return Semantics(
      button: true,
      selected: selected,
      label: caption == label ? label : '$label, $caption',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: selected == true
                    ? const Color(0xffff0033)
                    : Colors.white,
                size: 30,
                shadows: _shadow,
              ),
              const SizedBox(height: 4),
              Text(
                caption,
                // The rail scrolls vertically. Wrap fixed action names in
                // full, but keep network-provided counts bounded.
                maxLines: caption == label ? null : 2,
                overflow: caption == label
                    ? TextOverflow.clip
                    : TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  height: 1.15,
                  fontWeight: FontWeight.w500,
                  shadows: _shadow,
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
    const fallback = Icon(
      Icons.music_note_rounded,
      color: Colors.white,
      size: 20,
    );
    final image = thumbnailUrl?.trim();
    return Material(
      color: Colors.transparent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _action(
            isLiked ? Icons.thumb_up_rounded : Icons.thumb_up_alt_outlined,
            'Thích',
            onLike,
            count: likeCountText,
            selected: isLiked,
          ),
          const SizedBox(height: 8),
          _action(
            isDisliked
                ? Icons.thumb_down_rounded
                : Icons.thumb_down_alt_outlined,
            'Không thích',
            onDislike,
            selected: isDisliked,
          ),
          const SizedBox(height: 8),
          _action(
            Icons.comment_rounded,
            'Bình luận',
            onComments,
            count: commentCountText,
          ),
          const SizedBox(height: 8),
          _action(Icons.share_rounded, 'Chia sẻ', onShare),
          const SizedBox(height: 12),
          Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: const Color(0xff212121),
                border: Border.all(color: Colors.white, width: 1.5),
                borderRadius: BorderRadius.circular(6),
              ),
              child: image == null || image.isEmpty
                  ? fallback
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(4.5),
                      child: CachedNetworkImage(
                        imageUrl: image,
                        fit: BoxFit.cover,
                        memCacheWidth: 108,
                        errorWidget: (_, _, _) => fallback,
                        placeholder: (_, _) => fallback,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
