import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/history_item.dart';
import '../../player/presentation/widgets/related_videos_list.dart';
import '../../player/providers/player_provider.dart';
import '../providers/history_provider.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  String _getDateCategory(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final itemDate = DateTime(date.year, date.month, date.day);

    if (itemDate == today) {
      return 'Hôm nay';
    } else if (itemDate == today.subtract(const Duration(days: 1))) {
      return 'Hôm qua';
    } else if (today.difference(itemDate).inDays <= 7) {
      return 'Tuần này';
    }
    return 'Cũ hơn';
  }

  Map<String, List<HistoryItem>> _groupHistory(List<HistoryItem> items) {
    final Map<String, List<HistoryItem>> map = {};
    for (final item in items) {
      final cat = _getDateCategory(item.watchedAt);
      map.putIfAbsent(cat, () => []).add(item);
    }
    return map;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyState = ref.watch(historyProvider);
    final grouped = _groupHistory(historyState.filteredItems);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: const Text(
          'Lịch sử xem',
          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: Icon(
              historyState.isPaused ? Icons.play_arrow_outlined : Icons.pause_circle_outline,
              color: Colors.white,
            ),
            tooltip: historyState.isPaused ? 'Tiếp tục ghi lịch sử' : 'Tạm dừng ghi lịch sử',
            onPressed: () {
              ref.read(historyProvider.notifier).togglePauseHistory();
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined, color: Colors.white),
            tooltip: 'Xóa toàn bộ lịch sử',
            onPressed: () {
              ref.read(historyProvider.notifier).clearAll();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Search within history
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            child: TextField(
              onChanged: (q) => ref.read(historyProvider.notifier).setSearchQuery(q),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Tìm kiếm trong lịch sử xem...',
                hintStyle: const TextStyle(color: Colors.white38),
                prefixIcon: const Icon(Icons.search, color: Colors.white60),
                filled: true,
                fillColor: const Color(0xFF1E1E1E),
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          // Grouped List
          Expanded(
            child: grouped.isEmpty
                ? const Center(
                    child: Text(
                      'Không có video nào trong lịch sử',
                      style: TextStyle(color: Colors.white60),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: grouped.entries.map((entry) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                            child: Text(
                              entry.key,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          RelatedVideosList(
                            videos: entry.value.map((i) => i.video).toList(),
                            onVideoTap: (v) {
                              ref.read(playerProvider.notifier).playVideo(v);
                            },
                          ),
                        ],
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}
