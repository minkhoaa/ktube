import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/search_result_item.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../channel/presentation/channel_screen.dart';
import '../../../player/presentation/watch_navigation.dart';
import '../../../playlist/presentation/playlist_screen.dart';
import '../../../subscriptions/providers/subscriptions_provider.dart';

class DiscoveryResultCard extends ConsumerWidget {
  final SearchResultItem item;
  const DiscoveryResultCard({super.key, required this.item, this.onOpenShort});
  final VoidCallback? onOpenShort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final channel = item.type == SearchResultType.channel;
    final short = item.type == SearchResultType.short;
    final imageWidth = channel ? 72.0 : (short ? 86.0 : 124.0);
    final subscribed =
        channel &&
        ref.watch(
          localSubscribedIdsProvider.select((ids) => ids.contains(item.id)),
        );
    final image = item.thumbnailUrl.isEmpty
        ? ColoredBox(
            color: p.surfaceTonal,
            child: Center(
              child: Icon(KtuberIcons.image, color: p.inkDisabled, size: 24),
            ),
          )
        : CachedNetworkImage(
            imageUrl: item.thumbnailUrl,
            memCacheWidth: (imageWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil(),
            fit: BoxFit.cover,
            errorWidget: (_, _, _) => ColoredBox(
              color: p.surfaceTonal,
              child: Center(
                child: Icon(
                  KtuberIcons.imageBroken,
                  color: p.inkDisabled,
                  size: 24,
                ),
              ),
            ),
          );
    return InkWell(
      onTap: () {
        if (short) {
          if (onOpenShort != null) {
            onOpenShort!();
          } else if (item.video case final video?) {
            openWatch(context, ref, video);
          }
        } else {
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => channel
                  ? ChannelScreen(channelId: item.id)
                  : PlaylistScreen(playlistId: item.id),
            ),
          );
        }
      },
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            if (channel)
              ClipOval(
                child: SizedBox.square(dimension: imageWidth, child: image),
              )
            else
              SizedBox(
                height: short ? 146 : 78,
                width: imageWidth,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (!short)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: p.surfaceTonal,
                          borderRadius: YtTheme.smallThumbRadius,
                        ),
                      ),
                    Padding(
                      padding: EdgeInsets.only(top: short ? 0 : 5),
                      child: ClipRRect(
                        borderRadius: YtTheme.smallThumbRadius,
                        child: image,
                      ),
                    ),
                    Positioned(
                      bottom: 4,
                      right: 4,
                      left: 4,
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: KtuberMediaBadge(
                          icon: short ? null : KtuberIcons.playlistPlay,
                          label: short
                              ? 'Shorts'
                              : item.videoCount ?? 'Danh sách phát',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: p.inkPrimary,
                    ),
                  ),
                  if (item.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      item.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: p.inkSecondary),
                    ),
                  ],
                  if (channel) ...[
                    const SizedBox(height: 8),
                    KtuberPillButton(
                      label: subscribed ? 'Đã đăng ký' : 'Đăng ký',
                      variant: subscribed
                          ? KtuberPillStyle.tonal
                          : KtuberPillStyle.primary,
                      minHeight: 40,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      onPressed: () async {
                        try {
                          await ref
                              .read(localSubscribedIdsProvider.notifier)
                              .toggleSubscribe(
                                SubscribedChannel(
                                  channelId: item.id,
                                  title: item.title,
                                  avatarUrl: item.thumbnailUrl,
                                ),
                              );
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  e is SubscriptionSyncException
                                      ? e.toString()
                                      : 'Không thể cập nhật đăng ký.',
                                ),
                              ),
                            );
                          }
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
