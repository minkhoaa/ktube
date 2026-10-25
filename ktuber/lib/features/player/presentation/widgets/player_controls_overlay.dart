import 'dart:async';
import 'package:flutter/material.dart';
import 'player_seek_bar.dart';

class PlayerControlsOverlay extends StatefulWidget {
  final bool isPlaying;
  final bool isBuffering;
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
  final VoidCallback? onCollapse;

  const PlayerControlsOverlay({
    super.key,
    required this.isPlaying,
    required this.isBuffering,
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
    this.onCollapse,
  });

  @override
  State<PlayerControlsOverlay> createState() => _PlayerControlsOverlayState();
}

class _PlayerControlsOverlayState extends State<PlayerControlsOverlay> {
  bool _isVisible = true;
  Timer? _hideTimer;
  int _seekFeedbackSeconds = 0;
  Timer? _feedbackTimer;

  @override
  void initState() {
    super.initState();
    _startHideTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _feedbackTimer?.cancel();
    super.dispose();
  }

  void _startHideTimer() {
    _hideTimer?.cancel();
    if (widget.isPlaying) {
      _hideTimer = Timer(const Duration(milliseconds: 3500), () {
        if (mounted) {
          setState(() {
            _isVisible = false;
          });
        }
      });
    }
  }

  void _toggleVisibility() {
    setState(() {
      _isVisible = !_isVisible;
      if (_isVisible) {
        _startHideTimer();
      } else {
        _hideTimer?.cancel();
      }
    });
  }

  void _onDoubleTap(TapDownDetails details, BoxConstraints constraints) {
    final x = details.localPosition.dx;
    final width = constraints.maxWidth;
    final isLeft = x < width / 2;
    final delta = isLeft ? -10 : 10;

    final newPos = widget.position + Duration(seconds: delta);
    final clamped = Duration(
      milliseconds: newPos.inMilliseconds.clamp(
        0,
        widget.duration.inMilliseconds > 0 ? widget.duration.inMilliseconds : 1,
      ),
    );
    widget.onSeek(clamped);

    setState(() {
      _seekFeedbackSeconds = delta;
    });

    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        setState(() {
          _seekFeedbackSeconds = 0;
        });
      }
    });

    _startHideTimer();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          children: [
            // Layer 1: Background touch gesture detector (tap to toggle, double-tap to seek)
            Positioned.fill(
              child: GestureDetector(
                onTap: _toggleVisibility,
                onDoubleTapDown: (details) => _onDoubleTap(details, constraints),
                behavior: HitTestBehavior.opaque,
                child: AnimatedOpacity(
                  opacity: _isVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 250),
                  child: Container(
                    color: Colors.black.withOpacity(0.45),
                  ),
                ),
              ),
            ),

            // Layer 2: Double tap seek feedback ripples
            if (_seekFeedbackSeconds != 0)
              Align(
                alignment: _seekFeedbackSeconds < 0 ? Alignment.centerLeft : Alignment.centerRight,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 40),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _seekFeedbackSeconds < 0 ? Icons.replay_10_rounded : Icons.forward_10_rounded,
                        color: Colors.white,
                        size: 32,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${_seekFeedbackSeconds > 0 ? '+' : ''}$_seekFeedbackSeconds s',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Layer 3: Controls overlay
            AnimatedOpacity(
              opacity: _isVisible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 250),
              child: IgnorePointer(
                ignoring: !_isVisible,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Top bar: Collapse, title, gear options
                    SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
                        child: Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 28),
                              onPressed: widget.onCollapse,
                            ),
                            const Spacer(),
                            IconButton(
                              icon: const Icon(Icons.settings_outlined, color: Colors.white, size: 24),
                              onPressed: widget.onOptionsTap,
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Center: Previous, Play/Pause/Loading, Next
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          iconSize: 36,
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                          onPressed: widget.onPrevious,
                        ),
                        const SizedBox(width: 24),
                        if (widget.isBuffering)
                          const SizedBox(
                            width: 56,
                            height: 56,
                            child: CircularProgressIndicator(
                              color: Colors.redAccent,
                              strokeWidth: 3.5,
                            ),
                          )
                        else
                          Container(
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.black45,
                            ),
                            child: IconButton(
                              iconSize: 52,
                              icon: Icon(
                                widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                color: Colors.white,
                              ),
                              onPressed: () {
                                widget.onPlayPause();
                                _startHideTimer();
                              },
                            ),
                          ),
                        const SizedBox(width: 24),
                        IconButton(
                          iconSize: 36,
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                          onPressed: widget.onNext,
                        ),
                      ],
                    ),

                    // Bottom: Seekbar and Fullscreen button
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6.0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: PlayerSeekBar(
                                position: widget.position,
                                duration: widget.duration,
                                bufferPosition: widget.bufferPosition,
                                onSeek: (pos) {
                                  widget.onSeek(pos);
                                  _startHideTimer();
                                },
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                widget.isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                                color: Colors.white,
                                size: 26,
                              ),
                              onPressed: widget.onToggleFullscreen,
                            ),
                            const SizedBox(width: 6),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
