import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/shorts_item.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/player/player_state.dart';
import '../../channel/presentation/channel_screen.dart';
import '../../comments/presentation/comments_bottom_sheet.dart';
import '../../comments/providers/comments_provider.dart';
import '../../player/providers/player_provider.dart';
import '../../search/presentation/search_screen.dart';
import '../providers/shorts_provider.dart';
import 'widgets/shorts_video_card.dart';

class ShortsScreen extends ConsumerStatefulWidget {
  const ShortsScreen({super.key});

  @override
  ConsumerState<ShortsScreen> createState() => _ShortsScreenState();
}

class _ShortsScreenState extends ConsumerState<ShortsScreen> {
  late final PageController _pageController;
  int? _lastActiveTab;
  bool? _lastExpanded;
  bool? _lastInPip;
  bool _isSearchOpen = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: ref.read(shortsProvider).currentIndex,
    );
    _lastActiveTab = ref.read(activeTabIndexProvider);
    _lastExpanded = ref.read(playerExpandedProvider);
    _lastInPip = ref.read(isInPipModeProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentState = ref.read(shortsProvider);
      final isActive = ref.read(isShortsActiveProvider) && !_isSearchOpen;
      if (currentState.items.isEmpty && !currentState.isLoading) {
        ref.read(shortsProvider.notifier).activateAndLoad(isActive: isActive);
      } else if (isActive && !currentState.isActive) {
        ref.read(shortsProvider.notifier).setActive(true);
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  // A swipe or tab change cancels the previous card's asynchronous actions,
  // even if the user returns to the same video before a request finishes.
  int _intent = 0;
  int? _openingChannel;
  int? _openingComments;

  ShortsItem? get _current {
    final state = ref.read(shortsProvider);
    return state.currentIndex >= 0 && state.currentIndex < state.items.length
        ? state.items[state.currentIndex]
        : null;
  }

  bool _isOnCard(ShortsItem item) =>
      mounted &&
      !_isSearchOpen &&
      ref.read(isShortsActiveProvider) &&
      _current?.videoId == item.videoId &&
      ModalRoute.of(context)?.isCurrent != false;

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _share(ShortsItem item) async {
    try {
      final link = Uri(
        scheme: 'https',
        host: 'www.youtube.com',
        pathSegments: ['shorts', item.videoId],
      );
      await Clipboard.setData(ClipboardData(text: link.toString()));
      _notice('Đã sao chép liên kết Shorts.');
    } catch (_) {
      _notice('Không thể sao chép liên kết.');
    }
  }

  Future<void> _openChannel(ShortsItem item) async {
    final intent = _intent;
    if (_openingChannel == intent || !_isOnCard(item)) return;
    _openingChannel = intent;
    try {
      // A Short contains no reliable channel ID. Resolve only on explicit tap
      // and hand off the actual subscription to the channel's own controls.
      final current = await ref
          .read(innertubeClientProvider)
          .fetchWatchNext(item.videoId);
      if (intent != _intent || !_isOnCard(item)) return;
      if (current.channelId.trim().isEmpty || current.videoId != item.videoId) {
        _notice('Không tìm thấy kênh của video này.');
        return;
      }
      await _openPage(ChannelScreen(channelId: current.channelId));
    } catch (_) {
      if (intent == _intent && _isOnCard(item)) {
        _notice('Không thể mở kênh. Hãy thử lại.');
      }
    } finally {
      if (_openingChannel == intent) _openingChannel = null;
    }
  }

  Future<void> _openSearch() => _openPage(const SearchScreen());
  Future<void> _openPage(Widget page) async {
    if (_isSearchOpen || ModalRoute.of(context)?.isCurrent == false) return;
    final intent = ++_intent;
    _isSearchOpen = true;
    final shortsBeforeSearch = ref.read(shortsProvider);
    final watchBeforeSearch = ref.read(playerProvider);
    final wasYieldingToWatch =
        !shortsBeforeSearch.isPlaying &&
        (!shortsBeforeSearch.isLoading ||
            ref.read(shortsProvider.notifier).isYieldingPendingFeedToWatch) &&
        (watchBeforeSearch.isPlaying || watchBeforeSearch.isLoading);
    try {
      await ref.read(shortsProvider.notifier).setActive(false);
      // A new intent may supersede this push while the native pause is pending.
      // Still restore playback below if Shorts is visible again.
      if (mounted &&
          intent == _intent &&
          ref.read(isShortsActiveProvider) &&
          ModalRoute.of(context)?.isCurrent != false) {
        await Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => page));
      }
    } finally {
      _isSearchOpen = false;
    }
    if (!mounted) return;
    if (ref.read(isShortsActiveProvider)) {
      final watchState = ref.read(playerProvider);
      final watchActiveAudio = watchState.isPlaying || watchState.isLoading;
      await ref
          .read(shortsProvider.notifier)
          .setActive(
            true,
            fromWatchCollapse:
                watchActiveAudio && (wasYieldingToWatch || intent != _intent),
          );
    }
  }

  Widget _buildContent(BuildContext context, ShortsState shortsState) {
    if (shortsState.isLoading && shortsState.items.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xffff0033)),
      );
    }

    if (shortsState.items.isEmpty) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 52, 16, 0),
          child: Center(
            child: SingleChildScrollView(
              // Anchor Retry in view even when large text needs scrolling.
              reverse: true,
              primary: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.video_collection_outlined,
                    color: Colors.white38,
                    size: 48,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Không tìm thấy video Shorts nào',
                    style: TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () {
                      final isActive =
                          ref.read(isShortsActiveProvider) && !_isSearchOpen;
                      ref
                          .read(shortsProvider.notifier)
                          .activateAndLoad(isActive: isActive);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xfff1f1f1),
                      foregroundColor: const Color(0xff0f0f0f),
                    ),
                    child: const Text('Thử lại'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return PageView.builder(
      controller: _pageController,
      scrollDirection: Axis.vertical,
      itemCount: shortsState.items.length,
      onPageChanged: (index) {
        _intent++;
        ref.read(shortsProvider.notifier).setIndex(index);
      },
      itemBuilder: (context, index) {
        final item = shortsState.items[index];
        final isCurrent = index == shortsState.currentIndex;

        return ShortsVideoCard(
          item: item,
          isPlaying: shortsState.isPlaying,
          isCurrent: isCurrent,
          textureId: shortsState.shortsTextureId,
          isFirstFrameRendered: shortsState.isFirstFrameRendered,
          instantReveal: isCurrent && shortsState.isPreDecodedHit,
          renderedVideoId: shortsState.activeVideoId,
          videoWidth: shortsState.videoWidth,
          videoHeight: shortsState.videoHeight,
          errorMessage: isCurrent ? shortsState.errorMessage : null,
          onRetry: () {
            ref.read(shortsProvider.notifier).retryCurrentShort();
          },
          onTogglePlay: () {
            if (_isOnCard(item)) {
              ref.read(shortsProvider.notifier).togglePlay();
            }
          },
          onLike: () {
            if (_isOnCard(item)) {
              ref.read(shortsProvider.notifier).toggleLike(index);
            }
          },
          onShare: () => _share(item),
          onOpenChannel: () => _openChannel(item),
          onComments: () async {
            final intent = _intent;
            if (_openingComments == intent || !_isOnCard(item)) return;
            _openingComments = intent;
            final client = ref.read(innertubeClientProvider);
            try {
              final watchNext = await client.fetchWatchNext(item.videoId);
              if (!context.mounted || intent != _intent || !_isOnCard(item)) {
                return;
              }
              if (watchNext.commentsDisabled ||
                  watchNext.commentContinuationToken?.isNotEmpty != true) {
                _notice(
                  watchNext.commentsDisabled
                      ? 'Video này đã tắt bình luận.'
                      : 'Không có bình luận để hiển thị.',
                );
                return;
              }
              ref
                  .read(commentsProvider.notifier)
                  .loadInitialComments(watchNext.commentContinuationToken!);
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (ctx) {
                  return Consumer(
                    builder: (context, ref, _) {
                      final commentsState = ref.watch(commentsProvider);
                      return CommentsBottomSheet(
                        commentCountText: watchNext.commentCount != null
                            ? '${watchNext.commentCount}'
                            : '',
                        comments: commentsState.comments,
                        isLoading: commentsState.isLoading,
                        onSortChanged: null,
                        onLoadReplies: (token) => ref
                            .read(innertubeClientProvider)
                            .fetchComments(token),
                        onLoadMore: () {
                          ref.read(commentsProvider.notifier).loadMore();
                        },
                        onTimestampTap: (_) => Navigator.pop(ctx),
                      );
                    },
                  );
                },
              );
            } catch (_) {
              if (intent == _intent && _isOnCard(item)) {
                _notice('Không tải được bình luận. Hãy thử lại.');
              }
            } finally {
              if (_openingComments == intent) _openingComments = null;
            }
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(activeTabIndexProvider, (previous, next) {
      if (next != 1) {
        _lastActiveTab = next;
      }
    });

    ref.listen<bool>(isShortsActiveProvider, (previous, next) {
      if (previous != next) {
        if (!next) _intent++;
        final currentTab = ref.read(activeTabIndexProvider);
        final currentExpanded = ref.read(playerExpandedProvider);
        final currentInPip = ref.read(isInPipModeProvider);
        final fromWatchCollapse =
            next &&
            (_lastExpanded == true || _lastInPip == true) &&
            !currentExpanded &&
            !currentInPip &&
            _lastActiveTab == 1 &&
            currentTab == 1;
        _lastActiveTab = currentTab;
        _lastExpanded = currentExpanded;
        _lastInPip = currentInPip;
        if (next && _isSearchOpen) {
          return;
        }
        ref
            .read(shortsProvider.notifier)
            .setActive(next, fromWatchCollapse: fromWatchCollapse);
      }
    });

    final shortsState = ref.watch(shortsProvider);

    final index = shortsState.currentIndex;
    final item = index >= 0 && index < shortsState.items.length
        ? shortsState.items[index]
        : null;
    final hasMiniPlayer =
        ref.exists(playerProvider) &&
        ref.watch(playerProvider.select((p) => p.currentVideo != null));
    final scaler = MediaQuery.textScalerOf(context);
    // Match MiniplayerView, including large-text growth above its 60dp base.
    final miniHeight = ((scaler.scale(13.5) + scaler.scale(12)) * 1.2 + 10)
        .ceilToDouble()
        .clamp(60.0, double.infinity);
    const shadow = [
      Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Padding(
        padding: EdgeInsets.only(bottom: hasMiniPlayer ? miniHeight : 0),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildContent(context, shortsState),
            if (item != null &&
                shortsState.isFirstFrameRendered &&
                shortsState.activeVideoId == item.videoId)
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.paddingOf(context).bottom,
                child: _ShortProgress(videoId: item.videoId),
              ),
            Positioned(
              top: 0,
              right: 0,
              left: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 4, 0),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Shorts',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                            shadows: shadow,
                          ),
                        ),
                      ),
                      SizedBox.square(
                        dimension: 44,
                        child: IconButton(
                          key: const ValueKey('shorts_search_button'),
                          icon: const Icon(
                            Icons.search,
                            color: Colors.white,
                            shadows: shadow,
                          ),
                          tooltip: 'Tìm kiếm',
                          onPressed: _openSearch,
                        ),
                      ),
                      if (item != null)
                        SizedBox.square(
                          dimension: 44,
                          child: PopupMenuButton<String>(
                            tooltip: 'Tùy chọn Shorts',
                            color: const Color(0xff212121),
                            icon: const Icon(
                              Icons.more_vert,
                              color: Colors.white,
                              shadows: shadow,
                            ),
                            onSelected: (action) {
                              if (!_isOnCard(item)) return;
                              if (action == 'copy') {
                                _share(item);
                              } else {
                                _openChannel(item);
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'copy',
                                child: Text(
                                  'Sao chép liên kết',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'channel',
                                child: Text(
                                  'Mở kênh',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ],
                          ),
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

// Keep high-frequency playback events out of the vertical PageView.
class _ShortProgress extends ConsumerWidget {
  final String videoId;
  const _ShortProgress({required this.videoId});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.watch(playerServiceProvider);
    return StreamBuilder<KtuberPlayerState>(
      stream: service.shortsStateStream,
      initialData: service.shortsState,
      builder: (context, snapshot) {
        final playback = snapshot.data;
        return LinearProgressIndicator(
          key: const ValueKey('shorts_progress'),
          minHeight: 2,
          color: const Color(0xffff0033),
          backgroundColor: Colors.white24,
          value: playback != null && playback.currentVideo?.id == videoId
              ? playback.progress
              : 0,
          semanticsLabel: 'Tiến độ Shorts',
        );
      },
    );
  }
}
