import 'dart:async';
import 'widgets/shorts_shelf.dart';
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
import '../providers/feed_provider.dart';
import '../../player/presentation/watch_navigation.dart';
import '../../player/providers/player_provider.dart';
import '../../search/presentation/search_screen.dart';
import 'widgets/feed_skeleton.dart';
import 'widgets/video_card.dart';

const _all = (label: 'Tất cả', token: '');
const _live = (label: 'Trực tiếp', token: 'local:live');
const _recent = (label: 'Mới tải lên', token: 'local:recent');

// Home has localized publication text, not a timestamp. Match recent, explicit
// relative ages only, never infer the age from the title or the feed order.
final _recentAge = RegExp(
  r'^(?:vừa xong|just now|(?:[0-9]+ (?:giây|phút)|(?:[0-9]|1[0-9]|2[0-3]) giờ) trước|(?:[0-9]+ (?:seconds?|minutes?)|(?:[0-9]|1[0-9]|2[0-3]) hours?) ago)$',
  caseSensitive: false,
);

class FeedScreen extends ConsumerStatefulWidget {
  // The initial viewport has just been laid out, not flung through a list.
  static const initialPrefetchDelay = Duration(milliseconds: 48);
  static const idlePrefetchDelay = Duration(milliseconds: 450);
  static const double estimatedCardHeight = 300.0;

  const FeedScreen({super.key});

  /// Computes 1-2 video IDs centered in the current vertical viewport based on
  /// [offset], [viewportHeight], and [estimatedCardHeight] (~300px per card).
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

class _FeedScreenState extends ConsumerState<FeedScreen> {
  late final ScrollController _scrollController;
  Timer? _idlePrefetchTimer;
  double? _initialViewportHeight;
  RenderSliverMultiBoxAdaptor? _feedSliver;
  List<VideoItem> _currentVideos = const <VideoItem>[];
  String? _lastFeedSignature;
  bool _isSearchOpen = false;
  BrowseChip _topic = _all;
  int? _shelfIndex;
  static const _maxFeedWidth = 680.0;

  BrowseChip _selectedTopic(FeedState feed) =>
      feed.selectedChipToken == null && _topic != _live && _topic != _recent
      ? _all
      : _topic;

  void _selectTopic(BrowseChip topic) {
    if (_selectedTopic(ref.read(feedProvider)) == topic) return;
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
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

  Future<void> _reload() {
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
    _initialViewportHeight = null;
  }

  bool get _canInteractWithFeed =>
      mounted &&
      !_isSearchOpen &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      _currentVideos.isNotEmpty &&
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
    if (initial && _scrollController.hasClients && _scrollController.position.hasViewportDimension) {
      _initialViewportHeight = _scrollController.position.viewportDimension;
    }
    final delay = initial
        ? FeedScreen.initialPrefetchDelay
        : FeedScreen.idlePrefetchDelay;
    _idlePrefetchTimer = Timer(delay, () {
      _idlePrefetchTimer = null;
      _initialViewportHeight = null;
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
    if (!_canInteractWithFeed) return;
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.isScrollingNotifier.value || !position.hasViewportDimension) {
      return;
    }
    final sliver = _feedSliver;
    if (sliver == null || !sliver.attached || sliver.geometry == null) return;
    final height = position.viewportDimension;
    if (!height.isFinite || height <= 0) return;

    // Read only already-laid-out children at idle, not the entire feed or
    // every scroll tick. Cache-extent rows are mounted but not visible.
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
      var index = sliver.indexOf(row);
      if (_shelfIndex != null) {
        if (index == _shelfIndex) continue;
        if (index > _shelfIndex!) index--;
      }
      if (index >= _currentVideos.length) continue;
      final video = _currentVideos[index];
      if (video.id.trim().isNotEmpty) {
        rows.add((
          video: video,
          distance: (top + row.size.height / 2 - center).abs(),
        ));
      }
    }
    // At the very top keep the first card first (Wave 4B). Once scrolled,
    // precache the nearest card to the viewport center first.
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
      ref.read(playerProvider.notifier).prefetchWatchCandidates(
        candidates.values.toList(),
      ),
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
    final shelf =
        feed.shortsShelf.isNotEmpty &&
        selectedTopic != _live &&
        selectedTopic != _recent;
    _shelfIndex = shelf ? (videos.isEmpty ? 0 : 1) : null;
    final rows = videos.length + (shelf ? 1 : 0);
    final Widget content;
    if (rows == 0 && feed.continuationToken == null) {
      _feedSliver = null;
      _lastFeedSignature = null;
      _cancelIdlePrefetch();
      content = feed.isLoading
          ? const FeedSkeleton()
          : _FeedRetry(error: feed.errorMessage != null, onRetry: _reload);
    } else {
      final signature =
          '${videos.length}:${Object.hashAll(videos.map((v) => v.id))}';
      if (signature != _lastFeedSignature) {
        final initial = _lastFeedSignature == null;
        _lastFeedSignature = signature;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && signature == _lastFeedSignature && _currentVideos.isNotEmpty) {
            _scheduleIdlePrefetch(_currentVideos, initial: initial);
          }
        });
      }
      content = RefreshIndicator(
        key: ValueKey(feed.selectedChipToken),
        color: const Color(0xFFFF0033),
        backgroundColor: const Color(0xFF212121),
        onRefresh: _reload,
        child: NotificationListener<Notification>(
          onNotification: (notification) {
            if (notification is ScrollNotification) {
              return _handleScrollNotification(notification);
            }
            if (notification is ScrollMetricsNotification &&
                notification.metrics.viewportDimension != _initialViewportHeight &&
                notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical) {
              _scheduleIdlePrefetch(_currentVideos);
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
                if (index == _shelfIndex) {
                  return ShortsShelf(videos: feed.shortsShelf);
                }
                if (shelf && index > _shelfIndex!) index--;
                // The ListView builder's context belongs to its lazy sliver.
                // Keep a single render handle, never a per-video GlobalKey.
                _feedSliver = context is SliverMultiBoxAdaptorElement
                    ? context.renderObject
                    : context
                          .findAncestorRenderObjectOfType<
                            RenderSliverMultiBoxAdaptor
                          >();
                final video = videos[index];
                return VideoCard(
                  // Cancel a pointer held across replacement of this slot.
                  key: ValueKey((index, video.id)),
                  video: video,
                  onMore: () {
                    if (!_canInteractWithFeed) return;
                    // The menu may outlive a card removed during refresh.
                    unawaited(
                      VideoCard.showActions(
                        this.context,
                        video,
                        onHide: () => notifier.hide(video),
                        onDontRecommend: () =>
                            notifier.dontRecommendChannel(video),
                      ),
                    );
                  },
                  onPointerDown: () {
                    _cancelIdlePrefetch();
                    if (!_canInteractWithFeed) return;
                    ref
                        .read(playerProvider.notifier)
                        .prefetchPointerDown(video);
                  },
                  onTap: () {
                    if (!_canInteractWithFeed) return;
                    _cancelIdlePrefetch();
                    openWatch(context, ref, video);
                  },
                );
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
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xFFFF0033),
                  borderRadius: BorderRadius.all(Radius.circular(6)),
                ),
                child: SizedBox(
                  width: 30,
                  height: 21,
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
              SizedBox(width: 5),
              Text(
                'KTuber',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                  letterSpacing: -0.8,
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.local_fire_department_outlined),
            tooltip: 'Thịnh hành',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const TrendingScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Cài đặt',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.search),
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
  const _FeedRetry({required this.error, required this.onRetry, this.topics});

  final bool error;
  final VoidCallback onRetry;
  final Widget? topics;

  _FeedRetry withTopics(Widget header) =>
      _FeedRetry(error: error, onRetry: onRetry, topics: header);

  @override
  Widget build(BuildContext context) {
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
                  const Icon(
                    Icons.error_outline,
                    color: Color(0xFFAAAAAA),
                    size: 36,
                  ),
                  const SizedBox(height: 12),
                ],
                Text(
                  error
                      ? 'Không thể tải video. Hãy kiểm tra kết nối.'
                      : 'Không có video nào',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: error
                        ? Theme.of(context).colorScheme.onSurface
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    foregroundColor: Theme.of(context).scaffoldBackgroundColor,
                    backgroundColor: Theme.of(context).colorScheme.onSurface,
                  ),
                  onPressed: onRetry,
                  child: const Text('Thử lại'),
                ),
                if (error)
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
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
              child: Semantics(
                selected: selected == topic,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onSelected(topic),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Center(
                      child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: selected == topic
                              ? Theme.of(context).colorScheme.onSurface
                              : Theme.of(context).colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          topic.label,
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                            color: selected == topic
                                ? Theme.of(context).scaffoldBackgroundColor
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
