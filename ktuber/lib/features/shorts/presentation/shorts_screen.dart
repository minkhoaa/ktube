import 'package:flutter/material.dart';
import '../../../core/player/system_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/innertube/models/shorts_item.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/player/player_state.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/yt_theme.dart';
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
  AppLifecycleState? _lastLifecycle;
  bool _isSearchOpen = false;
  bool _cleanMode = false;

  Future<void> _showPlaybackOptions(ShortsItem item) async {
    if (!_isCurrentShortActive(item)) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_full),
              title: const Text('Mở trong trình phát đầy đủ'),
              onTap: () => Navigator.pop(sheetContext, 'watch'),
            ),
            SwitchListTile(
              title: const Text('Chế độ xem gọn'),
              value: _cleanMode,
              onChanged: (_) => Navigator.pop(sheetContext, 'clean'),
            ),
            Consumer(
              builder: (_, sheetRef, _) {
                final speed = sheetRef.watch(
                  shortsProvider.select((s) => s.playbackSpeed),
                );
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tốc độ phát · ${speed == 1.0 ? 'Chuẩn' : '${speed}x'}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final rate in const [
                            0.5,
                            0.75,
                            1.0,
                            1.25,
                            1.5,
                            2.0,
                          ])
                            ChoiceChip(
                              label: Text(rate == 1.0 ? 'Chuẩn' : '${rate}x'),
                              selected: speed == rate,
                              onSelected: (_) => sheetRef
                                  .read(shortsProvider.notifier)
                                  .setPlaybackSpeed(rate),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
            Consumer(
              builder: (_, sheetRef, _) => SwitchListTile(
                title: const Text('Tự chuyển Short kế tiếp'),
                value: sheetRef.watch(shortsProvider.select((s) => s.autoNext)),
                onChanged: (enabled) =>
                    sheetRef.read(shortsProvider.notifier).setAutoNext(enabled),
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted || !_isCurrentShortActive(item)) return;
    if (action == 'clean') {
      setState(() => _cleanMode = !_cleanMode);
    } else if (action == 'watch') {
      final position = ref
          .read(shortsProvider.notifier)
          .positionFor(item.videoId);
      final play = ref
          .read(playerProvider.notifier)
          .playVideo(item.toVideoItem(), startPositionMs: position);
      ref.read(playerExpandedProvider.notifier).state = true;
      await play;
    }
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: ref.read(shortsProvider).currentIndex,
    );
    _lastActiveTab = ref.read(activeTabIndexProvider);
    _lastExpanded = ref.read(playerExpandedProvider);
    _lastInPip = ref.read(isInPipModeProvider);
    _lastLifecycle = ref.read(appLifecycleStateProvider);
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

  int _intent = 0;
  int? _openingChannel;
  int? _openingComments;

  ShortsItem? get _current {
    final state = ref.read(shortsProvider);
    return state.currentIndex >= 0 && state.currentIndex < state.items.length
        ? state.items[state.currentIndex]
        : null;
  }

  bool _isCurrentShortActive(ShortsItem item) =>
      mounted &&
      !_isSearchOpen &&
      ref.read(isShortsActiveProvider) &&
      _current?.videoId == item.videoId &&
      ModalRoute.of(context)?.isCurrent != false;

  void _showSnackBarMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _shareShortVideo(ShortsItem item) async {
    try {
      final link = Uri(
        scheme: 'https',
        host: 'www.youtube.com',
        pathSegments: ['shorts', item.videoId],
      );
      if (await shareText(link.toString(), subject: item.title)) return;
      _showSnackBarMessage('Đã sao chép liên kết Shorts.');
    } catch (_) {
      _showSnackBarMessage('Không thể sao chép liên kết.');
    }
  }

  Future<void> _rateShortVideo(ShortsItem item, bool dislike) async {
    if (!_isCurrentShortActive(item)) return;
    final error = await ref
        .read(videoRatingProvider.notifier)
        .rate(item.toVideoItem(), dislike: dislike);
    if (error != null && _isCurrentShortActive(item)) _showSnackBarMessage(error);
  }

  Future<void> _openChannel(ShortsItem item, {bool subscribe = false}) async {
    final intent = _intent;
    if (_openingChannel == intent || !_isCurrentShortActive(item)) return;
    _openingChannel = intent;
    try {
      var id = item.channelId;
      var title = item.channelTitle;
      var avatar = item.channelAvatarUrl;
      if (id == null || id.trim().isEmpty) {
        final current = await ref
            .read(innertubeClientProvider)
            .fetchWatchNext(item.videoId);
        if (intent != _intent || !_isCurrentShortActive(item)) return;
        if (current.channelId.trim().isEmpty ||
            current.videoId != item.videoId) {
          _showSnackBarMessage('Không tìm thấy kênh của video này.');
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
      if (_isCurrentShortActive(item)) _showSnackBarMessage(e.toString());
    } catch (_) {
      if (intent == _intent && _isCurrentShortActive(item)) {
        _showSnackBarMessage(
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
      return Center(
        child: CircularProgressIndicator(color: KtuberPalette.dark.actionBg),
      );
    }

    if (shortsState.items.isEmpty) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 52, 16, 0),
          child: Center(
            child: SingleChildScrollView(
              reverse: true,
              primary: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    KtuberIcons.shorts,
                    color: Colors.white38,
                    size: 48,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    (shortsState.feedErrorMessage == null &&
                            shortsState.errorMessage == null)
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
                      backgroundColor: KtuberPalette.dark.actionBg,
                      foregroundColor: KtuberPalette.dark.actionFg,
                      side: BorderSide.none,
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
          isCurrent: isCurrent && shortsState.isActive,
          buffering: shortsState.buffering,
          cleanMode: _cleanMode,
          onMore: isCurrent ? () => _showPlaybackOptions(item) : null,
          onSpeedHold: isCurrent
              ? (held) => ref
                    .read(shortsProvider.notifier)
                    .holdSpeed(item.videoId, held)
              : null,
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
            if (_isCurrentShortActive(item)) {
              ref.read(shortsProvider.notifier).togglePlay();
            }
          },
          onLike: () => _rateShortVideo(item, false),
          onDislike: () => _rateShortVideo(item, true),
          onShare: () => _shareShortVideo(item),
          onOpenChannel: () => _openChannel(item),
          onComments: () async {
            final intent = _intent;
            if (_openingComments == intent || !_isCurrentShortActive(item)) return;
            _openingComments = intent;
            try {
              final currentShort = _current ?? item;
              String? token = currentShort.commentContinuationToken;
              int? count = int.tryParse(
                currentShort.commentCountText?.replaceAll(
                      RegExp(r'[^0-9]'),
                      '',
                    ) ??
                    '',
              );
              bool disabled = currentShort.commentsDisabled;
              if (token == null && !disabled) {
                final client = ref.read(innertubeClientProvider);
                final watchNext = await client.fetchWatchNext(item.videoId);
                if (!context.mounted || intent != _intent || !_isCurrentShortActive(item)) {
                  return;
                }
                token = watchNext.commentContinuationToken;
                count = watchNext.commentCount;
                disabled = watchNext.commentsDisabled;
              }
              if (disabled) {
                _showSnackBarMessage('Video này đã tắt bình luận.');
                return;
              }
              showVideoComments(
                context,
                ref,
                videoId: item.videoId,
                token: token,
                count: count,
                disabled: false,
                activeVideoId: () => mounted && _intent == intent
                    ? ref.read(shortsProvider).activeVideoId
                    : null,
                seek: (time) =>
                    ref.read(shortsProvider.notifier).seek(item.videoId, time),
              );
            } catch (_) {
              if (intent == _intent && _isCurrentShortActive(item)) {
                _showSnackBarMessage('Không tải được bình luận. Hãy thử lại.');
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
    ref.listen(shortsProvider.select((s) => s.currentIndex), (_, index) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_pageController.hasClients ||
            ref.read(shortsProvider).currentIndex != index) {
          return;
        }
        if (_pageController.page?.round() != index) {
          _pageController.jumpToPage(index);
        }
      });
    });
    ref.listen<int>(shortsProvider.select((s) => s.currentIndex), (_, next) {
      if (_pageController.hasClients &&
          (_pageController.page?.round() ?? -1) != next) {
        _pageController.jumpToPage(next);
      }
    });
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

    ref.listen<AppLifecycleState>(appLifecycleStateProvider, (previous, next) {
      if (next != AppLifecycleState.resumed) {
        _lastLifecycle = next;
      }
    });

    ref.listen<bool>(isShortsActiveProvider, (previous, next) {
      if (previous != next) {
        if (!next) _intent++;
        final currentTab = ref.read(activeTabIndexProvider);
        final currentExpanded = ref.read(playerExpandedProvider);
        final currentInPip = ref.read(isInPipModeProvider);
        final currentLifecycle = ref.read(appLifecycleStateProvider);
        final resumedFromBackground =
            next &&
            _lastLifecycle != null &&
            _lastLifecycle != AppLifecycleState.resumed &&
            currentLifecycle == AppLifecycleState.resumed &&
            _lastActiveTab == 1 &&
            currentTab == 1;
        final watchState = ref.read(playerProvider);
        final watchOwnsAudio =
            ref.read(playbackOwnerProvider) == PlaybackOwner.watch &&
            (watchState.isPlaying || watchState.isLoading);
        final fromWatchCollapse =
            next &&
            (((_lastExpanded == true || _lastInPip == true) &&
                    !currentExpanded &&
                    !currentInPip &&
                    _lastActiveTab == 1 &&
                    currentTab == 1) ||
                (resumedFromBackground && watchOwnsAudio));
        _lastActiveTab = currentTab;
        _lastExpanded = currentExpanded;
        _lastInPip = currentInPip;
        _lastLifecycle = currentLifecycle;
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
          if (item != null && shortsState.feedErrorMessage != null)
            Positioned(
              top: MediaQuery.paddingOf(context).top + 52,
              left: 12,
              right: 12,
              child: Material(
                key: const ValueKey('shorts_feed_error_banner'),
                color: Colors.black.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Không thể làm mới danh sách Shorts.',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            ref.read(shortsProvider.notifier).loadFeed(),
                        style: TextButton.styleFrom(
                          foregroundColor: KtuberPalette.dark.actionBg,
                          minimumSize: const Size(48, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (item != null &&
              index == shortsState.items.length - 1 &&
              (shortsState.pageFailed || shortsState.continuationToken != null))
            Positioned(
              bottom: 50,
              left: 0,
              right: 0,
              child: Center(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: KtuberPalette.dark.actionBg,
                    foregroundColor: KtuberPalette.dark.actionFg,
                    side: BorderSide.none,
                  ),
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
          if (_cleanMode)
            Positioned(
              top: MediaQuery.paddingOf(context).top,
              right: 12,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.black45,
                ),
                onPressed: () => setState(() => _cleanMode = false),
                child: const Text('Hiện điều khiển'),
              ),
            )
          else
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
                          tooltip: shortsState.muted
                              ? 'Bật tiếng'
                              : 'Tắt tiếng',
                          icon: Icon(
                            shortsState.muted
                                ? KtuberIcons.volumeOff
                                : KtuberIcons.volumeUp,
                            color: Colors.white,
                            shadows: shadow,
                          ),
                          onPressed: () async {
                            try {
                              await ref
                                  .read(shortsProvider.notifier)
                                  .toggleMute();
                            } catch (_) {
                              _showSnackBarMessage('Không thể thay đổi âm lượng.');
                            }
                          },
                        ),
                      SizedBox.square(
                        dimension: 44,
                        child: IconButton(
                          key: const ValueKey('shorts_search_button'),
                          icon: const Icon(
                            KtuberIcons.search,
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
                            color: KtuberPalette.dark.surface,
                            icon: const Icon(
                              KtuberIcons.moreVert,
                              color: Colors.white,
                              shadows: shadow,
                            ),
                            onSelected: (action) async {
                              if (!_isCurrentShortActive(item)) return;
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
                                    _showSnackBarMessage('Đã sao chép liên kết Shorts.');
                                  } catch (_) {
                                    _showSnackBarMessage('Không thể sao chép liên kết.');
                                  }
                                case 'share':
                                  await _shareShortVideo(item);
                                case 'channel':
                                  await _openChannel(item);
                                case 'save':
                                  showModalBottomSheet<void>(
                                    context: context,
                                    isScrollControlled: true,
                                    backgroundColor: Colors.transparent,
                                    builder: (_) => SaveToPlaylistBottomSheet(
                                      videoId: video.id,
                                      video: video,
                                    ),
                                  );
                                case 'download':
                                  await showDownloadDialog(context, video);
                                case 'skip':
                                  if (index == shortsState.items.length - 1) {
                                    await ref
                                        .read(shortsProvider.notifier)
                                        .loadMore();
                                  }
                                  if (!_isCurrentShortActive(item) ||
                                      !_pageController.hasClients) {
                                    return;
                                  }
                                  if (index + 1 <
                                      ref.read(shortsProvider).items.length) {
                                    await _pageController.nextPage(
                                      duration: const Duration(
                                        milliseconds: 260,
                                      ),
                                      curve: Curves.easeOut,
                                    );
                                  } else {
                                    _showSnackBarMessage('Không còn video Shorts.');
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

  String _formatTimestamp(int milliseconds) {
    final seconds = milliseconds ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  void _seekToFraction(double value) {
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
      onIncrease: () => _seekToFraction(progress + .05),
      onDecrease: () => _seekToFraction(progress - .05),
      child: LayoutBuilder(
        builder: (context, box) {
          double fraction(Offset offset) =>
              (offset.dx / box.maxWidth).clamp(0, 1);
          return GestureDetector(
            key: const ValueKey('shorts_scrubber'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => _seekToFraction(fraction(details.localPosition)),
            onHorizontalDragStart: (d) =>
                setState(() => _drag = fraction(d.localPosition)),
            onHorizontalDragUpdate: (d) =>
                setState(() => _drag = fraction(d.localPosition)),
            onHorizontalDragCancel: () => setState(() => _drag = null),
            onHorizontalDragEnd: (_) {
              _seekToFraction(_drag ?? progress);
              setState(() => _drag = null);
            },
            child: SizedBox(
              height: 44,
              child: Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  LinearProgressIndicator(
                    key: const ValueKey('shorts_progress'),
                    minHeight: _drag == null ? 2 : 6,
                    color: KtuberPalette.dark.actionBg,
                    backgroundColor: Colors.white24,
                    value: progress,
                  ),
                  if (_drag != null)
                    Positioned(
                      bottom: 12,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          child: Text(
                            '${_formatTimestamp((widget.duration * progress).round())} / ${_formatTimestamp(widget.duration)}',
                            key: const ValueKey('shorts_scrub_timestamp'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
