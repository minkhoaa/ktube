import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../../core/innertube/models/shorts_item.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
import 'shorts_action_bar.dart';

class ShortsVideoCard extends StatefulWidget {
  final ShortsItem item;
  final bool isPlaying;
  final bool isCurrent;
  final bool buffering;
  final bool cleanMode;
  final Future<bool> Function(bool)? onSpeedHold;
  final int? textureId;
  final bool isFirstFrameRendered;
  final bool instantReveal;
  final String? renderedVideoId;
  final int videoWidth;
  final int videoHeight;
  final String? errorMessage;
  final VoidCallback? onRetry;
  final VoidCallback? onMore;
  final VoidCallback onTogglePlay;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final VoidCallback onShare;
  final VoidCallback? onOpenChannel, onSubscribe, onDislike;
  final bool isSubscribed, isDisliked;

  const ShortsVideoCard({
    super.key,
    required this.item,
    required this.isPlaying,
    this.isCurrent = true,
    this.buffering = false,
    this.cleanMode = false,
    this.onSpeedHold,
    this.textureId,
    this.isFirstFrameRendered = false,
    this.instantReveal = false,
    this.renderedVideoId,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.errorMessage,
    this.onRetry,
    this.onMore,
    required this.onTogglePlay,
    required this.onLike,
    required this.onComments,
    required this.onShare,
    this.onOpenChannel,
    this.onSubscribe,
    this.onDislike,
    this.isSubscribed = false,
    this.isDisliked = false,
  });

  @override
  State<ShortsVideoCard> createState() => _ShortsVideoCardState();
}

class _ShortsVideoCardState extends State<ShortsVideoCard>
    with SingleTickerProviderStateMixin {
  static const _shadow = [
    Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
  ];
  late final AnimationController _feedback = AnimationController(vsync: this);
  bool _heart = false;
  bool _paused = false;
  bool _expanded = false;
  Offset _heartAt = Offset.zero;
  Timer? _bufferDelay;
  bool _loadingVisible = false;
  bool _speedVisible = false;
  bool _holding = false;

  bool get _waiting =>
      widget.isCurrent &&
      widget.errorMessage == null &&
      widget.isPlaying &&
      (widget.buffering || !widget.isFirstFrameRendered);

  @override
  void initState() {
    super.initState();
    _syncBufferDelay();
  }

  void _syncBufferDelay() {
    if (!_waiting) {
      _bufferDelay?.cancel();
      _bufferDelay = null;
      _loadingVisible = false;
    } else if (_bufferDelay == null && !_loadingVisible) {
      _bufferDelay = Timer(const Duration(milliseconds: 350), () {
        _bufferDelay = null;
        if (mounted && _waiting) setState(() => _loadingVisible = true);
      });
    }
  }

  Future<void> _beginSpeedHold() async {
    _holding = true;
    final accepted = await widget.onSpeedHold!(true);
    if (mounted && _holding && accepted) setState(() => _speedVisible = true);
  }

  void _endSpeedHold() {
    if (!_holding) return;
    _holding = false;
    unawaited(widget.onSpeedHold!(false));
    if (mounted) setState(() => _speedVisible = false);
  }

  @override
  void didUpdateWidget(ShortsVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.videoId != widget.item.videoId ||
        oldWidget.isCurrent != widget.isCurrent) {
      _bufferDelay?.cancel();
      _bufferDelay = null;
      _loadingVisible = false;
      _holding = false;
      _speedVisible = false;
      _feedback.reset();
      _expanded = false;
    }
    _syncBufferDelay();
  }

  @override
  void dispose() {
    _bufferDelay?.cancel();
    _feedback.dispose();
    super.dispose();
  }

  void _playReactionAnimation(bool heart) {
    _heart = heart;
    _paused = widget.isPlaying;
    _feedback.duration = Duration(milliseconds: heart ? 650 : 350);
    _feedback.forward(from: 0);
  }

  void _handleTap() {
    _playReactionAnimation(false);
    widget.onTogglePlay();
  }

  void _handleDoubleTap() {
    if (!widget.isCurrent) return;
    _playReactionAnimation(true);
    if (!widget.item.isLiked) widget.onLike();
  }

  Widget _buildReactionOverlay() {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _feedback,
        builder: (context, _) {
          if (!_feedback.isAnimating) return const SizedBox.shrink();
          final t = _feedback.value;
          if (!_heart) {
            return Center(
              child: Opacity(
                opacity: 1 - Curves.easeIn.transform(t),
                child: Container(
                  key: const ValueKey('shorts_play_feedback'),
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black54,
                  ),
                  child: Icon(
                    _paused ? KtuberIcons.pause : KtuberIcons.play,
                    size: 32,
                    color: Colors.white,
                  ),
                ),
              ),
            );
          }

          return Center(
            child: Transform.translate(
              offset: _heartAt - Offset(0, 52 * Curves.easeOut.transform(t)),
              child: Opacity(
                opacity: 1 - const Interval(.54, 1).transform(t),
                child: Transform.scale(
                  scale: Curves.easeOutBack.transform((t * 3).clamp(0.0, 1.0)),
                  child: Icon(
                    KtuberIcons.heart,
                    color: KtuberPalette.dark.actionBg,
                    size: 76,
                    shadows: _shadow,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showError =
        widget.isCurrent && (widget.errorMessage?.trim().isNotEmpty ?? false);
    final canInteract = widget.isCurrent && !showError;
    final hasThumbnail =
        widget.item.thumbnailUrl != null &&
        widget.item.thumbnailUrl!.isNotEmpty;
    final hasValidTexture = widget.textureId != null && widget.textureId! >= 0;
    final showVideoTexture =
        widget.isCurrent &&
        hasValidTexture &&
        widget.isFirstFrameRendered &&
        widget.renderedVideoId == widget.item.videoId;

    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          button: canInteract ? true : null,
          label: canInteract
              ? (widget.isPlaying ? 'Tạm dừng Shorts' : 'Phát Shorts')
              : null,
          child: GestureDetector(
            excludeFromSemantics: !canInteract,
            onTap: showError ? null : _handleTap,
            onLongPressStart: canInteract && widget.onSpeedHold != null
                ? (_) => _beginSpeedHold()
                : null,
            onLongPressEnd: (_) => _endSpeedHold(),
            onLongPressCancel: _endSpeedHold,
            onDoubleTapDown: canInteract
                ? (event) => _heartAt =
                      event.localPosition - context.size!.center(Offset.zero)
                : null,
            onDoubleTap: canInteract ? _handleDoubleTap : null,
            behavior: HitTestBehavior.opaque,
            child: ColoredBox(
              color: Colors.black,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasThumbnail)
                    LayoutBuilder(
                      builder: (context, bounds) => CachedNetworkImage(
                        imageUrl: widget.item.thumbnailUrl!,
                        memCacheWidth:
                            (bounds.maxWidth *
                                    MediaQuery.devicePixelRatioOf(context))
                                .round()
                                .clamp(160, 1280),
                        fit: BoxFit.cover,
                        errorWidget: (context, url, error) => const Center(
                          child: Icon(
                            KtuberIcons.videoCamera,
                            color: Colors.white24,
                            size: 56,
                          ),
                        ),
                      ),
                    )
                  else
                    const Center(
                      child: Icon(
                        KtuberIcons.videoCamera,
                        color: Colors.white24,
                        size: 56,
                      ),
                    ),
                  if (widget.isCurrent && hasValidTexture)
                    AnimatedOpacity(
                      key: ValueKey(
                        'shorts_video_layer_${widget.item.videoId}',
                      ),
                      opacity: showVideoTexture ? 1.0 : 0.0,
                      duration: widget.instantReveal
                          ? Duration.zero
                          : const Duration(milliseconds: 100),
                      child: ColoredBox(
                        color: Colors.black,
                        child: FittedBox(
                          fit:
                              widget.videoHeight > 0 &&
                                  widget.videoWidth > widget.videoHeight
                              ? BoxFit.contain
                              : BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox(
                            width: widget.videoWidth > 0
                                ? widget.videoWidth.toDouble()
                                : 9,
                            height: widget.videoHeight > 0
                                ? widget.videoHeight.toDouble()
                                : 16,
                            child: Texture(
                              key: ValueKey(
                                'shorts_texture_${widget.textureId}',
                              ),
                              textureId: widget.textureId!,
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
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x73000000),
                  Colors.transparent,
                  Colors.transparent,
                  Color(0xc7000000),
                ],
                stops: [0, .22, .52, 1],
              ),
            ),
          ),
        ),
        _buildReactionOverlay(),
        if (_loadingVisible)
          const IgnorePointer(
            child: Center(child: _ShortPill(label: 'Đang tải…')),
          ),
        if (_speedVisible)
          const Positioned(
            top: 56,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Center(child: _ShortPill(label: '2×')),
            ),
          ),
        if (showError)
          _buildErrorOverlay()
        else if (!widget.cleanMode)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 56, 4, 40),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      primary: false,
                      child: _buildMetadataOverlay(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: (MediaQuery.textScalerOf(context).scale(12) * 3.2)
                        .clamp(80.0, 116.0),
                    child: SingleChildScrollView(
                      primary: false,
                      child: ShortsActionBar(
                        isLiked: widget.item.isLiked,
                        likeCountText: widget.item.likeCountText,
                        commentCountText: widget.item.commentCountText,
                        thumbnailUrl: widget.item.thumbnailUrl,
                        onLike: widget.onLike,
                        isDisliked: widget.isDisliked,
                        onDislike: widget.onDislike ?? () {},
                        onComments: widget.onComments,
                        onShare: widget.onShare,
                        onMore: widget.onMore,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildErrorOverlay() {
    const heading = 'Không thể phát video Shorts';
    return ColoredBox(
      key: ValueKey('shorts_error_overlay_${widget.item.videoId}'),
      color: const Color(0xad000000),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 52, 16, 4),
          child: LayoutBuilder(
            builder: (context, box) {
              final compact = box.maxHeight < 220;
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (!compact)
                    Icon(
                      KtuberIcons.error,
                      color: KtuberPalette.dark.danger,
                      size: 44,
                    ),
                  Flexible(
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            heading,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (widget.errorMessage!.trim() != heading)
                            Text(
                              widget.errorMessage!.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.onRetry != null)
                    ElevatedButton.icon(
                      onPressed: widget.onRetry,
                      icon: const Icon(KtuberIcons.refresh, size: 18),
                      label: const Text('Thử lại'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: KtuberPalette.dark.actionBg,
                        foregroundColor: KtuberPalette.dark.actionFg,
                        side: BorderSide.none,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildMetadataOverlay() {
    final item = widget.item;
    final channel = item.channelTitle?.trim() ?? '';
    final avatar = item.channelAvatarUrl?.trim() ?? '';
    const fallback = Icon(KtuberIcons.person, color: Colors.white, size: 18);
    return DefaultTextStyle(
      style: const TextStyle(
        color: Colors.white,
        fontSize: 14,
        shadows: _shadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Flexible(
                child: Semantics(
                  button: widget.onOpenChannel != null,
                  label: channel.isEmpty ? 'Mở kênh' : 'Mở kênh $channel',
                  excludeSemantics: true,
                  onTap: widget.onOpenChannel,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onOpenChannel,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: Colors.white24,
                            child: avatar.isEmpty
                                ? fallback
                                : ClipOval(
                                    child: CachedNetworkImage(
                                      imageUrl: avatar,
                                      width: 34,
                                      height: 34,
                                      fit: BoxFit.cover,
                                      memCacheWidth: 102,
                                      errorWidget: (_, _, _) => fallback,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              channel.isEmpty ? 'Kênh' : channel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.onSubscribe != null ||
                  widget.onOpenChannel != null) ...[
                const SizedBox(width: 6),
                Flexible(
                  flex: 2,
                  fit: FlexFit.loose,
                  child: Semantics(
                    button: true,
                    label: widget.isSubscribed ? 'Đã đăng ký' : 'Đăng ký',
                    excludeSemantics: true,
                    onTap: widget.onSubscribe ?? widget.onOpenChannel,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onSubscribe ?? widget.onOpenChannel,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: 44,
                          minWidth: 44,
                        ),
                        child: Center(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 28),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: widget.isSubscribed
                                  ? KtuberPalette.dark.surfaceTonal.withValues(
                                      alpha: 0.85,
                                    )
                                  : null,
                              gradient: widget.isSubscribed
                                  ? null
                                  : KtuberPalette.dark.primaryActionGradient,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Center(
                              widthFactor: 1,
                              heightFactor: 1,
                              child: Text(
                                widget.isSubscribed ? 'Đã đăng ký' : 'Đăng ký',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: widget.isSubscribed
                                      ? KtuberPalette.dark.inkPrimary
                                      : KtuberPalette.dark.actionFg,
                                  shadows: const [],
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (item.title.trim().isNotEmpty)
            Semantics(
              button: true,
              expanded: _expanded,
              child: GestureDetector(
                onTap: () => setState(() => _expanded = !_expanded),
                behavior: HitTestBehavior.opaque,
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.bottomLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      heightFactor: 1,
                      child: Text(
                        item.title,
                        maxLines: _expanded ? null : 2,
                        overflow: _expanded
                            ? TextOverflow.clip
                            : TextOverflow.ellipsis,
                        style: const TextStyle(
                          height: 1.3,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Icon(
                KtuberIcons.music,
                color: Colors.white,
                size: 16,
                shadows: _shadow,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  item.soundTitle?.trim().isNotEmpty == true
                      ? item.soundTitle!
                      : 'Âm thanh gốc',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ShortPill extends StatelessWidget {
  const _ShortPill({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
    ),
  );
}
