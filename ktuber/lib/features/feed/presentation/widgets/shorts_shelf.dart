import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/player/pip_controller.dart';
import '../../../../core/navigation/deep_link_handler.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';

class ShortsShelf extends ConsumerWidget {
  final List<VideoItem> videos;
  const ShortsShelf({super.key, required this.videos});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Text(
            'Shorts',
            style: YtTheme.sectionTitle.copyWith(
              fontSize: 19,
              color: p.inkPrimary,
            ),
          ),
        ),
        SizedBox(
          height: 240,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            itemExtent: 148,
            itemCount: videos.length,
            itemBuilder: (_, i) {
              final video = videos[i];
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ClipRRect(
                  borderRadius: YtTheme.thumbRadius,
                  child: ColoredBox(
                    color: p.surfaceTonal,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (video.thumbnailUrl.isNotEmpty)
                          CachedNetworkImage(
                            imageUrl: video.thumbnailUrl,
                            memCacheWidth:
                                (140 * MediaQuery.devicePixelRatioOf(context))
                                    .round()
                                    .clamp(160, 640),
                            fit: BoxFit.cover,
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            errorWidget: (_, _, _) => Center(
                              child: Icon(
                                KtuberIcons.videoFile,
                                color: p.inkDisabled,
                                size: 32,
                              ),
                            ),
                          ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [0.32, 0.70, 1.0],
                              colors: [
                                Colors.transparent,
                                Color(0x7a0b0b0e),
                                Color(0xe80b0b0e),
                              ],
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.bottomLeft,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              video.title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                                shadows: [
                                  Shadow(
                                    color: Color(0xb0000000),
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              onTap: () => ref
                                  .read(pipControllerProvider)
                                  .deepLinks
                                  .open(
                                    YouTubeLink(
                                      YouTubeLinkType.shorts,
                                      video.id,
                                      shortVideo: video,
                                    ),
                                  ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
