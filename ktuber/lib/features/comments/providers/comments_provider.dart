import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/comment_thread.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../auth/providers/auth_provider.dart';
import '../../player/providers/player_provider.dart';

enum CommentSort { top, newest }

class ReplyPage extends PagedResult<CommentThread> {
  final bool loading, failed;
  const ReplyPage({
    super.items = const [],
    super.continuationToken,
    this.loading = false,
    this.failed = false,
  });
}

class CommentsState {
  final String? videoId;
  final List<CommentThread> comments;
  final String? requestedToken,
      nextContinuationToken,
      topSortToken,
      newestSortToken,
      createCommentParams;
  final bool isLoading, commentsDisabled, requestedDisabled;
  final String? errorMessage;
  final CommentSort sort;
  final Map<String, ReplyPage> replies;

  const CommentsState({
    this.videoId,
    this.comments = const [],
    this.requestedToken,
    this.nextContinuationToken,
    this.topSortToken,
    this.newestSortToken,
    this.createCommentParams,
    this.isLoading = false,
    this.commentsDisabled = false,
    this.requestedDisabled = false,
    this.errorMessage,
    this.sort = CommentSort.top,
    this.replies = const {},
  });

  String? get continuationToken => requestedToken;

  bool matchesRequest(String id, String? token, bool disabled) =>
      videoId == id && requestedToken == token && requestedDisabled == disabled;

  bool canSeek(String? activeVideoId) =>
      videoId != null && videoId == activeVideoId;

  CommentsState update({
    List<CommentThread>? comments,
    Map<String, ReplyPage>? replies,
    bool? loading,
    String? error,
  }) => CommentsState(
    videoId: videoId,
    comments: comments ?? this.comments,
    requestedToken: requestedToken,
    nextContinuationToken: nextContinuationToken,
    topSortToken: topSortToken,
    newestSortToken: newestSortToken,
    createCommentParams: createCommentParams,
    sort: sort,
    requestedDisabled: requestedDisabled,
    commentsDisabled: commentsDisabled,
    isLoading: loading ?? isLoading,
    errorMessage: loading == true ? null : error ?? errorMessage,
    replies: replies ?? this.replies,
  );
}

class CommentsNotifier extends StateNotifier<CommentsState> {
  final InnertubeClient _client;
  final bool Function()? _loggedIn;
  int _generation = 0;
  final _voting = <String>{};

  CommentsNotifier({required InnertubeClient client, bool Function()? loggedIn})
    : _client = client,
      _loggedIn = loggedIn,
      super(const CommentsState());

  Future<void> loadInitialComments(
    String? continuationToken, {
    String? videoId,
    bool commentsDisabled = false,
  }) async {
    ++_generation;
    state = CommentsState(
      videoId: videoId,
      requestedToken: continuationToken,
      requestedDisabled: commentsDisabled,
      commentsDisabled: commentsDisabled,
    );
    if (!commentsDisabled &&
        continuationToken != null &&
        continuationToken.isNotEmpty) {
      await _fetchCommentsPage(continuationToken);
    }
  }

  Future<void> setSort(CommentSort sort) async {
    if (sort == state.sort) return;
    final token = sort == CommentSort.top
        ? state.topSortToken
        : state.newestSortToken;
    if (token == null) return;
    ++_generation;
    state = CommentsState(
      videoId: state.videoId,
      requestedToken: state.requestedToken,
      requestedDisabled: state.requestedDisabled,
      sort: sort,
      topSortToken: state.topSortToken,
      newestSortToken: state.newestSortToken,
      createCommentParams: state.createCommentParams,
    );
    await _fetchCommentsPage(token);
  }

  Future<void> loadMore() async {
    if (state.isLoading || state.commentsDisabled) return;
    final token = state.nextContinuationToken;
    if (token != null) {
      await _fetchCommentsPage(token);
    } else if (state.errorMessage != null) {
      await _fetchCommentsPage(
        (state.sort == CommentSort.newest
                ? state.newestSortToken
                : state.topSortToken) ??
            state.continuationToken!,
      );
    }
  }

  Future<void> _fetchCommentsPage(String token) async {
    final generation = _generation;
    state = state.update(loading: true);
    try {
      final page = await _client.fetchComments(token);
      if (!mounted || generation != _generation) return;
      final ids = state.comments.map((c) => c.commentId).toSet();
      final next = page.nextContinuationToken;
      state = CommentsState(
        videoId: state.videoId,
        requestedToken: state.requestedToken,
        sort: state.sort,
        replies: state.replies,
        requestedDisabled: state.requestedDisabled,
        commentsDisabled: page.commentsDisabled,
        comments: [
          ...state.comments,
          ...page.threads.where((c) => ids.add(c.commentId)),
        ],
        nextContinuationToken: next == token || next == state.continuationToken
            ? null
            : next,
        topSortToken:
            page.topSortToken ?? state.topSortToken ?? state.continuationToken,
        newestSortToken: page.newestSortToken ?? state.newestSortToken,
        createCommentParams:
            page.createCommentParams ?? state.createCommentParams,
      );
    } catch (_) {
      if (mounted && generation == _generation) {
        state = state.update(
          loading: false,
          error: 'Không tải được bình luận.',
        );
      }
    }
  }

  CommentThread _findCommentThread(String id) =>
      state.comments.firstWhere((c) => c.commentId == id);
  void _setRepliesForThread(String id, ReplyPage page) {
    state = state.update(replies: {...state.replies, id: page});
  }

  Future<void> loadReplies(String id) async {
    if (state.replies.containsKey(id)) return;
    final token = _findCommentThread(id).nextRepliesContinuationToken;
    _setRepliesForThread(id, ReplyPage(continuationToken: token));
    await loadMoreReplies(id);
  }

  Future<void> loadMoreReplies(String id) async {
    final current = state.replies[id];
    final token = current?.continuationToken;
    if (current == null || current.loading || token == null) return;
    final generation = _generation;
    _setRepliesForThread(
      id,
      ReplyPage(items: current.items, continuationToken: token, loading: true),
    );
    try {
      final page = await _client.fetchComments(token);
      if (!mounted || generation != _generation) return;
      final merged = state.replies[id]!.append(
        PagedResult(
          items: page.threads,
          continuationToken: page.nextContinuationToken,
        ),
        (c) => c.commentId,
      );
      _setRepliesForThread(
        id,
        ReplyPage(
          items: merged.items,
          continuationToken: merged.continuationToken,
        ),
      );
    } catch (_) {
      if (mounted && generation == _generation) {
        _setRepliesForThread(
          id,
          ReplyPage(
            items: state.replies[id]!.items,
            continuationToken: token,
            failed: true,
          ),
        );
      }
    }
  }

  static const signIn = 'Đăng nhập để thực hiện';
  static const rejected = 'Không thể thực hiện. Vui lòng thử lại.';
  bool get loggedIn => _loggedIn?.call() ?? _client.isAuthenticated;

  Future<String?> post(
    String text, {
    String? threadId,
    CommentThread? target,
  }) async {
    if (!loggedIn) return signIn;
    final params = threadId == null
        ? state.createCommentParams
        : target?.createReplyParams ??
              _findCommentThread(threadId).createReplyParams;
    if (params == null || text.trim().isEmpty) return rejected;
    final generation = _generation;
    try {
      final result = await _client.createComment(
        text,
        params,
        reply: threadId != null,
      );
      if (!mounted || generation != _generation) return null;
      if (result.threads.isEmpty) {
        await loadInitialComments(
          state.continuationToken,
          videoId: state.videoId,
        );
      } else if (threadId == null) {
        state = state.update(comments: [...result.threads, ...state.comments]);
      } else {
        final replies = state.replies[threadId] ?? const ReplyPage();
        _setRepliesForThread(
          threadId,
          ReplyPage(
            items: [...result.threads, ...replies.items],
            continuationToken: replies.continuationToken,
            loading: replies.loading,
          ),
        );
        state = state.update(
          comments: [
            for (final c in state.comments)
              c.commentId == threadId
                  ? c.updated(replies: c.replyCount + 1)
                  : c,
          ],
        );
      }
      return null;
    } catch (_) {
      return rejected;
    }
  }

  Future<String?> vote(
    CommentThread comment, {
    required bool dislike,
    String? threadId,
  }) async {
    if (!loggedIn) return signIn;
    final name = dislike ? 'dislike' : 'like';
    final remove = comment.rating == name;
    final actions = comment.actions[remove ? 'un$name' : name];
    if (actions == null) return rejected;
    if (!_voting.add(comment.commentId)) return null;
    final generation = _generation;
    try {
      await _client.performCommentAction(actions);
      if (!mounted || generation != _generation) return null;
      List<CommentThread> update(List<CommentThread> rows) => [
        for (final c in rows)
          c.commentId == comment.commentId
              ? c.updated(vote: remove ? 'remove' : name)
              : c,
      ];
      if (threadId == null) {
        state = state.update(comments: update(state.comments));
      } else {
        final page = state.replies[threadId]!;
        _setRepliesForThread(
          threadId,
          ReplyPage(
            items: update(page.items),
            continuationToken: page.continuationToken,
            loading: page.loading,
            failed: page.failed,
          ),
        );
      }
      return null;
    } catch (_) {
      return rejected;
    } finally {
      _voting.remove(comment.commentId);
    }
  }
}

final commentsProvider = StateNotifierProvider<CommentsNotifier, CommentsState>(
  (ref) => CommentsNotifier(
    client: ref.watch(innertubeClientProvider),
    loggedIn: () => ref.read(authProvider).isLoggedIn,
  ),
);
