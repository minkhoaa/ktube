import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/comments_provider.dart';
import '../../player/providers/player_provider.dart';
import 'widgets/comment_composer.dart';
import 'widgets/comment_tile.dart';
import 'widgets/replies_thread_view.dart';

void showVideoComments(
  BuildContext context,
  WidgetRef ref, {
  required String videoId,
  required String? token,
  required int? count,
  required bool disabled,
  required String? Function() activeVideoId,
  required ValueChanged<Duration> seek,
  bool waitForWatchNext = false,
}) {
  final pending = ref.read(commentsProvider);
  if (!pending.isLoading || !pending.matchesRequest(videoId, token, disabled)) {
    ref
        .read(commentsProvider.notifier)
        .loadInitialComments(
          token,
          videoId: videoId,
          commentsDisabled: disabled,
        );
  }
  final sheetController = DraggableScrollableController();
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Consumer(
      builder: (context, sheetRef, _) {
        final state = sheetRef.watch(commentsProvider);
        final actions = sheetRef.read(commentsProvider.notifier);
        final userAvatar = sheetRef.watch(
          authProvider.select((s) => s.userAvatar),
        );
        final metadata = waitForWatchNext
            ? sheetRef.watch(
                playerProvider.select(
                  (s) => s.currentVideo?.id == videoId ? s.watchNextData : null,
                ),
              )
            : null;
        final failed =
            waitForWatchNext &&
            metadata?.relatedError != null &&
            sheetRef.read(playerProvider.notifier).watchNextFailed;
        final resolvedToken = waitForWatchNext
            ? metadata?.commentContinuationToken
            : token;
        final resolvedDisabled = waitForWatchNext
            ? metadata?.commentsDisabled == true
            : disabled;
        final pendingMetadata = waitForWatchNext && metadata == null;
        final requestChanged = !state.matchesRequest(
          videoId,
          resolvedToken,
          resolvedDisabled,
        );
        if (state.videoId != videoId) return const SizedBox.shrink();
        if (requestChanged && !pendingMetadata && !failed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            final current = sheetRef.read(commentsProvider);
            if (current.videoId == videoId &&
                !current.matchesRequest(
                  videoId,
                  resolvedToken,
                  resolvedDisabled,
                )) {
              actions.loadInitialComments(
                resolvedToken,
                videoId: videoId,
                commentsDisabled: resolvedDisabled,
              );
            }
          });
        }
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final inset = MediaQuery.paddingOf(context).bottom;
              final peek = ((108 + inset) / bounds.maxHeight).clamp(.12, .65);
              const expanded = .72;
              void resize(double size) {
                if (sheetController.isAttached) {
                  sheetController.animateTo(
                    size,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                  );
                }
              }

              return DraggableScrollableSheet(
                controller: sheetController,
                expand: false,
                minChildSize: peek,
                initialChildSize: expanded,
                maxChildSize: expanded,
                shouldCloseOnMinExtent: false,
                builder: (context, scroll) => ListenableBuilder(
                  listenable: sheetController,
                  builder: (context, _) => CommentsBottomSheet(
                    scrollController: scroll,
                    peeked:
                        sheetController.isAttached &&
                        sheetController.size < .55,
                    onExpand: () => resize(expanded),
                    commentCountText:
                        (metadata?.commentCount ?? count)?.toString() ?? '',
                    comments: requestChanged ? const [] : state.comments,
                    isLoading:
                        !failed &&
                        (state.isLoading || pendingMetadata || requestChanged),
                    commentsDisabled:
                        !pendingMetadata &&
                        (requestChanged
                            ? resolvedDisabled
                            : state.commentsDisabled),
                    errorMessage: failed
                        ? 'Không tải được bình luận.'
                        : state.errorMessage,
                    actions: actions,
                    userAvatar: userAvatar,
                    replies: state.replies,
                    hasMore: state.nextContinuationToken != null,
                    onSortChanged: state.newestSortToken == null
                        ? null
                        : (id) =>
                              actions.setSort(CommentSort.values.byName(id)),
                    onLoadMore: failed
                        ? sheetRef.read(playerProvider.notifier).retryWatchNext
                        : actions.loadMore,
                    onTimestampTap: (time) {
                      if (!state.canSeek(activeVideoId())) return;
                      seek(time);
                      FocusScope.of(context).unfocus();
                      resize(peek);
                    },
                  ),
                ),
              );
            },
          ),
        );
      },
    ),
  ).whenComplete(sheetController.dispose);
}

class FullscreenCommentsPanel extends ConsumerStatefulWidget {
  final String videoId;
  final String? token;
  final int? count;
  final bool disabled;
  final String? Function() activeVideoId;
  final ValueChanged<Duration> seek;
  final VoidCallback onClose;
  final bool waitForWatchNext;

  const FullscreenCommentsPanel({
    super.key,
    required this.videoId,
    required this.token,
    required this.count,
    required this.disabled,
    required this.activeVideoId,
    required this.seek,
    required this.onClose,
    this.waitForWatchNext = false,
  });

  @override
  ConsumerState<FullscreenCommentsPanel> createState() =>
      _FullscreenCommentsPanelState();
}

class _FullscreenCommentsPanelState
    extends ConsumerState<FullscreenCommentsPanel> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ensureLoaded();
    });
  }

  @override
  void didUpdateWidget(covariant FullscreenCommentsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId ||
        oldWidget.token != widget.token ||
        oldWidget.disabled != widget.disabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _ensureLoaded();
      });
    }
  }

  void _ensureLoaded() {
    final pending = ref.read(commentsProvider);
    if (!pending.isLoading ||
        !pending.matchesRequest(
          widget.videoId,
          widget.token,
          widget.disabled,
        )) {
      ref
          .read(commentsProvider.notifier)
          .loadInitialComments(
            widget.token,
            videoId: widget.videoId,
            commentsDisabled: widget.disabled,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(commentsProvider);
    final actions = ref.read(commentsProvider.notifier);
    final userAvatar = ref.watch(authProvider.select((s) => s.userAvatar));
    final metadata = widget.waitForWatchNext
        ? ref.watch(
            playerProvider.select(
              (s) =>
                  s.currentVideo?.id == widget.videoId ? s.watchNextData : null,
            ),
          )
        : null;
    final failed =
        widget.waitForWatchNext &&
        metadata?.relatedError != null &&
        ref.read(playerProvider.notifier).watchNextFailed;
    final resolvedToken = widget.waitForWatchNext
        ? metadata?.commentContinuationToken
        : widget.token;
    final resolvedDisabled = widget.waitForWatchNext
        ? metadata?.commentsDisabled == true
        : widget.disabled;
    final pendingMetadata = widget.waitForWatchNext && metadata == null;
    final requestChanged = !state.matchesRequest(
      widget.videoId,
      resolvedToken,
      resolvedDisabled,
    );
    if (requestChanged && !pendingMetadata && !failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final current = ref.read(commentsProvider);
        if (current.videoId == widget.videoId &&
            !current.matchesRequest(
              widget.videoId,
              resolvedToken,
              resolvedDisabled,
            )) {
          actions.loadInitialComments(
            resolvedToken,
            videoId: widget.videoId,
            commentsDisabled: resolvedDisabled,
          );
        }
      });
    }
    return CommentsBottomSheet(
      isSidePanel: true,
      onClose: widget.onClose,
      commentCountText:
          (metadata?.commentCount ?? widget.count)?.toString() ?? '',
      comments: requestChanged ? const [] : state.comments,
      isLoading:
          !failed && (state.isLoading || pendingMetadata || requestChanged),
      commentsDisabled:
          !pendingMetadata &&
          (requestChanged ? resolvedDisabled : state.commentsDisabled),
      errorMessage: failed ? 'Không tải được bình luận.' : state.errorMessage,
      actions: actions,
      userAvatar: userAvatar,
      replies: state.replies,
      hasMore: state.nextContinuationToken != null,
      onSortChanged: state.newestSortToken == null
          ? null
          : (id) => actions.setSort(CommentSort.values.byName(id)),
      onLoadMore: failed
          ? ref.read(playerProvider.notifier).retryWatchNext
          : actions.loadMore,
      onTimestampTap: (time) {
        if (!state.canSeek(widget.activeVideoId())) return;
        widget.seek(time);
      },
    );
  }
}

class CommentsBottomSheet extends StatefulWidget {
  final String commentCountText;
  final String? errorMessage;
  final bool hasMore;
  final ScrollController? scrollController;
  final bool peeked;
  final bool isSidePanel;
  final VoidCallback? onClose;
  final VoidCallback? onExpand;
  final CommentsNotifier? actions;
  final String? userAvatar;
  final Map<String, ReplyPage> replies;
  final List<CommentThread> comments;
  final bool isLoading;
  final bool commentsDisabled;
  final ValueChanged<String>? onSortChanged;
  final VoidCallback onLoadMore;
  final ValueChanged<Duration> onTimestampTap;
  final Future<List<CommentThread>> Function(String token)? onLoadReplies;

  const CommentsBottomSheet({
    super.key,
    required this.commentCountText,
    required this.comments,
    this.isLoading = false,
    this.commentsDisabled = false,
    this.hasMore = false,
    this.scrollController,
    this.peeked = false,
    this.isSidePanel = false,
    this.onClose,
    this.onExpand,
    this.errorMessage,
    this.actions,
    this.userAvatar,
    this.replies = const {},
    this.onSortChanged,
    required this.onLoadMore,
    required this.onTimestampTap,
    this.onLoadReplies,
  });

  @override
  State<CommentsBottomSheet> createState() => _CommentsBottomSheetState();
}

class _CommentsBottomSheetState extends State<CommentsBottomSheet> {
  String _sort = 'top';

  Widget _buildSortChip(
    String id,
    String label,
    KtuberPalette p,
    Brightness brightness,
  ) {
    final enabled = widget.onSortChanged != null;
    final selected = id == _sort;
    final chip = ChoiceChip(
      showCheckmark: false,
      selected: selected,
      onSelected: enabled
          ? (on) {
              if (!on) return;
              setState(() => _sort = id);
              widget.onSortChanged!(id);
            }
          : null,
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected
            ? p.selectFg
            : enabled
            ? p.inkPrimary
            : p.inkSecondary,
      ),
      selectedColor: p.selectBg,
      disabledColor: selected ? p.selectBg : p.surfaceTonal,
      backgroundColor: p.chipBackground(brightness),
      side: BorderSide.none,
      shape: const StadiumBorder(),
    );
    return !enabled && !selected
        ? Tooltip(
            triggerMode: TooltipTriggerMode.tap,
            message: 'Chưa hỗ trợ sắp xếp theo thời gian',
            child: chip,
          )
        : chip;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    final title = Text(
      'Bình luận',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontWeight: FontWeight.w700,
        color: p.inkPrimary,
        fontSize: 17,
        letterSpacing: -0.3,
      ),
    );
    final count = Text(
      widget.commentCountText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: p.inkSecondary,
        fontSize: 13,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    const chrome = 14.0 + 1;
    final inset = MediaQuery.paddingOf(context).bottom;
    final scaler = MediaQuery.textScalerOf(context);
    final height = math.max(
      MediaQuery.sizeOf(context).height * .72,
      chrome +
          inset +
          kMinInteractiveDimension +
          math.max(kMinInteractiveDimension, 1.5 * scaler.scale(17)),
    );
    final compactTitle =
        height - inset - chrome - kMinInteractiveDimension <
        1.5 * (scaler.scale(17) + scaler.scale(13));
    return Container(
      height: widget.isSidePanel || widget.scrollController != null
          ? null
          : height,
      decoration: BoxDecoration(
        color: p.sheet,
        borderRadius: widget.isSidePanel
            ? const BorderRadius.horizontal(left: Radius.circular(16))
            : YtTheme.sheetRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showComposer =
                !widget.commentsDisabled && widget.actions != null;
            final compactPanel =
                widget.isSidePanel &&
                showComposer &&
                !widget.peeked &&
                constraints.maxHeight < 180;
            final close = IconButton(
              tooltip: 'Đóng bình luận',
              icon: Icon(KtuberIcons.close, color: p.inkPrimary),
              onPressed: widget.onClose ?? () => Navigator.maybePop(context),
            );
            return Column(
              children: [
                if (!widget.isSidePanel)
                  Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10),
                    decoration: BoxDecoration(
                      color: p.dragHandle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                if (!compactPanel)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onExpand,
                            child:
                                (compactTitle || widget.isSidePanel) &&
                                    widget.commentCountText.isNotEmpty
                                ? Row(
                                    spacing: 8,
                                    children: [
                                      Flexible(flex: 3, child: title),
                                      Flexible(flex: 2, child: count),
                                    ],
                                  )
                                : Wrap(
                                    spacing: 8,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      title,
                                      if (widget.commentCountText.isNotEmpty)
                                        count,
                                    ],
                                  ),
                          ),
                        ),
                        close,
                      ],
                    ),
                  ),
                if (!compactPanel) Divider(color: p.hairline, height: 1),
                Expanded(
                  child: NotificationListener<ScrollUpdateNotification>(
                    onNotification: (n) {
                      if (n.depth == 0 &&
                          n.metrics.axis == Axis.vertical &&
                          !widget.isLoading &&
                          !widget.commentsDisabled &&
                          widget.errorMessage == null &&
                          widget.comments.isNotEmpty &&
                          (n.scrollDelta ?? 0) > 0 &&
                          n.metrics.pixels >= n.metrics.maxScrollExtent * .85) {
                        widget.onLoadMore();
                      }
                      return false;
                    },
                    child: CustomScrollView(
                      controller: widget.scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        if (!widget.commentsDisabled)
                          SliverToBoxAdapter(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              child: Row(
                                children: [
                                  _buildSortChip(
                                    'top',
                                    'Hàng đầu',
                                    p,
                                    brightness,
                                  ),
                                  const SizedBox(width: 8),
                                  _buildSortChip(
                                    'newest',
                                    'Mới nhất',
                                    p,
                                    brightness,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (widget.commentsDisabled ||
                            widget.comments.isEmpty &&
                                !widget.isLoading &&
                                widget.errorMessage == null &&
                                !widget.hasMore)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  widget.commentsDisabled
                                      ? 'Tính năng bình luận đã bị tắt cho video này.'
                                      : '0 bình luận',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: p.inkSecondary,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                          )
                        else ...[
                          _buildCommentThreadsSliver(),
                          if (!widget.isLoading &&
                              (widget.errorMessage != null || widget.hasMore))
                            SliverToBoxAdapter(
                              child: Column(
                                children: [
                                  if (widget.errorMessage != null)
                                    Text(
                                      widget.errorMessage!,
                                      style: TextStyle(color: p.inkSecondary),
                                    ),
                                  TextButton(
                                    onPressed: widget.onLoadMore,
                                    child: Text(
                                      widget.errorMessage == null
                                          ? 'Xem thêm bình luận'
                                          : 'Thử lại',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (widget.isLoading)
                            SliverToBoxAdapter(
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: p.actionBg,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (showComposer)
                  Offstage(
                    offstage: widget.peeked,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: compactPanel
                            ? constraints.maxHeight
                            : double.infinity,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              primary: false,
                              child: CommentComposer(
                                compact: compactPanel,
                                loggedIn: widget.actions!.loggedIn,
                                userAvatar: widget.userAvatar,
                                submit: widget.actions!.post,
                              ),
                            ),
                          ),
                          if (compactPanel) close,
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  final _threadsById = <String, _Thread>{};

  @override
  void didUpdateWidget(CommentsBottomSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.comments.isEmpty) _threadsById.clear();
  }

  Future<void> _loadLocalReplies(CommentThread parent, _Thread thread) async {
    final token = parent.replyContinuationToken;
    final load = widget.onLoadReplies;
    if (token == null || token.isEmpty || load == null) return;
    setState(() => thread.local = const ReplyPage(loading: true));
    ReplyPage result;
    try {
      final items = await load(token);
      result = ReplyPage(items: items, failed: items.isEmpty);
    } catch (_) {
      result = const ReplyPage(failed: true);
    }
    if (mounted) setState(() => thread.local = result);
  }

  Widget _buildCommentThreadsSliver() {
    final rows = <(CommentThread, CommentThread?, bool)>[];
    final indices = <Key, int>{};
    void add(CommentThread parent, CommentThread? reply, bool footer) {
      indices[ValueKey((parent.commentId, reply?.commentId, footer))] =
          rows.length;
      rows.add((parent, reply, footer));
    }

    for (final parent in widget.comments) {
      add(parent, null, false);
      final thread = _threadsById[parent.commentId];
      if (thread == null || !thread.expanded) continue;
      final page = widget.replies[parent.commentId] ?? thread.local;
      if (page != null) {
        for (final reply in page.items) {
          add(parent, reply, false);
        }
      }
      add(parent, null, true);
    }
    return SliverList.builder(
      itemCount: rows.length,
      findChildIndexCallback: (key) => indices[key],
      itemBuilder: (context, index) {
        final (parent, reply, footer) = rows[index];
        final id = parent.commentId;
        final thread = _threadsById.putIfAbsent(id, _Thread.new);
        final page = widget.replies[id] ?? thread.local;
        final actions = widget.actions;
        void expand() {
          setState(() => thread.expanded = true);
          if (actions != null) {
            actions.loadReplies(id);
          } else if (thread.local == null) {
            _loadLocalReplies(parent, thread);
          }
        }

        void respond(CommentThread to) {
          if (actions?.loggedIn != true) {
            setState(() => thread.error = CommentsNotifier.signIn);
            return;
          }
          thread.error = null;
          thread.target = to;
          expand();
        }

        Future<void> vote(CommentThread to, bool down) async {
          final error = await actions?.vote(
            to,
            dislike: down,
            threadId: to == parent ? null : id,
          );
          if (mounted) setState(() => thread.error = error);
        }

        void more() {
          if (actions == null) {
            _loadLocalReplies(parent, thread);
          } else {
            actions.loadMoreReplies(id);
          }
        }

        final key = ValueKey((id, reply?.commentId, footer));
        if (reply != null || footer) {
          return RepliesThreadView(
            key: key,
            reply: reply,
            empty: actions == null && (page == null || page.items.isEmpty),
            isLoading: page?.loading == true,
            onTimestampTap: widget.onTimestampTap,
            onVote: vote,
            onReply: respond,
            onMore: page?.continuationToken == null || page!.failed
                ? null
                : more,
            onRetry: page?.failed == true ? more : null,
          );
        }
        return Column(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CommentTile(
              comment: parent,
              onTimestampTap: widget.onTimestampTap,
              isRepliesExpanded: thread.expanded,
              onVote: (down) => vote(parent, down),
              onReply: () => respond(parent),
              onToggleReplies: () {
                if (thread.expanded) {
                  setState(() => thread.expanded = false);
                } else {
                  expand();
                }
              },
            ),
            if (thread.error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  error,
                  style: TextStyle(color: context.palette.inkSecondary),
                ),
              ),
            if (thread.expanded && actions != null)
              Padding(
                padding: const EdgeInsets.only(left: 30),
                child: _ReplyDraft(
                  child: CommentComposer(
                    loggedIn: actions.loggedIn,
                    userAvatar: widget.userAvatar,
                    replyTo: (thread.target ?? parent).authorName,
                    submit: (text) =>
                        actions.post(text, threadId: id, target: thread.target),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Thread {
  bool expanded = false;
  CommentThread? target;
  String? error;
  ReplyPage? local;
}

class _ReplyDraft extends StatefulWidget {
  const _ReplyDraft({required this.child});
  final CommentComposer child;
  @override
  State<_ReplyDraft> createState() => _ReplyDraftState();
}

class _ReplyDraftState extends State<_ReplyDraft>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.child.loggedIn;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
