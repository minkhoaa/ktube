import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/playlist_detail.dart';
import '../../../../core/innertube/models/user_playlist.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../providers/user_playlists_provider.dart';
import '../../history/providers/history_provider.dart';
import '../../player/providers/player_provider.dart';
import '../providers/playlist_provider.dart';
import 'widgets/playlist_item_tile.dart';

class PlaylistScreen extends ConsumerWidget {
  final String? playlistId;
  final String? localPlaylistId;
  final PlaylistDetail? initialPlaylist;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffle;

  const PlaylistScreen({
    super.key,
    this.playlistId,
    this.localPlaylistId,
    this.initialPlaylist,
    this.onPlayAll,
    this.onShuffle,
  });

  factory PlaylistScreen.local(
    UserPlaylist list,
    Map<String, VideoItem> history,
  ) => PlaylistScreen(
    localPlaylistId: list.id,
    initialPlaylist: localDetail(list, history),
  );

  static PlaylistDetail localDetail(
    UserPlaylist list,
    Map<String, VideoItem> history,
  ) {
    VideoItem? savedVideo(String id) => list.entries[id] ?? history[id];
    return PlaylistDetail(
      id: list.id,
      title: list.title,
      author: 'Trên thiết bị',
      thumbnailUrl: list.videoIds.isEmpty
          ? null
          : savedVideo(list.videoIds.first)?.thumbnailUrl,
      videoCountText: '${list.videoCount} video',
      videos: [
        for (final id in list.videoIds)
          savedVideo(id) ??
              VideoItem(
                id: id,
                title: 'Video · $id',
                author: '',
                duration: '',
                thumbnailUrl: '',
              ),
      ],
    );
  }

  static void play(
    WidgetRef ref,
    PlaylistDetail list, {
    int index = 0,
    bool shuffle = false,
  }) {
    ref
        .read(playerProvider.notifier)
        .playPlaylist(
          list.videos,
          startIndex: index,
          shuffle: shuffle,
          title: list.title,
        );
    ref.read(playerExpandedProvider.notifier).state = true;
  }

  Future<void> _manage(
    BuildContext context,
    WidgetRef ref,
    UserPlaylist list,
    bool delete,
  ) async {
    var title = list.title;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(delete ? 'Xóa danh sách phát?' : 'Đổi tên danh sách phát'),
        content: delete
            ? Text(list.title)
            : TextFormField(
                autofocus: true,
                initialValue: title,
                onChanged: (value) => title = value.trim(),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () {
              if (delete || title.isNotEmpty) Navigator.pop(dialog, true);
            },
            child: Text(delete ? 'Xóa' : 'Lưu'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final notifier = ref.read(userPlaylistsProvider.notifier);
    await _edit(context, () async {
      if (delete) {
        await notifier.deletePlaylist(list.id);
        if (context.mounted) Navigator.maybePop(context);
      } else {
        await notifier.renamePlaylist(list.id, title);
      }
    });
  }

  Future<void> _edit(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể cập nhật danh sách phát.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = initialPlaylist == null && playlistId != null
        ? ref.watch(playlistProvider(playlistId!))
        : null;
    final local = localPlaylistId == null
        ? null
        : ref
              .watch(userPlaylistsProvider)
              .where((list) => list.id == localPlaylistId)
              .firstOrNull;
    final effectivePlaylist = local == null
        ? initialPlaylist ?? source?.playlist
        : localDetail(local, {
            for (final item in ref.watch(historyProvider).items)
              item.video.id: item.video,
          });
    const background = Color(0xff0f0f0f);
    const primary = Color(0xfff1f1f1);
    final topBar = AppBar(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      actions: [
        if (local != null && !local.isDefault)
          PopupMenuButton<bool>(
            tooltip: 'Quản lý danh sách phát',
            onSelected: (delete) => _manage(context, ref, local, delete),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: false,
                child: Text('Đổi tên danh sách phát'),
              ),
              PopupMenuItem(value: true, child: Text('Xóa danh sách phát')),
            ],
          ),
      ],
      title: Text(
        effectivePlaylist?.title ?? 'Danh sách phát',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: primary, fontSize: 16),
      ),
    );
    if (effectivePlaylist == null) {
      return Scaffold(
        backgroundColor: background,
        appBar: topBar,
        body: Center(
          child: source == null
              ? const Text('Không tìm thấy danh sách phát')
              : source.isLoading
              ? const CircularProgressIndicator(color: Color(0xffff0033))
              : TextButton(
                  onPressed: () => ref
                      .read(playlistProvider(playlistId!).notifier)
                      .loadPlaylist(playlistId!),
                  child: const Text('Tải lại danh sách phát'),
                ),
        ),
      );
    }
    final videos = effectivePlaylist.videos;
    final thumbnail = effectivePlaylist.thumbnailUrl;
    final metadata = [
      effectivePlaylist.author,
      ?effectivePlaylist.videoCountText,
    ].where((e) => e.trim().isNotEmpty).join(' · ');
    Widget action(
      String label,
      IconData icon,
      VoidCallback? activate, {
      required bool primaryAction,
    }) {
      return Expanded(
        child: FilledButton(
          onPressed: activate,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            minimumSize: const Size(44, 48),
            shape: const StadiumBorder(),
            foregroundColor: primaryAction ? background : primary,
            backgroundColor: primaryAction ? primary : const Color(0xff272727),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 4),
              Flexible(child: Text(label, textAlign: TextAlign.center)),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: background,
      appBar: topBar,
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xff292932), background],
                  ),
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 400),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: AspectRatio(
                                aspectRatio: 16 / 9,
                                child: ColoredBox(
                                  color: const Color(0xff212121),
                                  child:
                                      thumbnail != null && thumbnail.isNotEmpty
                                      ? CachedNetworkImage(
                                          imageUrl: thumbnail,
                                          fit: BoxFit.cover,
                                          errorWidget: (_, _, _) => const Icon(
                                            Icons.playlist_play_rounded,
                                            color: Colors.white54,
                                            size: 48,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.playlist_play_rounded,
                                          color: Colors.white54,
                                          size: 48,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          effectivePlaylist.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: primary,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            height: 1.25,
                          ),
                        ),
                        if (metadata.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            metadata,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xffaaaaaa),
                              fontSize: 13,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              action(
                                'Phát tất cả',
                                Icons.play_arrow_rounded,
                                onPlayAll ??
                                    (videos.isEmpty
                                        ? null
                                        : () => play(ref, effectivePlaylist)),
                                primaryAction: true,
                              ),
                              const SizedBox(width: 10),
                              action(
                                'Trộn bài',
                                Icons.shuffle_rounded,
                                onShuffle ??
                                    (videos.isEmpty
                                        ? null
                                        : () => play(
                                            ref,
                                            effectivePlaylist,
                                            shuffle: true,
                                          )),
                                primaryAction: false,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (videos.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Danh sách phát chưa có video.',
                    style: TextStyle(color: Color(0xffaaaaaa)),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            // Videos list
            SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final video = effectivePlaylist.videos[index];
                return PlaylistItemTile(
                  key: ValueKey((video.id, index)),
                  index: index + 1,
                  onRemove: local == null
                      ? null
                      : () => _edit(
                          context,
                          () => ref
                              .read(userPlaylistsProvider.notifier)
                              .removeVideoFromPlaylist(local.id, video.id),
                        ),
                  onMove: local == null
                      ? null
                      : (offset) => _edit(
                          context,
                          () => ref
                              .read(userPlaylistsProvider.notifier)
                              .reorderVideos(local.id, index, index + offset),
                        ),
                  isLast: index == videos.length - 1,
                  video: video,
                  onPointerDown: () {
                    ref
                        .read(playerProvider.notifier)
                        .prefetchPointerDown(video.id);
                  },
                  onTap: () {
                    play(ref, effectivePlaylist, index: index);
                  },
                );
              }, childCount: effectivePlaylist.videos.length),
            ),
          ],
        ),
      ),
    );
  }
}
