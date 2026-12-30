import 'package:flutter/material.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';

class ActionButtonsBar extends StatelessWidget {
  final bool isLiked;
  final bool isOffline;
  final bool audioOnly;
  final bool isDisliked;
  final bool isSavedWatchLater;
  final bool isDownloaded;
  final int? likeCount;
  final VoidCallback onLike;
  final VoidCallback? onDislike;
  final VoidCallback onShare;
  final VoidCallback? onWatchLater;
  final VoidCallback onSavePlaylist;
  final VoidCallback? onBackgroundPlay;
  final VoidCallback onPiP;
  final VoidCallback? onDownload;
  final VoidCallback? onSetSleepTimer;

  const ActionButtonsBar({
    super.key,
    required this.isLiked,
    this.isOffline = false,
    this.audioOnly = false,
    this.isDisliked = false,
    this.isSavedWatchLater = false,
    this.isDownloaded = false,
    this.likeCount,
    required this.onLike,
    this.onDislike,
    required this.onShare,
    this.onWatchLater,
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
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    final pillBg = p.chipBackground(brightness);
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
                      ? KtuberIcons.likeActive
                      : KtuberIcons.like,
                  label: likeCount == null ? 'Thích' : _formatCount(likeCount!),
                  semantics: likeCount == null
                      ? 'Thích'
                      : 'Thích, $likeCount lượt thích',
                  selected: isLiked,
                  onTap: onLike,
                ),
                ColoredBox(
                  color: pillBg,
                  child: SizedBox(
                    width: 1,
                    height: 36,
                    child: Center(
                      child: SizedBox(
                        height: 18,
                        width: 1,
                        child: ColoredBox(color: p.hairline),
                      ),
                    ),
                  ),
                ),
                _Action(
                  edge: const BorderRadius.horizontal(
                    right: Radius.circular(18),
                  ),
                  icon: isDisliked
                      ? KtuberIcons.dislikeActive
                      : KtuberIcons.dislike,
                  selected: isDisliked,
                  semantics: 'Không thích',
                  onTap: onDislike,
                ),
              ],
            ),
            _Action(
              label: 'Chia sẻ',
              icon: KtuberIcons.share,
              onTap: onShare,
            ),
            if (onDownload != null)
              _Action(
                label: isDownloaded ? 'Đã tải' : 'Tải xuống',
                icon: isDownloaded
                    ? KtuberIcons.downloadDone
                    : KtuberIcons.download,
                selected: isDownloaded,
                onTap: onDownload,
              ),
          ],
          if (onWatchLater != null)
            _Action(
              label: isSavedWatchLater ? 'Đã lưu Xem sau' : 'Xem sau',
              icon: isSavedWatchLater
                  ? KtuberIcons.check
                  : KtuberIcons.watchLater,
              selected: isSavedWatchLater,
              onTap: onWatchLater,
            ),
          _Action(
            label: 'Lưu',
            icon: KtuberIcons.playlistAdd,
            onTap: onSavePlaylist,
          ),
          if (onSetSleepTimer != null)
            _Action(
              label: 'Hẹn giờ',
              icon: KtuberIcons.sleepTimer,
              onTap: onSetSleepTimer,
            ),
          if (onBackgroundPlay != null)
            _Action(
              label: audioOnly ? 'Hiện video' : 'Chỉ âm thanh',
              icon: audioOnly ? KtuberIcons.play : KtuberIcons.headphones,
              selected: audioOnly,
              onTap: onBackgroundPlay,
            ),
          _Action(
            label: 'Cửa sổ nổi (PiP)',
            icon: KtuberIcons.pip,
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
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final isSelected = selected == true;
    final color = onTap == null
        ? p.inkDisabled
        : (isSelected ? p.selectFg : p.inkPrimary);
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
          highlightColor: p.surfacePressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 44),
            child: Center(
              heightFactor: 1,
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: edge,
                  gradient: isSelected
                      ? p.primaryActionGradient
                      : LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: isDark
                              ? const [Color(0xff27272e), Color(0xff1f1f26)]
                              : const [Color(0xffffffff), Color(0xfffafafc)],
                        ),
                  boxShadow: isDark
                      ? const []
                      : [
                          BoxShadow(
                            color: p.ambientShadow,
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                ),
                child: CustomPaint(
                  foregroundPainter: KtuberSpecularRimPainter(
                    borderRadius: edge,
                    highlightColor: isSelected
                        ? (isDark
                              ? const Color(0x4cf7ffc4)
                              : const Color(0x28ffffff))
                        : (isDark
                              ? const Color(0x14ffffff)
                              : const Color(0xccffffff)),
                    strokeWidth: 0.7,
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
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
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
      ),
    );
  }
}
