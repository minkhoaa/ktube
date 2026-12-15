import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/innertube/models/comment_thread.dart';
import 'widgets/comment_tile.dart';
import 'widgets/replies_thread_view.dart';

class CommentsBottomSheet extends StatefulWidget {
  final String commentCountText;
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
                        widget.comments.isEmpty && !widget.isLoading)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              widget.commentsDisabled
                                  ? 'Tính năng bình luận đã bị tắt cho video này.'
                                  : 'Chưa có bình luận nào.',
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
                            onTimestampTap: widget.onTimestampTap,
                            load: widget.onLoadReplies,
                          );
                        },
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
  });
  final CommentThread comment;
  final ValueChanged<Duration> onTimestampTap;
  final Future<List<CommentThread>> Function(String)? load;
  @override
  State<_Thread> createState() => _ThreadState();
}

class _ThreadState extends State<_Thread> {
  bool _expanded = false;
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
          onToggleReplies: () {
            setState(() {
              _expanded = !_expanded;
              if (_expanded) _pending ??= _request();
            });
          },
        ),
        if (_expanded)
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
