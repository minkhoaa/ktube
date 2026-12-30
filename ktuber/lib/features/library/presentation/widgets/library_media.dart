import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../player/presentation/watch_navigation.dart';
import '../../../player/providers/player_provider.dart';

const libraryMuted = Color(0xFF8E8E98);
const mediaDigits = TextStyle(
  color: libraryMuted,
  fontSize: 12,
  fontFeatures: [FontFeature.tabularFigures()],
);

String libraryDay(DateTime timestamp, DateTime today) {
  final day = timestamp.toLocal();
  if (DateUtils.isSameDay(day, today)) return 'Hôm nay';
  if (DateUtils.isSameDay(
    day,
    DateTime(today.year, today.month, today.day - 1),
  )) {
    return 'Hôm qua';
  }
  final age = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
  if (age >= 2 && age <= 7) return 'Tuần này';
  if (age >= 8 && age <= 30) return 'Tháng này';
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(day.day)}/${two(day.month)}/${day.year}';
}

void openWatchedVideo(BuildContext context, WidgetRef ref, VideoItem video) {
  openWatch(context, ref, video);
}

class WatchedVideoTap extends ConsumerWidget {
  const WatchedVideoTap({
    super.key,
    required this.video,
    required this.child,
    this.startPositionMs,
  });
  final int? startPositionMs;
  final VideoItem video;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (_) {
      if (Scrollable.maybeOf(context)?.position.isScrollingNotifier.value ==
          true) {
        return;
      }
      ref.read(playerProvider.notifier).prefetchPointerDown(video);
    },
    child: InkWell(
      onTap: () =>
          openWatch(context, ref, video, startPositionMs: startPositionMs),
      child: child,
    ),
  );
}

class LibraryThumbnail extends StatelessWidget {
  const LibraryThumbnail({
    super.key,
    this.url,
    this.badge,
    this.fallback = KtuberIcons.play,
    this.progress,
  });
  final String? url;
  final String? badge;
  final IconData fallback;
  final Widget? progress;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final placeholder = Icon(fallback, size: 30, color: p.inkSecondary);
    return ClipRRect(
      borderRadius: YtTheme.smallThumbRadius,
      child: ColoredBox(
        color: p.surfaceTonal,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url?.isNotEmpty == true)
              CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                memCacheWidth: 480,
                errorWidget: (_, _, _) => placeholder,
              )
            else
              placeholder,
            if (badge?.isNotEmpty == true)
              Positioned(
                right: 5,
                bottom: 6,
                left: 5,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xD6141417),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Text(
                      badge!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mediaDigits.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            if (progress != null)
              Positioned(left: 0, right: 0, bottom: 0, child: progress!),
          ],
        ),
      ),
    );
  }
}

class LibraryMediaRow extends StatelessWidget {
  const LibraryMediaRow({
    super.key,
    required this.title,
    required this.author,
    required this.thumbnail,
    this.detail,
  });
  final String title;
  final String author;
  final Widget thumbnail;
  final String? detail;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth * .50).clamp(0.0, 148.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: width, height: width * 84 / 148, child: thumbnail),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.inkPrimary,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                      height: 1.28,
                    ),
                  ),
                  if (author.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.inkSecondary, fontSize: 12),
                      ),
                    ),
                  if (detail != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        detail!,
                        style: mediaDigits.copyWith(color: p.inkSecondary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
