import 'dart:async';
import '../../../core/theme/dock_snackbar.dart';
import '../../settings/providers/settings_provider.dart';
import 'widgets/shorts_shelf.dart';
import 'widgets/video_shelf.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../library/presentation/downloads_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../trending/presentation/trending_screen.dart';
import 'widgets/pagination.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
import '../providers/feed_provider.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../../search/presentation/search_screen.dart';
import 'widgets/feed_skeleton.dart';
import 'widgets/video_card.dart';

const _all = (label: 'Tất cả', token: '');
const _live = (label: 'Trực tiếp', token: 'local:live');
const _recent = (label: 'Mới tải lên', token: 'local:recent');

final _recentAge = RegExp(
  r'^(?:vừa xong|just now|(?:[0-9]+ (?:giây|phút)|(?:[0-9]|1[0-9]|2[0-3]) giờ) trước|(?:[0-9]+ (?:seconds?|minutes?)|(?:[0-9]|1[0-9]|2[0-3]) hours?) ago)$',
  caseSensitive: false,
);

class FeedScreen extends ConsumerStatefulWidget {
  static const initialPrefetchDelay = Duration(milliseconds: 48);
  static const idlePrefetchDelay = Duration(milliseconds: 450);
  static const double estimatedCardHeight = 300.0;

  const FeedScreen({super.key});

  @visibleForTesting
  static List<String> computeViewportCandidateIds(
    List<VideoItem> videos, {
    required double offset,
    required double viewportHeight,
    double estimatedCardHeight = FeedScreen.estimatedCardHeight,
  }) {
    if (videos.isEmpty) return const <String>[];
    final safeExtent = estimatedCardHeight.isFinite && estimatedCardHeight > 0
        ? estimatedCardHeight
        : FeedScreen.estimatedCardHeight;
    final safeOffset = offset.isFinite && offset > 0 ? offset : 0.0;
    final safeViewport = viewportHeight.isFinite && viewportHeight > 0
        ? viewportHeight
        : safeExtent;

    final centerY = safeOffset + (safeViewport * 0.5);
    final centerFloat = (centerY / safeExtent) - 0.5;
    final firstIndex = centerFloat.floor().clamp(0, videos.length - 1);

    final ids = <String>[];
    for (var i = firstIndex; i < videos.length && ids.length < 2; i++) {
      final id = videos[i].id.trim();
      if (id.isNotEmpty && !ids.contains(id)) {
        ids.add(id);
      }
    }
    return ids;
  }

  @override
  ConsumerState<FeedScreen> createState() => _FeedScreenState();
}

sealed class _FeedRow {
  const _FeedRow();
}

final class _VideoFeedRow extends _FeedRow {
  final int videoIndex;
  final VideoItem video;
  const _VideoFeedRow(this.videoIndex, this.video);
}

final class _ShortsShelfRow extends _FeedRow {
  final List<VideoItem> videos;
  const _ShortsShelfRow(this.videos);
}

final class _VideoShelfRow extends _FeedRow {
  final HomeVideoShelf shelf;
  const _VideoShelfRow(this.shelf);
}

class _FeedScreenState extends ConsumerState<FeedScreen> {
  late final ScrollController _scrollController;
  Timer? _idlePrefetchTimer;
  double? _lastViewportHeight;
  double? _lastPixels;
  RenderSliverMultiBoxAdaptor? _feedSliver;
  List<VideoItem> _currentVideos = const <VideoItem>[];
  List<_FeedRow> _currentRows = const <_FeedRow>[];
  String? _lastFeedSignature;
  bool _isSearchOpen = false;
  BrowseChip _topic = _all;
  static const _maxFeedWidth = 680.0;

  BrowseChip _selectedTopic(FeedState feed) =>
      feed.selectedChipToken == null && _topic != _live && _topic != _recent
      ? _all
      : _topic;

  void _selectTopic(BrowseChip topic) {
    if (_selectedTopic(ref.read(feedProvider)) == topic) return;
    _cancelIdlePrefetch();
    _lastFeedSignature = null;
    setState(() => _topic = topic);
    ref
        .read(feedProvider.notifier)
        .selectChip(
          topic == _all || topic == _live || topic == _recent
              ? null
              : topic.token,
        );
  }

  Future<void> _reloadFeed() {
    _cancelIdlePrefetch();
    _lastFeedSignature = null;
    return ref.read(feedProvider.notifier).reload();
  }

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
  }

  @override
  void dispose() {
    _cancelIdlePrefetch();
    _scrollController.dispose();
    super.dispose();
  }

  void _cancelIdlePrefetch() {
    _idlePrefetchTimer?.cancel();
    _idlePrefetchTimer = null;
  }

  bool get _canInteractWithFeed =>
      mounted &&
      !_isSearchOpen &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      _currentRows.isNotEmpty &&
      ref.read(activeTabIndexProvider) == 0 &&
      !ref.read(playerExpandedProvider) &&
      !ref.read(isInPipModeProvider);

  void _scheduleIdlePrefetch(List<VideoItem> videos, {bool initial = false}) {
    _cancelIdlePrefetch();
    if (!mounted || videos.isEmpty) return;
    if (_isSearchOpen ||
        (ModalRoute.of(context)?.isCurrent == false) ||
        ref.read(activeTabIndexProvider) != 0 ||
        ref.read(playerExpandedProvider) ||
        ref.read(isInPipModeProvider)) {
      return;
    }
    if (_scrollController.hasClients) {
      final position = _scrollController.position;
      if (position.hasViewportDimension) {
        _lastViewportHeight = position.viewportDimension;
      }
      if (position.hasPixels) _lastPixels = position.pixels;
    }
    final delay = initial
        ? FeedScreen.initialPrefetchDelay
        : FeedScreen.idlePrefetchDelay;
    _idlePrefetchTimer = Timer(delay, () {
      _idlePrefetchTimer = null;
      _triggerViewportPrefetch();
    });
  }

  Future<void> _openSearch() async {
    if (_isSearchOpen || ModalRoute.of(context)?.isCurrent == false) return;
    _isSearchOpen = true;
    _cancelIdlePrefetch();
    try {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => SearchScreen.session()));
    } finally {
      _isSearchOpen = false;
    }
    if (mounted && _canInteractWithFeed) {
      _scheduleIdlePrefetch(_currentVideos);
    }
  }

  void _triggerViewportPrefetch() {
    if (!_canInteractWithFeed || _currentVideos.isEmpty) return;
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.isScrollingNotifier.value || !position.hasViewportDimension) {
      return;
    }
    final sliver = _feedSliver;
    if (sliver == null || !sliver.attached || sliver.geometry == null) return;
    final height = position.viewportDimension;
    if (!height.isFinite || height <= 0) return;

    final center = height / 2;
    final rows = <({VideoItem video, double distance})>[];
    for (
      var row = sliver.firstChild;
      row != null;
      row = sliver.childAfter(row)
    ) {
      if (!row.hasSize) continue;
      final top = sliver.childMainAxisPosition(row);
      if (top >= height) break;
      if (top + row.size.height <= 0) continue;
      final rowIndex = sliver.indexOf(row);
      if (rowIndex < 0 || rowIndex >= _currentRows.length) continue;
      if (_currentRows[rowIndex] case _VideoFeedRow(:final video)) {
        if (video.id.trim().isNotEmpty) {
          rows.add((
            video: video,
            distance: (top + row.size.height / 2 - center).abs(),
          ));
        }
      }
    }
    if (position.extentBefore > 0) {
      rows.sort((a, b) => a.distance.compareTo(b.distance));
    }
    final candidates = <String, VideoItem>{};
    for (final row in rows) {
      candidates.putIfAbsent(row.video.id.trim(), () => row.video);
      if (candidates.length == 2) break;
    }
    if (candidates.isEmpty) return;
    unawaited(
      ref
          .read(playerProvider.notifier)
          .prefetchWatchCandidates(candidates.values.toList()),
    );
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification) {
      _cancelIdlePrefetch();
    } else if (notification is ScrollEndNotification) {
      _scheduleIdlePrefetch(_currentVideos);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    scrollToTopOnReselect(ref, 0, _scrollController);
    ref.listen<int>(activeTabIndexProvider, (previous, next) {
      if (next != 0) {
        _cancelIdlePrefetch();
      } else if (previous != 0 &&
          _currentVideos.isNotEmpty &&
          !ref.read(playerExpandedProvider)) {
        _scheduleIdlePrefetch(_currentVideos);
      }
    });

    ref.listen<bool>(playerExpandedProvider, (previous, next) {
      if (next) {
        _cancelIdlePrefetch();
      } else if (previous == true &&
          _currentVideos.isNotEmpty &&
          ref.read(activeTabIndexProvider) == 0 &&
          !ref.read(isInPipModeProvider)) {
        _scheduleIdlePrefetch(_currentVideos);
      }
    });

    ref.listen<bool>(isInPipModeProvider, (previous, next) {
      if (next) {
        _cancelIdlePrefetch();
      } else if (previous == true &&
          _currentVideos.isNotEmpty &&
          ref.read(activeTabIndexProvider) == 0 &&
          !ref.read(playerExpandedProvider)) {
        _scheduleIdlePrefetch(_currentVideos);
      }
    });

    final p = context.palette;
    final hideShorts = ref.watch(settingsProvider.select((s) => s.hideShorts));
    ref.listen(feedProvider.select((s) => s.refreshError), (_, error) {
      if (error == null ||
          _isSearchOpen ||
          ModalRoute.of(context)?.isCurrent == false ||
          ref.read(activeTabIndexProvider) != 0 ||
          ref.read(playerExpandedProvider) ||
          ref.read(isInPipModeProvider)) {
        return;
      }
      unawaited(
        showDockAwareSnackBar(
          context,
          const Text('Không thể làm mới Trang chủ.'),
          action: SnackBarAction(label: 'Thử lại', onPressed: _reloadFeed),
        ),
      );
    });
    final feed = ref.watch(feedProvider);
    final notifier = ref.read(feedProvider.notifier);
    final selectedTopic = _selectedTopic(feed);
    final videos = switch (selectedTopic) {
      _live => feed.items.where(VideoCard.isLive).toList(),
      _recent =>
        feed.items
            .where(
              (item) => _recentAge.hasMatch(item.publishedTime?.trim() ?? ''),
            )
            .toList(),
      _ => feed.items,
    };
    _currentVideos = videos;
    final showShelves = selectedTopic != _live && selectedTopic != _recent;
    final showShorts = !hideShorts && feed.shortsShelf.isNotEmpty && showShelves;
    final activeShelves = showShelves
        ? feed.shelves.where((s) => s.videos.isNotEmpty).toList()
        : const <HomeVideoShelf>[];
    final anchoredRows = <int, List<_FeedRow>>{};
    if (showShorts) {
      final shortsAnchor = (feed.shortsShelfAnchorIndex ?? 1).clamp(
        0,
        videos.length,
      );
      (anchoredRows[shortsAnchor] ??= []).add(
        _ShortsShelfRow(feed.shortsShelf),
      );
    }
    for (final videoShelf in activeShelves) {
      final anchor = videoShelf.anchorIndex.clamp(0, videos.length);
      (anchoredRows[anchor] ??= []).add(_VideoShelfRow(videoShelf));
    }
    final feedRows = <_FeedRow>[];
    for (var i = 0; i <= videos.length; i++) {
      final anchored = anchoredRows[i];
      if (anchored != null) feedRows.addAll(anchored);
      if (i < videos.length) feedRows.add(_VideoFeedRow(i, videos[i]));
    }
    _currentRows = feedRows;
    final rows = feedRows.length;
    final Widget content;
    if (rows == 0 && feed.continuationToken == null) {
      _feedSliver = null;
      _lastFeedSignature = null;
      _cancelIdlePrefetch();
      content = feed.isLoading
          ? const FeedSkeleton()
          : _FeedRetry(feed: feed, onRetry: _reloadFeed);
    } else {
      final signature =
          '${videos.length}:${activeShelves.length}:${Object.hashAll(videos.map((v) => v.id))}';
      if (signature != _lastFeedSignature) {
        final initial = _lastFeedSignature == null;
        _lastFeedSignature = signature;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              signature == _lastFeedSignature &&
              _currentVideos.isNotEmpty) {
            _scheduleIdlePrefetch(_currentVideos, initial: initial);
          }
        });
      }
      void openVideoActions(VideoItem video) {
        if (!_canInteractWithFeed) return;
        unawaited(
          VideoCard.showActions(
            this.context,
            video,
            onHide: (undoUntil) => notifier.hide(video, undoUntil: undoUntil),
            onDontRecommend: (undoUntil) =>
                notifier.dontRecommendChannel(video, undoUntil: undoUntil),
          ),
        );
      }

      void handleVideoPointerDown(VideoItem video) {
        _cancelIdlePrefetch();
        if (!_canInteractWithFeed) return;
        ref.read(playerProvider.notifier).prefetchPointerDown(video);
      }

      void handleVideoTap(BuildContext tapContext, VideoItem video) {
        if (!_canInteractWithFeed) return;
        _cancelIdlePrefetch();
        openWatch(tapContext, ref, video);
      }

      content = RefreshIndicator(
        key: ValueKey(feed.selectedChipToken),
        color: p.actionBg,
        backgroundColor: p.surface,
        onRefresh: _reloadFeed,
        child: NotificationListener<Notification>(
          onNotification: (notification) {
            if (notification is ScrollNotification) {
              return _handleScrollNotification(notification);
            }
            if (notification is ScrollMetricsNotification &&
                notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical) {
              final metrics = notification.metrics;
              final unchanged =
                  (metrics.pixels - (_lastPixels ?? double.infinity)).abs() <
                      1.0 &&
                  (metrics.viewportDimension -
                              (_lastViewportHeight ?? double.infinity))
                          .abs() <
                      1.0;
              _lastPixels = metrics.pixels;
              _lastViewportHeight = metrics.viewportDimension;
              if (_idlePrefetchTimer == null || !unchanged) {
                _scheduleIdlePrefetch(_currentVideos);
              }
            }
            return false;
          },
          child: PageScroll(
            onMore:
                feed.continuationToken != null &&
                    feed.errorMessage == null &&
                    !feed.isLoadingMore
                ? notifier.loadMore
                : null,
            child: ListView.builder(
              key: PageStorageKey(('home-feed', selectedTopic.token)),
              physics: const AlwaysScrollableScrollPhysics(),
              controller: _scrollController,
              padding: const EdgeInsets.only(bottom: 80),
              itemCount: rows + (feed.continuationToken == null ? 0 : 1),
              itemBuilder: (context, index) {
                if (index == rows) {
                  return PageFooter(
                    loading: feed.isLoadingMore,
                    error: feed.errorMessage,
                    onMore: notifier.loadMore,
                  );
                }
                final row = feedRows[index];
                switch (row) {
                  case _ShortsShelfRow(:final videos):
                    return ShortsShelf(videos: videos);
                  case _VideoShelfRow(:final shelf):
                    return VideoShelf(
                      key: ValueKey(('shelf', shelf.title)),
                      shelf: shelf,
                      onMore: openVideoActions,
                      onPointerDown: handleVideoPointerDown,
                      onTap: (video) => handleVideoTap(context, video),
                    );
                  case _VideoFeedRow(:final videoIndex, :final video):
                    _feedSliver = context is SliverMultiBoxAdaptorElement
                        ? context.renderObject
                        : context
                              .findAncestorRenderObjectOfType<
                                RenderSliverMultiBoxAdaptor
                              >();
                    return VideoCard(
                      key: ValueKey((videoIndex, video.id)),
                      video: video,
                      onMore: () => openVideoActions(video),
                      onPointerDown: () => handleVideoPointerDown(video),
                      onTap: () => handleVideoTap(context, video),
                    );
                }
              },
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 12,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                Theme.of(context).brightness == Brightness.dark
                    ? 'assets/icon/ktuber_logo_dark.png'
                    : 'assets/icon/ktuber_logo_light.png',
                width: 24,
                height: 24,
                filterQuality: FilterQuality.high,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 8),
              Text(
                'KTuber',
                style: TextStyle(
                  color: p.inkPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 20,
                  letterSpacing: -0.45,
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(KtuberIcons.trending, size: 22),
            tooltip: 'Thịnh hành',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const TrendingScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(KtuberIcons.settings, size: 22),
            tooltip: 'Cài đặt',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(KtuberIcons.search, size: 22),
            tooltip: 'Tìm kiếm',
            onPressed: _openSearch,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final topics = _TopicStrip(
              topics: [
                _all,
                if (feed.chips.isEmpty) ...[_live, _recent] else ...feed.chips,
              ],
              selected: selectedTopic,
              onSelected: _selectTopic,
            );
            if (content is _FeedRetry && constraints.maxHeight < 155) {
              return Center(child: content.withTopics(topics));
            }
            return Center(
              child: Column(
                children: [
                  topics,
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: _maxFeedWidth,
                        ),
                        child: content,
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
  }
}

class _FeedRetry extends StatelessWidget {
  const _FeedRetry({required this.feed, required this.onRetry, this.topics});

  final FeedState feed;
  final VoidCallback onRetry;
  final Widget? topics;

  _FeedRetry withTopics(Widget header) =>
      _FeedRetry(feed: feed, onRetry: onRetry, topics: header);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final error = feed.errorMessage != null || feed.refreshError != null;
    final message = switch (feed) {
      FeedState(verificationPending: true) =>
        'Đang chờ xác minh tài khoản. Ứng dụng sẽ thử lại khi có mạng.',
      _ when error => 'Không thể tải video. Hãy kiểm tra kết nối.',
      FeedState(hasHistoryNudge: true) =>
        'Lịch sử xem đang tắt hoặc trống nên chưa có gợi ý cá nhân hóa.',
      _ => 'Không có video nào',
    };
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?topics,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error) ...[
                  Icon(KtuberIcons.error, color: p.inkSecondary, size: 36),
                  const SizedBox(height: 12),
                ],
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: error ? p.inkPrimary : p.inkSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    foregroundColor: p.actionFg,
                    backgroundColor: p.actionBg,
                    side: BorderSide.none,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: onRetry,
                  child: const Text('Thử lại'),
                ),
                if (error)
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        settings: const RouteSettings(
                          name: DownloadsScreen.routeName,
                        ),
                        builder: (_) => const DownloadsScreen(),
                      ),
                    ),
                    child: const Text(
                      'Xem video đã tải xuống',
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicStrip extends StatelessWidget {
  const _TopicStrip({
    required this.topics,
    required this.selected,
    required this.onSelected,
  });
  final List<BrowseChip> topics;
  final BrowseChip selected;
  final ValueChanged<BrowseChip> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final topic in topics)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: KtuberChoicePill(
                label: topic.label,
                selected: selected == topic,
                onSelected: () => onSelected(topic),
              ),
            ),
        ],
      ),
    );
  }
}
