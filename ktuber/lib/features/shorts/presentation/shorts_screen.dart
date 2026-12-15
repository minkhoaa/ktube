import 'package:flutter/material.dart';
import '../../../core/player/system_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/innertube/models/shorts_item.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/player/player_state.dart';
import '../../channel/presentation/channel_screen.dart';
import '../../comments/presentation/comments_bottom_sheet.dart';
import 'package:flutter/services.dart';
import '../../../core/innertube/models/subscribed_channel.dart';
import '../../player/providers/video_rating_provider.dart';
import '../../player/presentation/widgets/download_quality_dialog.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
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
      if (await shareText(link.toString(), subject: item.title)) return;
      _notice('Đã sao chép liên kết Shorts.');
    } catch (_) {
      _notice('Không thể sao chép liên kết.');
    }
  }

  Future<void> _rate(ShortsItem item, bool dislike) async {
    if (!_isOnCard(item)) return;
    final error = await ref
        .read(videoRatingProvider.notifier)
        .rate(item.toVideoItem(), dislike: dislike);
    if (error != null && _isOnCard(item)) _notice(error);
  }

  Future<void> _openChannel(ShortsItem item, {bool subscribe = false}) async {
    final intent = _intent;
    if (_openingChannel == intent || !_isOnCard(item)) return;
    _openingChannel = intent;
    try {
      var id = item.channelId;
      var title = item.channelTitle;
      var avatar = item.channelAvatarUrl;
      if (id == null || id.trim().isEmpty) {
        final current = await ref
            .read(innertubeClientProvider)
            .fetchWatchNext(item.videoId);
        if (intent != _intent || !_isOnCard(item)) return;
        if (current.channelId.trim().isEmpty ||
            current.videoId != item.videoId) {
          _notice('Không tìm thấy kênh của video này.');
          return;
        }
        id = current.channelId;
        title = current.channelTitle;
        avatar = current.channelAvatarUrl;
      }
      if (subscribe) {
        await ref
            .read(localSubscribedIdsProvider.notifier)
            .toggleSubscribe(
              SubscribedChannel(
                channelId: id,
                title: title ?? id,
                avatarUrl: avatar,
              ),
            );
      } else {
        await _openPage(ChannelScreen(channelId: id));
      }
    } on SubscriptionSyncException catch (e) {
      if (_isOnCard(item)) _notice(e.toString());
    } catch (_) {
      if (intent == _intent && _isOnCard(item)) {
        _notice(
          subscribe
              ? 'Không thể cập nhật đăng ký.'
              : 'Không thể mở kênh. Hãy thử lại.',
        );
      }
    } finally {
      if (_openingChannel == intent) _openingChannel = null;
    }
  }

  Future<void> _openSearch() => _openPage(SearchScreen.session());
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
                  Text(
                    shortsState.errorMessage == null
                        ? 'Không tìm thấy video Shorts nào'
                        : 'Không thể tải Shorts. Kiểm tra kết nối mạng.',
                    style: const TextStyle(color: Colors.white70),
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

    final current = shortsState.items[shortsState.currentIndex];
    final liked = ref.watch(
      userPlaylistsProvider.select(
        (lists) => lists.any(
          (p) => p.id == 'liked_videos' && p.videoIds.contains(current.videoId),
        ),
      ),
    );
    final disliked = ref.watch(
      videoRatingProvider.select((ids) => ids.contains(current.videoId)),
    );
    final subscribed =
        current.channelId != null &&
        ref.watch(
          localSubscribedIdsProvider.select(
            (ids) => ids.contains(current.channelId),
          ),
        );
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
          item: isCurrent ? item.copyWith(isLiked: liked) : item,
          isSubscribed: isCurrent && subscribed,
          isDisliked: isCurrent && !liked && disliked,
          onSubscribe: () => _openChannel(item, subscribe: true),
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
          onLike: () => _rate(item, false),
          onDislike: () => _rate(item, true),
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
              if (watchNext.commentsDisabled) {
                _notice('Video này đã tắt bình luận.');
                return;
              }
              showVideoComments(
                context,
                ref,
                videoId: item.videoId,
                token: watchNext.commentContinuationToken,
                count: watchNext.commentCount,
                disabled: false,
                activeVideoId: () => mounted && _intent == intent
                    ? ref.read(shortsProvider).activeVideoId
                    : null,
                seek: (time) =>
                    ref.read(shortsProvider.notifier).seek(item.videoId, time),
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
    ref.listen(tabReselectCounterProvider(1), (_, _) {
      if (_pageController.hasClients &&
          ref.read(shortsProvider).items.length > 1) {
        _pageController.jumpToPage(0);
      } else {
        ref.read(shortsProvider.notifier).loadFeed();
      }
    });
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
        if (next &&
            (_isSearchOpen || ModalRoute.of(context)?.isCurrent == false)) {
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
    const shadow = [
      Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildContent(context, shortsState),
          if (item != null &&
              index == shortsState.items.length - 1 &&
              (shortsState.pageFailed || shortsState.continuationToken != null))
            Positioned(
              bottom: 50,
              left: 0,
              right: 0,
              child: Center(
                child: FilledButton(
                  onPressed: shortsState.loadingMore
                      ? null
                      : ref.read(shortsProvider.notifier).loadMore,
                  child: Text(shortsState.pageFailed ? 'Thử lại' : 'Tải thêm'),
                ),
              ),
            ),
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
                    if (item != null)
                      IconButton(
                        tooltip: shortsState.muted ? 'Bật tiếng' : 'Tắt tiếng',
                        icon: Icon(
                          shortsState.muted
                              ? Icons.volume_off
                              : Icons.volume_up,
                          color: Colors.white,
                          shadows: shadow,
                        ),
                        onPressed: () async {
                          try {
                            await ref
                                .read(shortsProvider.notifier)
                                .toggleMute();
                          } catch (_) {
                            _notice('Không thể thay đổi âm lượng.');
                          }
                        },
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
                          onSelected: (action) async {
                            if (!_isOnCard(item)) return;
                            final video = item.toVideoItem();
                            switch (action) {
                              case 'copy':
                                try {
                                  await Clipboard.setData(
                                    ClipboardData(
                                      text:
                                          'https://www.youtube.com/shorts/${item.videoId}',
                                    ),
                                  );
                                  _notice('Đã sao chép liên kết Shorts.');
                                } catch (_) {
                                  _notice('Không thể sao chép liên kết.');
                                }
                              case 'share':
                                await _share(item);
                              case 'channel':
                                await _openChannel(item);
                              case 'save':
                                showModalBottomSheet<void>(
                                  context: context,
                                  isScrollControlled: true,
                                  builder: (_) => SaveToPlaylistBottomSheet(
                                    videoId: video.id,
                                    video: video,
                                  ),
                                );
                              case 'download':
                                await showDownloadDialog(context, ref, video);
                              case 'skip':
                                if (index == shortsState.items.length - 1) {
                                  await ref
                                      .read(shortsProvider.notifier)
                                      .loadMore();
                                }
                                if (!_isOnCard(item) ||
                                    !_pageController.hasClients) {
                                  return;
                                }
                                if (index + 1 <
                                    ref.read(shortsProvider).items.length) {
                                  await _pageController.nextPage(
                                    duration: const Duration(milliseconds: 260),
                                    curve: Curves.easeOut,
                                  );
                                } else {
                                  _notice('Không còn video Shorts.');
                                }
                            }
                          },
                          itemBuilder: (_) => [
                            for (final entry in const {
                              'copy': 'Sao chép liên kết',
                              'save': 'Lưu vào danh sách phát',
                              'download': 'Tải xuống',
                              'share': 'Chia sẻ',
                              'channel': 'Đi tới kênh',
                              'skip': 'Không quan tâm',
                            }.entries)
                              PopupMenuItem(
                                value: entry.key,
                                child: Text(
                                  entry.value,
                                  style: const TextStyle(color: Colors.white),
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
        final duration = playback?.currentVideo?.id == videoId
            ? playback?.duration.inMilliseconds ?? 0
            : 0;
        return _Scrubber(
          key: ValueKey(videoId),
          duration: duration,
          progress: duration > 0 ? playback!.progress : 0,
          seek: (d) => ref.read(shortsProvider.notifier).seek(videoId, d),
        );
      },
    );
  }
}

class _Scrubber extends StatefulWidget {
  final int duration;
  final double progress;
  final ValueChanged<Duration> seek;
  const _Scrubber({
    super.key,
    required this.duration,
    required this.progress,
    required this.seek,
  });
  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _drag;
  void _seek(double value) {
    if (widget.duration > 0) {
      widget.seek(
        Duration(milliseconds: (widget.duration * value.clamp(0, 1)).round()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _drag ?? widget.progress;
    return Semantics(
      label: 'Tiến độ Shorts',
      value: '${(progress * 100).round()}%',
      increasedValue: '${((progress + .05).clamp(0, 1) * 100).round()}%',
      decreasedValue: '${((progress - .05).clamp(0, 1) * 100).round()}%',
      onIncrease: () => _seek(progress + .05),
      onDecrease: () => _seek(progress - .05),
      child: LayoutBuilder(
        builder: (context, box) {
          double fraction(Offset offset) =>
              (offset.dx / box.maxWidth).clamp(0, 1);
          return GestureDetector(
            key: const ValueKey('shorts_scrubber'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => _seek(fraction(details.localPosition)),
            onHorizontalDragStart: (d) =>
                setState(() => _drag = fraction(d.localPosition)),
            onHorizontalDragUpdate: (d) =>
                setState(() => _drag = fraction(d.localPosition)),
            onHorizontalDragCancel: () => setState(() => _drag = null),
            onHorizontalDragEnd: (_) {
              _seek(_drag ?? progress);
              setState(() => _drag = null);
            },
            child: SizedBox(
              height: 44,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: LinearProgressIndicator(
                  key: const ValueKey('shorts_progress'),
                  minHeight: _drag == null ? 2 : 6,
                  color: const Color(0xffff0033),
                  backgroundColor: Colors.white24,
                  value: progress,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
