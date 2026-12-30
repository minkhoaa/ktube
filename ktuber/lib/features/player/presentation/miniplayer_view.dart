import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/player/player_state.dart';
import '../../../core/player/playback_queue.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/yt_theme.dart';
import '../providers/player_provider.dart';
import 'watch_raster_timing.dart';

class MiniplayerView extends ConsumerWidget {
  const MiniplayerView({super.key, this.showSurface = true});

  final bool showSurface;

  static Widget _buildPosterFallback(Color accent) =>
      Center(child: Icon(KtuberIcons.playCircle, color: accent, size: 30));

  static double heightOf(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final metadataHeight = (scaler.scale(13.5) + scaler.scale(12)) * 1.2 + 10;
    return metadataHeight < 60 ? 60.0 : metadataHeight.ceilToDouble();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final video = ref.watch(playerProvider.select((s) => s.currentVideo));
    final isIdle = ref.watch(playerProvider.select((s) => s.isIdle));

    if (video == null && isIdle) {
      return const SizedBox.shrink();
    }

    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    final (isLoading, showPause) = ref.watch(
      playerProvider.select((s) => (s.isLoading, s.intendsToPlay)),
    );
    final hasError = ref.watch(
      playerProvider.select((s) => s.status == PlaybackStatus.error),
    );
    final errorDiagnostic = hasError
        ? ref.watch(playerProvider.select((s) => s.lastDiagnostic))
        : null;
    final canRetryError = errorDiagnostic?.retryEligible ?? true;
    final isExpanded = ref.watch(playerExpandedProvider);
    final textureId = ref.watch(playerProvider.select((s) => s.textureId));
    final isFirstFrameRendered = ref.watch(
      playerProvider.select((s) => s.isFirstFrameRendered),
    );
    final videoWidth = ref.watch(playerProvider.select((s) => s.videoWidth));
    final videoHeight = ref.watch(playerProvider.select((s) => s.videoHeight));
    final audioOnly = ref.watch(
      playerProvider.select((s) => s.isAudioOnlyMode),
    );
    final isLive = ref.watch(
      playerProvider.select((s) => !s.isOffline && s.showsLiveBadge),
    );
    final showTexture =
        !audioOnly && showSurface && !isExpanded && textureId != null;
    final telemetry = showTexture && isFirstFrameRendered
        ? ref.watch(playerProvider.select((s) => s.lastTelemetry))
        : null;
    final order = ref.watch(playbackQueueProvider);
    final hasNext = ref.watch(canSkipNextProvider);

    void expand() => ref.read(playerExpandedProvider.notifier).state = true;
    Future<void> close() {
      ref.read(playerExpandedProvider.notifier).state = false;
      return ref.read(playerProvider.notifier).stop();
    }

    final p = context.palette;
    final height = heightOf(context);
    final countdown = ref.watch(autoplayCountdownProvider);

    return _SwipeMiniplayer(
      key: ValueKey(video?.id),
      onExpand: expand,
      onClose: close,
      child: Material(
        color: p.surface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(top: BorderSide(width: 0.5, color: p.hairline)),
          ),
          child: SafeArea(
            top: false,
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (countdown != null) {
                  return _MiniBar(
                    height: height,
                    onExpand: expand,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Tiếp theo sau ${countdown.secondsRemaining} giây',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            onPressed: ref
                                .read(playerProvider.notifier)
                                .cancelAutoplay,
                            child: const Text('Hủy'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final showPrevious =
                    order.current != null && constraints.maxWidth >= 240;
                final content =
                    constraints.maxWidth - (showPrevious ? 4 : 3) * 44 - 10;
                final posterWidth = (content - 64).clamp(0.0, 106.0);
                if (posterWidth > 0 &&
                    showTexture &&
                    telemetry != null &&
                    telemetry['videoId'] == video?.id) {
                  ref
                      .read(miniRasterTimingProvider)
                      .observe(
                        telemetry,
                        textureId: textureId,
                        playing: isPlaying,
                      );
                }
                return _MiniBar(
                  height: height,
                  onExpand: expand,
                  child: Row(
                    children: [
                      SizedBox(
                        width: posterWidth,
                        height: posterWidth * 60 / 106,
                        child: ColoredBox(
                          color: audioOnly ? p.surfaceTonal : Colors.black,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (showTexture)
                                FittedBox(
                                  fit: BoxFit.cover,
                                  clipBehavior: Clip.hardEdge,
                                  child: SizedBox(
                                    width: videoWidth > 0
                                        ? videoWidth.toDouble()
                                        : 16,
                                    height: videoHeight > 0
                                        ? videoHeight.toDouble()
                                        : 9,
                                    child: Texture(
                                      textureId: textureId,
                                      freeze: !isFirstFrameRendered,
                                    ),
                                  ),
                                ),
                              if (audioOnly)
                                Tooltip(
                                  message: 'Mở trình phát',
                                  child: Icon(
                                    KtuberIcons.headphones,
                                    color: p.inkPrimary,
                                  ),
                                )
                              else if (!showTexture || !isFirstFrameRendered)
                                IgnorePointer(
                                  key: const ValueKey('mini_video_poster'),
                                  child: ColoredBox(
                                    color: Colors.black,
                                    child:
                                        video != null &&
                                            video.thumbnailUrl.isNotEmpty
                                        ? CachedNetworkImage(
                                            imageUrl: video.thumbnailUrl,
                                            fadeInDuration: Duration.zero,
                                            fadeOutDuration: Duration.zero,
                                            memCacheWidth:
                                                (posterWidth *
                                                        MediaQuery.devicePixelRatioOf(
                                                          context,
                                                        ))
                                                    .round()
                                                    .clamp(160, 1280),
                                            fit: BoxFit.cover,
                                            errorWidget: (_, _, _) =>
                                                _buildPosterFallback(p.inkSecondary),
                                          )
                                        : _buildPosterFallback(p.inkSecondary),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              video?.title ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: YtTheme.miniTitle.copyWith(
                                color: p.inkPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            if (!hasError && !audioOnly && isLive)
                              Row(
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: p.live,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Trực tiếp',
                                    style: TextStyle(
                                      color: p.live,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if ((video?.author ?? '').isNotEmpty) ...[
                                    Text(
                                      ' · ',
                                      style: YtTheme.miniAuthor.copyWith(
                                        color: p.inkSecondary,
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        video!.author,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: YtTheme.miniAuthor.copyWith(
                                          color: p.inkSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              )
                            else
                              Text(
                                hasError
                                    ? (errorDiagnostic?.title ??
                                          'Lỗi phát video')
                                    : (audioOnly
                                          ? 'Chỉ âm thanh'
                                          : video?.author ?? ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: YtTheme.miniAuthor.copyWith(
                                  color: hasError ? p.danger : p.inkSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (showPrevious)
                        SizedBox.square(
                          dimension: 44,
                          child: IconButton(
                            tooltip: 'Video trước hoặc phát lại từ đầu',
                            onPressed: () => ref
                                .read(playerProvider.notifier)
                                .skipPrevious(),
                            icon: Icon(
                              KtuberIcons.skipPrevious,
                              size: 20,
                              color: p.inkPrimary,
                            ),
                          ),
                        ),
                      SizedBox.square(
                        dimension: 44,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (isLoading)
                              Positioned.fill(
                                left: 5,
                                top: 5,
                                right: 5,
                                bottom: 5,
                                child: IgnorePointer(
                                  child: RepaintBoundary(
                                    child: CircularProgressIndicator(
                                      semanticsLabel: 'Đang tải',
                                      strokeWidth: 1.5,
                                      color: p.inkSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            IconButton(
                              icon: Icon(
                                hasError
                                    ? (canRetryError
                                          ? KtuberIcons.refresh
                                          : KtuberIcons.error)
                                    : (showPause
                                          ? KtuberIcons.pause
                                          : KtuberIcons.play),
                                size: 20,
                                color: hasError ? p.danger : p.inkPrimary,
                              ),
                              tooltip: hasError
                                  ? (canRetryError
                                        ? 'Thử lại'
                                        : (errorDiagnostic?.title ??
                                              'Không thể phát video'))
                                  : (showPause ? 'Tạm dừng' : 'Phát'),
                              onPressed: hasError && !canRetryError
                                  ? null
                                  : () {
                                      final player = ref.read(
                                        playerProvider.notifier,
                                      );
                                      if (hasError) {
                                        player.retryCurrentVideo();
                                      } else if (ref
                                          .read(playerProvider)
                                          .intendsToPlay) {
                                        player.pause();
                                      } else {
                                        player.resume();
                                      }
                                    },
                            ),
                          ],
                        ),
                      ),
                      SizedBox.square(
                        dimension: 44,
                        child: IconButton(
                          onPressed: hasNext
                              ? () =>
                                    ref.read(playerProvider.notifier).skipNext()
                              : null,
                          tooltip: 'Video tiếp theo',
                          icon: Icon(
                            KtuberIcons.skipNext,
                            size: 20,
                            color: hasNext ? p.inkPrimary : p.inkDisabled,
                          ),
                        ),
                      ),
                      SizedBox.square(
                        dimension: 44,
                        child: IconButton(
                          onPressed: close,
                          tooltip: 'Đóng trình phát',
                          icon: Icon(
                            KtuberIcons.close,
                            size: 20,
                            color: p.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniBar extends StatelessWidget {
  const _MiniBar({
    required this.height,
    required this.onExpand,
    required this.child,
  });

  final double height;
  final VoidCallback onExpand;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            button: true,
            label: 'Mở rộng trình phát',
            child: InkWell(onTap: onExpand, child: child),
          ),
          const Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 2,
            child: _MiniProgress(),
          ),
        ],
      ),
    );
  }
}

class _MiniProgress extends ConsumerWidget {
  const _MiniProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final progress = ref.watch(playerProvider.select((s) => s.progress));
    return IgnorePointer(
      child: ColoredBox(
        color: p.hairline,
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: progress,
          child: ColoredBox(
            key: const ValueKey('miniplayer_played'),
            color: p.actionBg,
          ),
        ),
      ),
    );
  }
}

class _SwipeMiniplayer extends StatefulWidget {
  const _SwipeMiniplayer({
    super.key,
    required this.onExpand,
    required this.onClose,
    required this.child,
  });
  final VoidCallback onExpand;
  final Future<void> Function() onClose;
  final Widget child;

  @override
  State<_SwipeMiniplayer> createState() => _SwipeMiniplayerState();
}

class _SwipeMiniplayerState extends State<_SwipeMiniplayer>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  static const _dismissThreshold = 32.0;
  double _travel = 0;
  bool _hapticSent = false;
  bool _closing = false;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _animateBackToRest() {
    _offset.animateTo(
      0,
      duration: YtTheme.dragReturn,
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _handleVerticalDragEnd(DragEndDetails details) async {
    final velocity = details.primaryVelocity ?? 0;
    final expandFling = _travel < 0 && velocity <= -500;
    if (_travel.abs() < _dismissThreshold && !expandFling) {
      _animateBackToRest();
    } else if (_travel < 0) {
      _animateBackToRest();
      widget.onExpand();
    } else {
      setState(() => _closing = true);
      try {
        await _offset
            .animateTo(
              context.size?.height ?? 60,
              duration: YtTheme.dragReturn,
              curve: Curves.easeInCubic,
            )
            .orCancel;
      } on TickerCanceled {
        return;
      }
      if (!mounted) return;
      await widget.onClose();
      if (!mounted) return;
      setState(() => _closing = false);
      _animateBackToRest();
    }
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: _closing,
      child: ClipRect(
        child: Listener(
          onPointerCancel: (_) => _travel = 0,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onVerticalDragStart: (_) {
              _offset.stop();
              _travel = 0;
              _hapticSent = false;
            },
            onVerticalDragUpdate: (details) {
              _travel += details.delta.dy;
              if (!_hapticSent && _travel >= _dismissThreshold) {
                _hapticSent = true;
                HapticFeedback.selectionClick();
              }
              _offset.value = _travel / (1 + _travel.abs() / 48);
            },
            onVerticalDragCancel: _animateBackToRest,
            onVerticalDragEnd: _handleVerticalDragEnd,
            child: AnimatedBuilder(
              animation: _offset,
              builder: (_, child) => Transform.translate(
                offset: Offset(0, _offset.value),
                child: Opacity(
                  opacity: (1 - _offset.value.clamp(0.0, 60.0) / 120).clamp(
                    .5,
                    1,
                  ),
                  child: child,
                ),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
