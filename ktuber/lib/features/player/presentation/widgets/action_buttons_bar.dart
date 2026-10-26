import 'package:flutter/material.dart';

class ActionButtonsBar extends StatelessWidget {
  final bool isLiked;
  final int likeCount;
  final VoidCallback onLike;
  final VoidCallback onDislike;
  final VoidCallback onShare;
  final VoidCallback onSavePlaylist;
  final VoidCallback onBackgroundPlay;
  final VoidCallback onPiP;
  final VoidCallback? onDownload;

  const ActionButtonsBar({
    super.key,
    required this.isLiked,
    required this.likeCount,
    required this.onLike,
    required this.onDislike,
    required this.onShare,
    required this.onSavePlaylist,
    required this.onBackgroundPlay,
    required this.onPiP,
    this.onDownload,
  });

  String _formatCount(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}M';
    } else if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}K';
    }
    return count.toString();
  }

  Widget _buildPillButton({
    required Widget child,
    required VoidCallback onTap,
  }) {
    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: Colors.white12,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Row(
        children: [
          // Like / Dislike combined pill
          Container(
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white12,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                InkWell(
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
                  onTap: onLike,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Icon(
                          isLiked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
                          size: 18,
                          color: isLiked ? Colors.redAccent : Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _formatCount(likeCount),
                          style: TextStyle(
                            color: isLiked ? Colors.redAccent : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  width: 1,
                  height: 20,
                  color: Colors.white24,
                ),
                InkWell(
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(18)),
                  onTap: onDislike,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: Icon(
                      Icons.thumb_down_outlined,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Share button
          _buildPillButton(
            onTap: onShare,
            child: const Row(
              children: [
                Icon(Icons.share_outlined, size: 18, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  'Chia sẻ',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Download button
          if (onDownload != null) ...[
            _buildPillButton(
              onTap: onDownload!,
              child: const Row(
                children: [
                  Icon(Icons.download_outlined, size: 18, color: Colors.white),
                  SizedBox(width: 6),
                  Text(
                    'Tải xuống',
                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
          ],

          // Background play button
          _buildPillButton(
            onTap: onBackgroundPlay,
            child: const Row(
              children: [
                Icon(Icons.headphones_outlined, size: 18, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  'Phát nền',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // PiP button
          _buildPillButton(
            onTap: onPiP,
            child: const Row(
              children: [
                Icon(Icons.picture_in_picture_alt_outlined, size: 18, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  'Cửa sổ nổi (PiP)',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Save to playlist button
          _buildPillButton(
            onTap: onSavePlaylist,
            child: const Row(
              children: [
                Icon(Icons.playlist_add_rounded, size: 18, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  'Lưu',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
