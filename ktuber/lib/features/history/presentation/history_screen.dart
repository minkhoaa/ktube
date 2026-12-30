import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/dock_snackbar.dart';
import '../../../core/theme/yt_theme.dart';
import '../../../core/innertube/models/history_item.dart';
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
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    final historyState = ref.watch(historyProvider);
    final notifier = ref.read(historyProvider.notifier);
    void remove(String id) {
      late final VoidCallback undo;
      final closed = showDockAwareSnackBar(
        context,
        const Text('Đã xóa khỏi lịch sử'),
        action: SnackBarAction(label: 'Hoàn tác', onPressed: () => undo()),
      );
      undo = notifier.removeVideo(id, undoUntil: closed.then<void>((_) {}));
    }

    final grouped = _groupHistory(historyState.filteredItems);
    final isSearching = historyState.searchQuery.trim().isNotEmpty;
    final canLoadMore = isSearching
        ? historyState.remoteSearchContinuation != null
        : historyState.continuationToken != null;

    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        title: Text(
          'Lịch sử xem',
          style: YtTheme.pageTitle.copyWith(fontSize: 20, color: p.inkPrimary),
        ),
        actions: [
          IconButton(
            icon: Icon(
              historyState.isPaused
                  ? KtuberIcons.playCircleOutline
                  : KtuberIcons.pauseCircleOutline,
              color: p.inkPrimary,
            ),
            tooltip: historyState.isPaused
                ? 'Tiếp tục ghi lịch sử'
                : 'Tạm dừng ghi lịch sử',
            onPressed: () {
              notifier.togglePauseHistory();
            },
          ),
          IconButton(
            icon: Icon(KtuberIcons.delete, color: p.inkPrimary),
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
        child: RefreshIndicator(
          color: p.actionBg,
          backgroundColor: p.surface,
          onRefresh: notifier.syncFromYouTube,
          child: PageScroll(
            onMore: canLoadMore && historyState.syncError == null
                ? notifier.loadMoreRemote
                : null,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (historyState.isSyncing || historyState.isSearchingRemote)
                  SliverToBoxAdapter(
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: p.actionBg,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 8.0,
                    ),
                    child: TextFormField(
                      key: ValueKey(historyState.searchResetRevision),
                      initialValue: historyState.searchQuery,
                      onChanged: (q) => notifier.setSearchQuery(q),
                      cursorColor: p.actionBg,
                      style: TextStyle(color: p.inkPrimary),
                      decoration: InputDecoration(
                        hintText: 'Tìm kiếm trong lịch sử xem...',
                        hintStyle: TextStyle(color: p.inkSecondary),
                        prefixIcon: Icon(
                          KtuberIcons.search,
                          color: p.inkSecondary,
                        ),
                        filled: true,
                        fillColor: p.chipBackground(brightness),
                        contentPadding: const EdgeInsets.symmetric(vertical: 0),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ),
                if (grouped.isEmpty)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.sizeOf(context).height * 0.45,
                      child: Center(
                        child: Text(
                          historyState.items.isEmpty
                              ? 'Không có video nào trong lịch sử'
                              : 'Không tìm thấy video phù hợp',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.inkSecondary),
                        ),
                      ),
                    ),
                  ),
                for (final entry in grouped.entries) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: Text(
                        entry.key,
                        style: TextStyle(
                          color: p.inkPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.25,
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
                      return Dismissible(
                        key: ValueKey(video.id),
                        direction: DismissDirection.endToStart,
                        onDismissed: (_) => remove(video.id),
                        background: Container(
                          color: p.danger,
                          alignment: AlignmentDirectional.centerEnd,
                          padding: const EdgeInsetsDirectional.only(end: 20),
                          child: const Icon(
                            KtuberIcons.delete,
                            color: Colors.white,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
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
                                              color: p.actionBg,
                                              backgroundColor: Colors.white38,
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Xóa khỏi lịch sử',
                                icon: Icon(
                                  KtuberIcons.delete,
                                  color: p.inkSecondary,
                                ),
                                onPressed: () => remove(video.id),
                              ),
                            ],
                          ),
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
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
