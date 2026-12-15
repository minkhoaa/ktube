import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/innertube/models/subscribed_channel.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../auth/presentation/google_login_webview.dart';
import '../../channel/presentation/channel_screen.dart';
import '../../feed/presentation/widgets/video_card.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../providers/subscriptions_provider.dart';
import 'widgets/subscribed_channels_carousel.dart';

class SubscriptionsScreen extends ConsumerStatefulWidget {
  const SubscriptionsScreen({super.key});
  @override
  ConsumerState<SubscriptionsScreen> createState() =>
      _SubscriptionsScreenState();
}

enum _Filter {
  all('Tất cả'),
  today('Hôm nay'),
  video('Video'),
  shorts('Shorts');

  const _Filter(this.label);
  final String label;
}

class _SubscriptionsScreenState extends ConsumerState<SubscriptionsScreen> {
  _Filter _active = _Filter.all;

  void _openChannel(SubscribedChannel channel) {
    if (channel.channelId.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Thiếu thông tin kênh.')));
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChannelScreen(channelId: channel.channelId),
      ),
    );
  }

  Future<void> _allChannels(List<SubscribedChannel> channels) async {
    final chosen = await showModalBottomSheet<SubscribedChannel>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: const Color(0xff212121),
      builder: (ctx) => SafeArea(
        top: false,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: channels.length,
          itemBuilder: (_, i) => ListTile(
            title: Text(
              channels[i].title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: channels[i].hasNewVideos
                ? const Icon(
                    Icons.circle,
                    size: 10,
                    color: Color(0xff3ea6ff),
                    semanticLabel: 'Có video mới',
                  )
                : null,
            onTap: () => Navigator.pop(ctx, channels[i]),
          ),
        ),
      ),
    );
    if (mounted && chosen != null) _openChannel(chosen);
  }

  bool _today(VideoItem item) {
    final text = item.publishedTime?.trim().toLowerCase() ?? '';
    if (text == 'hôm nay' ||
        text == 'today' ||
        text == 'vừa xong' ||
        text == 'just now') {
      return true;
    }
    final date = DateTime.tryParse(text);
    return date != null && DateUtils.isSameDay(date.toLocal(), DateTime.now());
  }

  @override
  Widget build(BuildContext context) {
    scrollToTopOnReselect(ref, 2);
    final state = ref.watch(subscriptionsProvider);
    final videos = _active == _Filter.today
        ? state.feedVideos.where(_today).toList()
        : state.feedVideos;
    return Scaffold(
      backgroundColor: const Color(0xff0f0f0f),
      appBar: AppBar(
        backgroundColor: const Color(0xff0f0f0f),
        title: const Text(
          'Kênh đăng ký',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: state.isLoading && state.feedVideos.isEmpty
            ? const Center(
                child: CircularProgressIndicator(color: Color(0xffff0033)),
              )
            : CustomScrollView(
                primary: true,
                slivers: [
                  if (state.channels.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Row(
                        children: [
                          Expanded(
                            child: SubscribedChannelsCarousel(
                              channels: state.channels,
                              onChannelTap: _openChannel,
                            ),
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 115),
                            child: Tooltip(
                              message: 'Tất cả kênh',
                              child: TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xff3ea6ff),
                                ),
                                onPressed: () => _allChannels(state.channels),
                                child: const Text('Tất cả'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!state.isAuthenticated)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.subscriptions_outlined,
                              size: 64,
                              color: Color(0xffaaaaaa),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Đăng nhập để xem video từ các kênh bạn đăng ký',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xfff1f1f1),
                                foregroundColor: const Color(0xff0f0f0f),
                              ),
                              onPressed: () async {
                                if (ModalRoute.of(context)?.isCurrent ==
                                    false) {
                                  return;
                                }
                                final success = await Navigator.of(
                                  context,
                                  rootNavigator: true,
                                ).push(
                                  MaterialPageRoute<bool>(
                                    builder: (_) => const GoogleLoginWebView(),
                                    fullscreenDialog: true,
                                  ),
                                );
                                if (mounted && success == true) {
                                  await ref
                                      .read(subscriptionsProvider.notifier)
                                      .loadSubscriptions();
                                }
                              },
                              child: const Text('Đăng nhập Google'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else ...[
                    SliverToBoxAdapter(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 0, 4, 4),
                        child: Row(
                          children: [
                            for (final filter in _Filter.values)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  showCheckmark: false,
                                  label: Text(filter.label),
                                  selected: _active == filter,
                                  selectedColor: const Color(0xfff1f1f1),
                                  backgroundColor: const Color(0xff272727),
                                  side: BorderSide.none,
                                  labelStyle: TextStyle(
                                    fontWeight: FontWeight.w500,
                                    fontSize: 13,
                                    color: _active == filter
                                        ? const Color(0xff0f0f0f)
                                        : const Color(0xfff1f1f1),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  onSelected: (_) {
                                    // VideoItem carries neither content type nor the original reel endpoint.
                                    if (filter == _Filter.video ||
                                        filter == _Filter.shorts) {
                                      ScaffoldMessenger.of(context)
                                        ..hideCurrentSnackBar()
                                        ..showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Dữ liệu hiện tại chưa phân biệt Video và Shorts.',
                                            ),
                                          ),
                                        );
                                      return;
                                    }
                                    setState(() => _active = filter);
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (videos.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            children: [
                              Text(
                                state.errorMessage != null &&
                                        state.feedVideos.isEmpty
                                    ? 'Không thể tải video.'
                                    : _active == _Filter.today
                                    ? 'Không có video ghi rõ ngày đăng là hôm nay.'
                                    : 'Chưa có video.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xffaaaaaa),
                                ),
                              ),
                              if (state.errorMessage != null &&
                                  state.feedVideos.isEmpty)
                                TextButton(
                                  onPressed: () => ref
                                      .read(subscriptionsProvider.notifier)
                                      .loadSubscriptions(),
                                  child: const Text('Thử lại'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    SliverList.builder(
                      itemCount: videos.length,
                      itemBuilder: (context, i) {
                        final video = videos[i];
                        return VideoCard(
                          video: video,
                          onPointerDown: () => ref
                              .read(playerProvider.notifier)
                              .prefetchPointerDown(video.id),
                          onTap: () {
                            openWatch(context, ref, video);
                          },
                        );
                      },
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
