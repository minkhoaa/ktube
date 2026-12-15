import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/video_item.dart';
import 'save_to_playlist_bottom_sheet.dart';

class PlaylistItemTile extends StatelessWidget {
  final int index;
  final VideoItem video;
  final VoidCallback onTap;
  final VoidCallback? onPointerDown;
  final VoidCallback? onRemove;
  final ValueChanged<int>? onMove;
  final bool isLast;

  const PlaylistItemTile({
    super.key,
    required this.index,
    required this.video,
    required this.onTap,
    this.onPointerDown,
    this.onRemove,
    this.onMove,
    this.isLast = false,
  });

  Future<void> _more(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: const Color(0xff212121),
      builder: (sheet) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            if (onMove != null && index > 1)
              ListTile(
                title: const Text('Di chuyển lên'),
                leading: const Icon(Icons.arrow_upward),
                onTap: () => Navigator.pop(sheet, 'up'),
              ),
            if (onMove != null && !isLast)
              ListTile(
                title: const Text('Di chuyển xuống'),
                leading: const Icon(Icons.arrow_downward),
                onTap: () => Navigator.pop(sheet, 'down'),
              ),
            if (onRemove != null)
              ListTile(
                title: const Text('Xóa khỏi danh sách phát'),
                leading: const Icon(Icons.playlist_remove),
                onTap: () => Navigator.pop(sheet, 'remove'),
              ),
            ListTile(
              title: const Text('Lưu vào danh sách phát'),
              leading: const Icon(Icons.playlist_add),
              onTap: () => Navigator.pop(sheet, 'save'),
            ),
            ListTile(
              title: const Text('Sao chép đường liên kết'),
              leading: const Icon(Icons.link_rounded),
              onTap: () => Navigator.pop(sheet, 'copy'),
            ),
          ],
        ),
      ),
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
    const primary = Color(0xfff1f1f1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                borderRadius: BorderRadius.circular(8),
                child: _TrackLayout(
                  thumbnail: Semantics(
                    label: 'Video $index',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 128,
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(
                                color: const Color(0xff212121),
                                child: video.thumbnailUrl.isNotEmpty
                                    ? CachedNetworkImage(
                                        imageUrl: video.thumbnailUrl,
                                        fit: BoxFit.cover,
                                        errorWidget: (_, _, _) => const Icon(
                                          Icons.video_library_rounded,
                                          color: Colors.white24,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.video_library_rounded,
                                        color: Colors.white24,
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
                        style: const TextStyle(
                          color: primary,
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
                        style: const TextStyle(
                          color: Color(0xffaaaaaa),
                          fontSize: 12,
                        ),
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
              icon: const Icon(Icons.more_vert, color: primary, size: 20),
              onPressed: () => _more(context),
            ),
        ],
      ),
    );
  }
}

class _TrackLayout extends StatelessWidget {
  const _TrackLayout({required this.thumbnail, required this.metadata});

  final Widget thumbnail;
  final Widget metadata;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // The overflow menu and safe insets already consumed their share.
        // Stack rather than leaving less than 72dp for title and author.
        if (constraints.maxWidth < 128 + 10 + 72) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [thumbnail, metadata],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            thumbnail,
            Expanded(child: metadata),
          ],
        );
      },
    );
  }
}
