import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
import 'save_to_playlist_bottom_sheet.dart';

class PlaylistItemTile extends StatelessWidget {
  final int index;
  final VideoItem video;
  final VoidCallback onTap;
  final VoidCallback? onPointerDown;
  final VoidCallback? onRemove;
  final ValueChanged<int>? onMove;
  final bool isLast;
  final Widget? dragHandle;

  const PlaylistItemTile({
    super.key,
    required this.index,
    required this.video,
    required this.onTap,
    this.onPointerDown,
    this.onRemove,
    this.onMove,
    this.isLast = false,
    this.dragHandle,
  });

  Future<void> _showPlaylistItemActions(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) {
        final p = sheet.palette;
        final items = [
          if (onMove != null && index > 1)
            ('Di chuyển lên', KtuberIcons.arrowUp, 'up'),
          if (onMove != null && !isLast)
            ('Di chuyển xuống', KtuberIcons.arrowDown, 'down'),
          if (onRemove != null)
            ('Xóa khỏi danh sách phát', KtuberIcons.playlistRemove, 'remove'),
          ('Lưu vào danh sách phát', KtuberIcons.playlistAdd, 'save'),
          ('Sao chép đường liên kết', KtuberIcons.link, 'copy'),
        ];
        return KtuberBottomSheetFrame(
          padding: const EdgeInsets.only(bottom: 12),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 56,
                      endIndent: 20,
                      color: p.hairline,
                    ),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text(
                      items[i].$1,
                      style: TextStyle(color: p.inkPrimary),
                    ),
                    leading: Icon(items[i].$2, color: p.inkPrimary),
                    onTap: () => Navigator.pop(sheet, items[i].$3),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (!context.mounted) return;
    if (choice == 'remove') onRemove?.call();
    if (choice == 'up' || choice == 'down') {
      onMove?.call(choice == 'up' ? -1 : 1);
    }
    if (choice == 'save') {
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) =>
            SaveToPlaylistBottomSheet(videoId: video.id, video: video),
      );
    } else if (choice == 'copy') {
      final messenger = ScaffoldMessenger.of(context);
      try {
        final link = Uri.https('www.youtube.com', '/watch', {'v': video.id});
        await Clipboard.setData(ClipboardData(text: link.toString()));
        if (context.mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Đã sao chép đường liên kết')),
          );
        }
      } on PlatformException {
        if (context.mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Không thể sao chép đường liên kết')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?dragHandle,
          Expanded(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: onPointerDown == null
                  ? null
                  : (_) {
                      if (Scrollable.maybeOf(
                            context,
                          )?.position.isScrollingNotifier.value !=
                          true) {
                        onPointerDown!();
                      }
                    },
              child: InkWell(
                onTap: onTap,
                borderRadius: YtTheme.smallThumbRadius,
                child: _TrackLayout(
                  thumbnail: (width) => Semantics(
                    label: 'Video $index',
                    child: ClipRRect(
                      borderRadius: YtTheme.smallThumbRadius,
                      child: SizedBox(
                        width: width,
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(
                                color: p.surfaceTonal,
                                child: video.thumbnailUrl.isNotEmpty
                                    ? CachedNetworkImage(
                                        imageUrl: video.thumbnailUrl,
                                        memCacheWidth: width > 0
                                            ? (width * dpr).ceil()
                                            : null,
                                        fit: BoxFit.cover,
                                        errorWidget: (_, _, _) => Icon(
                                          KtuberIcons.videoFile,
                                          color: p.inkSecondary,
                                        ),
                                      )
                                    : Icon(
                                        KtuberIcons.videoFile,
                                        color: p.inkSecondary,
                                      ),
                              ),
                              if (video.duration.isNotEmpty)
                                Positioned(
                                  left: 4,
                                  bottom: 4,
                                  right: 4,
                                  child: Align(
                                    alignment: Alignment.bottomRight,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black87,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        video.duration,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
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
                  metadata: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.inkPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        video.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.inkSecondary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (video.id.isNotEmpty)
            IconButton(
              tooltip: 'Tùy chọn cho ${video.title}',
              icon: Icon(KtuberIcons.moreVert, color: p.inkPrimary, size: 20),
              onPressed: () => _showPlaylistItemActions(context),
            ),
        ],
      ),
    );
  }
}

class _TrackLayout extends StatelessWidget {
  const _TrackLayout({required this.thumbnail, required this.metadata});

  static const _thumbnailWidth = 128.0;

  final Widget Function(double width) thumbnail;
  final Widget metadata;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < _thumbnailWidth + 10 + 72) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [thumbnail(constraints.maxWidth), metadata],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            thumbnail(_thumbnailWidth),
            Expanded(child: metadata),
          ],
        );
      },
    );
  }
}
