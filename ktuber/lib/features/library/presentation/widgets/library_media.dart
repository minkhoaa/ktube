import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/video_item.dart';
import '../../../player/presentation/watch_navigation.dart';
import '../../../player/providers/player_provider.dart';

const libraryMuted = Color(0xFFAAAAAA);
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
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(day.day)}/${two(day.month)}/${day.year}';
}

void openWatchedVideo(BuildContext context, WidgetRef ref, VideoItem video) {
  openWatch(context, ref, video);
}

/// Do not prefetch on a trailing remove button or during a scrolling fling.
class WatchedVideoTap extends ConsumerWidget {
  const WatchedVideoTap({super.key, required this.video, required this.child});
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
      ref.read(playerProvider.notifier).prefetchPointerDown(video.id);
    },
    child: InkWell(
      onTap: () => openWatchedVideo(context, ref, video),
      child: child,
    ),
  );
}

class LibraryThumbnail extends StatelessWidget {
  const LibraryThumbnail({
    super.key,
    this.url,
    this.badge,
    this.fallback = Icons.play_arrow_rounded,
    this.progress,
  });
  final String? url;
  final String? badge;
  final IconData fallback;
  final Widget? progress;
  @override
  Widget build(BuildContext context) {
    final placeholder = Icon(fallback, size: 30, color: libraryMuted);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: const Color(0xFF212121),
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
                      color: const Color(0xD1000000),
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Reserve room for text beside the separate 48dp menu on small phones.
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
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                    height: 1.28,
                    color: Color(0xfff1f1f1),
                  ),
                ),
                if (author.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: libraryMuted, fontSize: 12),
                    ),
                  ),
                if (detail != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(detail!, style: mediaDigits),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
