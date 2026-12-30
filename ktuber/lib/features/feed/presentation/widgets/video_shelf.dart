import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/paged_result.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../history/providers/history_provider.dart';
import 'video_card.dart';

class VideoShelf extends StatelessWidget {
  final HomeVideoShelf shelf;
  final ValueChanged<VideoItem> onTap;
  final ValueChanged<VideoItem>? onPointerDown;
  final ValueChanged<VideoItem>? onMore;

  const VideoShelf({
    super.key,
    required this.shelf,
    required this.onTap,
    this.onPointerDown,
    this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final subtitle = shelf.subtitle?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, thickness: 1, color: p.hairline),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                child: Text(
                  shelf.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: YtTheme.sectionTitle.copyWith(
                    fontSize: 19,
                    color: p.inkPrimary,
                  ),
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.inkSecondary, fontSize: 12.5),
                ),
              ],
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final cardWidth = maxWidth < 240
                ? (maxWidth - 24).clamp(160.0, 216.0)
                : (maxWidth * 0.72).clamp(216.0, 272.0);
            final textScaler = MediaQuery.textScalerOf(context);
            final thumbHeight = cardWidth * 9 / 16;
            final titleHeight = textScaler.scale(14.0) * 1.28 * 2;
            final authorHeight = textScaler.scale(12.5) * 1.28;
            final statsHeight = textScaler.scale(12.0) * 1.28;
            final textBlockHeight = math.max(
              titleHeight + 4 + authorHeight + 2 + statsHeight,
              44.0,
            );
            final listHeight = thumbHeight + 8 + textBlockHeight + 22;
            return SizedBox(
              height: listHeight,
              child: ListView.builder(
                key: PageStorageKey(('home-shelf', shelf.title)),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                itemCount: shelf.videos.length,
                itemBuilder: (context, index) {
                  final video = shelf.videos[index];
                  return _ShelfVideoCard(
                    key: ValueKey((shelf.title, index, video.id)),
                    video: video,
                    width: cardWidth,
                    onTap: () => onTap(video),
                    onPointerDown: onPointerDown == null
                        ? null
                        : () => onPointerDown!(video),
                    onMore: onMore == null ? null : () => onMore!(video),
                  );
                },
              ),
            );
          },
        ),
        Divider(height: 1, thickness: 1, color: p.hairline),
        const SizedBox(height: 6),
      ],
    );
  }
}

class _ShelfVideoCard extends StatelessWidget {
  final VideoItem video;
  final double width;
  final VoidCallback onTap;
  final VoidCallback? onPointerDown;
  final VoidCallback? onMore;

  const _ShelfVideoCard({
    super.key,
    required this.video,
    required this.width,
    required this.onTap,
    this.onPointerDown,
    this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final thumbHeight = width * 9 / 16;
    final author = video.author.trim();
    final stats = [video.viewCount, video.publishedTime]
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join(' · ');

    Widget warm(Widget child) => Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (Scrollable.maybeOf(context)?.position.isScrollingNotifier.value !=
            true) {
          onPointerDown?.call();
        }
      },
      child: child,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: SizedBox(
        width: width,
        child: Stack(
          children: [
            InkWell(
              borderRadius: YtTheme.thumbRadius,
              onTap: onTap,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  warm(
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: YtTheme.thumbRadius,
                        boxShadow: [
                          BoxShadow(
                            color: p.ambientShadow,
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: YtTheme.thumbRadius,
                        child: _ShelfThumbnail(video: video, width: width),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: 2,
                      end: onMore == null ? 2 : 34,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        warm(
                          Text(
                            video.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              height: 1.28,
                              letterSpacing: -0.15,
                              color: p.inkPrimary,
                            ),
                          ),
                        ),
                        if (author.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.inkSecondary,
                              fontSize: 12.5,
                              height: 1.28,
                            ),
                          ),
                        ],
                        if (stats.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            stats,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.inkSecondary,
                              fontSize: 12,
                              height: 1.28,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (onMore != null)
              PositionedDirectional(
                end: 0,
                top: thumbHeight + 2,
                child: IconButton(
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    KtuberIcons.moreVert,
                    size: 18,
                    color: p.inkSecondary,
                  ),
                  tooltip: 'Thao tác khác',
                  onPressed: onMore,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ShelfThumbnail extends ConsumerWidget {
  final VideoItem video;
  final double width;

  const _ShelfThumbnail({required this.video, required this.width});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final live = VideoCard.isLive(video);
    final progress = ref.watch(
      historyProvider.select(
        (s) =>
            s.items
                .where((item) => item.video.id == video.id)
                .firstOrNull
                ?.watchProgress ??
            0.0,
      ),
    );
    final badge = live ? 'TRỰC TIẾP' : video.duration.trim();
    final missing = Center(
      child: Icon(KtuberIcons.videoFile, color: p.inkDisabled, size: 30),
    );
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ColoredBox(
        color: p.surfaceTonal,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (video.thumbnailUrl.isNotEmpty)
              CachedNetworkImage(
                imageUrl: video.thumbnailUrl,
                memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
                    .round()
                    .clamp(160, 960),
                fit: BoxFit.cover,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                placeholder: (_, _) => const SizedBox.expand(),
                errorWidget: (_, _, _) => missing,
              )
            else
              missing,
            if (progress > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 3,
                  color: p.actionBg,
                  backgroundColor: Colors.white38,
                ),
              ),
            if (badge.isNotEmpty)
              Positioned(
                right: 8,
                bottom: 8,
                left: 8,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: KtuberMediaBadge(label: badge, isLive: live),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
