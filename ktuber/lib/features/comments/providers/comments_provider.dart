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

  Future<void> loadInitialComments(String? continuationToken) async {
    if (continuationToken == null || continuationToken.isEmpty) {
      state = const CommentsState();
      return;
    }
    state = state.copyWith(isLoading: true, continuationToken: continuationToken);
    try {
      final comments = await _client.fetchComments(continuationToken);
      state = state.copyWith(
        comments: comments,
        isLoading: false,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> loadMore() async {
    if (state.isLoading || state.continuationToken == null) return;
    state = state.copyWith(isLoading: true);
    try {
      final newComments = await _client.fetchComments(state.continuationToken!);
      state = state.copyWith(
        comments: [...state.comments, ...newComments],
        isLoading: false,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false);
    }
  }
}

final commentsProvider = StateNotifierProvider<CommentsNotifier, CommentsState>((ref) {
  final client = ref.watch(innertubeClientProvider);
  return CommentsNotifier(client: client);
});
