import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/player/player_state.dart';
import '../../../core/player/playback_queue.dart';
import '../../../core/theme/yt_theme.dart';
import '../providers/player_provider.dart';

class MiniplayerView extends ConsumerWidget {
  const MiniplayerView({super.key, this.showSurface = true});

  final bool showSurface;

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
    final hasError = ref.watch(
      playerProvider.select((s) => s.status == PlaybackStatus.error),
    );
    final isExpanded = ref.watch(playerExpandedProvider);
    final textureId = ref.watch(playerProvider.select((s) => s.textureId));
    final isFirstFrameRendered = ref.watch(
      playerProvider.select((s) => s.isFirstFrameRendered),
    );
    final videoWidth = ref.watch(playerProvider.select((s) => s.videoWidth));
    final videoHeight = ref.watch(playerProvider.select((s) => s.videoHeight));
    final audioOnly = ref.watch(playerProvider.select((s) => s.isAudioOnlyMode));
    final showTexture = !audioOnly && showSurface && !isExpanded && textureId != null;
    final order = ref.watch(playbackQueueProvider);
    final hasNext =
        order.hasNext ||
        ref.watch(
          playerProvider.select(
            (s) => s.watchNextData?.relatedVideos.isNotEmpty == true,
          ),
        );

    void expand() => ref.read(playerExpandedProvider.notifier).state = true;
    void close() {
      ref.read(playerExpandedProvider.notifier).state = false;
      ref.read(playerProvider.notifier).stop();
    }

    final height = heightOf(context);

    return _SwipeMiniplayer(
      key: ValueKey(video?.id),
      onExpand: expand,
      onClose: close,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(width: 0.5, color: YtTheme.divider)),
          ),
          child: SafeArea(
            top: false,
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Shrink the poster before sacrificing the title or touch targets.
                final showPrevious =
                    order.current != null && constraints.maxWidth >= 240;
                final content =
                    constraints.maxWidth - (showPrevious ? 4 : 3) * 44 - 10;
                final posterWidth = (content - 64).clamp(0.0, 106.0);
                return _MiniBar(
                  height: height,
                  onExpand: expand,
                  child: Row(
                    children: [
                      SizedBox(
                        width: posterWidth,
                        height: posterWidth * 60 / 106,
                        child: ColoredBox(
                          color: Colors.black,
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
                                    child: Texture(textureId: textureId),
                                  ),
                                ),
                              if (audioOnly)
                                const Tooltip(message: 'Xem video', child: Icon(Icons.headphones, color: Colors.white))
                              else
                              IgnorePointer(
                                child: AnimatedOpacity(
                                  opacity: (showTexture && isFirstFrameRendered)
                                      ? 0.0
                                      : 1.0,
                                  duration: YtTheme.posterFade,
                                  child:
                                      (video != null &&
                                          video.thumbnailUrl.isNotEmpty)
                                      ? CachedNetworkImage(
                                          imageUrl: video.thumbnailUrl,
                                          memCacheWidth: (posterWidth *
                                                  MediaQuery.devicePixelRatioOf(context))
                                              .round()
                                              .clamp(160, 1280),
                                          fit: BoxFit.cover,
                                          errorWidget: (context, url, error) =>
                                              const Center(
                                                child: Icon(
                                                  Icons.play_circle_fill,
                                                  color: YtTheme.accent,
                                                  size: 32,
                                                ),
                                              ),
                                        )
                                      : const Center(
                                          child: Icon(
                                            Icons.play_circle_fill,
                                            color: YtTheme.accent,
                                            size: 32,
                                          ),
                                        ),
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
                              style: YtTheme.miniTitle.copyWith(color: Theme.of(context).colorScheme.onSurface),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              audioOnly ? 'Đang nghe nền (chỉ âm thanh)' : video?.author ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: YtTheme.miniAuthor.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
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
                            icon: const Icon(Icons.skip_previous_rounded),
                          ),
                        ),
                      SizedBox.square(
                        dimension: 44,
                        child: IconButton(
                          icon: Icon(
                            hasError
                                ? Icons.refresh_rounded
                                : (isPlaying ? Icons.pause : Icons.play_arrow),
                            color: hasError
                                ? YtTheme.accent
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                          tooltip: hasError
                              ? 'Thử lại'
                              : (isPlaying ? 'Tạm dừng' : 'Phát'),
                          onPressed: () {
                            final player = ref.read(playerProvider.notifier);
                            if (hasError) {
                              player.retryCurrentVideo();
                            } else if (isPlaying) {
                              player.pause();
                            } else {
                              player.resume();
                            }
                          },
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
                          icon: const Icon(Icons.skip_next_rounded),
                        ),
                      ),
                      SizedBox.square(
                        dimension: 44,
                        child: IconButton(
                          onPressed: close,
                          tooltip: 'Đóng trình phát',
                          icon: const Icon(
                            Icons.close,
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
    final progress = ref.watch(playerProvider.select((s) => s.progress));
    return IgnorePointer(
      child: ColoredBox(
        color: const Color(0x33ffffff),
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: progress,
          child: const ColoredBox(
            key: ValueKey('miniplayer_played'),
            color: YtTheme.accent,
          ),
        ),
      ),
    );
  }
}

// Keep one surface mounted while tracking the finger. Only change the
// player state once the gesture commits, never during a cancelled drag.
class _SwipeMiniplayer extends StatefulWidget {
  const _SwipeMiniplayer({
    super.key,
    required this.onExpand,
    required this.onClose,
    required this.child,
  });
  final VoidCallback onExpand;
  final VoidCallback onClose;
  final Widget child;

  @override
  State<_SwipeMiniplayer> createState() => _SwipeMiniplayerState();
}

class _SwipeMiniplayerState extends State<_SwipeMiniplayer>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  double _travel = 0;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _settle() {
    _offset.animateTo(
      0,
      duration: YtTheme.dragReturn,
      curve: Curves.easeOutCubic,
    );
  }

  void _finish(DragEndDetails details) {
    _settle();
    final velocity = details.primaryVelocity ?? 0;
    final fling = velocity.abs() >= 500 && velocity.sign == _travel.sign;
    if (_travel.abs() < 32 && !fling) return;
    if (_travel < 0) {
      widget.onExpand();
    } else {
      widget.onClose();
    }
  }

  @override
  Widget build(BuildContext context) {
    // After the gesture arena accepts a drag, Flutter may dispatch a cancelled
    // pointer as a drag *end*. Clear travel before that recognizer callback.
    return Listener(
      onPointerCancel: (_) => _travel = 0,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (_) {
          _offset.stop();
          _travel = 0;
        },
        onVerticalDragUpdate: (details) {
          _travel += details.delta.dy;
          _offset.value = _travel / (1 + _travel.abs() / 48);
        },
        onVerticalDragCancel: _settle,
        onVerticalDragEnd: _finish,
        child: AnimatedBuilder(
          animation: _offset,
          builder: (_, child) => Transform.translate(
            offset: Offset(0, _offset.value),
            child: child,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
