import 'dart:async';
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

enum _Topic {
  all('Tất cả'),
  music('Âm nhạc'),
  games('Trò chơi'),
  news('Tin tức'),
  live('Trực tiếp'),
  podcast('Podcast'),
  recent('Mới tải lên');

  const _Topic(this.label);
  final String label;
}

// Keep topic requests out of Search's history, drafts and filter state.
// Watch only the current query, so a late result cannot replace another tab.
final _topicVideos = FutureProvider.autoDispose.family<List<VideoItem>, _Topic>(
  (ref, topic) => ref.watch(innertubeClientProvider).search(topic.label),
);

// Home has localized publication text, not a timestamp. Match recent, explicit
// relative ages only, never infer the age from the title or the feed order.
final _recentAge = RegExp(
  r'^(?:vừa xong|just now|(?:[0-9]+ (?:giây|phút)|(?:[0-9]|1[0-9]|2[0-3]) giờ) trước|(?:[0-9]+ (?:seconds?|minutes?)|(?:[0-9]|1[0-9]|2[0-3]) hours?) ago)$',
  caseSensitive: false,
);

class FeedScreen extends ConsumerStatefulWidget {
  static const Duration idlePrefetchDelay = Duration(milliseconds: 450);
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
  RenderSliverMultiBoxAdaptor? _feedSliver;
  List<VideoItem> _currentVideos = const <VideoItem>[];
  String? _lastFeedSignature;
  bool _isSearchOpen = false;
  _Topic _topic = _Topic.all;
  static const _maxFeedWidth = 680.0;

  bool get _usesHome =>
      _topic == _Topic.all || _topic == _Topic.live || _topic == _Topic.recent;

  void _selectTopic(_Topic topic) {
    if (_topic == topic) return;
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _cancelIdlePrefetch();
    _currentVideos = const [];
    _lastFeedSignature = null;
    setState(() => _topic = topic);
  }

  Future<void> _reload() async {
    // A second tap can arrive before the retry button is replaced.
    final loading = _usesHome
        ? ref.read(feedProvider).isLoading
        : ref.read(_topicVideos(_topic)).isLoading;
    if (loading) return;
    _cancelIdlePrefetch();
    _lastFeedSignature = null;
    try {
      final pending = _usesHome
          ? ref.refresh(feedProvider.future)
          : ref.refresh(_topicVideos(_topic).future);
      await pending;
    } catch (_) {
      // The watched AsyncValue renders the error with a retry action.
    }
  }

  Widget _retryContent({required bool loading, bool error = false}) {
    if (loading) return const FeedSkeleton();
    return _FeedRetry(error: error, onRetry: _reload);
  }

  void _unavailable(String feature) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$feature chưa được hỗ trợ.')));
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
      _currentVideos.isNotEmpty &&
      ref.read(activeTabIndexProvider) == 0 &&
      !ref.read(playerExpandedProvider) &&
      !ref.read(isInPipModeProvider);

  void _scheduleIdlePrefetch(List<VideoItem> videos) {
    _cancelIdlePrefetch();
    if (!mounted || videos.isEmpty) return;
    if (_isSearchOpen ||
        (ModalRoute.of(context)?.isCurrent == false) ||
        ref.read(activeTabIndexProvider) != 0 ||
        ref.read(playerExpandedProvider) ||
        ref.read(isInPipModeProvider)) {
      return;
    }
    _idlePrefetchTimer = Timer(FeedScreen.idlePrefetchDelay, () {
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
    final rows = <({String id, double distance})>[];
    for (
      var row = sliver.firstChild;
      row != null;
      row = sliver.childAfter(row)
    ) {
      if (!row.hasSize) continue;
      final top = sliver.childMainAxisPosition(row);
      if (top >= height) break;
      if (top + row.size.height <= 0) continue;
      final index = sliver.indexOf(row);
      if (index >= _currentVideos.length) continue;
      final id = _currentVideos[index].id.trim();
      if (id.isNotEmpty) {
        rows.add((
          id: id,
          distance: (top + row.size.height / 2 - center).abs(),
        ));
      }
    }
    // At the very top keep the first card first (Wave 4B). Once scrolled,
    // precache the nearest card to the viewport center first.
    if (position.extentBefore > 0) {
      rows.sort((a, b) => a.distance.compareTo(b.distance));
    }
    final top2Ids = rows.map((row) => row.id).toSet().take(2).toList();
    if (top2Ids.isEmpty) return;
    unawaited(
      ref.read(playerProvider.notifier).prefetchWatchCandidates(top2Ids),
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

    final feedAsync = _usesHome
        ? ref.watch(feedProvider)
        : ref.watch(_topicVideos(_topic));

    final content = feedAsync.when(
      data: (items) {
        final videos = switch (_topic) {
          _Topic.live => items.where(VideoCard.isLive).toList(),
          _Topic.recent =>
            items
                .where(
                  (item) =>
                      _recentAge.hasMatch(item.publishedTime?.trim() ?? ''),
                )
                .toList(),
          _ => items,
        };
        _currentVideos = videos;
        if (videos.isEmpty) {
          _feedSliver = null;
          _lastFeedSignature = null;
          _cancelIdlePrefetch();
          return _retryContent(loading: feedAsync.isLoading);
        }
        final signature =
            '${videos.length}:${Object.hashAll(videos.map((v) => v.id))}';
        if (signature != _lastFeedSignature) {
          _lastFeedSignature = signature;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _currentVideos.isNotEmpty) {
              _scheduleIdlePrefetch(_currentVideos);
            }
          });
        }
        return RefreshIndicator(
          // Scope a pending pull to its source. Live/Recent share Home data.
          key: ValueKey(_usesHome ? _Topic.all : _topic),
          color: const Color(0xFFFF0033),
          backgroundColor: const Color(0xFF212121),
          onRefresh: _reload,
          child: NotificationListener<Notification>(
            onNotification: (notification) {
              if (notification is ScrollNotification) {
                return _handleScrollNotification(notification);
              }
              if (notification is ScrollMetricsNotification &&
                  notification.depth == 0 &&
                  notification.metrics.axis == Axis.vertical) {
                _scheduleIdlePrefetch(_currentVideos);
              }
              return false;
            },
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              controller: _scrollController,
              padding: const EdgeInsets.only(bottom: 80),
              itemCount: videos.length,
              itemBuilder: (context, index) {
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
                    unawaited(VideoCard.showActions(this.context, video));
                  },
                  onPointerDown: () {
                    if (!_canInteractWithFeed) return;
                    ref
                        .read(playerProvider.notifier)
                        .prefetchPointerDown(video.id);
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
        );
      },
      loading: () {
        _feedSliver = null;
        _currentVideos = const <VideoItem>[];
        _lastFeedSignature = null;
        _cancelIdlePrefetch();
        return const FeedSkeleton();
      },
      error: (err, stack) {
        _feedSliver = null;
        _currentVideos = const <VideoItem>[];
        _lastFeedSignature = null;
        _cancelIdlePrefetch();
        return _retryContent(loading: feedAsync.isLoading, error: true);
      },
    );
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
            icon: const Icon(Icons.cast),
            tooltip: 'Truyền',
            onPressed: () => _unavailable('Truyền đến thiết bị khác'),
          ),
          IconButton(
            icon: const Icon(Icons.notifications_outlined),
            tooltip: 'Thông báo',
            onPressed: () => _unavailable('Thông báo'),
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
              selected: _topic,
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
                    color: error ? Theme.of(context).colorScheme.onSurface : Theme.of(context).colorScheme.onSurfaceVariant,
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicStrip extends StatelessWidget {
  const _TopicStrip({required this.selected, required this.onSelected});

  final _Topic selected;
  final ValueChanged<_Topic> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final topic in _Topic.values)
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
