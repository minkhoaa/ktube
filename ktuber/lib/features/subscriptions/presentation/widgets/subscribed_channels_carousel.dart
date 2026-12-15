import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';

class SubscribedChannelsCarousel extends StatelessWidget {
  final List<SubscribedChannel> channels;
  final ValueChanged<SubscribedChannel> onChannelTap;

  const SubscribedChannelsCarousel({
    super.key,
    required this.channels,
    required this.onChannelTap,
  });

  @override
  Widget build(BuildContext context) {
    if (channels.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: 84 + MediaQuery.textScalerOf(context).scale(11) * 1.4,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: channels.length,
        separatorBuilder: (context, index) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final ch = channels[index];
          return Semantics(
            button: true,
            label: ch.hasNewVideos ? 'Có video mới' : null,
            child: InkWell(
              borderRadius: BorderRadius.circular(30),
              onTap: () => onChannelTap(ch),
              child: SizedBox(
                width: 64,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      children: [
                        CircleAvatar(
                          radius: 27,
                          backgroundColor: Colors.white12,
                          onForegroundImageError:
                              ch.avatarUrl?.isNotEmpty == true
                              ? (_, _) {}
                              : null,
                          foregroundImage: ch.avatarUrl?.isNotEmpty == true
                              ? CachedNetworkImageProvider(ch.avatarUrl!)
                              : null,
                          child: const Icon(
                            Icons.person,
                            color: Colors.white70,
                            size: 28,
                          ),
                        ),
                        if (ch.hasNewVideos)
                          Positioned(
                            right: 2,
                            bottom: 2,
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: const Color(0xff3ea6ff),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: const Color(0xFF0F0F0F),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      ch.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 11,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
