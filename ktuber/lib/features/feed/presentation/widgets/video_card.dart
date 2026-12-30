import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../../core/player/system_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/theme/dock_snackbar.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../player/presentation/widgets/download_quality_dialog.dart';
import '../../../playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import '../../../playlist/providers/user_playlists_provider.dart';

import '../../../history/providers/history_provider.dart';
import '../../../channel/presentation/channel_screen.dart';
import '../../../player/presentation/widgets/queue_bottom_sheet.dart';
import '../../providers/feed_provider.dart';

enum _Action {
  watchLater,
  save,
  download,
  share,
  next,
  queue,
  channel,
  hide,
  dontRecommend,
}

class VideoCard extends StatelessWidget {
  final VideoItem video;
  final VoidCallback onTap;
  final VoidCallback? onPointerDown;
  final VoidCallback? onMore;
  final VoidCallback Function(Future<void> undoUntil)? onHide;
  final VoidCallback Function(Future<void> undoUntil)? onDontRecommend;

  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.onPointerDown,
    this.onMore,
    this.onHide,
    this.onDontRecommend,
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
    VoidCallback Function(Future<void> undoUntil)? onHide,
    VoidCallback Function(Future<void> undoUntil)? onDontRecommend,
  }) async {
    final action = await showModalBottomSheet<_Action>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = ctx.palette;
        final items = [
          (_Action.watchLater, KtuberIcons.watchLater, 'Lưu vào Xem sau'),
          (_Action.save, KtuberIcons.playlistAdd, 'Lưu vào danh sách phát'),
          (_Action.download, KtuberIcons.download, 'Tải xuống'),
          (_Action.share, KtuberIcons.share, 'Chia sẻ'),
          (_Action.next, KtuberIcons.playlistPlay, 'Phát tiếp theo'),
          (_Action.queue, KtuberIcons.queue, 'Thêm vào danh sách chờ'),
          if (video.channelId?.isNotEmpty == true)
            (_Action.channel, KtuberIcons.account, 'Đi tới kênh'),
          if (onHide != null)
            (_Action.hide, KtuberIcons.notInterested, 'Không quan tâm'),
          if (onDontRecommend != null &&
              video.dontRecommendChannelFeedbackToken?.isNotEmpty == true)
            (
              _Action.dontRecommend,
              KtuberIcons.dontRecommend,
              'Không đề xuất kênh này',
            ),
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
                    textColor: p.inkPrimary,
                    iconColor: p.inkPrimary,
                    leading: Icon(items[i].$2),
                    title: Text(items[i].$3),
                    onTap: () => Navigator.pop(ctx, items[i].$1),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (action == null || !context.mounted) return;
    void showFeedback(
      String message,
      VoidCallback Function(Future<void> undoUntil) hide,
    ) {
      late final VoidCallback undo;
      final closed = showDockAwareSnackBar(
        context,
        Text(message),
        action: SnackBarAction(label: 'Hoàn tác', onPressed: () => undo()),
        duration: feedFeedbackUndoWindow,
        replace: true,
      );
      undo = hide(closed.then((_) {}));
    }

    switch (action) {
      case _Action.channel:
        _openChannel(context, video);
      case _Action.hide:
        showFeedback('Đã ẩn video', onHide!);
      case _Action.dontRecommend:
        showFeedback('Đã ẩn video từ kênh này', onDontRecommend!);
      case _Action.next:
      case _Action.queue:
        enqueueVideo(context, video, next: action == _Action.next);
      case _Action.watchLater:
        var message = 'Đã lưu vào Xem sau';
        try {
          await ProviderScope.containerOf(context, listen: false)
              .read(userPlaylistsProvider.notifier)
              .addVideoToPlaylist('watch_later', video.id, video: video);
        } catch (_) {
          message = 'Không thể lưu vào Xem sau. Vui lòng thử lại.';
        }
        if (context.mounted) showDockAwareSnackBar(context, Text(message));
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
        await showDownloadDialog(context, video);
      case _Action.share:
        try {
          if (await shareText(
            'https://youtu.be/${Uri.encodeComponent(video.id)}',
            subject: video.title,
          )) {
            return;
          }
          if (context.mounted) {
            showDockAwareSnackBar(
              context,
              const Text('Đã sao chép liên kết video'),
            );
          }
        } catch (_) {
          if (context.mounted) {
            showDockAwareSnackBar(
              context,
              const Text('Không thể sao chép liên kết.'),
            );
          }
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final channelTap = video.channelId?.isNotEmpty == true
        ? () => _openChannel(context, video)
        : null;
    final largeText = MediaQuery.textScalerOf(context).scale(12.5) > 12.5;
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
                warm(
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: YtTheme.thumbRadius,
                        boxShadow: [
                          BoxShadow(
                            color: p.ambientShadow,
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: YtTheme.thumbRadius,
                        child: _Thumbnail(
                          video: video,
                          width: (constraints.maxWidth - 24).clamp(
                            0.0,
                            double.infinity,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        label: channelTap == null ? null : video.author,
                        button: channelTap != null,
                        child: InkWell(
                          onTap: channelTap,
                          child: SizedBox(
                            width: 48,
                            height: channelTap == null ? 36 : 48,
                            child: Align(
                              alignment: AlignmentDirectional.topStart,
                              child: _Avatar(video: video),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            warm(
                              Text(
                                video.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                  height: 1.28,
                                  letterSpacing: -0.15,
                                  color: p.inkPrimary,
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
                                    color: p.inkSecondary,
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
            top:
                ((constraints.maxWidth - 24).clamp(0.0, double.infinity)) *
                    9 /
                    16 +
                10,
            child: IconButton(
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              icon: Icon(KtuberIcons.moreVert, size: 20, color: p.inkSecondary),
              tooltip: 'Thao tác khác',
              onPressed:
                  onMore ??
                  () => showActions(
                    context,
                    video,
                    onHide: onHide,
                    onDontRecommend: onDontRecommend,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumbnail extends ConsumerWidget {
  const _Thumbnail({required this.video, required this.width});

  final VideoItem video;
  final double width;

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
      child: Icon(KtuberIcons.videoFile, color: p.inkDisabled, size: 36),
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
                    .clamp(160, 1280),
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

class _Avatar extends StatelessWidget {
  const _Avatar({required this.video});

  final VideoItem video;

  static const _tints = [
    Color(0xFF3E4438),
    Color(0xFF3A3E4A),
    Color(0xFF47443B),
    Color(0xFF384448),
    Color(0xFF443D46),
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
                  fadeInDuration: Duration.zero,
                  fadeOutDuration: Duration.zero,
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
