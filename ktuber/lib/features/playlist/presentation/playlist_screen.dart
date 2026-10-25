import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/playlist_detail.dart';
import '../../player/providers/player_provider.dart';
import '../providers/playlist_provider.dart';
import 'widgets/playlist_item_tile.dart';

class PlaylistScreen extends ConsumerWidget {
  final String? playlistId;
  final PlaylistDetail? initialPlaylist;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffle;

  const PlaylistScreen({
    super.key,
    this.playlistId,
    this.initialPlaylist,
    this.onPlayAll,
    this.onShuffle,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final effectivePlaylist = initialPlaylist ??
        (playlistId != null ? ref.watch(playlistProvider(playlistId!)).playlist : null);

    if (effectivePlaylist == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF0F0F0F),
        body: Center(
          child: CircularProgressIndicator(color: Colors.redAccent),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: Text(
          effectivePlaylist.title,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
      ),
      body: CustomScrollView(
        slivers: [
          // Header section
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Playlist Cover
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 120,
                          height: 120,
                          color: Colors.white12,
                          child: effectivePlaylist.thumbnailUrl != null
                              ? CachedNetworkImage(
                                  imageUrl: effectivePlaylist.thumbnailUrl!,
                                  fit: BoxFit.cover,
                                  errorWidget: (context, url, error) => const Icon(
                                    Icons.playlist_play_rounded,
                                    color: Colors.white24,
                                    size: 48,
                                  ),
                                )
                              : const Icon(Icons.playlist_play_rounded, color: Colors.white24, size: 48),
                        ),
                      ),
                      const SizedBox(width: 16),
                      // Playlist Info
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              effectivePlaylist.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              effectivePlaylist.author,
                              style: const TextStyle(color: Colors.white70, fontSize: 14),
                            ),
                            if (effectivePlaylist.videoCountText != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                effectivePlaylist.videoCountText!,
                                style: const TextStyle(color: Colors.white38, fontSize: 12),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Play All & Shuffle action row
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () {
                            if (onPlayAll != null) {
                              onPlayAll!();
                            } else if (effectivePlaylist.videos.isNotEmpty) {
                              ref.read(playerProvider.notifier).playVideo(effectivePlaylist.videos.first);
                            }
                          },
                          icon: const Icon(Icons.play_arrow_rounded, color: Colors.black),
                          label: const Text('Phát tất cả', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            if (onShuffle != null) {
                              onShuffle!();
                            } else if (effectivePlaylist.videos.isNotEmpty) {
                              final list = List.of(effectivePlaylist.videos)..shuffle();
                              ref.read(playerProvider.notifier).playVideo(list.first);
                            }
                          },
                          icon: const Icon(Icons.shuffle_rounded, color: Colors.white),
                          label: const Text('Phát xáo trộn', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.white24),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(
            child: Divider(color: Colors.white12, height: 1),
          ),

          // Videos list
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final video = effectivePlaylist.videos[index];
                return PlaylistItemTile(
                  index: index + 1,
                  video: video,
                  onTap: () {
                    ref.read(playerProvider.notifier).playVideo(video);
                  },
                );
              },
              childCount: effectivePlaylist.videos.length,
            ),
          ),
        ],
      ),
    );
  }
}
