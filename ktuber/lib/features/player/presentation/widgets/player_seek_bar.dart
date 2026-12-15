import 'package:flutter/material.dart';

class PlayerSeekBar extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final Duration bufferPosition;
  final ValueChanged<Duration> onSeek;

  const PlayerSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.bufferPosition,
    required this.onSeek,
  });

  @override
  State<PlayerSeekBar> createState() => _PlayerSeekBarState();
}

class _PlayerSeekBarState extends State<PlayerSeekBar> {
  // Slider commits a fraction of the latest duration on release. Keep the
  // preview in the same coordinate space when playback metadata changes.
  double? _dragFraction;
  bool _cancelled = false;

  static const _timeStyle = TextStyle(
    color: Colors.white,
    fontWeight: FontWeight.w500,
    fontSize: 12,
    height: 1.15,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  String _format(Duration duration) {
    final hours = duration.inHours;
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return hours == 0 ? '$minutes:$seconds' : '$hours:$minutes:$seconds';
  }

  @override
  void didUpdateWidget(covariant PlayerSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration.inMilliseconds <= 0) _dragFraction = null;
  }

  @override
  Widget build(BuildContext context) {
    final max = widget.duration.inMilliseconds.toDouble();
    final enabled = max > 0;
    final fraction = _dragFraction;
    final value =
        (fraction == null
                ? widget.position.inMilliseconds.toDouble()
                : fraction * max)
            .clamp(0.0, enabled ? max : 0.0);
    final time = _format(Duration(milliseconds: value.round()));
    final dragging = fraction != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(time, style: _timeStyle),
                const Text(' / ', style: _timeStyle),
                Text(
                  _format(enabled ? widget.duration : Duration.zero),
                  style: _timeStyle.copyWith(color: Colors.white70),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 32,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final percent = enabled ? value / max : 0.0;
                final reversed =
                    Directionality.of(context) == TextDirection.rtl;
                final x = (reversed ? 1 - percent : percent) * bounds.maxWidth;
                final bubbleWidth = bounds.maxWidth.clamp(0.0, 106.0);
                return Stack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    Listener(
                      onPointerDown: (_) => _cancelled = false,
                      onPointerCancel: (_) {
                        if (!mounted) return;
                        _cancelled = true;
                        setState(() => _dragFraction = null);
                      },
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: dragging ? 8 : 5),
                        duration: const Duration(milliseconds: 110),
                        builder: (context, radius, child) => SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2.5,
                            trackShape: const RectangularSliderTrackShape(),
                            thumbShape: RoundSliderThumbShape(
                              enabledThumbRadius: radius,
                              disabledThumbRadius: 0,
                              elevation: 0,
                              pressedElevation: 0,
                            ),
                            overlayShape: SliderComponentShape.noOverlay,
                            activeTrackColor: const Color(0xFFFF0033),
                            inactiveTrackColor: const Color(0x2EFFFFFF),
                            secondaryActiveTrackColor: const Color(0x59FFFFFF),
                            disabledInactiveTrackColor: const Color(0x2EFFFFFF),
                            thumbColor: const Color(0xFFFF0033),
                          ),
                          child: child!,
                        ),
                        child: Slider(
                          padding: EdgeInsets.zero,
                          value: value,
                          max: enabled ? max : 1.0,
                          secondaryTrackValue: enabled
                              ? widget.bufferPosition.inMilliseconds
                                    .toDouble()
                                    .clamp(0.0, max)
                              : null,
                          semanticFormatterCallback: (v) =>
                              _format(Duration(milliseconds: v.round())),
                          onChangeStart: (v) => setState(() {
                            _cancelled = false;
                            _dragFraction = enabled ? v / max : null;
                          }),
                          onChanged: enabled
                              ? (v) => setState(() => _dragFraction = v / max)
                              : null,
                          onChangeEnd: (v) {
                            setState(() => _dragFraction = null);
                            if (enabled && !_cancelled) {
                              widget.onSeek(Duration(milliseconds: v.round()));
                            }
                          },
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
                            child: DecoratedBox(
                              key: const ValueKey('seek_preview'),
                              decoration: BoxDecoration(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 5,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(time, style: _timeStyle),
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
