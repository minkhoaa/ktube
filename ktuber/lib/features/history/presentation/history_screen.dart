import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/innertube/models/history_item.dart';
import '../../feed/presentation/widgets/pagination.dart';
import '../../library/presentation/widgets/library_media.dart';
import '../providers/history_provider.dart';
import 'confirm_clear_history.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  Map<String, List<HistoryItem>> _groupHistory(List<HistoryItem> items) {
    final Map<String, List<HistoryItem>> map = {};
    final now = DateTime.now();
    for (final item in items) {
      final cat = libraryDay(item.watchedAt, now);
      map.putIfAbsent(cat, () => []).add(item);
    }
    return map;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyState = ref.watch(historyProvider);
    final notifier = ref.read(historyProvider.notifier);
    final grouped = _groupHistory(historyState.filteredItems);
    final isSearching = historyState.searchQuery.trim().isNotEmpty;
    final canLoadMore = isSearching
        ? historyState.remoteSearchContinuation != null
        : historyState.continuationToken != null;

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: const Text(
          'Lịch sử xem',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(
              historyState.isPaused
                  ? Icons.play_arrow_outlined
                  : Icons.pause_circle_outline,
              color: Colors.white,
            ),
            tooltip: historyState.isPaused
                ? 'Tiếp tục ghi lịch sử'
                : 'Tạm dừng ghi lịch sử',
            onPressed: () {
              notifier.togglePauseHistory();
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined, color: Colors.white),
            tooltip: 'Xóa toàn bộ lịch sử',
            onPressed: () async {
              if (await confirmClearHistory(
                    context,
                    'Xóa toàn bộ lịch sử xem?',
                  ) &&
                  context.mounted) {
                notifier.clearAll();
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (historyState.isSyncing || historyState.isSearchingRemote)
              const LinearProgressIndicator(
                minHeight: 2,
                color: Color(0xFFFF0033),
                backgroundColor: Colors.transparent,
              ),
            // Search within history
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 8.0,
              ),
              child: TextFormField(
                initialValue: historyState.searchQuery,
                onChanged: (q) => notifier.setSearchQuery(q),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Tìm kiếm trong lịch sử xem...',
                  hintStyle: const TextStyle(color: libraryMuted),
                  prefixIcon: const Icon(Icons.search, color: Colors.white60),
                  filled: true,
                  fillColor: const Color(0xFF272727),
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
              child: RefreshIndicator(
                color: const Color(0xFFFF0033),
                onRefresh: notifier.syncFromYouTube,
                child: grouped.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: MediaQuery.sizeOf(context).height * 0.45,
                            child: Center(
                              child: Text(
                                historyState.items.isEmpty
                                    ? 'Không có video nào trong lịch sử'
                                    : 'Không tìm thấy video phù hợp',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white60),
                              ),
                            ),
                          ),
                        ],
                      )
                    : PageScroll(
                        onMore: canLoadMore && historyState.syncError == null
                            ? notifier.loadMoreRemote
                            : null,
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            for (final entry in grouped.entries) ...[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    16,
                                    16,
                                    8,
                                  ),
                                  child: Text(
                                    entry.key,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                              SliverList.builder(
                                itemCount: entry.value.length,
                                itemBuilder: (context, index) {
                                  final item = entry.value[index];
                                  final video = item.video;
                                  final progress = item.watchProgress;
                                  return Padding(
                                    // A playback callback can reorder rows mid-press.
                                    // Never transfer a pending tap or delete to a new ID.
                                    key: ValueKey(video.id),
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      8,
                                      4,
                                      8,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: WatchedVideoTap(
                                            video: video,
                                            child: LibraryMediaRow(
                                              title: video.title,
                                              author: video.author,
                                              thumbnail: LibraryThumbnail(
                                                url: video.thumbnailUrl,
                                                badge: video.duration,
                                                progress: progress > 0
                                                    ? LinearProgressIndicator(
                                                        value: progress,
                                                        minHeight: 3,
                                                        color: const Color(
                                                          0xFFFF0033,
                                                        ),
                                                        backgroundColor:
                                                            Colors.white38,
                                                      )
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Xóa khỏi lịch sử',
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            color: libraryMuted,
                                          ),
                                          onPressed: () =>
                                              notifier.removeVideo(video.id),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                            if (canLoadMore)
                              SliverToBoxAdapter(
                                child: PageFooter(
                                  loading: historyState.isLoadingMore,
                                  error: historyState.syncError,
                                  onMore: notifier.loadMoreRemote,
                                ),
                              ),
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 24),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
