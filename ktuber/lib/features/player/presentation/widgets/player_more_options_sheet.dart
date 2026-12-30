import 'dart:ui';

import 'package:flutter/material.dart';
import '../../../../core/innertube/models/audio_track.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';

String formatPlayerTime(Duration time, {bool padMinutes = false}) {
  final seconds = (time.inSeconds % 60).toString().padLeft(2, '0');
  final minutes = (time.inMinutes % 60).toString();
  if (time.inHours > 0) {
    return '${time.inHours}:${minutes.padLeft(2, '0')}:$seconds';
  }
  return '${padMinutes ? minutes.padLeft(2, '0') : minutes}:$seconds';
}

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
    final p = context.palette;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final material = Material(
      color: disableAnim ? p.surface : p.sheet,
      shape: const RoundedRectangleBorder(borderRadius: YtTheme.sheetRadius),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        foregroundPainter: KtuberSpecularRimPainter(
          borderRadius: YtTheme.sheetRadius,
          highlightColor: isLight ? p.borderSubtle : p.glassSpecular,
          strokeWidth: 0.9,
        ),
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
                    color: p.dragHandle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 20, end: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: TextStyle(
                            color: p.inkPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.25,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Đóng',
                      onPressed: () => Navigator.maybePop(context),
                      icon: Icon(
                        KtuberIcons.close,
                        size: 20,
                        color: p.inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.inkSecondary, fontSize: 13),
                  ),
                ),
              Divider(height: 1, thickness: 0.5, color: p.hairline),
              ...children,
            ],
          ),
        ),
      ),
    );
    if (disableAnim) return material;
    return ClipRRect(
      borderRadius: YtTheme.sheetRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: material,
      ),
    );
  }
}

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
    final p = context.palette;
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
                      selected == true ? KtuberIcons.check : icon,
                      size: 20,
                      color: selected == true ? p.navActiveIcon : p.inkPrimary,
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
                          color: onTap == null ? p.inkSecondary : p.inkPrimary,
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
                          style: TextStyle(
                            color: p.inkSecondary,
                            fontSize: 12,
                            height: 1.25,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
                if (badge != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      color: p.surfaceTonal,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        badge!,
                        style: TextStyle(
                          fontSize: 11,
                          color: p.inkPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (showArrow)
                  Icon(
                    KtuberIcons.chevronRight,
                    size: 18,
                    color: p.inkSecondary,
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
  final bool skipSilence;
  final bool isLive;
  final VoidCallback? onSeekToLiveEdge;
  final String? sleepTimerRemainingText;
  final VoidCallback? onSelectQuality;
  final VoidCallback? onSelectAudioTrack;
  final VoidCallback? onEqualizer;
  final ValueChanged<bool>? onAudioOnly;
  final bool audioOnly;
  final VoidCallback? onSelectCaptions;
  final String captionLabel;
  final VoidCallback? onTranscript;
  final Duration? abLoopStart;
  final Duration? abLoopEnd;
  final VoidCallback? onSetAbStart;
  final VoidCallback? onSetAbEnd;
  final VoidCallback? onClearAb;
  final ValueChanged<double> onSelectSpeed;
  final ValueChanged<bool> onToggleLoop;
  final ValueChanged<bool>? onToggleSkipSilence;
  final VoidCallback onSetSleepTimer;
  final VoidCallback? onShowTelemetry;
  final String? telemetrySummary;

  const PlayerMoreOptionsSheet({
    super.key,
    this.currentQuality,
    this.currentAudioTrack,
    required this.currentSpeed,
    required this.isLooping,
    this.skipSilence = false,
    this.isLive = false,
    this.onSeekToLiveEdge,
    this.sleepTimerRemainingText,
    required this.onSelectQuality,
    required this.onSelectAudioTrack,
    this.onSelectCaptions,
    this.onEqualizer,
    this.onAudioOnly,
    this.audioOnly = false,
    this.captionLabel = 'Tắt',
    this.onTranscript,
    this.abLoopStart,
    this.abLoopEnd,
    this.onSetAbStart,
    this.onSetAbEnd,
    this.onClearAb,
    required this.onSelectSpeed,
    required this.onToggleLoop,
    this.onToggleSkipSilence,
    required this.onSetSleepTimer,
    this.onShowTelemetry,
    this.telemetrySummary,
  });

  static void showSpeedPickerSheet(
    BuildContext context, {
    required double currentSpeed,
    required ValueChanged<double> onSelectSpeed,
  }) {
    var value = currentSpeed.clamp(0.25, 4.0);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final p = ctx.palette;
          final brightness = Theme.of(ctx).brightness;
          return PlayerSheet(
            title: 'Tốc độ phát · ${value.toStringAsFixed(2)}x',
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Slider(
                  min: 0.25,
                  max: 4,
                  divisions: 75,
                  value: value,
                  label: '${value.toStringAsFixed(2)}x',
                  onChanged: (v) => update(() => value = (v * 20).round() / 20),
                  onChangeEnd: (_) => onSelectSpeed(value),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Wrap(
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
                        showCheckmark: false,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        selectedColor: p.selectBg,
                        backgroundColor: p.chipBackground(brightness),
                        labelStyle: TextStyle(
                          color: value == speed ? p.selectFg : p.inkPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                        label: Text(speed == 1.0 ? 'Chuẩn' : '${speed}x'),
                        selected: value == speed,
                        onSelected: (_) {
                          onSelectSpeed(speed);
                          Navigator.pop(ctx);
                        },
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSpeedPicker(BuildContext context) {
    showSpeedPickerSheet(
      context,
      currentSpeed: currentSpeed,
      onSelectSpeed: onSelectSpeed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PlayerSheet(
      title: 'Tùy chọn trình phát',
      children: [
        if (isLive && onSeekToLiveEdge != null)
          PlayerOption(
            icon: KtuberIcons.live,
            label: 'Nhảy về trực tiếp',
            detail: 'Đồng bộ với thời gian thực',
            onTap: () {
              Navigator.pop(context);
              onSeekToLiveEdge!();
            },
          ),
        if (onSelectQuality != null)
          PlayerOption(
            icon: KtuberIcons.filter,
            label: 'Chất lượng',
            detail: currentQuality ?? 'Tự động',
            showArrow: true,
            badge: PlayerOption.qualityBadge(currentQuality ?? ''),
            onTap: onSelectQuality,
          ),
        if (onSelectAudioTrack != null)
          PlayerOption(
            icon: KtuberIcons.audioTrack,
            label: 'Bản lồng tiếng / Âm thanh',
            detail: currentAudioTrack?.displayName ?? 'Mặc định',
            showArrow: true,
            onTap: onSelectAudioTrack,
          ),
        PlayerOption(
          icon: KtuberIcons.captions,
          label: 'Phụ đề (CC)',
          detail: captionLabel,
          showArrow: onSelectCaptions != null,
          onTap: onSelectCaptions,
        ),
        PlayerOption(
          icon: KtuberIcons.speed,
          label: 'Tốc độ phát',
          detail: currentSpeed == 1.0 ? 'Chuẩn' : '${currentSpeed}x',
          showArrow: true,
          onTap: () => _showSpeedPicker(context),
        ),
        PlayerOption(
          icon: KtuberIcons.sleepTimer,
          label: 'Hẹn giờ tắt nhạc',
          detail: sleepTimerRemainingText,
          showArrow: true,
          onTap: onSetSleepTimer,
        ),
        if (!isLive)
          SwitchListTile(
            secondary: Icon(KtuberIcons.repeat, color: p.inkPrimary, size: 20),
            title: Text(
              'Phát lặp lại video',
              style: TextStyle(
                color: p.inkPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            value: isLooping,
            onChanged: onToggleLoop,
          ),
        if (onTranscript != null)
          PlayerOption(
            icon: KtuberIcons.captions,
            label: 'Bản chép lời',
            showArrow: true,
            onTap: onTranscript,
          ),
        if (!isLive && onSetAbStart != null)
          ExpansionTile(
            title: const Text('Lặp đoạn A–B'),
            leading: Icon(KtuberIcons.repeat, color: p.inkPrimary, size: 20),
            children: [
              PlayerOption(
                label: 'Đặt A',
                detail: abLoopStart == null
                    ? null
                    : formatPlayerTime(abLoopStart!),
                onTap: onSetAbStart,
              ),
              PlayerOption(
                label: 'Đặt B',
                detail: abLoopEnd == null
                    ? (abLoopStart == null
                          ? 'Đặt A trước'
                          : 'Cách A ít nhất 1 giây')
                    : formatPlayerTime(abLoopEnd!),
                onTap: abLoopStart == null ? null : onSetAbEnd,
              ),
              PlayerOption(
                label: 'Xóa đoạn lặp',
                onTap: abLoopStart == null ? null : onClearAb,
              ),
            ],
          ),
        if (onEqualizer != null)
          PlayerOption(
            icon: KtuberIcons.equalizer,
            label: 'Bộ cân bằng âm thanh',
            showArrow: true,
            onTap: onEqualizer,
          ),
        if (onAudioOnly != null)
          PlayerOption(
            icon: KtuberIcons.headphones,
            label: audioOnly ? 'Hiện video' : 'Chỉ âm thanh',
            onTap: () => onAudioOnly!(!audioOnly),
          ),
        if (!isLive && onToggleSkipSilence != null)
          PlayerOption(
            icon: KtuberIcons.waveform,
            label: 'Bỏ qua khoảng lặng',
            detail: skipSilence ? 'Đang bật' : 'Tắt',
            badge: skipSilence ? 'Bật' : null,
            onTap: () => onToggleSkipSilence!(!skipSilence),
          ),
        if (onShowTelemetry != null)
          PlayerOption(
            icon: KtuberIcons.analytics,
            label: 'Thống kê tốc độ (TTFF)',
            detail: telemetrySummary ?? 'Xem TTFF, protocol & codec',
            showArrow: true,
            onTap: onShowTelemetry,
          ),
      ],
    );
  }
}
