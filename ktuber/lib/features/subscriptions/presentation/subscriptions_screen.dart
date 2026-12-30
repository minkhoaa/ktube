import 'package:flutter/material.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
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
  live('Trực tiếp'),
  unwatched('Chưa xem');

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

  Future<void> _showAllChannelsSheet(List<SubscribedChannel> channels) async {
    final p = context.palette;
    final chosen = await showModalBottomSheet<SubscribedChannel>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => KtuberBottomSheetFrame(
        title: 'Tất cả kênh',
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          itemCount: channels.length,
          itemBuilder: (_, i) => ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: Text(
              channels[i].title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.inkPrimary),
            ),
            trailing: channels[i].hasNewVideos
                ? Icon(
                    KtuberIcons.dot,
                    size: 10,
                    color: p.navActiveIcon,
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
    final p = context.palette;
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
            _Filter.unwatched => !state.watchedIds.contains(v.id),
            _Filter.all => true,
          },
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Kênh đăng ký',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: YtTheme.pageTitle.copyWith(fontSize: 20, color: p.inkPrimary),
        ),
      ),
      body: SafeArea(
        top: false,
        child: state.isLoading && state.channels.isEmpty
            ? Center(child: CircularProgressIndicator(color: p.actionBg))
            : RefreshIndicator(
                color: p.actionBg,
                backgroundColor: p.surface,
                onRefresh: notifier.loadSubscriptions,
                child: ViewportPrefetch(
                  child: PageScroll(
                    onMore:
                        state.continuationToken != null &&
                            state.errorMessage == null
                        ? notifier.loadMore
                        : null,
                    child: CustomScrollView(
                      primary: true,
                      physics: const AlwaysScrollableScrollPhysics(),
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
                                        foregroundColor: p.navActiveIcon,
                                      ),
                                      onPressed: () =>
                                          _showAllChannelsSheet(state.channels),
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
                            child: KtuberHeroCard(
                              margin: const EdgeInsets.all(16),
                              padding: const EdgeInsets.fromLTRB(
                                20,
                                26,
                                20,
                                22,
                              ),
                              flutedAmbient: true,
                              child: Column(
                                children: [
                                  Container(
                                    width: 56,
                                    height: 56,
                                    decoration: BoxDecoration(
                                      color: p.surfaceTonal,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      KtuberIcons.subscriptions,
                                      size: 25,
                                      color: p.inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'Đăng nhập để xem video từ các kênh\nbạn đã đăng ký',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: p.inkPrimary,
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -0.2,
                                      height: 1.35,
                                    ),
                                  ),
                                  const SizedBox(height: 22),
                                  KtuberPillButton(
                                    label: 'Đăng nhập Google',
                                    expand: true,
                                    minHeight: 50,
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
                                      child: KtuberChoicePill(
                                        label: filter.label,
                                        selected: _active == filter,
                                        onSelected: () {
                                          setState(() => _active = filter);
                                        },
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (state.isLoading)
                            SliverToBoxAdapter(
                              child: LinearProgressIndicator(
                                minHeight: 2,
                                color: p.actionBg,
                                backgroundColor: Colors.transparent,
                              ),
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
                                          : _active == _Filter.unwatched
                                          ? 'Không còn video chưa xem.'
                                          : 'Chưa có video.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: p.inkSecondary),
                                    ),
                                    if (state.errorMessage != null &&
                                        state.feedVideos.isEmpty)
                                      TextButton(
                                        onPressed: () => ref
                                            .read(
                                              subscriptionsProvider.notifier,
                                            )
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
                                  onHide: (_) => notifier.hide(video),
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
      ),
    );
  }
}
