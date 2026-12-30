import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/player/viewport_idle_prefetcher.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';

import 'queue_bottom_sheet.dart';
import '../../../feed/presentation/widgets/pagination.dart';

enum _VideoAction { save, copyLink, next, queue }

class RelatedVideoTile extends StatelessWidget {
  final VideoItem item;
  final VoidCallback onTap;
  final VoidCallback? onPointerDown;
  final VoidCallback? onMore;

  const RelatedVideoTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onPointerDown,
    this.onMore,
  });

  Future<void> _handleAction(BuildContext context, _VideoAction action) async {
    if (action == _VideoAction.next || action == _VideoAction.queue) {
      enqueueVideo(context, item, next: action == _VideoAction.next);
      return;
    }
    if (action == _VideoAction.save) {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) =>
            SaveToPlaylistBottomSheet(videoId: item.id, video: item),
      );
      return;
    }
    String status = 'Đã sao chép liên kết video';
    try {
      await Clipboard.setData(
        ClipboardData(text: 'https://youtu.be/${Uri.encodeComponent(item.id)}'),
      );
    } on PlatformException {
      status = 'Không thể sao chép liên kết';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(status)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: onPointerDown == null
                ? null
                : (_) {
                    final scrollable = Scrollable.maybeOf(context);
                    if (scrollable?.position.isScrollingNotifier.value ==
                        true) {
                      return;
                    }
                    onPointerDown!();
                  },
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final thumbnailWidth = (constraints.maxWidth * .46).clamp(
                    0.0,
                    164.0,
                  );
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      SizedBox(
                        width: thumbnailWidth,
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: _thumbnail(context, thumbnailWidth),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.inkPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                height: 1.25,
                              ),
                            ),
                            Text(
                              [item.author, item.viewCount]
                                  .whereType<String>()
                                  .where((s) => s.isNotEmpty)
                                  .join(' • '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.inkSecondary,
                                fontSize: 12,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        if (item.id.isNotEmpty && onMore != null)
          IconButton(
            tooltip: 'Thao tác khác',
            onPressed: onMore,
            icon: Icon(KtuberIcons.moreVert, size: 20, color: p.inkPrimary),
          )
        else if (item.id.isNotEmpty)
          PopupMenuButton<_VideoAction>(
            tooltip: 'Tùy chọn video',
            icon: Icon(KtuberIcons.moreVert, size: 20, color: p.inkPrimary),
            color: p.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (action) => _handleAction(context, action),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _VideoAction.next,
                child: Text(
                  'Phát tiếp theo',
                  style: TextStyle(color: p.inkPrimary),
                ),
              ),
              PopupMenuItem(
                value: _VideoAction.queue,
                child: Text(
                  'Thêm vào danh sách chờ',
                  style: TextStyle(color: p.inkPrimary),
                ),
              ),
              PopupMenuItem(
                value: _VideoAction.save,
                child: Text(
                  'Lưu vào danh sách phát',
                  style: TextStyle(color: p.inkPrimary),
                ),
              ),
              PopupMenuItem(
                value: _VideoAction.copyLink,
                child: Text(
                  'Sao chép liên kết',
                  style: TextStyle(color: p.inkPrimary),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _thumbnail(BuildContext context, double width) {
    final p = context.palette;
    final placeholder = Icon(KtuberIcons.videoFile, color: p.inkDisabled);
    return ClipRRect(
      borderRadius: YtTheme.smallThumbRadius,
      child: ColoredBox(
        color: p.surfaceTonal,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (item.thumbnailUrl.isNotEmpty)
              CachedNetworkImage(
                imageUrl: item.thumbnailUrl,
                memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
                    .round()
                    .clamp(160, 1280),
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => placeholder,
              )
            else
              placeholder,
            if (item.duration.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(4),
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xd1000000),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Text(
                        item.duration,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class RelatedVideosSliverList extends StatelessWidget {
  final List<VideoItem> videos;
  final ValueChanged<VideoItem> onVideoTap;
  final ValueChanged<VideoItem>? onVideoPointerDown;
  final EdgeInsetsGeometry padding;
  final bool prefetchVisible;

  const RelatedVideosSliverList({
    super.key,
    required this.videos,
    required this.onVideoTap,
    this.onVideoPointerDown,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    this.prefetchVisible = false,
  });

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverPadding(
      padding: padding,
      sliver: SliverList.separated(
        itemCount: videos.length,
        separatorBuilder: (context, index) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final item = videos[index];
          final row = RelatedVideoTile(
            item: item,
            onTap: () => onVideoTap(item),
            onPointerDown: onVideoPointerDown == null
                ? null
                : () => onVideoPointerDown!(item),
          );
          return prefetchVisible
              ? ViewportPrefetchVideo(video: item, child: row)
              : row;
        },
      ),
    );
  }
}

class RelatedVideosList extends StatelessWidget {
  final List<VideoItem> videos;
  final ValueChanged<VideoItem> onVideoTap;
  final ValueChanged<VideoItem>? onVideoPointerDown;
  final EdgeInsetsGeometry padding;

  final VoidCallback? onMore;
  final bool loading;
  final String? error;
  final Widget? header;
  final bool prefetchVisible;
  const RelatedVideosList({
    this.onMore,
    this.loading = false,
    this.error,
    this.header,
    this.prefetchVisible = false,
    super.key,
    required this.videos,
    required this.onVideoTap,
    this.onVideoPointerDown,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty && onMore == null && header == null) {
      return const SizedBox.shrink();
    }
    return PageScroll(
      onMore: error == null ? onMore : null,
      child: ListView.separated(
        padding: padding,
        itemCount:
            videos.length + (header == null ? 0 : 1) + (onMore == null ? 0 : 1),
        separatorBuilder: (context, index) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          if (header != null) {
            if (index == 0) return header!;
            index--;
          }
          if (index == videos.length) {
            return PageFooter(loading: loading, error: error, onMore: onMore!);
          }
          final item = videos[index];
          final row = RelatedVideoTile(
            item: item,
            onTap: () => onVideoTap(item),
            onPointerDown: onVideoPointerDown == null
                ? null
                : () => onVideoPointerDown!(item),
          );
          return prefetchVisible
              ? ViewportPrefetchVideo(video: item, child: row)
              : row;
        },
      ),
    );
  }
}
