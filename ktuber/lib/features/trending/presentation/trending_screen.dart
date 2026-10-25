import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../player/presentation/widgets/related_videos_list.dart';
import '../../player/providers/player_provider.dart';
import '../providers/trending_provider.dart';

class TrendingScreen extends ConsumerWidget {
  const TrendingScreen({super.key});

  void _showCountryDialog(BuildContext context, WidgetRef ref, String currentCountry) {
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
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Chọn quốc gia', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: countries.map((c) {
            final code = c['code']!;
            final name = c['name']!;
            return ListTile(
              title: Text(name, style: TextStyle(color: code == currentCountry ? Colors.redAccent : Colors.white)),
              trailing: code == currentCountry ? const Icon(Icons.check, color: Colors.redAccent) : null,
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
      length: 2,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F0F0F),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F0F0F),
          elevation: 0,
          title: const Text(
            'Thịnh hành',
            style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
          ),
          actions: [
            TextButton.icon(
              onPressed: () => _showCountryDialog(context, ref, trendingState.currentCountry),
              icon: const Icon(Icons.public, color: Colors.white70, size: 18),
              label: Text(
                trendingState.currentCountry,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ],
          bottom: const TabBar(
            indicatorColor: Colors.redAccent,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white60,
            tabs: [
              Tab(text: 'Thịnh hành'),
              Tab(text: 'Âm nhạc (Charts)'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // General Trending Tab
            trendingState.isLoading
                ? const Center(child: CircularProgressIndicator(color: Colors.redAccent))
                : SingleChildScrollView(
                    child: RelatedVideosList(
                      videos: trendingState.trendingVideos,
                      onVideoTap: (v) {
                        ref.read(playerProvider.notifier).playVideo(v);
                      },
                    ),
                  ),

            // Music Charts Tab
            trendingState.isLoading
                ? const Center(child: CircularProgressIndicator(color: Colors.redAccent))
                : SingleChildScrollView(
                    child: RelatedVideosList(
                      videos: trendingState.musicChartsVideos,
                      onVideoTap: (v) {
                        ref.read(playerProvider.notifier).playVideo(v);
                      },
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}
