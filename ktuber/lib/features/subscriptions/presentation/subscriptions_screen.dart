import 'package:flutter/material.dart';
import '../../../core/player/viewport_idle_prefetcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/innertube/models/subscribed_channel.dart';
import '../../feed/presentation/widgets/pagination.dart';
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
  shorts('Shorts'),
  live('Trực tiếp');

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

  @override
  Widget build(BuildContext context) {
    scrollToTopOnReselect(ref, 2);
    final state = ref.watch(subscriptionsProvider);
    final notifier = ref.read(subscriptionsProvider.notifier);
    final videos = state.feedVideos
        .where(
          (v) => switch (_active) {
            _Filter.today => isToday(v),
            _Filter.shorts => isShortVideo(v),
            _Filter.video => !isShortVideo(v),
            _Filter.live => v.isLive,
            _Filter.all => true,
          },
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Kênh đăng ký',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        top: false,
        child: state.isLoading && state.channels.isEmpty
            ? const Center(
                child: CircularProgressIndicator(color: Color(0xffff0033)),
              )
            : ViewportPrefetch(
                child: PageScroll(
                  onMore:
                      state.continuationToken != null &&
                          state.errorMessage == null
                      ? notifier.loadMore
                      : null,
                  child: CustomScrollView(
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
                                constraints: const BoxConstraints(
                                  maxWidth: 115,
                                ),
                                child: Tooltip(
                                  message: 'Tất cả kênh',
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor: const Color(0xff3ea6ff),
                                    ),
                                    onPressed: () =>
                                        _allChannels(state.channels),
                                    child: const Text('Tất cả'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (!state.isAuthenticated &&
                          state.channels.isEmpty &&
                          state.errorMessage == null)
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
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                    foregroundColor: Theme.of(
                                      context,
                                    ).scaffoldBackgroundColor,
                                  ),
                                  onPressed: () async {
                                    if (ModalRoute.of(context)?.isCurrent ==
                                        false) {
                                      return;
                                    }
                                    await Navigator.of(
                                      context,
                                      rootNavigator: true,
                                    ).push(
                                      MaterialPageRoute<bool>(
                                        builder: (_) =>
                                            const GoogleLoginWebView(),
                                        fullscreenDialog: true,
                                      ),
                                    );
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
                                      selectedColor: Theme.of(
                                        context,
                                      ).colorScheme.onSurface,
                                      backgroundColor: Theme.of(
                                        context,
                                      ).colorScheme.surfaceContainer,
                                      side: BorderSide.none,
                                      labelStyle: TextStyle(
                                        fontWeight: FontWeight.w500,
                                        fontSize: 13,
                                        color: _active == filter
                                            ? Theme.of(
                                                context,
                                              ).scaffoldBackgroundColor
                                            : Theme.of(
                                                context,
                                              ).colorScheme.onSurface,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      onSelected: (_) {
                                        setState(() => _active = filter);
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (state.isLoading)
                          const SliverToBoxAdapter(
                            child: LinearProgressIndicator(),
                          )
                        else if (videos.isEmpty &&
                            state.continuationToken == null)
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
                            return ViewportPrefetchVideo(
                              video: video,
                              child: VideoCard(
                                video: video,
                                onHide: () => notifier.hide(video),
                                onPointerDown: () => ref
                                    .read(playerProvider.notifier)
                                    .prefetchPointerDown(video),
                                onTap: () {
                                  openWatch(context, ref, video);
                                },
                              ),
                            );
                          },
                        ),
                        if (state.continuationToken != null ||
                            (state.errorMessage != null &&
                                state.feedVideos.isNotEmpty))
                          SliverToBoxAdapter(
                            child: PageFooter(
                              loading: state.isLoadingMore,
                              error: state.errorMessage,
                              onMore: state.continuationToken == null
                                  ? notifier.loadSubscriptions
                                  : notifier.loadMore,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
