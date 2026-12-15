import 'package:flutter/material.dart';

class ActionButtonsBar extends StatelessWidget {
  final bool isLiked;
  final bool isOffline;
  final bool isDisliked;
  final int? likeCount;
  final VoidCallback onLike;
  final VoidCallback? onDislike;
  final VoidCallback onShare;
  final VoidCallback onSavePlaylist;
  final VoidCallback onBackgroundPlay;
  final VoidCallback onPiP;
  final VoidCallback? onDownload;
  final VoidCallback? onSetSleepTimer;

  const ActionButtonsBar({
    super.key,
    required this.isLiked,
    this.isOffline = false,
    this.isDisliked = false,
    this.likeCount,
    required this.onLike,
    this.onDislike,
    required this.onShare,
    required this.onSavePlaylist,
    required this.onBackgroundPlay,
    required this.onPiP,
    this.onDownload,
    this.onSetSleepTimer,
  });

  static String _formatCount(int count) {
    for (final (unit, label) in const [
      (1000000000, 'Tỷ'),
      (1000000, 'Tr'),
      (1000, 'N'),
    ]) {
      if (count >= unit) {
        final n = (count / unit)
            .toStringAsFixed(1)
            .replaceFirst(RegExp(r'\.0$'), '')
            .replaceFirst('.', ',');
        return '$n $label';
      }
    }
    return count.toString();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: 8,
        children: [
          if (!isOffline) ...[
            Row(
              children: [
                _Action(
                  edge: const BorderRadius.horizontal(
                    left: Radius.circular(18),
                  ),
                  icon: isLiked
                      ? Icons.thumb_up_rounded
                      : Icons.thumb_up_outlined,
                  label: likeCount == null ? 'Thích' : _formatCount(likeCount!),
                  semantics: likeCount == null
                      ? 'Thích'
                      : 'Thích, $likeCount lượt thích',
                  selected: isLiked,
                  onTap: onLike,
                ),
                const ColoredBox(
                  color: Color(0xff272727),
                  child: SizedBox(
                    width: 1,
                    height: 36,
                    child: Center(
                      child: SizedBox(
                        height: 18,
                        width: 1,
                        child: ColoredBox(color: Colors.white24),
                      ),
                    ),
                  ),
                ),
                _Action(
                  edge: const BorderRadius.horizontal(
                    right: Radius.circular(18),
                  ),
                  icon: isDisliked
                      ? Icons.thumb_down
                      : Icons.thumb_down_outlined,
                  selected: isDisliked,
                  semantics: 'Không thích',
                  onTap: onDislike,
                ),
              ],
            ),
            _Action(
              label: 'Chia sẻ',
              icon: Icons.share_outlined,
              onTap: onShare,
            ),
            if (onDownload != null)
              _Action(
                label: 'Tải xuống',
                icon: Icons.download_outlined,
                onTap: onDownload,
              ),
          ],
          _Action(
            label: 'Lưu',
            icon: Icons.playlist_add_rounded,
            onTap: onSavePlaylist,
          ),
          if (onSetSleepTimer != null)
            _Action(
              label: 'Hẹn giờ',
              icon: Icons.bedtime_outlined,
              onTap: onSetSleepTimer,
            ),
          _Action(
            label: 'Phát nền',
            icon: Icons.headphones_outlined,
            onTap: onBackgroundPlay,
          ),
          _Action(
            label: 'Cửa sổ nổi (PiP)',
            icon: Icons.picture_in_picture_alt_outlined,
            onTap: onPiP,
          ),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    this.label,
    this.semantics,
    this.selected,
    this.edge = const BorderRadius.all(Radius.circular(18)),
    required this.icon,
    required this.onTap,
  });

  final String? label;
  final String? semantics;
  final IconData icon;
  final bool? selected;
  final BorderRadius edge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? const Color(0xff717171)
        : const Color(0xfff1f1f1);
    return Semantics(
      button: true,
      enabled: onTap != null,
      selected: selected,
      label: semantics ?? label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: edge,
          highlightColor: const Color(0xff3a3a3a),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 44),
            child: Center(
              heightFactor: 1,
              child: Ink(
                decoration: BoxDecoration(
                  color: const Color(0xff272727),
                  borderRadius: edge,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      spacing: 6,
                      children: [
                        Icon(icon, size: 18, color: color),
                        if (label != null)
                          Text(
                            label!,
                            style: TextStyle(
                              fontWeight: FontWeight.w500,
                              color: color,
                              fontSize: 13,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
