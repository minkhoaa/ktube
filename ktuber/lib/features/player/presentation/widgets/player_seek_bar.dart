import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../../../../core/innertube/models/watch_next_response.dart';
import '../../../../core/player/player_state.dart';
import '../../../../core/player/sponsor_block_service.dart';
import '../../../../core/player/storyboard_spec.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
import 'player_more_options_sheet.dart';

class PlayerSeekBar extends StatefulWidget {
  final Duration position;
  final List<SponsorSegment> sponsorSegments;
  final Duration? abLoopStart;
  final Duration? abLoopEnd;
  final List<VideoChapter> chapters;
  final StoryboardSpec? storyboard;
  final bool isLive;
  final Duration duration;
  final Duration bufferPosition;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration?>? onSeekPreview;
  final VoidCallback? onSeekToLiveEdge;

  final bool isSeekable;
  final bool durationKnown;
  final bool isLiveDvrEnabled;
  final int? defaultPositionMs;
  final int? liveOffsetMs;

  final String? viewerCountText;

  final Widget? trailing;

  const PlayerSeekBar({
    super.key,
    required this.position,
    this.sponsorSegments = const [],
    this.abLoopStart,
    this.abLoopEnd,
    this.chapters = const [],
    this.storyboard,
    this.isLive = false,
    required this.duration,
    required this.bufferPosition,
    required this.onSeek,
    this.onSeekPreview,
    this.onSeekToLiveEdge,
    this.isSeekable = true,
    this.durationKnown = true,
    this.isLiveDvrEnabled = false,
    this.defaultPositionMs,
    this.liveOffsetMs,
    this.viewerCountText,
    this.trailing,
  });

  static Future<void> showChaptersSheet(
    BuildContext context, {
    required List<VideoChapter> chapters,
    required Duration currentPosition,
    required ValueChanged<Duration> onSelect,
  }) async {
    if (chapters.isEmpty) return;
    final active = chapters.reversed
        .where((c) => c.start <= currentPosition)
        .firstOrNull;
    final chapter = await showModalBottomSheet<VideoChapter>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => PlayerSheet(
        title: 'Các chương (${chapters.length})',
        children: [
          for (var i = 0; i < chapters.length; i++)
            PlayerOption(
              label: chapters[i].title,
              detail: _PlayerSeekBarState.formatDuration(chapters[i].start),
              badge: active == chapters[i] ? 'Đang phát' : '${i + 1}',
              selected: active == chapters[i],
              onTap: () => Navigator.pop(ctx, chapters[i]),
            ),
        ],
      ),
    );
    if (chapter != null && chapters.contains(chapter)) {
      onSelect(chapter.start);
    }
  }

  @override
  State<PlayerSeekBar> createState() => _PlayerSeekBarState();
}

class _PlayerSeekBarState extends State<PlayerSeekBar> {

  double? _dragFraction;
  bool _cancelled = false;
  Offset? _pointerStart;
  int? _pointer;
  bool _fineScrub = false;
  bool _relativeScrub = false;
  bool _showRemaining = false;
  VideoChapter? _lastHapticChapter;

  static const _timeStyle = TextStyle(
    color: Colors.white,
    fontWeight: FontWeight.w600,
    fontSize: 12,
    height: 1.15,
    fontFeatures: [FontFeature.tabularFigures()],
    shadows: [
      Shadow(color: Color(0xC0000000), blurRadius: 4, offset: Offset(0, 1)),
    ],
  );

  static String formatDuration(Duration duration) {
    final abs = duration.isNegative ? -duration : duration;
    final hours = abs.inHours;
    final minutes = (abs.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (abs.inSeconds % 60).toString().padLeft(2, '0');
    return hours == 0 ? '$minutes:$seconds' : '$hours:$minutes:$seconds';
  }

  LiveTimelineMetrics _computeMetrics() => LiveTimelineMetrics.compute(
    isLive: widget.isLive,
    position: widget.position,
    duration: widget.duration,
    bufferPosition: widget.bufferPosition,
    isSeekable: widget.isSeekable,
    durationKnown: widget.durationKnown,
    isLiveDvrEnabled: widget.isLiveDvrEnabled,
    defaultPositionMs: widget.defaultPositionMs,
    liveOffsetMs: widget.liveOffsetMs,
  );

  Future<void> _openChapters(VideoChapter? active) async {
    await PlayerSeekBar.showChaptersSheet(
      context,
      chapters: widget.chapters,
      currentPosition: active?.start ?? widget.position,
      onSelect: (target) {
        if (mounted && widget.isSeekable && widget.durationKnown) {
          HapticFeedback.selectionClick();
          widget.onSeek(target);
        }
      },
    );
  }

  void _updatePreview(double fraction, double maximum) {
    if (!widget.isLive && widget.chapters.isNotEmpty) {
      final position = Duration(milliseconds: (fraction * maximum).round());
      final chapter = widget.chapters.reversed
          .where((chapter) => chapter.start <= position)
          .firstOrNull;
      if (chapter != _lastHapticChapter) {
        _lastHapticChapter = chapter;
        HapticFeedback.selectionClick();
      }
    }
    if (!widget.isLive) {
      widget.onSeekPreview?.call(
        Duration(milliseconds: (fraction * maximum).round()),
      );
    }
    setState(() => _dragFraction = fraction);
  }

  @override
  void didUpdateWidget(covariant PlayerSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final metrics = _computeMetrics();
    if (_dragFraction != null &&
        (!metrics.hasDvr || widget.isLive || widget.onSeekPreview == null)) {
      oldWidget.onSeekPreview?.call(null);
    }
    if (!metrics.hasDvr) _dragFraction = null;
  }

  @override
  void dispose() {
    if (_dragFraction != null) widget.onSeekPreview?.call(null);
    super.dispose();
  }

  Widget _buildLiveBadge(
    LiveTimelineMetrics metrics, {
    required bool dragging,
    required Duration displayedBehind,
    required bool previewAtLive,
  }) {
    final isLiveLit = dragging ? previewAtLive : metrics.isAtLiveEdge;
    final canJump = metrics.canJumpToLive;
    final behindText = !isLiveLit && displayedBehind > Duration.zero
        ? '-${formatDuration(displayedBehind)}'
        : null;
    final viewers = widget.viewerCountText?.trim();

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: canJump,
          label: canJump ? 'Nhảy về trực tiếp' : 'Đang phát trực tiếp',
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const ValueKey('live_status_badge'),
              borderRadius: BorderRadius.circular(14),
              onTap: canJump
                  ? () {
                      if (widget.onSeekToLiveEdge != null) {
                        widget.onSeekToLiveEdge!();
                      } else if (metrics.liveEdge > Duration.zero) {
                        widget.onSeek(metrics.liveEdge);
                      }
                    }
                  : null,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: canJump ? 8 : 6,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: canJump
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.black.withValues(alpha: 0.32),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      key: const ValueKey('live_status_dot'),
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isLiveLit
                            ? KtuberPalette.dark.live
                            : KtuberPalette.dark.inkSecondary,
                        boxShadow: isLiveLit
                            ? [
                                BoxShadow(
                                  color: KtuberPalette.dark.live.withValues(
                                    alpha: 0.55,
                                  ),
                                  blurRadius: 5,
                                  spreadRadius: 0.5,
                                ),
                              ]
                            : null,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Trực tiếp',
                      style: _timeStyle.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isLiveLit ? Colors.white : Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (behindText != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                behindText,
                key: const ValueKey('live_behind_offset'),
                style: _timeStyle.copyWith(color: Colors.white),
              ),
            ),
          ),
        ] else if (isLiveLit && viewers != null && viewers.isNotEmpty) ...[
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '• $viewers',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _timeStyle.copyWith(
                color: Colors.white70,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final metrics = _computeMetrics();
    final enabled = metrics.hasDvr;
    final max = metrics.liveEdge.inMilliseconds.toDouble();
    final fraction = _dragFraction;
    final dragging = fraction != null && enabled;

    final double sliderMax;
    final double sliderValue;
    final double? secondaryValue;
    final double percent;

    if (widget.isLive) {
      if (enabled && max > 0) {
        sliderMax = max;
        if (dragging) {
          percent = fraction.clamp(0.0, 1.0);
          sliderValue = (percent * max).clamp(0.0, max);
        } else if (metrics.isAtLiveEdge) {
          percent = 1.0;
          sliderValue = max;
        } else {
          sliderValue = widget.position.inMilliseconds.toDouble().clamp(
            0.0,
            max,
          );
          percent = (sliderValue / max).clamp(0.0, 1.0);
        }
        secondaryValue = metrics.isAtLiveEdge && !dragging
            ? max
            : widget.bufferPosition.inMilliseconds.toDouble().clamp(
                sliderValue,
                max,
              );
      } else {
        sliderMax = 1.0;
        sliderValue = 1.0;
        secondaryValue = 1.0;
        percent = 1.0;
      }
    } else {
      sliderMax = enabled ? max : 1.0;
      sliderValue =
          (dragging
                  ? fraction * max
                  : widget.position.inMilliseconds.toDouble())
              .clamp(0.0, enabled ? max : 0.0);
      percent = enabled && max > 0 ? (sliderValue / max).clamp(0.0, 1.0) : 0.0;
      secondaryValue = enabled
          ? widget.bufferPosition.inMilliseconds.toDouble().clamp(0.0, max)
          : null;
    }

    final position = Duration(milliseconds: sliderValue.round());
    final time = formatDuration(position);
    final remaining = widget.durationKnown && widget.duration > position
        ? widget.duration - position
        : Duration.zero;
    final displayedPrimaryTime =
        (!widget.isLive &&
            _showRemaining &&
            widget.durationKnown &&
            widget.duration > Duration.zero)
        ? '-${formatDuration(remaining)}'
        : time;
    final active = !widget.isLive
        ? widget.chapters.reversed.where((c) => c.start <= position).firstOrNull
        : null;

    final previewAtLive =
        widget.isLive &&
        dragging &&
        LiveTimelineMetrics.isWithinLiveEdge(position, metrics.liveEdge);
    final displayedBehind = widget.isLive
        ? (dragging
              ? (previewAtLive
                    ? Duration.zero
                    : Duration(
                        milliseconds: (max - sliderValue).round().clamp(
                          0,
                          max.round(),
                        ),
                      ))
              : metrics.behindLive)
        : Duration.zero;

    final previewLabel = widget.isLive
        ? (previewAtLive ? 'Trực tiếp' : '-${formatDuration(displayedBehind)}')
        : time;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (widget.isLive)
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _buildLiveBadge(
                      metrics,
                      dragging: dragging,
                      displayedBehind: displayedBehind,
                      previewAtLive: previewAtLive,
                    ),
                  ),
                )
              else
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: InkWell(
                            key: const ValueKey('vod_time_toggle'),
                            borderRadius: BorderRadius.circular(6),
                            onTap:
                                widget.durationKnown &&
                                    widget.duration > Duration.zero
                                ? () {
                                    HapticFeedback.selectionClick();
                                    setState(
                                      () => _showRemaining = !_showRemaining,
                                    );
                                  }
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 3,
                                horizontal: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(displayedPrimaryTime, style: _timeStyle),
                                  Text(
                                    ' / ',
                                    style: _timeStyle.copyWith(
                                      color: Colors.white60,
                                    ),
                                  ),
                                  Text(
                                    formatDuration(
                                      widget.durationKnown
                                          ? widget.duration
                                          : Duration.zero,
                                    ),
                                    style: _timeStyle.copyWith(
                                      color: Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.chapters.isNotEmpty && enabled)
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => _openChapters(active),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      active?.title ?? 'Các chương',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: _timeStyle,
                                    ),
                                  ),
                                  const Icon(
                                    KtuberIcons.chevronRight,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (widget.trailing != null) widget.trailing!,
            ],
          ),
          SizedBox(
            height: 48,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final reversed =
                    Directionality.of(context) == TextDirection.rtl;
                final x = (reversed ? 1 - percent : percent) * bounds.maxWidth;
                final storyboardFrame = dragging && !widget.isLive
                    ? widget.storyboard?.frameAt(
                        position,
                        totalDuration: widget.duration,
                      )
                    : null;
                final bubbleWidth = bounds.maxWidth.clamp(
                  0.0,
                  storyboardFrame != null
                      ? 184.0
                      : active == null && !_fineScrub
                      ? 106.0
                      : 190.0,
                );
                double trackX(Duration time) =>
                    bounds.maxWidth *
                    (time.inMilliseconds / sliderMax).clamp(0.0, 1.0);
                final a = widget.abLoopStart;
                final b = widget.abLoopEnd;
                final overlayRanges = enabled && !widget.isLive;
                return Stack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    _SeekHitTarget(
                      child: Listener(
                        onPointerDown: (event) {
                          if (_pointer != null) return;
                          _pointer = event.pointer;
                          _pointerStart = event.position;
                          _cancelled = false;
                          _fineScrub = false;
                          _relativeScrub = false;
                        },
                        onPointerMove: (event) {
                          final start = _pointerStart;
                          if (!mounted ||
                              _pointer != event.pointer ||
                              start == null ||
                              _dragFraction == null) {
                            return;
                          }
                          final fine = start.dy - event.position.dy >= 40;
                          _relativeScrub |= fine;
                          if (!_relativeScrub) return;
                          final delta =
                              event.localDelta.dx /
                              bounds.maxWidth *
                              (reversed ? -1 : 1) *
                              (fine ? .25 : 1);
                          setState(() => _fineScrub = fine);
                          _updatePreview(
                            (_dragFraction! + delta).clamp(0.0, 1.0),
                            max,
                          );
                        },
                        onPointerUp: (event) {
                          if (_pointer == event.pointer) {
                            _pointer = null;
                            _pointerStart = null;
                          }
                        },
                        onPointerCancel: (event) {
                          if (!mounted || _pointer != event.pointer) return;
                          _pointer = null;
                          _pointerStart = null;
                          _cancelled = true;
                          widget.onSeekPreview?.call(null);
                          setState(() => _dragFraction = null);
                        },
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: dragging ? 8 : 5.5),
                          duration: const Duration(milliseconds: 110),
                          builder: (context, radius, child) => SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: dragging ? 4.0 : 2.8,
                              trackShape: const RectangularSliderTrackShape(),
                              thumbShape: RoundSliderThumbShape(
                                enabledThumbRadius: radius,
                                disabledThumbRadius: widget.isLive ? 5.0 : 0.0,
                                elevation: 0,
                                pressedElevation: 0,
                              ),
                              overlayShape: SliderComponentShape.noOverlay,
                              activeTrackColor: widget.isLive
                                  ? KtuberPalette.dark.live
                                  : KtuberPalette.dark.actionBg,
                              inactiveTrackColor: const Color(0x38FFFFFF),
                              secondaryActiveTrackColor: const Color(
                                0x70FFFFFF,
                              ),
                              disabledActiveTrackColor: widget.isLive
                                  ? KtuberPalette.dark.live
                                  : const Color(0x2EFFFFFF),
                              disabledInactiveTrackColor: const Color(
                                0x2EFFFFFF,
                              ),
                              disabledThumbColor: widget.isLive
                                  ? KtuberPalette.dark.live
                                  : Colors.transparent,
                              thumbColor: widget.isLive
                                  ? KtuberPalette.dark.live
                                  : KtuberPalette.dark.actionBg,
                            ),
                            child: child!,
                          ),
                          child: Slider(
                            padding: EdgeInsets.zero,
                            value: sliderValue,
                            max: sliderMax,
                            secondaryTrackValue: secondaryValue,
                            semanticFormatterCallback: (v) {
                              if (widget.isLive) {
                                final rem = Duration(
                                  milliseconds: (sliderMax - v).round().clamp(
                                    0,
                                    sliderMax.round(),
                                  ),
                                );
                                return rem <=
                                        LiveTimelineMetrics.liveEdgeTolerance
                                    ? 'Trực tiếp'
                                    : '-${formatDuration(rem)}';
                              }
                              return formatDuration(
                                Duration(milliseconds: v.round()),
                              );
                            },
                            onChangeStart: enabled
                                ? (v) {
                                    HapticFeedback.lightImpact();
                                    final startPos = Duration(
                                      milliseconds:
                                          ((_dragFraction ?? v / max) * max)
                                              .round(),
                                    );
                                    _lastHapticChapter = !widget.isLive
                                        ? widget.chapters.reversed
                                              .where((c) => c.start <= startPos)
                                              .firstOrNull
                                        : null;
                                    setState(() {
                                      _dragFraction = max > 0 ? v / max : null;
                                    });
                                  }
                                : null,
                            onChanged: enabled
                                ? (v) {
                                    if (!mounted ||
                                        _cancelled ||
                                        _relativeScrub) {
                                      return;
                                    }
                                    _updatePreview(v / max, max);
                                  }
                                : null,
                            onChangeEnd: enabled
                                ? (v) {
                                    if (!mounted) return;
                                    _relativeScrub = false;
                                    final target = Duration(
                                      milliseconds:
                                          ((_dragFraction ?? v / max) * max)
                                              .round(),
                                    );
                                    _lastHapticChapter = null;
                                    setState(() => _dragFraction = null);
                                    if (_cancelled) return;
                                    if (!widget.isLive) {
                                      widget.onSeekPreview?.call(null);
                                    }
                                    if (widget.isLive &&
                                        LiveTimelineMetrics.isWithinLiveEdge(
                                          target,
                                          metrics.liveEdge,
                                        )) {
                                      if (widget.onSeekToLiveEdge != null) {
                                        widget.onSeekToLiveEdge!();
                                      } else {
                                        widget.onSeek(metrics.liveEdge);
                                      }
                                    } else {
                                      widget.onSeek(target);
                                    }
                                  }
                                : null,
                          ),
                        ),
                      ),
                    ),
                    if (enabled && !widget.isLive)
                      for (final chapter in widget.chapters)
                        if (chapter.start > Duration.zero &&
                            chapter.start < widget.duration)
                          PositionedDirectional(
                            start:
                                bounds.maxWidth *
                                    chapter.start.inMilliseconds /
                                    max -
                                1,
                            top: 21,
                            width: 2,
                            height: 6,
                            child: IgnorePointer(
                              child: ColoredBox(
                                key: ValueKey(chapter.start),
                                color: Colors.black87,
                              ),
                            ),
                          ),
                    if (overlayRanges)
                      for (final segment in widget.sponsorSegments)
                        if (trackX(segment.end) > trackX(segment.start))
                          PositionedDirectional(
                            start: trackX(segment.start),
                            width: trackX(segment.end) - trackX(segment.start),
                            top: 22,
                            height: 4,
                            child: IgnorePointer(
                              child: ColoredBox(
                                key: ValueKey(segment.uuid),
                                color: segment.color,
                              ),
                            ),
                          ),
                    if (overlayRanges &&
                        a != null &&
                        b != null &&
                        trackX(b) > trackX(a))
                      PositionedDirectional(
                        start: trackX(a),
                        width: trackX(b) - trackX(a),
                        top: 20,
                        height: 8,
                        child: const IgnorePointer(
                          child: ColoredBox(
                            key: ValueKey('ab_loop_range'),
                            color: Color(0x557ec8ff),
                          ),
                        ),
                      ),
                    if (overlayRanges && a != null)
                      for (final (label, point) in [
                        ('A', a),
                        if (b != null) ('B', b),
                      ])
                        PositionedDirectional(
                          start: (trackX(point) - 1).clamp(
                            0.0,
                            (bounds.maxWidth - 2).clamp(0.0, double.infinity),
                          ),
                          top: 18,
                          width: 2,
                          height: 12,
                          child: IgnorePointer(
                            child: Semantics(
                              label: '$label ${formatDuration(point)}',
                              child: ColoredBox(
                                key: ValueKey('ab_loop_$label'),
                                color: const Color(0xff9fd8ff),
                              ),
                            ),
                          ),
                        ),
                    if (dragging)
                      Positioned(
                        bottom: 58,
                        left: (x - bubbleWidth / 2).clamp(
                          0.0,
                          bounds.maxWidth - bubbleWidth,
                        ),
                        width: bubbleWidth,
                        child: IgnorePointer(
                          child: Center(
                            child: KtuberLiquidGlass(
                              key: const ValueKey('seek_preview'),
                              borderRadius: BorderRadius.circular(10),
                              blurSigma: 16,
                              tintColor: KtuberPalette.dark.glassFill,
                              specularColor: KtuberPalette.dark.glassSpecular,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (storyboardFrame != null) ...[
                                      StoryboardPreviewTile(
                                        frame: storyboardFrame,
                                        width: (bubbleWidth - 20).clamp(
                                          96.0,
                                          164.0,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                    ],
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (previewAtLive) ...[
                                          Container(
                                            width: 6,
                                            height: 6,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: KtuberPalette.dark.live,
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                        ],
                                        Text(previewLabel, style: _timeStyle),
                                      ],
                                    ),
                                    if (_fineScrub)
                                      Text(
                                        'Tua chi tiết 0.25×',
                                        style: _timeStyle,
                                      ),
                                    if (active != null)
                                      SizedBox(
                                        width: (bubbleWidth - 16).clamp(
                                          0.0,
                                          bubbleWidth,
                                        ),
                                        child: Text(
                                          active.title,
                                          textAlign: TextAlign.center,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: _timeStyle.copyWith(
                                            color: Colors.white70,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SeekHitTarget extends SingleChildRenderObjectWidget {
  const _SeekHitTarget({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSeekHitTarget();
}

class _RenderSeekHitTarget extends RenderShiftedBox {
  _RenderSeekHitTarget() : super(null);

  @override
  void performLayout() {
    size = constraints.biggest;
    child!.layout(BoxConstraints.tight(Size(size.width, 32)));
    (child!.parentData! as BoxParentData).offset = Offset(
      0,
      (size.height - 32) / 2,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final offset = (child!.parentData! as BoxParentData).offset;
    return result.addWithPaintOffset(
      offset: offset,
      position: Offset(
        position.dx,
        position.dy.clamp(offset.dy, offset.dy + 31.99),
      ),
      hitTest: (result, position) => child!.hitTest(result, position: position),
    );
  }
}
