import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/search_result_item.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';
import '../../../channel/presentation/channel_screen.dart';
import '../../../player/presentation/watch_navigation.dart';
import '../../../playlist/presentation/playlist_screen.dart';
import '../../../subscriptions/providers/subscriptions_provider.dart';

class DiscoveryResultCard extends ConsumerWidget {
  final SearchResultItem item;
  const DiscoveryResultCard({super.key, required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channel = item.type == SearchResultType.channel;
    final short = item.type == SearchResultType.short;
    final subscribed =
        channel &&
        ref.watch(
          localSubscribedIdsProvider.select((ids) => ids.contains(item.id)),
        );
    final image = item.thumbnailUrl.isEmpty
        ? const Icon(Icons.image_outlined)
        : CachedNetworkImage(
            imageUrl: item.thumbnailUrl,
            fit: BoxFit.cover,
            errorWidget: (_, _, _) =>
                const Icon(Icons.image_not_supported_outlined),
          );
    return InkWell(
      onTap: () {
        if (short) {
          openWatch(context, ref, item.video!);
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
              ClipOval(child: SizedBox.square(dimension: 72, child: image))
            else
              SizedBox(
                height: short ? 146 : 78,
                width: short ? 86 : 124,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (!short)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: Colors.grey,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    Padding(
                      padding: EdgeInsets.only(top: short ? 0 : 5),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: image,
                      ),
                    ),
                    Positioned(
                      bottom: 4,
                      right: 4,
                      left: 4,
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: ColoredBox(
                          color: Colors.black87,
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!short)
                                  const Icon(
                                    Icons.playlist_play,
                                    size: 17,
                                    color: Colors.white,
                                  ),
                                Flexible(
                                  child: Text(
                                    short
                                        ? 'Shorts'
                                        : item.videoCount ?? 'Danh sách phát',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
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
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (item.subtitle.isNotEmpty)
                    Text(
                      item.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (channel)
                    FilledButton.tonal(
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
                      child: Text(subscribed ? 'Đã đăng ký' : 'Đăng ký'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
