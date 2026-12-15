import 'dart:async';
import 'package:flutter/material.dart';
import 'player_seek_bar.dart';

class PlayerControlsOverlay extends StatefulWidget {
  final bool isPlaying;
  final bool isBuffering;
  final bool hasError;
  final String? errorMessage;
  final VoidCallback? onRetry;
  final Duration position;
  final Duration duration;
  final Duration bufferPosition;
  final bool isFullscreen;
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;
  final VoidCallback? onOptionsTap;
  final VoidCallback? onPip;
  final VoidCallback? onCaptions;
  final bool captionsEnabled;
  final bool autoNextAvailable;
  final Widget Function(bool visible)? captionsBuilder;
  final VoidCallback? onCollapse;

  /// Optional externally isolated seek bar widget so 250ms progress ticks
  /// rebuild only the seek bar without rebuilding the entire overlay.
  final Widget? seekBar;

  final int doubleTapSeekSeconds;

  /// Optional live getters used by double-tap seek when [position]
  /// and [duration] are not continuously pushed into this widget.
  final Duration Function()? readPosition;
  final Duration Function()? readDuration;

  const PlayerControlsOverlay({
    super.key,
    required this.isPlaying,
    required this.isBuffering,
    this.hasError = false,
    this.errorMessage,
    this.onRetry,
    required this.position,
    required this.duration,
    required this.bufferPosition,
    required this.isFullscreen,
    required this.onPlayPause,
    required this.onSeek,
    required this.onToggleFullscreen,
    this.onNext,
    this.onPrevious,
    this.onOptionsTap,
    this.onPip,
    this.onCaptions,
    this.captionsEnabled = false,
    this.autoNextAvailable = false,
    this.captionsBuilder,
    this.onCollapse,
    this.seekBar,
    this.doubleTapSeekSeconds = 10,
    this.readPosition,
    this.readDuration,
  });

  @override
  State<PlayerControlsOverlay> createState() => _PlayerControlsOverlayState();
}

class _PlayerControlsOverlayState extends State<PlayerControlsOverlay> {
  static const _fade = Duration(milliseconds: 180);
  static const _burst = Duration(milliseconds: 650);
  bool _isVisible = true;
  Timer? _hideTimer;
  bool _focused = false;
  final _pointers = <int>{};
  Timer? _feedbackTimer;
  bool? _pendingLeft;
  Duration? _burstTarget;
  int _feedback = 0;

  @override
  void initState() {
    super.initState();
    _armTimer();
  }

  @override
  void didUpdateWidget(covariant PlayerControlsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasError != widget.hasError ||
        oldWidget.isBuffering != widget.isBuffering ||
        oldWidget.isPlaying != widget.isPlaying) {
      if (widget.hasError || widget.isBuffering || !widget.isPlaying) {
        _isVisible = true;
      }
      if (widget.hasError) {
        _pointers.clear();
        _pendingLeft = null;
        _clearFeedback();
      }
      _armTimer();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _feedbackTimer?.cancel();
    super.dispose();
  }

  void _armTimer() {
    _hideTimer?.cancel();
    if (_isVisible &&
        (!_focused ||
            FocusManager.instance.highlightMode == FocusHighlightMode.touch) &&
        _pointers.isEmpty &&
        widget.isPlaying &&
        !widget.hasError &&
        !widget.isBuffering) {
      _hideTimer = Timer(const Duration(milliseconds: 3500), () {
        setState(() => _isVisible = false);
      });
    }
  }

  void _release(PointerEvent event) {
    // A pointer can outlive the overlay when entering PiP or collapsing.
    if (!mounted) return;
    _pointers.remove(event.pointer);
    _armTimer();
  }

  void _clearFeedback() {
    _feedbackTimer?.cancel();
    _feedback = 0;
    _burstTarget = null;
  }

  void _seekStep(bool left) {
    final step = left
        ? -widget.doubleTapSeekSeconds
        : widget.doubleTapSeekSeconds;
    // Native seek acknowledgements may arrive after the next tap. Chain off
    // the last requested target only within this burst, not stale progress.
    final current =
        _burstTarget ?? widget.readPosition?.call() ?? widget.position;
    final duration = widget.readDuration?.call() ?? widget.duration;
    var target = current + Duration(seconds: step);
    if (target.isNegative) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    // Match the seek bar's displayed seconds, not the nominal step when
    // clamped. Repeated taps at an edge must not inflate the burst label.
    final delta = target.inSeconds - current.inSeconds;
    setState(() {
      _feedback = _feedback.sign == step.sign ? _feedback + delta : delta;
      _burstTarget = _feedback == 0 ? null : target;
    });
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(_burst, () => setState(_clearFeedback));
    _armTimer();
    widget.onSeek(target);
  }

  void _toggleControls() {
    setState(() => _isVisible = !_isVisible);
    _armTimer();
  }

  Widget _background(double width) {
    final inBurst = _feedback != 0;
    return Positioned.fill(
      child: Semantics(
        label: _isVisible ? 'Ẩn điều khiển' : 'Hiện điều khiển',
        button: true,
        onTap: _toggleControls,
        child: GestureDetector(
          // Accessibility taps have no meaningful left/right seek coordinate.
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          // Commit only on recognised up, never on a cancelled second down.
          onDoubleTapDown: inBurst
              ? null
              : (d) => _pendingLeft = d.localPosition.dx < width / 2,
          onDoubleTapCancel: inBurst ? null : () => _pendingLeft = null,
          onDoubleTap: inBurst
              ? null
              : () {
                  final left = _pendingLeft;
                  _pendingLeft = null;
                  if (left != null) _seekStep(left);
                },
          onTapUp: (details) {
            if (_feedback != 0) {
              _seekStep(details.localPosition.dx < width / 2);
            } else {
              _toggleControls();
            }
          },
          child: AnimatedOpacity(
            key: const ValueKey('player_scrim'),
            opacity: _isVisible ? 1 : 0,
            duration: _fade,
            child: const ColoredBox(color: Color(0x85000000)),
          ),
        ),
      ),
    );
  }

  Widget _top({required bool inline, required bool showAutoNext}) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Thu nhỏ',
          onPressed: widget.onCollapse,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
        ),
        const Spacer(),
        if (inline) ...[_transport(compact: true), const Spacer()],
        if (widget.autoNextAvailable && showAutoNext)
          Tooltip(
            message: 'Tự phát video tiếp theo',
            child: Semantics(
              label: 'Sẽ tự phát video tiếp theo',
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.all(Radius.circular(16)),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  child: Icon(
                    Icons.playlist_play_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        IconButton(
          tooltip: widget.captionsEnabled
              ? 'Tắt phụ đề'
              : widget.onCaptions == null
              ? 'Không có phụ đề'
              : 'Bật phụ đề',
          onPressed: widget.onCaptions,
          icon: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              const Icon(Icons.closed_caption_outlined, size: 23),
              if (widget.captionsEnabled)
                const Positioned(
                  bottom: -1,
                  left: 2,
                  right: 2,
                  child: SizedBox(
                    key: ValueKey('cc_enabled'),
                    height: 2,
                    child: ColoredBox(color: Color(0xFFFF0033)),
                  ),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Cửa sổ nổi',
          onPressed: widget.onPip,
          icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 21),
        ),
        IconButton(
          tooltip: 'Cài đặt',
          onPressed: widget.onOptionsTap,
          icon: const Icon(Icons.settings_outlined, size: 23),
        ),
      ],
    );
  }

  Widget _transport({required bool compact}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Phát lại từ đầu',
          onPressed: widget.onPrevious,
          icon: const Icon(Icons.skip_previous_rounded, size: 28),
        ),
        if (!compact) const SizedBox(width: 22),
        SizedBox.square(
          dimension: compact ? 44 : 60,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 120),
            child: widget.isBuffering
                ? const Center(
                    child: SizedBox.square(
                      dimension: 36,
                      child: CircularProgressIndicator(
                        semanticsLabel: 'Đang tải',
                        color: Colors.white,
                        strokeWidth: 2.5,
                      ),
                    ),
                  )
                : IconButton(
                    tooltip: widget.isPlaying ? 'Tạm dừng' : 'Phát',
                    onPressed: widget.onPlayPause,
                    style: IconButton.styleFrom(
                      minimumSize: Size.square(compact ? 44 : 60),
                      backgroundColor: const Color(0x73000000),
                    ),
                    icon: Icon(
                      widget.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: compact ? 36 : 48,
                    ),
                  ),
          ),
        ),
        if (!compact) const SizedBox(width: 22),
        IconButton(
          tooltip: 'Video tiếp theo',
          onPressed: widget.onNext,
          icon: const Icon(Icons.skip_next_rounded, size: 28),
        ),
      ],
    );
  }

  Widget _chrome({
    required bool compact,
    required bool inline,
    required bool showAutoNext,
    required double transportTop,
  }) {
    return Positioned.fill(
      child: AnimatedOpacity(
        duration: _fade,
        opacity: _isVisible ? 1 : 0,
        child: IgnorePointer(
          ignoring: !_isVisible,
          child: Listener(
            onPointerDown: (_) {
              if (_feedback != 0) setState(_clearFeedback);
            },
            child: SafeArea(
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white38,
                    minimumSize: const Size.square(44),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: _top(inline: inline, showAutoNext: showAutoNext),
                      ),
                    ),
                    if (!inline)
                      Positioned(
                        top: transportTop,
                        left: 0,
                        right: 0,
                        child: Center(child: _transport(compact: compact)),
                      ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Row(
                        children: [
                          Expanded(
                            child:
                                widget.seekBar ??
                                PlayerSeekBar(
                                  position: widget.position,
                                  duration: widget.duration,
                                  bufferPosition: widget.bufferPosition,
                                  onSeek: widget.onSeek,
                                ),
                          ),
                          IconButton(
                            tooltip: widget.isFullscreen
                                ? 'Thoát toàn màn hình'
                                : 'Toàn màn hình',
                            onPressed: widget.onToggleFullscreen,
                            icon: Icon(
                              widget.isFullscreen
                                  ? Icons.fullscreen_exit_rounded
                                  : Icons.fullscreen_rounded,
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 4),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hasError) {
      final detail = widget.errorMessage?.trim();
      return Container(
        key: const ValueKey('player_error_overlay'),
        color: Colors.black.withValues(alpha: 0.78),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 40, 24, 12),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: Color(0xFFFF0033),
                        size: 36,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Không thể phát video',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (detail != null && detail.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (widget.onRetry != null) ...[
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          onPressed: widget.onRetry,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Thử lại'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFFF0033),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            minimumSize: const Size(112, 44),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.0,
                    vertical: 4.0,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                        onPressed: widget.onCollapse,
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(
                          Icons.settings_outlined,
                          color: Colors.white,
                          size: 24,
                        ),
                        onPressed: widget.onOptionsTap,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Observe every pointer over the viewport, including a live injected
    // seek bar. A long drag cannot lose its controls half way through.
    return Listener(
      onPointerDown: (event) {
        _pointers.add(event.pointer);
        _hideTimer?.cancel();
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: LayoutBuilder(
        builder: (context, bounds) {
          // Budget for the two toolbar rows and a two-line caption. In a
          // short landscape IME viewport merge transport into the top row.
          final safe = MediaQuery.paddingOf(context);
          final h = bounds.maxHeight - safe.vertical;
          final w = bounds.maxWidth - safe.horizontal;
          final compact = h < 156 || (widget.captionsEnabled && h < 280);
          final inline =
              compact &&
              (h < 156 || (widget.captionsEnabled && h < 176)) &&
              w >= 320;
          final transportSize = compact ? 44.0 : 60.0;
          final centerTop = (h - transportSize) / 2;
          final transportTop = inline
              ? 0.0
              : compact && centerTop > 44
              ? (h - 144).clamp(44.0, centerTop)
              : centerTop;
          return Stack(
            fit: StackFit.expand,
            children: [
              _background(bounds.maxWidth),
              if (widget.captionsBuilder != null)
                Padding(
                  padding: EdgeInsets.only(
                    top: _isVisible
                        ? safe.top + transportTop + transportSize + 1
                        : 0,
                  ),
                  child: widget.captionsBuilder!(_isVisible),
                ),
              ExcludeFocus(
                excluding: !_isVisible,
                child: Focus(
                  canRequestFocus: false,
                  includeSemantics: false,
                  onFocusChange: (focused) {
                    if (!mounted) return;
                    _focused = focused;
                    _armTimer();
                  },
                  child: _chrome(
                    compact: compact,
                    inline: inline,
                    showAutoNext: !inline || w >= 356,
                    transportTop: transportTop,
                  ),
                ),
              ),
              if (_feedback != 0)
                _SeekBurst(key: ValueKey(_feedback), seconds: _feedback),
            ],
          );
        },
      ),
    );
  }
}

class _SeekBurst extends StatelessWidget {
  final int seconds;
  const _SeekBurst({super.key, required this.seconds});

  @override
  Widget build(BuildContext context) {
    final left = seconds < 0;
    const edge = Radius.circular(999);
    return IgnorePointer(
      child: Align(
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: .5,
          heightFactor: 1,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 650),
            builder: (context, t, child) => Opacity(
              opacity: ((1 - t) * 5).clamp(0.0, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .18 - .10 * t),
                  borderRadius: left
                      ? const BorderRadius.horizontal(right: edge)
                      : const BorderRadius.horizontal(left: edge),
                ),
                child: Align(
                  alignment: Alignment(left ? -.53 : .53, 0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < 3; i++)
                            SizedBox(
                              width: 12,
                              height: 22,
                              child: OverflowBox(
                                minWidth: 22,
                                maxWidth: 22,
                                maxHeight: 22,
                                child: Icon(
                                  left
                                      ? Icons.chevron_left
                                      : Icons.chevron_right,
                                  size: 22,
                                  color: Colors.white.withValues(
                                    alpha:
                                        .36 +
                                        .64 *
                                            (1 -
                                                    (4 * t - (left ? 2 - i : i))
                                                        .abs())
                                                .clamp(0.0, 1.0),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      child!,
                    ],
                  ),
                ),
              ),
            ),
            child: Text(
              '${left ? '' : '+'}${seconds}s',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
