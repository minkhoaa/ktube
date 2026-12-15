import 'package:flutter/material.dart';
import '../../../../core/innertube/models/audio_track.dart';

/// Shared frame: even the header can scroll away on short landscape surfaces.
class PlayerSheet extends StatelessWidget {
  const PlayerSheet({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xff212121),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 2),
                decoration: BoxDecoration(
                  color: const Color(0xff555555),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: Color(0xfff1f1f1),
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(
                      Icons.close,
                      size: 22,
                      color: Color(0xfff1f1f1),
                    ),
                  ),
                ],
              ),
            ),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xffaaaaaa),
                    fontSize: 13,
                  ),
                ),
              ),
            const Divider(height: 1, thickness: 1, color: Color(0x14ffffff)),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// A selection has a reserved leading check column; actions use that space
/// for an icon instead. 48dp is a minimum, not a clipping height.
class PlayerOption extends StatelessWidget {
  const PlayerOption({
    super.key,
    required this.label,
    this.detail,
    this.selected,
    this.icon,
    this.badge,
    this.onTap,
    this.showArrow = false,
  });

  final String label;
  final String? detail;
  final bool? selected;
  final IconData? icon;
  final String? badge;
  final VoidCallback? onTap;
  final bool showArrow;

  static String? qualityBadge(String quality) {
    final resolution = RegExp(
      r'^(\d{3,4})p',
      caseSensitive: false,
    ).firstMatch(quality.trim());
    if (resolution == null) return null;
    return switch (int.parse(resolution.group(1)!)) {
      >= 4320 => '8K',
      >= 2160 => '4K',
      >= 720 => 'HD',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xfff1f1f1);
    const secondary = Color(0xffaaaaaa);
    final hasDetail = detail?.isNotEmpty == true;
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              spacing: 14,
              children: [
                if (selected != null || icon != null)
                  SizedBox(
                    width: 22,
                    child: Icon(
                      selected == true ? Icons.check_rounded : icon,
                      size: 22,
                      color: primary,
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: onTap == null ? secondary : primary,
                          fontWeight: selected == true
                              ? FontWeight.w600
                              : FontWeight.w500,
                          fontSize: 14,
                          height: 1.25,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (hasDetail)
                        Text(
                          detail!,
                          style: const TextStyle(
                            color: secondary,
                            fontSize: 12,
                            height: 1.25,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
                if (badge != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: const Color(0xff3a3a3a),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        badge!,
                        style: const TextStyle(
                          fontSize: 11,
                          color: primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (showArrow)
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: secondary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerMoreOptionsSheet extends StatelessWidget {
  final String? currentQuality;
  final AudioTrack? currentAudioTrack;
  final double currentSpeed;
  final bool isLooping;
  final String? sleepTimerRemainingText;
  final VoidCallback? onSelectQuality;
  final VoidCallback? onSelectAudioTrack;
  final VoidCallback? onEqualizer;
  final ValueChanged<bool>? onAudioOnly;
  final bool audioOnly;
  final VoidCallback? onSelectCaptions;
  final String captionLabel;
  final ValueChanged<double> onSelectSpeed;
  final ValueChanged<bool> onToggleLoop;
  final VoidCallback onSetSleepTimer;
  final VoidCallback? onShowTelemetry;
  final String? telemetrySummary;

  const PlayerMoreOptionsSheet({
    super.key,
    this.currentQuality,
    this.currentAudioTrack,
    required this.currentSpeed,
    required this.isLooping,
    this.sleepTimerRemainingText,
    required this.onSelectQuality,
    required this.onSelectAudioTrack,
    this.onSelectCaptions,
    this.onEqualizer,
    this.onAudioOnly,
    this.audioOnly = false,
    this.captionLabel = 'Tắt',
    required this.onSelectSpeed,
    required this.onToggleLoop,
    required this.onSetSleepTimer,
    this.onShowTelemetry,
    this.telemetrySummary,
  });

  void _showSpeedPicker(BuildContext context) {
    var value = currentSpeed.clamp(0.25, 4.0);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => PlayerSheet(
          title: 'Tốc độ phát · ${value.toStringAsFixed(2)}x',
          children: [
            Slider(
              min: 0.25,
              max: 4,
              divisions: 75,
              value: value,
              label: '${value.toStringAsFixed(2)}x',
              onChanged: (v) => update(() => value = (v * 20).round() / 20),
              onChangeEnd: (_) => onSelectSpeed(value),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              children: [
                for (final speed in const [
                  0.25,
                  0.5,
                  0.75,
                  1.0,
                  1.25,
                  1.5,
                  1.75,
                  2.0,
                  2.5,
                  3.0,
                  3.5,
                  4.0,
                ])
                  ChoiceChip(
                    label: Text(speed == 1.0 ? 'Chuẩn' : '${speed}x'),
                    selected: value == speed,
                    onSelected: (_) {
                      onSelectSpeed(speed);
                      Navigator.pop(ctx);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlayerSheet(
      title: 'Tùy chọn trình phát',
      children: [
        if (onSelectQuality != null)
          PlayerOption(
            icon: Icons.tune_rounded,
            label: 'Chất lượng',
            detail: currentQuality ?? 'Tự động',
            showArrow: true,
            badge: PlayerOption.qualityBadge(currentQuality ?? ''),
            onTap: onSelectQuality,
          ),
        if (onSelectAudioTrack != null)
          PlayerOption(
            icon: Icons.audiotrack_rounded,
            label: 'Bản lồng tiếng / Âm thanh',
            detail: currentAudioTrack?.displayName ?? 'Mặc định',
            showArrow: true,
            onTap: onSelectAudioTrack,
          ),
        PlayerOption(
          icon: Icons.closed_caption_rounded,
          label: 'Phụ đề (CC)',
          detail: captionLabel,
          showArrow: onSelectCaptions != null,
          onTap: onSelectCaptions,
        ),
        PlayerOption(
          icon: Icons.speed_rounded,
          label: 'Tốc độ phát',
          detail: currentSpeed == 1.0 ? 'Chuẩn' : '${currentSpeed}x',
          showArrow: true,
          onTap: () => _showSpeedPicker(context),
        ),
        PlayerOption(
          icon: Icons.bedtime_outlined,
          label: 'Hẹn giờ tắt nhạc',
          detail: sleepTimerRemainingText,
          showArrow: true,
          onTap: onSetSleepTimer,
        ),
        SwitchListTile(
          secondary: const Icon(
            Icons.repeat_rounded,
            color: Color(0xfff1f1f1),
            size: 22,
          ),
          title: const Text(
            'Phát lặp lại video',
            style: TextStyle(
              color: Color(0xfff1f1f1),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          value: isLooping,
          activeTrackColor: const Color(0xffff0033),
          onChanged: onToggleLoop,
        ),
        if (onEqualizer != null)
          PlayerOption(
            icon: Icons.equalizer_rounded,
            label: 'Bộ cân bằng âm thanh',
            showArrow: true,
            onTap: onEqualizer,
          ),
        if (onAudioOnly != null)
          PlayerOption(
            icon: Icons.headphones_rounded,
            label: audioOnly ? 'Hiện video' : 'Chỉ phát âm thanh',
            onTap: () => onAudioOnly!(!audioOnly),
          ),
        if (onShowTelemetry != null)
          PlayerOption(
            icon: Icons.analytics_outlined,
            label: 'Thống kê tốc độ (TTFF)',
            detail: telemetrySummary ?? 'Xem TTFF, protocol & codec',
            showArrow: true,
            onTap: onShowTelemetry,
          ),
      ],
    );
  }
}
