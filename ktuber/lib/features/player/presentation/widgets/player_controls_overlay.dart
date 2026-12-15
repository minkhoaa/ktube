import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../core/player/system_player.dart';
import 'player_seek_bar.dart';

class PlayerControlsOverlay extends StatefulWidget {
  final bool isPlaying;
  final double playbackRate;
  final ValueChanged<double>? onSpeed;
  final bool zoomed;
  final Widget? autoplayOverlay;
  final VoidCallback? onToggleZoom;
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
  final bool autoplayEnabled;
  final VoidCallback? onToggleAutoplay;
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
    this.playbackRate = 1,
    this.onSpeed,
    this.zoomed = false,
    this.autoplayOverlay,
    this.onToggleZoom,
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
    this.autoplayEnabled = true,
    this.onToggleAutoplay,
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
  bool _controlsVisible = true;
  bool _chromeFadedOut = false;

  bool get _isVisible => _controlsVisible;
  set _isVisible(bool visible) {
    _controlsVisible = visible;
    if (visible) _chromeFadedOut = false;
  }

  bool _locked = false;
  double? _previousSpeed;
  Timer? _hudTimer;
  String? _toast;
  String? _adjusting;
  bool _brightnessChanged = false;
  double? _initialLevel;
  double _delta = 0;
  int _dragId = 0;

  void _restoreSpeed() {
    final speed = _previousSpeed;
    if (speed == null) return;
    _previousSpeed = null;
    widget.onSpeed?.call(speed);
    if (mounted) setState(() {});
  }

  void _dismissLater() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 1400), () {
      setState(() {
        _toast = null;
        _adjusting = null;
      });
    });
  }

  Future<void> _startDrag(bool left) async {
    final id = ++_dragId;
    _hudTimer?.cancel();
    final target = left ? 'ScreenBrightness' : 'SystemVolume';
    _toast = null;
    _adjusting = target;
    _initialLevel = null;
    _delta = 0;
    final level = await systemPlayer<num>('get$target');
    if (!mounted || id != _dragId || level == null || _adjusting == null) {
      return;
    }
    _initialLevel = level.toDouble();
    _updateLevel();
  }

  double get _level => ((_initialLevel ?? 0) + _delta).clamp(0.0, 1.0);

  void _updateLevel() {
    if (_initialLevel == null || _adjusting == null || _locked) return;
    if (_adjusting == 'ScreenBrightness') _brightnessChanged = true;
    systemPlayer<bool>('set$_adjusting', _level);
    setState(() {});
  }

  void _resetFullscreen() {
    _dragId++;
    _hudTimer?.cancel();
    _locked = false;
    _toast = null;
    _adjusting = null;
    if (_brightnessChanged) {
      systemPlayer<bool>('resetScreenBrightness');
      _brightnessChanged = false;
    }
  }

  Widget _pill(Widget content) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
        decoration: const ShapeDecoration(
          color: Colors.black87,
          shape: StadiumBorder(),
        ),
        child: DefaultTextStyle(
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
          child: content,
        ),
      ),
    ),
  );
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
    if (oldWidget.isFullscreen && !widget.isFullscreen) {
      _resetFullscreen();
      _isVisible = true;
    }
    if (widget.hasError || !widget.isPlaying) _restoreSpeed();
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
    _resetFullscreen();
    if (_previousSpeed != null) widget.onSpeed?.call(_previousSpeed!);
    super.dispose();
  }

  void _armTimer() {
    _hideTimer?.cancel();
    if (!_locked &&
        _isVisible &&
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
    if (event is PointerCancelEvent) _restoreSpeed();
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

  Widget _background(double width, double height) {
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
          onLongPressStart: widget.onSpeed == null
              ? null
              : (_) {
                  if (!widget.isPlaying ||
                      widget.isBuffering ||
                      _previousSpeed != null) {
                    return;
                  }
                  setState(() => _previousSpeed = widget.playbackRate);
                  widget.onSpeed!(2);
                },
          onLongPressEnd: (_) => _restoreSpeed(),
          onLongPressCancel: _restoreSpeed,
          onVerticalDragStart: widget.isFullscreen
              ? (d) => _startDrag(d.localPosition.dx < width / 2)
              : null,
          onVerticalDragUpdate: widget.isFullscreen
              ? (d) {
                  _delta -= d.delta.dy / (height * .75);
                  _updateLevel();
                }
              : null,
          onVerticalDragEnd: widget.isFullscreen
              ? (_) => _dismissLater()
              : null,
          onVerticalDragCancel: widget.isFullscreen ? _dismissLater : null,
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
        if (widget.onToggleAutoplay != null && showAutoNext)
          IconButton(
            tooltip: widget.autoplayEnabled
                ? 'Tắt tự động phát'
                : 'Bật tự động phát',
            onPressed: widget.onToggleAutoplay,
            isSelected: widget.autoplayEnabled,
            icon: Icon(
              widget.autoplayEnabled
                  ? Icons.toggle_on
                  : Icons.toggle_off_outlined,
              color: widget.autoplayEnabled ? Colors.white : Colors.white60,
              size: 30,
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
          tooltip: 'Video trước hoặc phát lại từ đầu',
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
        onEnd: () {
          if (!_isVisible) setState(() => _chromeFadedOut = true);
        },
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
                            child: _chromeFadedOut
                                ? const SizedBox.shrink()
                                : widget.seekBar ??
                                    PlayerSeekBar(
                                      position: widget.position,
                                      duration: widget.duration,
                                      bufferPosition: widget.bufferPosition,
                                      onSeek: widget.onSeek,
                                    ),
                          ),
                          if (widget.isFullscreen) ...[
                            IconButton(
                              tooltip: 'Khóa màn hình',
                              icon: const Icon(Icons.lock_outline),
                              onPressed: () {
                                _restoreSpeed();
                                _dragId++;
                                _hudTimer?.cancel();
                                setState(() {
                                  _adjusting = null;
                                  _toast = null;
                                  _locked = true;
                                  _isVisible = false;
                                  _clearFeedback();
                                });
                              },
                            ),
                            if (widget.onToggleZoom != null)
                              IconButton(
                                tooltip: widget.zoomed
                                    ? 'Khung hình gốc'
                                    : 'Thu phóng lấp đầy',
                                icon: Icon(
                                  widget.zoomed
                                      ? Icons.zoom_in_map
                                      : Icons.zoom_out_map,
                                ),
                                onPressed: () {
                                  setState(
                                    () => _toast = widget.zoomed
                                        ? 'Khung hình gốc'
                                        : 'Thu phóng lấp đầy',
                                  );
                                  _dismissLater();
                                  widget.onToggleZoom!();
                                },
                              ),
                          ],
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
    if (_locked) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _toast = 'Đã khóa — Chạm để mở khóa');
          _dismissLater();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.captionsBuilder != null)
              IgnorePointer(child: widget.captionsBuilder!(false)),
            if (_toast != null)
              _pill(
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _locked = false;
                      _isVisible = true;
                      _toast = null;
                    });
                    _armTimer();
                  },
                  child: Text(_toast!),
                ),
              ),
          ],
        ),
      );
    }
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
              _background(bounds.maxWidth, bounds.maxHeight),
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
              if (widget.autoplayOverlay != null) widget.autoplayOverlay!,
              if (_previousSpeed != null)
                IgnorePointer(
                  child: _pill(
                    const Text('2x >>', semanticsLabel: 'Tốc độ 2x'),
                  ),
                )
              else if (_toast != null)
                IgnorePointer(child: _pill(Text(_toast!)))
              else if (_adjusting != null && _initialLevel != null)
                IgnorePointer(
                  child: _pill(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Icon(
                          _adjusting == 'ScreenBrightness'
                              ? Icons.brightness_6
                              : Icons.volume_up,
                          color: Colors.white,
                        ),
                        SizedBox(
                          width: 90,
                          child: LinearProgressIndicator(
                            value: _level,
                            color: Colors.white,
                          ),
                        ),
                        Text('${(_level * 100).round()}%'),
                      ],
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
