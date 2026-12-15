import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../../core/player/system_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/stream_manifest.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../library/providers/downloads_provider.dart';
import '../../../player/presentation/widgets/download_quality_dialog.dart';
import '../../../player/providers/player_provider.dart';
import '../../../playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';

import '../../../history/providers/history_provider.dart';
import '../../../channel/presentation/channel_screen.dart';
import '../../../player/presentation/widgets/queue_bottom_sheet.dart';

enum _Action { save, download, share, next, queue, channel, hide }

class VideoCard extends StatelessWidget {
  final VideoItem video;
  final VoidCallback onTap;
  final VoidCallback? onPointerDown;
  final VoidCallback? onMore;
  final VoidCallback Function()? onHide;

  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.onPointerDown,
    this.onMore,
    this.onHide,
  });

  static bool isLive(VideoItem video) => video.isLive;

  static void _openChannel(BuildContext context, VideoItem video) =>
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ChannelScreen(channelId: video.channelId),
        ),
      );

  static Future<void> showActions(
    BuildContext context,
    VideoItem video, {
    VoidCallback Function()? onHide,
  }) async {
    final action = await showModalBottomSheet<_Action>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF212121),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFF555555),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              for (final (option, icon, label) in [
                (_Action.save, Icons.playlist_add, 'Lưu vào danh sách phát'),
                (_Action.download, Icons.download_outlined, 'Tải xuống'),
                (_Action.share, Icons.share_outlined, 'Chia sẻ'),
                (_Action.next, Icons.playlist_play, 'Phát tiếp theo'),
                (_Action.queue, Icons.queue_music, 'Thêm vào danh sách chờ'),
                if (video.channelId?.isNotEmpty == true)
                  (
                    _Action.channel,
                    Icons.account_circle_outlined,
                    'Đi tới kênh',
                  ),
                if (onHide != null)
                  (_Action.hide, Icons.not_interested, 'Không quan tâm'),
              ])
                ListTile(
                  textColor: const Color(0xFFF1F1F1),
                  iconColor: const Color(0xFFF1F1F1),
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => Navigator.pop(ctx, option),
                ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case _Action.channel:
        _openChannel(context, video);
      case _Action.hide:
        final messenger = ScaffoldMessenger.of(context);
        final undo = onHide!();
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('Đã ẩn video'),
              action: SnackBarAction(label: 'Hoàn tác', onPressed: undo),
            ),
          );
      case _Action.next:
      case _Action.queue:
        enqueueVideo(context, video, next: action == _Action.next);
      case _Action.save:
        await showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Colors.transparent,
          builder: (_) =>
              SaveToPlaylistBottomSheet(videoId: video.id, video: video),
        );
      case _Action.download:
        await showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: const Color(0xFF212121),
          builder: (_) => _DownloadSheet(video: video),
        );
      case _Action.share:
        final messenger = ScaffoldMessenger.of(context);
        try {
          if (await shareText(
            'https://youtu.be/${Uri.encodeComponent(video.id)}',
            subject: video.title,
          )) {
            return;
          }
          if (context.mounted) {
            messenger.showSnackBar(
              const SnackBar(content: Text('Đã sao chép liên kết video')),
            );
          }
        } catch (_) {
          if (context.mounted) {
            messenger.showSnackBar(
              const SnackBar(content: Text('Không thể sao chép liên kết.')),
            );
          }
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final channelTap = video.channelId?.isNotEmpty == true
        ? () => _openChannel(context, video)
        : null;
    final largeText = MediaQuery.textScalerOf(context).scale(12.5) > 12.5;
    // Keep short age labels together on a wrapped metadata line.
    final age = video.publishedTime?.trim();
    final metadata =
        [
              video.author,
              video.viewCount,
              largeText && age != null && age.length <= 20
                  ? age.replaceAll(' ', '\u00a0')
                  : age,
            ]
            .whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .join(largeText ? ' ·\u00a0' : ' · ');
    // Only a playback target should start warming the stream.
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
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          InkWell(
            onTap: onTap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                warm(_Thumbnail(video: video)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        label: channelTap == null ? null : video.author,
                        button: channelTap != null,
                        child: InkWell(
                          onTap: channelTap,
                          child: _Avatar(video: video),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            warm(
                              Text(
                                video.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w500,
                                  fontSize: 15,
                                  height: 1.28,
                                ),
                              ),
                            ),
                            if (metadata.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              InkWell(
                                onTap: channelTap,
                                child: Text(
                                  metadata,
                                  maxLines: largeText ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 36),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            right: 0,
            top: constraints.maxWidth * 9 / 16 + 4,
            child: IconButton(
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              icon: const Icon(Icons.more_vert, size: 20),
              tooltip: 'Thao tác khác',
              onPressed:
                  onMore ?? () => showActions(context, video, onHide: onHide),
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumbnail extends ConsumerWidget {
  const _Thumbnail({required this.video});

  final VideoItem video;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
    const missing = Center(
      child: Icon(
        Icons.video_library_outlined,
        color: Colors.white24,
        size: 36,
      ),
    );
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ColoredBox(
        color: const Color(0xFF1C1C1C),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (video.thumbnailUrl.isNotEmpty)
              CachedNetworkImage(
                imageUrl: video.thumbnailUrl,
                fit: BoxFit.cover,
                fadeInDuration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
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
                  color: const Color(0xffff0033),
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
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: live
                          ? const Color(0xFFCC0000)
                          : const Color(0xD1000000),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (live) ...[
                          const Icon(
                            Icons.circle,
                            size: 6,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            badge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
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

class _Avatar extends StatelessWidget {
  const _Avatar({required this.video});

  final VideoItem video;

  static const _tints = [
    Color(0xFF8B4360),
    Color(0xFF2D6874),
    Color(0xFF725490),
    Color(0xFF46628F),
    Color(0xFF866239),
  ];

  @override
  Widget build(BuildContext context) {
    final author = video.author.trim().replaceFirst(RegExp(r'^@'), '');
    final url = video.channelAvatarUrl?.trim() ?? '';
    final fallback = ColoredBox(
      color: _tints[author.hashCode % _tints.length],
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            author.isEmpty ? '?' : author.characters.first.toUpperCase(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: 36,
          child: url.isEmpty
              ? fallback
              : CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  memCacheWidth: (36 * MediaQuery.devicePixelRatioOf(context))
                      .ceil(),
                  placeholder: (_, _) => fallback,
                  errorWidget: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}

// Resolve the manifest only while the user actually wants the download sheet.
// Dismissing the sheet cannot cause a delayed dialog over a different video.
final _manifest = FutureProvider.autoDispose.family<StreamManifest, String>(
  (ref, id) => ref.watch(innertubeClientProvider).getPlayerManifest(id),
);

class _DownloadSheet extends ConsumerWidget {
  const _DownloadSheet({required this.video});

  final VideoItem video;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final request = _manifest(video.id);
    return ref
        .watch(request)
        .when(
          loading: () => const SafeArea(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: LinearProgressIndicator(
                semanticsLabel: 'Đang tải các định dạng',
              ),
            ),
          ),
          error: (_, _) => SafeArea(
            child: ListTile(
              textColor: const Color(0xFFF1F1F1),
              title: const Text('Không thể tải danh sách định dạng.'),
              trailing: TextButton(
                onPressed: () => ref.invalidate(request),
                child: const Text('Thử lại'),
              ),
            ),
          ),
          data: (manifest) => DownloadQualityDialog(
            manifest: manifest,
            videoTitle: video.title,
            onSelectFormat: (format, isAudio) async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                final task = ref
                    .read(downloadsProvider.notifier)
                    .startDownload(
                      video: video,
                      format: format,
                      isAudioOnly: isAudio,
                    );
                messenger.showSnackBar(
                  const SnackBar(content: Text('Đã gửi yêu cầu tải xuống')),
                );
                await task;
              } catch (_) {
                if (messenger.mounted) {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Không thể tải xuống.')),
                  );
                }
              }
            },
          ),
        );
  }
}
