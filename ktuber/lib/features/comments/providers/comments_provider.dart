import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/comment_thread.dart';
import '../../player/providers/player_provider.dart';

class CommentsState {
  final List<CommentThread> comments;
  final String? continuationToken;
  final bool isLoading;
  final String? errorMessage;

  const CommentsState({
    this.comments = const [],
    this.continuationToken,
    this.isLoading = false,
    this.errorMessage,
  });

  CommentsState copyWith({
    List<CommentThread>? comments,
    String? continuationToken,
    bool? isLoading,
    String? errorMessage,
  }) {
    return CommentsState(
      comments: comments ?? this.comments,
      continuationToken: continuationToken ?? this.continuationToken,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class CommentsNotifier extends StateNotifier<CommentsState> {
  final InnertubeClient _client;

  CommentsNotifier({required InnertubeClient client})
    : _client = client,
      super(const CommentsState());

  // Watch and Shorts share this notifier. A token alone is not enough to
  // disambiguate a late A after switching A -> B -> A, or an explicit reset.
  int _generation = 0;

  Future<void> loadInitialComments(String? continuationToken) async {
    final generation = ++_generation;
    if (continuationToken == null || continuationToken.isEmpty) {
      state = const CommentsState();
      return;
    }
    state = CommentsState(
      continuationToken: continuationToken,
      comments: state.continuationToken == continuationToken
          ? state.comments
          : const [],
      isLoading: true,
    );
    try {
      final comments = await _client.fetchComments(continuationToken);
      if (!mounted || generation != _generation) return;
      state = state.copyWith(comments: comments, isLoading: false);
    } catch (e) {
      if (!mounted || generation != _generation) return;
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> loadMore() async {
    // fetchComments currently returns rows only, not a next-page cursor.
    // The initial token identifies the video for the preview; replaying it
    // on scroll would append the same page indefinitely. Only retry failures.
    if (state.isLoading || state.errorMessage == null) return;
    await loadInitialComments(state.continuationToken);
  }
}

final commentsProvider = StateNotifierProvider<CommentsNotifier, CommentsState>(
  (ref) {
    final client = ref.watch(innertubeClientProvider);
    return CommentsNotifier(client: client);
  },
);
