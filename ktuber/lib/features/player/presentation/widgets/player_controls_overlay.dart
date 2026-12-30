import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/innertube/models/watch_next_response.dart';
import '../../../../core/player/playback_diagnostics.dart';
import '../../../../core/player/player_state.dart';
import '../../../../core/player/system_player.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
import 'player_seek_bar.dart';

class PlayerControlsOverlay extends StatefulWidget {
  final bool isPlaying;
  final bool? playWhenReady;
  final bool isCompleted;
  final bool isLive;
  final double playbackRate;
  final ValueChanged<double>? onSpeed;
  final bool zoomed;
  final Widget? autoplayOverlay;
  final VoidCallback? onToggleZoom;
  final bool isBuffering;
  final bool hasError;
  final String? errorMessage;
  final PlaybackDiagnostic? errorDiagnostic;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenYouTube;
  final Duration position;
  final Duration duration;
  final Duration bufferPosition;
  final bool isFullscreen;
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration?>? onSeekPreview;
  final VoidCallback? onSeekToLiveEdge;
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

  final Widget? seekBar;

  final Widget Function(Widget trailing)? seekBarBuilder;

  final int doubleTapSeekSeconds;
  final bool gesturesEnabled;

  final Duration Function()? readPosition;
  final Duration Function()? readDuration;
  final bool Function()? readIsSeekable;
  final LiveTimelineMetrics Function()? readLiveTimeline;
  final bool isSeekable;
  final bool durationKnown;

  final String? title;
  final String? channelTitle;
  final String? selectedQuality;
  final VoidCallback? onSelectQuality;
  final VoidCallback? onSelectSpeed;
  final bool isLooping;
  final VoidCallback? onToggleLoop;
  final List<VideoChapter> chapters;
  final VoidCallback? onOpenChapters;
  final Widget? ambientProgress;
  final bool liveChatOpen;
  final VoidCallback? onToggleLiveChat;
  final bool isLiked;
  final bool isDisliked;
  final String? likeCountLabel;
  final VoidCallback? onLike;
  final VoidCallback? onDislike;
  final VoidCallback? onComments;
  final String? commentCountLabel;
  final VoidCallback? onSavePlaylist;
  final VoidCallback? onShare;
  final VoidCallback? onControlsShown;

  const PlayerControlsOverlay({
    super.key,
    required this.isPlaying,
    this.playWhenReady,
    this.isCompleted = false,
    this.isLive = false,
    this.playbackRate = 1,
    this.onSpeed,
    this.zoomed = false,
    this.autoplayOverlay,
    this.onToggleZoom,
    required this.isBuffering,
    this.hasError = false,
    this.errorMessage,
    this.errorDiagnostic,
    this.onRetry,
    this.onOpenYouTube,
    required this.position,
    required this.duration,
    required this.bufferPosition,
    required this.isFullscreen,
    required this.onPlayPause,
    required this.onSeek,
    this.onSeekPreview,
    this.onSeekToLiveEdge,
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
    this.seekBarBuilder,
    this.doubleTapSeekSeconds = 10,
    this.gesturesEnabled = true,
    this.readPosition,
    this.readDuration,
    this.readIsSeekable,
    this.readLiveTimeline,
    this.isSeekable = true,
    this.durationKnown = true,
    this.title,
    this.channelTitle,
    this.selectedQuality,
    this.onSelectQuality,
    this.onSelectSpeed,
    this.isLooping = false,
    this.onToggleLoop,
    this.chapters = const [],
    this.onOpenChapters,
    this.ambientProgress,
    this.liveChatOpen = false,
    this.onToggleLiveChat,
    this.isLiked = false,
    this.isDisliked = false,
    this.likeCountLabel,
    this.onLike,
    this.onDislike,
    this.onComments,
    this.commentCountLabel,
    this.onSavePlaylist,
    this.onShare,
    this.onControlsShown,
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
  bool _showTechnicalDetails = false;
  Timer? _retryTimer;
  int _retrySeconds = 0;
  double? _previousSpeed;
  Timer? _hudTimer;
  String? _toast;
  String? _adjusting;
  bool _brightnessChanged = false;
  double? _initialLevel;
  double _delta = 0;
  int _dragId = 0;
  bool _pinchHandled = false;
  bool _scaleStartedOnLeft = false;
  bool _verticalDragLocked = false;
  bool _verticalDragAllowed = false;
  bool _horizontalScrubLocked = false;
  double _dragAccumX = 0;
  double _dragAccumY = 0;
  Duration? _scrubStartPos;
  Duration? _scrubTargetPos;
  Duration _scrubDuration = Duration.zero;
  double _scrubDx = 0;
  VideoChapter? _lastGestureChapter;

  void _restoreSpeed() {
    final speed = _previousSpeed;
    if (speed == null) return;
    _previousSpeed = null;
    widget.onSpeed?.call(speed);
    if (mounted) setState(() {});
  }

  void _scheduleHudDismissal() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      setState(() {
        _toast = null;
        _adjusting = null;
      });
    });
  }

  Future<void> _beginVerticalAdjustmentDrag(bool left) async {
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
    _applyAdjustmentLevel();
  }

  double get _level => ((_initialLevel ?? 0) + _delta).clamp(0.0, 1.0);

  void _applyAdjustmentLevel() {
    if (_initialLevel == null || _adjusting == null || _locked) return;
    if (_adjusting == 'ScreenBrightness') _brightnessChanged = true;
    systemPlayer<bool>('set$_adjusting', _level);
    setState(() {});
  }

  void _resetFullscreenGestures() {
    _dragId++;
    _hudTimer?.cancel();
    _locked = false;
    _toast = null;
    _adjusting = null;
    _pinchHandled = false;
    _verticalDragLocked = false;
    _cancelHorizontalScrub();
    if (_brightnessChanged) {
      systemPlayer<bool>('resetScreenBrightness');
      _brightnessChanged = false;
    }
  }

  Widget _buildStatusPill(Widget content) => SafeArea(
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
  Offset? _pointerDownPosition;
  Timer? _feedbackTimer;
  bool? _pendingLeft;
  Duration? _burstTarget;
  int _feedback = 0;

  @override
  void initState() {
    super.initState();
    _scheduleControlsAutoHide();
    _syncRetryTimer();
  }

  void _syncRetryTimer() {
    _retryTimer?.cancel();
    final until = widget.errorDiagnostic?.retryAtMs ?? 0;
    int remaining() =>
        ((until - DateTime.now().millisecondsSinceEpoch) / 1000).ceil();
    _retrySeconds = widget.hasError ? remaining() : 0;
    if (_retrySeconds <= 0) return;
    _retryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() {
        _retrySeconds = math.min(_retrySeconds - 1, remaining());
      });
      if (_retrySeconds <= 0) timer.cancel();
    });
  }

  @override
  void didUpdateWidget(covariant PlayerControlsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_horizontalScrubLocked &&
        (widget.onSeekPreview == null || widget.isLive)) {
      oldWidget.onSeekPreview?.call(null);
    }
    if (oldWidget.isFullscreen && !widget.isFullscreen) {
      _resetFullscreenGestures();
      _isVisible = true;
    }
    if (widget.hasError || !widget.isPlaying) _restoreSpeed();
    if (widget.hasError ||
        (oldWidget.gesturesEnabled && !widget.gesturesEnabled)) {
      _cancelHorizontalScrub();
      _dragId++;
      _verticalDragLocked = false;
      _pinchHandled = false;
      _adjusting = null;
      _initialLevel = null;
      _delta = 0;
      _toast = null;
      _hudTimer?.cancel();
    }
    if (oldWidget.hasError != widget.hasError ||
        oldWidget.isBuffering != widget.isBuffering ||
        oldWidget.isPlaying != widget.isPlaying) {
      if (widget.hasError || widget.isBuffering || !widget.isPlaying) {
        _isVisible = true;
      }
      if (widget.hasError) {
        _locked = false;
        _pointers.clear();
        _pendingLeft = null;
        _clearSeekFeedback();
      } else {
        _showTechnicalDetails = false;
      }
      _scheduleControlsAutoHide();
    }
    if (oldWidget.errorDiagnostic != widget.errorDiagnostic ||
        oldWidget.hasError != widget.hasError) {
      _showTechnicalDetails = false;
      _syncRetryTimer();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _feedbackTimer?.cancel();
    _resetFullscreenGestures();
    if (_previousSpeed != null) widget.onSpeed?.call(_previousSpeed!);
    _retryTimer?.cancel();
    super.dispose();
  }

  void _scheduleControlsAutoHide() {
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
        if (!mounted) return;
        setState(() => _isVisible = false);
      });
    }
  }

  void _handlePointerRelease(PointerEvent event) {
    if (!mounted) return;
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) _pointerDownPosition = null;
    if (event is PointerCancelEvent) _restoreSpeed();
    _scheduleControlsAutoHide();
  }

  void _clearSeekFeedback() {
    _feedbackTimer?.cancel();
    _feedback = 0;
    _burstTarget = null;
  }

  bool _canFastForward2x() {
    if (!widget.isLive) return true;
    final live = widget.readLiveTimeline?.call();
    if (live == null) return false;
    return live.hasDvr && !live.isAtLiveEdge;
  }

  bool _canHorizontalScrub() {
    if (widget.isLive) {
      final live = widget.readLiveTimeline?.call();
      return live != null && live.hasDvr && live.liveEdge > Duration.zero;
    }
    final seekable =
        widget.readIsSeekable?.call() ??
        (widget.isSeekable && widget.durationKnown);
    final duration = widget.readDuration?.call() ?? widget.duration;
    return seekable && duration > Duration.zero;
  }

  void _beginHorizontalScrub() {
    if (!_canHorizontalScrub()) return;
    final live = widget.isLive ? widget.readLiveTimeline?.call() : null;
    final maxDur = live != null
        ? live.liveEdge
        : (widget.readDuration?.call() ?? widget.duration);
    if (maxDur <= Duration.zero) return;
    final start = live != null && live.isAtLiveEdge
        ? live.liveEdge
        : (widget.readPosition?.call() ?? widget.position);
    final clampedStart = start < Duration.zero
        ? Duration.zero
        : (start > maxDur ? maxDur : start);
    _horizontalScrubLocked = true;
    _scrubStartPos = clampedStart;
    _scrubTargetPos = clampedStart;
    _scrubDuration = maxDur;
    _scrubDx = 0;
    _lastGestureChapter = !widget.isLive
        ? widget.chapters.reversed
              .where((c) => c.start <= clampedStart)
              .firstOrNull
        : null;
    _hideTimer?.cancel();
    HapticFeedback.lightImpact();
    setState(() {});
  }

  void _updateHorizontalScrub(double deltaDx, double width) {
    if (!_horizontalScrubLocked ||
        _scrubStartPos == null ||
        _scrubDuration <= Duration.zero ||
        width <= 0) {
      return;
    }
    _scrubDx += deltaDx;
    final durSec = _scrubDuration.inMilliseconds / 1000.0;
    final spanSec = durSec <= 60.0
        ? durSec
        : (durSec * 0.35).clamp(60.0, 240.0);
    final deltaMs = ((_scrubDx / width) * spanSec * 1000.0).round();
    final rawTargetMs = (_scrubStartPos!.inMilliseconds + deltaMs).clamp(
      0,
      _scrubDuration.inMilliseconds,
    );
    final target = Duration(milliseconds: rawTargetMs);
    if (!widget.isLive && widget.chapters.isNotEmpty) {
      final crossed = widget.chapters.reversed
          .where((c) => c.start <= target)
          .firstOrNull;
      if (crossed != _lastGestureChapter) {
        _lastGestureChapter = crossed;
        HapticFeedback.selectionClick();
      }
    }
    if (!widget.isLive) widget.onSeekPreview?.call(target);
    setState(() => _scrubTargetPos = target);
  }

  void _commitHorizontalScrub() {
    if (!_horizontalScrubLocked) return;
    final start = _scrubStartPos;
    final target = _scrubTargetPos;
    final maxDur = _scrubDuration;
    _cancelHorizontalScrub();
    if (start == null || target == null) return;
    if ((target - start).abs() < const Duration(milliseconds: 500)) return;
    HapticFeedback.selectionClick();
    if (widget.isLive &&
        LiveTimelineMetrics.isWithinLiveEdge(target, maxDur) &&
        widget.onSeekToLiveEdge != null) {
      widget.onSeekToLiveEdge!();
    } else {
      widget.onSeek(target);
    }
    _scheduleControlsAutoHide();
  }

  void _cancelHorizontalScrub() {
    if (!_horizontalScrubLocked && _scrubTargetPos == null) return;
    if (!widget.isLive) widget.onSeekPreview?.call(null);
    _horizontalScrubLocked = false;
    _scrubStartPos = null;
    _scrubTargetPos = null;
    _scrubDuration = Duration.zero;
    _scrubDx = 0;
    _lastGestureChapter = null;
    if (mounted) setState(() {});
  }

  static String _formatClock(Duration d) {
    final abs = d.isNegative ? -d : d;
    final hours = abs.inHours;
    final minutes = (abs.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (abs.inSeconds % 60).toString().padLeft(2, '0');
    return hours == 0 ? '$minutes:$seconds' : '$hours:$minutes:$seconds';
  }

  static String _formatPlaybackRateLabel(double rate) =>
      '${rate.toStringAsFixed(rate % 1 == 0 ? 0 : 2).replaceAll(RegExp(r'0$'), '').replaceAll(RegExp(r'\.$'), '')}x';

  Widget _buildGestureSeekHud() {
    final start = _scrubStartPos;
    final target = _scrubTargetPos;
    if (start == null || target == null || _scrubDuration <= Duration.zero) {
      return const SizedBox.shrink();
    }
    final delta = target - start;
    final sign = delta.isNegative ? '-' : '+';
    final fraction = (target.inMilliseconds / _scrubDuration.inMilliseconds)
        .clamp(0.0, 1.0);
    final chapter = !widget.isLive
        ? widget.chapters.reversed.where((c) => c.start <= target).firstOrNull
        : null;
    final isLiveSnap =
        widget.isLive &&
        LiveTimelineMetrics.isWithinLiveEdge(target, _scrubDuration);
    final primaryText = widget.isLive
        ? (isLiveSnap
              ? 'Trực tiếp'
              : '-${_formatClock(_scrubDuration - target)}')
        : _formatClock(target);

    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: const Alignment(0, -0.58),
          child: KtuberLiquidGlass(
            key: const ValueKey('gesture_seek_hud'),
            borderRadius: BorderRadius.circular(16),
            blurSigma: 20,
            tintColor: KtuberPalette.dark.glassFill,
            specularColor: KtuberPalette.dark.glassSpecular,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 136, maxWidth: 232),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isLiveSnap) ...[
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: KtuberPalette.dark.live,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          primaryText,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (!widget.isLive) ...[
                          Text(
                            ' / ${_formatClock(_scrubDuration)}',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: KtuberPalette.dark.actionBg.withValues(
                              alpha: 0.22,
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '$sign${_formatClock(delta)}',
                            style: TextStyle(
                              color: KtuberPalette.dark.navActiveIcon,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (chapter != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      chapter.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: SizedBox(
                      height: 3,
                      width: 150,
                      child: ColoredBox(
                        color: Colors.white24,
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: fraction,
                          child: ColoredBox(
                            color: isLiveSnap
                                ? KtuberPalette.dark.live
                                : KtuberPalette.dark.actionBg,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _seekStep(bool left) {
    final live = widget.isLive ? widget.readLiveTimeline?.call() : null;
    if (live != null) {
      if (!live.hasDvr || live.liveEdge <= Duration.zero) return;
      final step = left
          ? -widget.doubleTapSeekSeconds
          : widget.doubleTapSeekSeconds;
      final current =
          _burstTarget ??
          (live.isAtLiveEdge
              ? live.liveEdge
              : (widget.readPosition?.call() ?? widget.position));
      var target = current + Duration(seconds: step);
      if (target.isNegative) target = Duration.zero;
      final snapToLive =
          !left && LiveTimelineMetrics.isWithinLiveEdge(target, live.liveEdge);
      if (target > live.liveEdge) target = live.liveEdge;
      final delta = target.inSeconds - current.inSeconds;
      if (delta == 0 && !snapToLive) return;
      HapticFeedback.selectionClick();
      setState(() {
        _feedback = _feedback.sign == step.sign ? _feedback + delta : delta;
        _burstTarget = _feedback == 0 ? null : target;
      });
      _feedbackTimer?.cancel();
      _feedbackTimer = Timer(_burst, () {
        if (mounted) setState(_clearSeekFeedback);
      });
      _scheduleControlsAutoHide();
      if (snapToLive && widget.onSeekToLiveEdge != null) {
        widget.onSeekToLiveEdge!();
      } else {
        widget.onSeek(target);
      }
      return;
    }

    if (!(widget.readIsSeekable?.call() ??
        (widget.isSeekable && widget.durationKnown))) {
      return;
    }
    final step = left
        ? -widget.doubleTapSeekSeconds
        : widget.doubleTapSeekSeconds;
    final current =
        _burstTarget ?? widget.readPosition?.call() ?? widget.position;
    final duration = widget.readDuration?.call() ?? widget.duration;
    var target = current + Duration(seconds: step);
    if (target.isNegative) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    final delta = target.inSeconds - current.inSeconds;
    if (delta != 0) HapticFeedback.selectionClick();
    setState(() {
      _feedback = _feedback.sign == step.sign ? _feedback + delta : delta;
      _burstTarget = _feedback == 0 ? null : target;
    });
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(_burst, () {
      if (mounted) setState(_clearSeekFeedback);
    });
    _scheduleControlsAutoHide();
    widget.onSeek(target);
  }

  void _toggleControls() {
    setState(() => _isVisible = !_isVisible);
    if (_isVisible) widget.onControlsShown?.call();
    _scheduleControlsAutoHide();
  }

  void _triggerZoomToggle() {
    if (widget.onToggleZoom == null) return;
    setState(
      () => _toast = widget.zoomed ? 'Khung hình gốc' : 'Thu phóng lấp đầy',
    );
    _scheduleHudDismissal();
    widget.onToggleZoom!();
  }

  Widget _buildGestureScrim(double width, double height) {
    final inBurst = _feedback != 0;
    final edges = MediaQuery.systemGestureInsetsOf(context);
    return Positioned.fill(
      child: Semantics(
        label: _isVisible ? 'Ẩn điều khiển' : 'Hiện điều khiển',
        button: true,
        onTap: _toggleControls,
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onLongPressStart: widget.onSpeed == null
              ? null
              : (_) {
                  if (!widget.isPlaying ||
                      widget.isBuffering ||
                      _previousSpeed != null ||
                      !_canFastForward2x()) {
                    return;
                  }
                  HapticFeedback.mediumImpact();
                  setState(() => _previousSpeed = widget.playbackRate);
                  widget.onSpeed!(2);
                },
          onLongPressEnd: (_) => _restoreSpeed(),
          onLongPressCancel: _restoreSpeed,
          onHorizontalDragStart: widget.gesturesEnabled && !widget.isFullscreen
              ? (_) => _beginHorizontalScrub()
              : null,
          onHorizontalDragUpdate: widget.gesturesEnabled && !widget.isFullscreen
              ? (d) => _updateHorizontalScrub(d.delta.dx, width)
              : null,
          onHorizontalDragEnd: widget.gesturesEnabled && !widget.isFullscreen
              ? (_) => _commitHorizontalScrub()
              : null,
          onHorizontalDragCancel: widget.gesturesEnabled && !widget.isFullscreen
              ? _cancelHorizontalScrub
              : null,
          onScaleStart: widget.isFullscreen
              ? (d) {
                  _pinchHandled = false;
                  _verticalDragLocked = false;
                  _horizontalScrubLocked = false;
                  _dragAccumX = 0;
                  _dragAccumY = 0;
                  final point = _pointerDownPosition ?? d.localFocalPoint;
                  _scaleStartedOnLeft = point.dx < width / 2;
                  _verticalDragAllowed =
                      point.dx >= math.max(28, edges.left) &&
                      point.dx <= width - math.max(28, edges.right) &&
                      point.dy >= math.max(28, edges.top) &&
                      point.dy <= height - math.max(28, edges.bottom);
                }
              : null,
          onScaleUpdate: widget.isFullscreen
              ? (d) {
                  if (d.pointerCount >= 2) {
                    if (_horizontalScrubLocked) _cancelHorizontalScrub();
                    if (_adjusting != null) {
                      _dragId++;
                      _adjusting = null;
                      _initialLevel = null;
                    }
                    if (!_pinchHandled && widget.onToggleZoom != null) {
                      if (d.scale > 1.22 && !widget.zoomed) {
                        _pinchHandled = true;
                        HapticFeedback.lightImpact();
                        _triggerZoomToggle();
                      } else if (d.scale < 0.82 && widget.zoomed) {
                        _pinchHandled = true;
                        HapticFeedback.lightImpact();
                        _triggerZoomToggle();
                      }
                    }
                    return;
                  }
                  if (!widget.gesturesEnabled) return;
                  if (_horizontalScrubLocked) {
                    _updateHorizontalScrub(d.focalPointDelta.dx, width);
                    return;
                  }
                  _dragAccumX += d.focalPointDelta.dx.abs();
                  _dragAccumY += d.focalPointDelta.dy.abs();
                  if (!_verticalDragLocked) {
                    if (_dragAccumY < 6 && _dragAccumX < 6) return;
                    if (_dragAccumY >= _dragAccumX) {
                      if (!_verticalDragAllowed) return;
                      _verticalDragLocked = true;
                      _beginVerticalAdjustmentDrag(_scaleStartedOnLeft);
                    } else if (_canHorizontalScrub()) {
                      _beginHorizontalScrub();
                      _updateHorizontalScrub(d.focalPointDelta.dx, width);
                      return;
                    } else {
                      return;
                    }
                  }
                  _delta -= d.focalPointDelta.dy / (height * .75);
                  _applyAdjustmentLevel();
                }
              : null,
          onScaleEnd: widget.isFullscreen
              ? (_) {
                  if (_horizontalScrubLocked) {
                    _commitHorizontalScrub();
                  }
                  _verticalDragLocked = false;
                  _pinchHandled = false;
                  if (_adjusting != null) _scheduleHudDismissal();
                }
              : null,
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
            child: const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xB8000000),
                    Color(0x3D000000),
                    Color(0x3D000000),
                    Color(0xCC000000),
                  ],
                  stops: [0.0, 0.28, 0.68, 1.0],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopControlsBar({
    required bool inline,
    required bool showAutoNext,
  }) {
    final showFullscreenTitle =
        widget.isFullscreen && !inline && (widget.title?.isNotEmpty == true);
    final showSpeedBadge = !inline && (widget.playbackRate - 1.0).abs() >= 0.01;

    return Row(
      children: [
        IconButton(
          tooltip: widget.isFullscreen ? 'Thu gọn toàn màn hình' : 'Thu nhỏ',
          onPressed: widget.onCollapse,
          icon: const Icon(KtuberIcons.chevronDown, size: 24),
        ),
        if (showFullscreenTitle)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  if (widget.channelTitle?.isNotEmpty == true)
                    Text(
                      widget.channelTitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        height: 1.2,
                      ),
                    ),
                ],
              ),
            ),
          )
        else ...[
          const Spacer(),
          if (inline) ...[
            _buildTransportControls(compact: true),
            const Spacer(),
          ],
        ],
        if (!inline && widget.isLooping && !widget.isLive)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Tooltip(
              message: 'Đang phát lặp lại (chạm để tắt)',
              child: InkWell(
                key: const ValueKey('player_loop_badge'),
                borderRadius: BorderRadius.circular(12),
                onTap: widget.onToggleLoop ?? widget.onOptionsTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: KtuberPalette.dark.actionBg.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    KtuberIcons.repeatOne,
                    color: KtuberPalette.dark.navActiveIcon,
                    size: 16,
                  ),
                ),
              ),
            ),
          ),
        if (showSpeedBadge)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: widget.onSelectSpeed ?? widget.onOptionsTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _formatPlaybackRateLabel(widget.playbackRate),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        if (widget.onToggleAutoplay != null && showAutoNext && !widget.isLive)
          IconButton(
            tooltip: widget.autoplayEnabled
                ? 'Tắt tự động phát'
                : 'Bật tự động phát',
            onPressed: widget.onToggleAutoplay,
            isSelected: widget.autoplayEnabled,
            icon: Icon(
              widget.autoplayEnabled
                  ? KtuberIcons.toggleOn
                  : KtuberIcons.toggleOff,
              color: widget.autoplayEnabled ? Colors.white : Colors.white60,
              size: 26,
            ),
          ),
        if (widget.onToggleLiveChat != null && widget.isLive)
          IconButton(
            key: const ValueKey('player_live_chat_toggle'),
            tooltip: widget.liveChatOpen
                ? 'Ẩn trò chuyện trực tiếp'
                : 'Hiện trò chuyện trực tiếp',
            onPressed: widget.onToggleLiveChat,
            icon: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Icon(
                  widget.liveChatOpen
                      ? KtuberIcons.liveChatActive
                      : KtuberIcons.liveChat,
                  size: 21,
                  color: widget.liveChatOpen ? Colors.white : Colors.white70,
                ),
                if (widget.liveChatOpen)
                  Positioned(
                    bottom: -2,
                    left: 2,
                    right: 2,
                    child: SizedBox(
                      height: 2,
                      child: ColoredBox(
                        color: KtuberPalette.dark.navActiveIcon,
                      ),
                    ),
                  ),
              ],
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
              const Icon(KtuberIcons.captions, size: 22),
              if (widget.captionsEnabled)
                Positioned(
                  bottom: -1,
                  left: 2,
                  right: 2,
                  child: SizedBox(
                    key: const ValueKey('cc_enabled'),
                    height: 2,
                    child: ColoredBox(color: KtuberPalette.dark.navActiveIcon),
                  ),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Cửa sổ nổi',
          onPressed: widget.onPip,
          icon: const Icon(KtuberIcons.pip, size: 21),
        ),
        IconButton(
          tooltip: 'Cài đặt',
          onPressed: widget.onOptionsTap,
          icon: const Icon(KtuberIcons.settings, size: 22),
        ),
      ],
    );
  }

  Widget _buildTransportControls({required bool compact}) {
    final skipSize = compact ? 38.0 : 44.0;
    final playSize = compact ? 44.0 : 60.0;
    Widget glassOrb({
      required double size,
      required Widget child,
      bool luminous = false,
    }) => KtuberLiquidGlass(
      borderRadius: BorderRadius.circular(999),
      blurSigma: 18,
      tintColor: luminous ? const Color(0x88141510) : const Color(0x66121216),
      specularColor: luminous
          ? const Color(0x52e8f79c)
          : const Color(0x38ffffff),
      child: SizedBox.square(dimension: size, child: child),
    );

    final skipStyle = IconButton.styleFrom(
      minimumSize: Size.square(skipSize),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: Colors.transparent,
    );
    final showPause = widget.isBuffering
        ? widget.playWhenReady ?? true
        : widget.isPlaying;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        glassOrb(
          size: skipSize,
          child: IconButton(
            tooltip: 'Video trước hoặc phát lại từ đầu',
            onPressed: widget.onPrevious,
            style: skipStyle,
            icon: const Icon(KtuberIcons.skipPrevious, size: 22),
          ),
        ),
        if (!compact) const SizedBox(width: 24),
        glassOrb(
          size: playSize,
          luminous: !showPause && !widget.isBuffering,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.isBuffering)
                IgnorePointer(
                  child: SizedBox.square(
                    dimension: playSize - 4,
                    child: RepaintBoundary(
                      child: CircularProgressIndicator(
                        semanticsLabel: 'Đang tải',
                        color: KtuberPalette.dark.navActiveIcon,
                        strokeWidth: 2.5,
                      ),
                    ),
                  ),
                ),
              IconButton(
                tooltip: widget.isCompleted
                    ? 'Phát lại'
                    : (showPause ? 'Tạm dừng' : 'Phát'),
                onPressed: widget.onPlayPause,
                style: IconButton.styleFrom(
                  minimumSize: Size.square(playSize),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: Colors.transparent,
                ),
                icon: Icon(
                  widget.isCompleted
                      ? KtuberIcons.replay
                      : (showPause ? KtuberIcons.pause : KtuberIcons.play),
                  size: compact ? 26 : 34,
                  color: !showPause
                      ? KtuberPalette.dark.navActiveIcon
                      : Colors.white,
                ),
              ),
            ],
          ),
        ),
        if (!compact) const SizedBox(width: 24),
        glassOrb(
          size: skipSize,
          child: IconButton(
            tooltip: 'Video tiếp theo',
            onPressed: widget.onNext,
            style: skipStyle,
            icon: const Icon(KtuberIcons.skipNext, size: 22),
          ),
        ),
      ],
    );
  }

  Widget _buildTrailingSeekControls({required bool compact}) {
    final btnStyle = IconButton.styleFrom(
      minimumSize: Size(compact ? 34 : 38, compact ? 30 : 34),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.isFullscreen) ...[
          IconButton(
            style: btnStyle,
            tooltip: 'Khóa màn hình',
            icon: const Icon(KtuberIcons.lock, size: 20),
            onPressed: () {
              _restoreSpeed();
              _dragId++;
              _hudTimer?.cancel();
              setState(() {
                _adjusting = null;
                _toast = null;
                _locked = true;
                _isVisible = false;
                _clearSeekFeedback();
              });
            },
          ),
          if (widget.onToggleZoom != null)
            IconButton(
              style: btnStyle,
              tooltip: widget.zoomed ? 'Khung hình gốc' : 'Thu phóng lấp đầy',
              icon: Icon(
                widget.zoomed ? KtuberIcons.zoomIn : KtuberIcons.zoomOut,
                size: 20,
              ),
              onPressed: _triggerZoomToggle,
            ),
        ],
        IconButton(
          style: btnStyle,
          tooltip: widget.isFullscreen
              ? 'Thoát toàn màn hình'
              : 'Toàn màn hình',
          onPressed: widget.onToggleFullscreen,
          icon: Icon(
            widget.isFullscreen
                ? KtuberIcons.fullscreenExit
                : KtuberIcons.fullscreen,
            size: 22,
          ),
        ),
      ],
    );
  }

  bool get _hasFullscreenQuickActions =>
      widget.onLike != null ||
      widget.onDislike != null ||
      widget.onComments != null ||
      widget.onToggleLiveChat != null ||
      widget.onSavePlaylist != null ||
      widget.onShare != null ||
      widget.onSelectQuality != null;

  Widget _buildFullscreenQuickActions() {
    Widget chip({
      required IconData icon,
      String? label,
      bool active = false,
      VoidCallback? onTap,
      String? tooltip,
    }) {
      return Tooltip(
        message: tooltip ?? label ?? '',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: active
                        ? KtuberPalette.dark.navActiveIcon
                        : Colors.white.withValues(alpha: 0.9),
                  ),
                  if (label != null && label.isNotEmpty) ...[
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: TextStyle(
                        color: active
                            ? KtuberPalette.dark.navActiveIcon
                            : Colors.white.withValues(alpha: 0.9),
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.onLike != null)
                    chip(
                      icon: widget.isLiked
                          ? KtuberIcons.likeActive
                          : KtuberIcons.like,
                      label: widget.likeCountLabel ?? 'Thích',
                      active: widget.isLiked,
                      onTap: widget.onLike,
                    ),
                  if (widget.onDislike != null)
                    chip(
                      icon: widget.isDisliked
                          ? KtuberIcons.dislikeActive
                          : KtuberIcons.dislike,
                      tooltip: 'Không thích',
                      active: widget.isDisliked,
                      onTap: widget.onDislike,
                    ),
                  if (widget.isLive && widget.onToggleLiveChat != null)
                    chip(
                      icon: widget.liveChatOpen
                          ? KtuberIcons.liveChatActive
                          : KtuberIcons.liveChat,
                      label: 'Trò chuyện',
                      active: widget.liveChatOpen,
                      onTap: widget.onToggleLiveChat,
                    )
                  else if (widget.onComments != null)
                    chip(
                      icon: KtuberIcons.comment,
                      label: widget.commentCountLabel ?? 'Bình luận',
                      onTap: widget.onComments,
                    ),
                  if (!widget.isLive &&
                      widget.chapters.isNotEmpty &&
                      widget.onOpenChapters != null)
                    chip(
                      icon: KtuberIcons.listView,
                      label: 'Chương',
                      onTap: widget.onOpenChapters,
                    ),
                  if (widget.onSavePlaylist != null)
                    chip(
                      icon: KtuberIcons.playlistAdd,
                      label: 'Lưu',
                      onTap: widget.onSavePlaylist,
                    ),
                  if (widget.onShare != null)
                    chip(
                      icon: KtuberIcons.share,
                      label: 'Chia sẻ',
                      onTap: widget.onShare,
                    ),
                ],
              ),
            ),
          ),
          if (widget.onSelectSpeed != null && !widget.isLive) ...[
            InkWell(
              key: const ValueKey('fullscreen_speed_chip'),
              borderRadius: BorderRadius.circular(14),
              onTap: widget.onSelectSpeed,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: (widget.playbackRate - 1.0).abs() >= 0.01
                      ? KtuberPalette.dark.actionBg.withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _formatPlaybackRateLabel(widget.playbackRate),
                  style: TextStyle(
                    color: (widget.playbackRate - 1.0).abs() >= 0.01
                        ? KtuberPalette.dark.navActiveIcon
                        : Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          if (widget.onSelectQuality != null)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: widget.onSelectQuality,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  widget.selectedQuality ?? 'Auto',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildControlsChrome({
    required bool compact,
    required bool inline,
    required bool showAutoNext,
    required double transportTop,
    required bool showFullscreenActions,
  }) {
    final trailing = _buildTrailingSeekControls(compact: compact);
    Widget buildBottomBar() {
      if (_chromeFadedOut) return const SizedBox.shrink();
      if (widget.seekBarBuilder != null) {
        return widget.seekBarBuilder!(trailing);
      }
      if (widget.seekBar != null) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: widget.seekBar!),
            Padding(
              padding: const EdgeInsets.only(bottom: 2, right: 4),
              child: trailing,
            ),
          ],
        );
      }
      return PlayerSeekBar(
        position: widget.position,
        duration: widget.duration,
        bufferPosition: widget.bufferPosition,
        isLive: widget.isLive,
        onSeek: widget.onSeek,
        onSeekPreview: widget.onSeekPreview,
        onSeekToLiveEdge: widget.onSeekToLiveEdge,
        isSeekable: widget.isSeekable,
        durationKnown: widget.durationKnown,
        trailing: trailing,
      );
    }

    return Positioned.fill(
      child: AnimatedOpacity(
        duration: _fade,
        opacity: _isVisible ? 1 : 0,
        onEnd: () {
          if (!_isVisible && mounted) setState(() => _chromeFadedOut = true);
        },
        child: IgnorePointer(
          ignoring: !_isVisible,
          child: Listener(
            onPointerDown: (_) {
              if (_feedback != 0) setState(_clearSeekFeedback);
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
                        child: _buildTopControlsBar(
                          inline: inline,
                          showAutoNext: showAutoNext,
                        ),
                      ),
                    ),
                    if (!inline)
                      Positioned(
                        top: transportTop,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: _buildTransportControls(compact: compact),
                        ),
                      ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          buildBottomBar(),
                          if (showFullscreenActions && !_chromeFadedOut)
                            _buildFullscreenQuickActions(),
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
      final diagnostic = widget.errorDiagnostic;
      final title = diagnostic?.title ?? 'Không thể phát video';
      final detail =
          diagnostic?.summary ??
          PlaybackDiagnostic.sanitizeUserMessage(widget.errorMessage);
      final canRetry =
          widget.onRetry != null && (diagnostic?.retryEligible ?? true);
      final openYouTube = diagnostic?.canOpenYouTube == true
          ? widget.onOpenYouTube
          : null;
      final reference = diagnostic?.diagnosticReference;
      final recoveryLabel = switch (diagnostic?.recoveryStatus) {
        'failed' => 'Tự động phục hồi thất bại',
        'attempted' => 'Đã thử tự động phục hồi',
        'confirmed' => 'Đã phục hồi',
        _ => null,
      };
      final techDetails =
          diagnostic?.technicalDetails ?? const <String, String>{};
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
                      Icon(
                        KtuberIcons.error,
                        color: KtuberPalette.dark.danger,
                        size: 36,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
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
                      if (reference != null || recoveryLabel != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          [
                            ?recoveryLabel,
                            if (reference != null) 'Mã: $reference',
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                        ),
                      ],
                      if (canRetry || openYouTube != null) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          children: [
                            if (openYouTube != null)
                              TextButton(
                                onPressed: openYouTube,
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                ),
                                child: const Text('Mở YouTube'),
                              ),
                            if (canRetry)
                              ElevatedButton.icon(
                                onPressed: _retrySeconds > 0 ? null : widget.onRetry,
                                icon: const Icon(KtuberIcons.refresh, size: 18),
                                label: Text(
                                  _retrySeconds > 0
                                      ? 'Thử lại (${_retrySeconds}s)'
                                      : 'Thử lại',
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: KtuberPalette.dark.actionBg,
                                  foregroundColor: KtuberPalette.dark.actionFg,
                                  disabledForegroundColor: Colors.white70,
                                  disabledBackgroundColor: Colors.white12,
                                  side: BorderSide.none,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  minimumSize: const Size(112, 44),
                                ),
                              ),
                          ],
                        ),
                      ],
                      if (techDetails.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        TextButton.icon(
                          key: const ValueKey('player_error_details_toggle'),
                          onPressed: () {
                            setState(() {
                              _showTechnicalDetails = !_showTechnicalDetails;
                            });
                          },
                          icon: Icon(
                            _showTechnicalDetails
                                ? KtuberIcons.chevronUp
                                : KtuberIcons.chevronDown,
                            size: 16,
                            color: Colors.white70,
                          ),
                          label: const Text(
                            'Chi tiết kỹ thuật',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                        if (_showTechnicalDetails)
                          Container(
                            key: const ValueKey('player_error_details_panel'),
                            margin: const EdgeInsets.only(top: 4),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.white24),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: techDetails.entries
                                  .map(
                                    (entry) => Text(
                                      '${entry.key}: ${entry.value}',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 10,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  )
                                  .toList(growable: false),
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
                          KtuberIcons.chevronDown,
                          color: Colors.white,
                          size: 24,
                        ),
                        onPressed: widget.onCollapse,
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(
                          KtuberIcons.settings,
                          color: Colors.white,
                          size: 22,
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

    if (_locked) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _toast = 'Đã khóa — Chạm để mở khóa');
          _scheduleHudDismissal();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.captionsBuilder != null)
              IgnorePointer(child: widget.captionsBuilder!(false)),
            if (_toast != null)
              _buildStatusPill(
                GestureDetector(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    setState(() {
                      _locked = false;
                      _isVisible = true;
                      _toast = null;
                    });
                    _scheduleControlsAutoHide();
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      const Icon(
                        KtuberIcons.unlock,
                        color: Colors.white,
                        size: 16,
                      ),
                      Text(_toast!),
                    ],
                  ),
                ),
              ),
            if (widget.autoplayOverlay != null) widget.autoplayOverlay!,
          ],
        ),
      );
    }

    return Listener(
      onPointerDown: (event) {
        if (_pointers.isEmpty) _pointerDownPosition = event.localPosition;
        _pointers.add(event.pointer);
        _hideTimer?.cancel();
      },
      onPointerUp: _handlePointerRelease,
      onPointerCancel: _handlePointerRelease,
      child: LayoutBuilder(
        builder: (context, bounds) {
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
          final showFullscreenActions =
              widget.isFullscreen &&
              !inline &&
              h >= 250 &&
              _hasFullscreenQuickActions;
          return Stack(
            fit: StackFit.expand,
            children: [
              _buildGestureScrim(bounds.maxWidth, bounds.maxHeight),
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
                    _scheduleControlsAutoHide();
                  },
                  child: _buildControlsChrome(
                    compact: compact,
                    inline: inline,
                    showAutoNext: !inline || w >= 356,
                    transportTop: transportTop,
                    showFullscreenActions: showFullscreenActions,
                  ),
                ),
              ),
              if (widget.ambientProgress != null &&
                  !_isVisible &&
                  _chromeFadedOut &&
                  !widget.isFullscreen)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(child: widget.ambientProgress!),
                ),
              if (widget.autoplayOverlay != null) widget.autoplayOverlay!,
              if (_horizontalScrubLocked) _buildGestureSeekHud(),
              if (_previousSpeed != null)
                IgnorePointer(
                  child: _buildStatusPill(
                    const Text('2x >>', semanticsLabel: 'Tốc độ 2x'),
                  ),
                )
              else if (_toast != null)
                IgnorePointer(child: _buildStatusPill(Text(_toast!)))
              else if (_adjusting != null && _initialLevel != null)
                IgnorePointer(
                  child: _buildStatusPill(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Icon(
                          _adjusting == 'ScreenBrightness'
                              ? KtuberIcons.brightness
                              : KtuberIcons.volumeUp,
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
                                      ? KtuberIcons.chevronLeft
                                      : KtuberIcons.chevronRight,
                                  size: 20,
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
