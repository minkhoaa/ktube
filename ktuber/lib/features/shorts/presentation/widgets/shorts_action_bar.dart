import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';

class ShortsActionBar extends StatelessWidget {
  final String? thumbnailUrl;
  final bool isLiked, isDisliked;
  final String? likeCountText;
  final String? commentCountText;
  final VoidCallback onLike;
  final VoidCallback onDislike;
  final VoidCallback onComments;
  final VoidCallback onShare;
  final VoidCallback? onMore;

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
    this.onMore,
  });

  static const _shadow = [
    Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
  ];
  Widget _buildActionButton(
    IconData icon,
    String label,
    VoidCallback onTap, {
    String? count,
    bool? selected,
  }) {
    final caption = count == null || count.trim().isEmpty ? label : count;
    final isSelected = selected == true;
    return Semantics(
      button: true,
      selected: selected,
      label: caption == label ? label : '$label, $caption',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              KtuberLiquidGlass(
                borderRadius: BorderRadius.circular(999),
                blurSigma: 14,
                tintColor: isSelected
                    ? const Color(0x8a242916)
                    : const Color(0x5c121216),
                specularColor: isSelected
                    ? const Color(0x55e7f79a)
                    : const Color(0x36ffffff),
                child: SizedBox.square(
                  dimension: 46,
                  child: Center(
                    child: Icon(
                      icon,
                      color: isSelected
                          ? KtuberPalette.dark.navActiveIcon
                          : Colors.white,
                      size: 24,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                caption,
                maxLines: caption == label ? null : 2,
                overflow: caption == label
                    ? TextOverflow.clip
                    : TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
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
    const fallback = Icon(KtuberIcons.music, color: Colors.white, size: 20);
    final image = thumbnailUrl?.trim();
    return Material(
      color: Colors.transparent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildActionButton(
            isLiked ? KtuberIcons.likeActive : KtuberIcons.like,
            'Thích',
            onLike,
            count: likeCountText,
            selected: isLiked,
          ),
          const SizedBox(height: 8),
          _buildActionButton(
            isDisliked ? KtuberIcons.dislikeActive : KtuberIcons.dislike,
            'Không thích',
            onDislike,
            selected: isDisliked,
          ),
          const SizedBox(height: 8),
          _buildActionButton(
            KtuberIcons.commentActive,
            'Bình luận',
            onComments,
            count: commentCountText,
          ),
          const SizedBox(height: 8),
          _buildActionButton(KtuberIcons.share, 'Chia sẻ', onShare),
          if (onMore != null)
            IconButton(
              tooltip: 'Tùy chọn phát Shorts',
              onPressed: onMore,
              icon: const Icon(Icons.more_horiz, color: Colors.white),
            ),
          const SizedBox(height: 12),
          Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: KtuberPalette.dark.surfaceTonal,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.35),
                  width: 1,
                ),
                borderRadius: YtTheme.smallThumbRadius,
              ),
              child: image == null || image.isEmpty
                  ? fallback
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(7),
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
