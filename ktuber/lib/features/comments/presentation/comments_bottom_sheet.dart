import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/comments_provider.dart';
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
}) {
  final pending = ref.read(commentsProvider);
  if (!pending.isLoading ||
      pending.videoId != videoId ||
      pending.continuationToken != token) {
    ref
        .read(commentsProvider.notifier)
        .loadInitialComments(
          token,
          videoId: videoId,
          commentsDisabled: disabled,
        );
  }
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Consumer(
      builder: (context, sheetRef, _) {
        final state = sheetRef.watch(commentsProvider);
        final actions = sheetRef.read(commentsProvider.notifier);
        final userAvatar = sheetRef.watch(
          authProvider.select((s) => s.userAvatar),
        );
        if (state.videoId != videoId) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: CommentsBottomSheet(
            commentCountText: count == null ? '' : '$count',
            comments: state.comments,
            isLoading: state.isLoading,
            commentsDisabled: state.commentsDisabled,
            errorMessage: state.errorMessage,
            actions: actions,
            userAvatar: userAvatar,
            replies: state.replies,
            hasMore: state.nextContinuationToken != null,
            onSortChanged: state.newestSortToken == null
                ? null
                : (id) => actions.setSort(CommentSort.values.byName(id)),
            onLoadMore: actions.loadMore,
            onTimestampTap: (time) {
              if (state.canSeek(activeVideoId())) seek(time);
              Navigator.pop(ctx);
            },
          ),
        );
      },
    ),
  );
}

class CommentsBottomSheet extends StatefulWidget {
  final String commentCountText;
  final String? errorMessage;
  final bool hasMore;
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

  Widget _chip(String id, String label) {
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
            ? const Color(0xff0f0f0f)
            : enabled
            ? const Color(0xfff1f1f1)
            : const Color(0xffaaaaaa),
      ),
      selectedColor: const Color(0xfff1f1f1),
      disabledColor: selected
          ? const Color(0xfff1f1f1)
          : const Color(0xff272727),
      backgroundColor: const Color(0xff272727),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
    const title = Text(
      'Bình luận',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontWeight: FontWeight.bold,
        color: Color(0xfff1f1f1),
        fontSize: 16,
      ),
    );
    final count = Text(
      widget.commentCountText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Color(0xffaaaaaa),
        fontSize: 13,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    // Reserve a full touch target below the handle, header and divider.
    const chrome = 12.0 + 1;
    final inset = MediaQuery.paddingOf(context).bottom;
    final scaler = MediaQuery.textScalerOf(context);
    final height = math.max(
      MediaQuery.sizeOf(context).height * .72,
      chrome +
          inset +
          kMinInteractiveDimension +
          math.max(kMinInteractiveDimension, 1.5 * scaler.scale(16)),
    );
    final compact =
        height - inset - chrome - kMinInteractiveDimension <
        1.5 * (scaler.scale(16) + scaler.scale(13));
    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: Color(0xff181818),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(
                color: const Color(0xff555555),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: compact && widget.commentCountText.isNotEmpty
                        ? Row(
                            spacing: 8,
                            children: [
                              const Flexible(flex: 3, child: title),
                              Flexible(flex: 2, child: count),
                            ],
                          )
                        : Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              title,
                              if (widget.commentCountText.isNotEmpty) count,
                            ],
                          ),
                  ),
                  IconButton(
                    tooltip: 'Đóng bình luận',
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () => Navigator.maybePop(context),
                  ),
                ],
              ),
            ),
            const Divider(color: Color(0x14ffffff), height: 1),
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
                              _chip('top', 'Hàng đầu'),
                              const SizedBox(width: 8),
                              _chip('newest', 'Mới nhất'),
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
                              style: const TextStyle(
                                color: Color(0xffaaaaaa),
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      SliverList.builder(
                        itemCount: widget.comments.length,
                        itemBuilder: (context, index) {
                          final c = widget.comments[index];
                          return _Thread(
                            key: ValueKey((
                              index,
                              c.commentId,
                              c.replyContinuationToken,
                            )),
                            comment: c,
                            actions: widget.actions,
                            userAvatar: widget.userAvatar,
                            page: widget.replies[c.commentId],
                            onTimestampTap: widget.onTimestampTap,
                            load: widget.onLoadReplies,
                          );
                        },
                      ),
                      if (!widget.isLoading &&
                          (widget.errorMessage != null || widget.hasMore))
                        SliverToBoxAdapter(
                          child: Column(
                            children: [
                              if (widget.errorMessage != null)
                                Text(
                                  widget.errorMessage!,
                                  style: const TextStyle(color: Colors.white70),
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
                        const SliverToBoxAdapter(
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xffff0033),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (!widget.commentsDisabled && widget.actions != null)
              CommentComposer(
                loggedIn: widget.actions!.loggedIn,
                userAvatar: widget.userAvatar,
                submit: widget.actions!.post,
              ),
          ],
        ),
      ),
    );
  }
}

class _Thread extends StatefulWidget {
  const _Thread({
    super.key,
    required this.comment,
    required this.onTimestampTap,
    required this.load,
    this.actions,
    this.userAvatar,
    this.page,
  });
  final CommentThread comment;
  final CommentsNotifier? actions;
  final String? userAvatar;
  final ReplyPage? page;
  final ValueChanged<Duration> onTimestampTap;
  final Future<List<CommentThread>> Function(String)? load;
  @override
  State<_Thread> createState() => _ThreadState();
}

class _ThreadState extends State<_Thread> {
  bool _expanded = false;
  CommentThread? _target;
  String? _error;

  void _expand() {
    _expanded = true;
    if (widget.actions != null) {
      widget.actions!.loadReplies(widget.comment.commentId);
    } else {
      _pending ??= _request();
    }
  }

  void _reply(CommentThread target) {
    setState(() {
      if (widget.actions?.loggedIn != true) {
        _error = CommentsNotifier.signIn;
      } else {
        _error = null;
        _target = target;
        _expand();
      }
    });
  }

  Future<void> _vote(CommentThread target, bool down) async {
    final result = await widget.actions?.vote(
      target,
      dislike: down,
      threadId: target == widget.comment ? null : widget.comment.commentId,
    );
    if (mounted) setState(() => _error = result);
  }

  Future<List<CommentThread>>? _pending;

  Future<List<CommentThread>>? _request() {
    final token = widget.comment.replyContinuationToken;
    final load = widget.load;
    if (token == null || token.isEmpty || load == null) return null;
    // Attach immediately: the request can fail before FutureBuilder mounts.
    return Future<List<CommentThread>>.sync(
      () => load(token),
    ).onError((_, _) => const <CommentThread>[]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CommentTile(
          comment: widget.comment,
          onTimestampTap: widget.onTimestampTap,
          isRepliesExpanded: _expanded,
          onVote: (down) => _vote(widget.comment, down),
          onReply: () => _reply(widget.comment),
          onToggleReplies: () {
            setState(() {
              if (_expanded) {
                _expanded = false;
              } else {
                _expand();
              }
            });
          },
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(_error!, style: const TextStyle(color: Colors.white70)),
          ),
        if (_expanded && widget.actions != null)
          RepliesThreadView(
            isLoading: widget.page?.loading == true,
            replies: widget.page?.items ?? const [],
            onTimestampTap: widget.onTimestampTap,
            onVote: _vote,
            onReply: _reply,
            onMore:
                widget.page?.continuationToken == null || widget.page!.failed
                ? null
                : () =>
                      widget.actions!.loadMoreReplies(widget.comment.commentId),
            onRetry: widget.page?.failed != true
                ? null
                : () =>
                      widget.actions!.loadMoreReplies(widget.comment.commentId),
            composer: CommentComposer(
              loggedIn: widget.actions!.loggedIn,
              userAvatar: widget.userAvatar,
              replyTo: (_target ?? widget.comment).authorName,
              submit: (text) => widget.actions!.post(
                text,
                threadId: widget.comment.commentId,
                target: _target,
              ),
            ),
          )
        else if (_expanded)
          FutureBuilder<List<CommentThread>>(
            future: _pending,
            builder: (context, snapshot) => RepliesThreadView(
              isLoading: snapshot.connectionState == ConnectionState.waiting,
              replies: snapshot.data ?? const [],
              onTimestampTap: widget.onTimestampTap,
              onRetry: _pending == null
                  ? null
                  : () => setState(() {
                      _pending = _request();
                    }),
            ),
          ),
      ],
    );
  }
}
