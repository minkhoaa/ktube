import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../player/presentation/widgets/related_videos_list.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../providers/trending_provider.dart';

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
          child: TabBarView(
            children: [
              for (final entry in [
                trendingState.trendingVideos,
                trendingState.musicChartsVideos,
              ])
                if (trendingState.isLoading)
                  const Center(
                    child: CircularProgressIndicator(color: Color(0xffff0033)),
                  )
                else if (entry.isEmpty)
                  Center(
                    child: Text(
                      trendingState.errorMessage == null
                          ? 'Chưa có video'
                          : 'Không thể tải video.',
                      style: const TextStyle(color: Color(0xffaaaaaa)),
                    ),
                  )
                else
                  ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 12, 8, 28),
                    itemCount: entry.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                    itemBuilder: (context, i) {
                      // The provider only supplies home feed order and its reverse.
                      if (i == 0) {
                        return const Text(
                          'Thứ tự gợi ý từ Trang chủ, không phải bảng xếp hạng theo quốc gia.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xffaaaaaa),
                          ),
                        );
                      }
                      final item = entry[i - 1];
                      return Stack(
                        children: [
                          RelatedVideoTile(
                            item: item,
                            onTap: () => _openVideo(context, ref, item),
                            onPointerDown: () => ref
                                .read(playerProvider.notifier)
                                .prefetchPointerDown(item.id),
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
                                  borderRadius: BorderRadius.circular(5),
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
                      );
                    },
                  ),
              for (final category in ['Trò chơi', 'Phim ảnh'])
                Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Chưa có nguồn dữ liệu riêng cho $category.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xffaaaaaa)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
