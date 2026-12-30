import 'package:flutter/material.dart';
import '../../../core/player/viewport_idle_prefetcher.dart';
import '../../../core/storage/settings_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../player/presentation/widgets/related_videos_list.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../providers/trending_provider.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../feed/presentation/widgets/discovery_tabs.dart';
import '../../feed/presentation/widgets/pagination.dart';
import '../../feed/presentation/widgets/video_card.dart';

class TrendingScreen extends StatelessWidget {
  const TrendingScreen({super.key});

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [trendingRouteScopeProvider.overrideWithValue(null)],
    child: const _TrendingRoute(),
  );
}

class _TrendingRoute extends ConsumerWidget {
  const _TrendingRoute();

  void _openVideo(BuildContext context, WidgetRef ref, VideoItem video) {
    openWatch(context, ref, video);
  }

  void _showCountryDialog(
    BuildContext context,
    WidgetRef ref,
    String currentCountry,
  ) {
    final countries = SettingsStore.supportedCountries.entries.toList();

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = ctx.palette;
        return KtuberBottomSheetFrame(
          title: 'Chọn quốc gia',
          showClose: true,
          padding: const EdgeInsets.only(bottom: 12),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < countries.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 20,
                      endIndent: 20,
                      color: p.hairline,
                    ),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text(
                      countries[i].value,
                      style: TextStyle(
                        color: countries[i].key == currentCountry
                            ? p.inkPrimary
                            : p.inkSecondary,
                        fontWeight: countries[i].key == currentCountry
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                    trailing: countries[i].key == currentCountry
                        ? Icon(
                            KtuberIcons.check,
                            color: p.navActiveIcon,
                            size: 18,
                          )
                        : null,
                    onTap: () {
                      ref
                          .read(trendingProvider.notifier)
                          .setCountry(countries[i].key);
                      Navigator.pop(ctx);
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final trendingState = ref.watch(trendingProvider);

    return DefaultTabController(
      length: TrendingTab.values.length,
      initialIndex: trendingState.tab.index,
      child: Scaffold(
        appBar: AppBar(
          elevation: 0,
          title: Text(
            'Thịnh hành',
            style: YtTheme.pageTitle.copyWith(
              fontSize: 20,
              color: p.inkPrimary,
            ),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                onPressed: () => _showCountryDialog(
                  context,
                  ref,
                  trendingState.currentCountry,
                ),
                style: TextButton.styleFrom(
                  backgroundColor: p.surfaceTonal,
                  foregroundColor: p.inkPrimary,
                  side: BorderSide.none,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  minimumSize: const Size(48, 38),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                icon: const Icon(KtuberIcons.globe, size: 16),
                label: Text(
                  trendingState.currentCountry,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: p.navActiveIcon,
            labelColor: p.inkPrimary,
            unselectedLabelColor: p.inkSecondary,
            dividerColor: p.hairline,
            tabs: const [
              Tab(text: 'Mới nhất'),
              Tab(text: 'Âm nhạc (Charts)'),
              Tab(text: 'Trò chơi'),
              Tab(text: 'Phim ảnh'),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          child: DiscoveryTabs(
            onSelected: (i) => ref
                .read(trendingProvider.notifier)
                .loadTrending(tab: TrendingTab.values[i]),
            children: [
              for (final tab in TrendingTab.values)
                Builder(
                  builder: (context) {
                    final page = trendingState.pages[tab];
                    final active = tab == trendingState.tab;
                    final error = active ? trendingState.errorMessage : null;
                    if (page == null) {
                      if (error == null) {
                        return Center(
                          child: CircularProgressIndicator(color: p.actionBg),
                        );
                      }
                      return Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                KtuberIcons.error,
                                color: p.danger,
                                size: 44,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Không thể tải bảng xếp hạng tại ${trendingState.currentCountry}.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: p.inkSecondary),
                              ),
                              const SizedBox(height: 16),
                              KtuberPillButton(
                                label: 'Thử lại',
                                onPressed: () => ref
                                    .read(trendingProvider.notifier)
                                    .loadTrending(),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (page.items.isEmpty && page.continuationToken == null) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Chưa có video trong bảng xếp hạng này.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: p.inkSecondary),
                          ),
                        ),
                      );
                    }
                    final more = active && page.continuationToken != null
                        ? ref.read(trendingProvider.notifier).loadMore
                        : null;
                    return ViewportPrefetch(
                      tabIndex: tab.index,
                      child: PageScroll(
                        onMore: error == null ? more : null,
                        child: ListView.separated(
                          key: PageStorageKey((
                            tab,
                            trendingState.currentCountry,
                          )),
                          padding: const EdgeInsets.fromLTRB(12, 12, 8, 80),
                          itemCount: page.items.length + (more == null ? 0 : 1),
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 14),
                          itemBuilder: (context, index) {
                            if (index == page.items.length) {
                              return PageFooter(
                                loading: trendingState.isLoadingMore,
                                error: error,
                                onMore: more!,
                              );
                            }
                            final i = index + 1;
                            final item = page.items[index];
                            return ViewportPrefetchVideo(
                              video: item,
                              child: Stack(
                                children: [
                                  RelatedVideoTile(
                                    item: item,
                                    onTap: () => _openVideo(context, ref, item),
                                    onMore: () =>
                                        VideoCard.showActions(context, item),
                                    onPointerDown: () => ref
                                        .read(playerProvider.notifier)
                                        .prefetchPointerDown(item),
                                  ),
                                  Positioned(
                                    top: 4,
                                    left: 4,
                                    child: IgnorePointer(
                                      child: KtuberMediaBadge(
                                        label: '#$i',
                                        highlighted: i <= 3,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
