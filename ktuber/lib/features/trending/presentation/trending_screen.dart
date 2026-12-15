import 'package:flutter/material.dart';
import '../../../core/player/viewport_idle_prefetcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../player/presentation/widgets/related_videos_list.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../providers/trending_provider.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../feed/presentation/widgets/discovery_tabs.dart';
import '../../feed/presentation/widgets/pagination.dart';

class TrendingScreen extends ConsumerWidget {
  const TrendingScreen({super.key});

  void _openVideo(BuildContext context, WidgetRef ref, VideoItem video) {
    openWatch(context, ref, video);
  }

  void _showCountryDialog(
    BuildContext context,
    WidgetRef ref,
    String currentCountry,
  ) {
    const countries = [
      {'code': 'VN', 'name': 'Việt Nam'},
      {'code': 'US', 'name': 'Hoa Kỳ (United States)'},
      {'code': 'KR', 'name': 'Hàn Quốc (South Korea)'},
      {'code': 'JP', 'name': 'Nhật Bản (Japan)'},
      {'code': 'GB', 'name': 'Vương quốc Anh (UK)'},
    ];

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: const Color(0xFF212121),
        title: const Text(
          'Chọn quốc gia',
          style: TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: countries.map((c) {
            final code = c['code']!;
            final name = c['name']!;
            return ListTile(
              title: Text(
                name,
                style: TextStyle(
                  color: code == currentCountry
                      ? Colors.redAccent
                      : Colors.white,
                ),
              ),
              trailing: code == currentCountry
                  ? const Icon(Icons.check, color: Colors.redAccent)
                  : null,
              onTap: () {
                ref.read(trendingProvider.notifier).setCountry(code);
                Navigator.pop(ctx);
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trendingState = ref.watch(trendingProvider);

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F0F0F),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F0F0F),
          elevation: 0,
          title: const Text(
            'Thịnh hành',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () => _showCountryDialog(
                context,
                ref,
                trendingState.currentCountry,
              ),
              icon: const Icon(Icons.public, color: Colors.white70, size: 18),
              label: Text(
                trendingState.currentCountry,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: Color(0xfff1f1f1),
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white60,
            tabs: [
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
                        return const Center(child: CircularProgressIndicator());
                      }
                      return Center(
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              Text(
                                'Không thể tải bảng xếp hạng tại ${trendingState.currentCountry}.',
                              ),
                              TextButton(
                                onPressed: () => ref
                                    .read(trendingProvider.notifier)
                                    .loadTrending(),
                                child: const Text('Thử lại'),
                              ),
                            ],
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
                          padding: const EdgeInsets.fromLTRB(12, 12, 8, 28),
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
                                    onPointerDown: () => ref
                                        .read(playerProvider.notifier)
                                        .prefetchPointerDown(item),
                                  ),
                                  Positioned(
                                    top: 4,
                                    left: 4,
                                    child: IgnorePointer(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: i <= 3
                                              ? const Color(0xffcc0000)
                                              : const Color(0xd1000000),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          '#$i',
                                          style: const TextStyle(
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                          ),
                                        ),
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
