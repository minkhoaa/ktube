import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../auth/providers/auth_provider.dart';
import '../../player/providers/player_provider.dart';

class FeedState extends HomePage {
  final String? selectedChipToken;
  final bool isLoading;
  final bool isLoadingMore;
  final String? errorMessage;
  const FeedState({
    super.items = const [],
    super.shortsShelf,
    super.chips,
    super.continuationToken,
    this.selectedChipToken,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.errorMessage,
  });

  FeedState update({
    List<VideoItem>? items,
    bool loading = false,
    bool more = false,
    String? error,
  }) => FeedState(
    items: items ?? this.items,
    chips: chips,
    selectedChipToken: selectedChipToken,
    shortsShelf: shortsShelf,
    continuationToken: continuationToken,
    isLoading: loading,
    isLoadingMore: more,
    errorMessage: error,
  );
}

class FeedNotifier extends StateNotifier<FeedState> {
  final Future<HomePage> Function({String? continuation}) _fetch;
  final Future<void> Function(String feedbackToken)? _onNotInterested;
  final Future<void> Function(String feedbackToken)? _onDontRecommendChannel;
  FeedNotifier(
    this._fetch, {
    Future<void> Function(String feedbackToken)? onNotInterested,
    Future<void> Function(String feedbackToken)? onDontRecommendChannel,
  }) : _onNotInterested = onNotInterested,
       _onDontRecommendChannel = onDontRecommendChannel,
       super(const FeedState()) {
    reload();
  }
  int _generation = 0;
  FeedState? _home;

  Future<void> selectChip(String? token) async {
    if (token == state.selectedChipToken) return;
    ++_generation;
    if (state.selectedChipToken == null) _home = state.update();
    if (token == null && _home != null) {
      state = _home!;
      return;
    }
    state = FeedState(chips: state.chips, selectedChipToken: token);
    await reload();
  }

  Future<void> reload() async {
    if (state.isLoading) return;
    final generation = ++_generation;
    final token = state.selectedChipToken;
    state = state.update(loading: true);
    try {
      final page = await _fetch(continuation: token);
      if (!mounted || generation != _generation) return;
      state = FeedState(
        items: page.items,
        shortsShelf: page.shortsShelf,
        chips: token == null ? page.chips : state.chips,
        selectedChipToken: token,
        continuationToken: page.continuationToken,
      );
    } catch (e) {
      if (mounted && generation == _generation) {
        state = FeedState(
          chips: state.chips,
          selectedChipToken: token,
          errorMessage: e.toString(),
        );
      }
    }
  }

  Future<void> loadMore() async {
    final token = state.continuationToken;
    if (token == null || state.isLoading || state.isLoadingMore) return;
    final generation = _generation;
    state = state.update(more: true);
    try {
      final page = await _fetch(continuation: token);
      if (!mounted || generation != _generation) return;
      final merged = state.append(page, (v) => v.id);
      final seen = state.shortsShelf.map((v) => v.id).toSet();
      state = FeedState(
        items: merged.items,
        chips: state.chips,
        selectedChipToken: state.selectedChipToken,
        shortsShelf: [
          ...state.shortsShelf,
          ...page.shortsShelf.where((v) => seen.add(v.id)),
        ],
        continuationToken: merged.continuationToken,
      );
    } catch (e) {
      if (mounted && generation == _generation) {
        state = state.update(error: e.toString());
      }
    }
  }

  void Function() hide(VideoItem video) {
    final generation = _generation;
    final index = state.items.indexOf(video);
    if (index < 0) return () {};
    void replace(List<VideoItem> items) {
      state = state.update(
        items: items,
        loading: state.isLoading,
        more: state.isLoadingMore,
        error: state.errorMessage,
      );
    }

    replace([...state.items]..removeAt(index));
    final token = video.notInterestedFeedbackToken;
    if (token != null && token.isNotEmpty && _onNotInterested != null) {
      unawaited(_onNotInterested(token).catchError((_) {}));
    }
    return () {
      if (mounted &&
          generation == _generation &&
          !state.items.any((v) => v.id == video.id)) {
        replace(
          [...state.items]..insert(index.clamp(0, state.items.length), video),
        );
      }
    };
  }

  /// Sends "Don't recommend channel" feedback (when token exists) and removes
  /// all videos from the same channel from the current feed, returning an undo
  /// callback.
  void Function() dontRecommendChannel(VideoItem video) {
    final generation = _generation;
    final channelId = video.channelId;
    final removed = <(int, VideoItem)>[];
    for (var i = 0; i < state.items.length; i++) {
      final item = state.items[i];
      final sameChannel =
          channelId != null && channelId.isNotEmpty
              ? item.channelId == channelId
              : item.id == video.id;
      if (sameChannel) removed.add((i, item));
    }
    if (removed.isEmpty) return () {};
    void replace(List<VideoItem> items) {
      state = state.update(
        items: items,
        loading: state.isLoading,
        more: state.isLoadingMore,
        error: state.errorMessage,
      );
    }

    final removedIds = removed.map((e) => e.$2.id).toSet();
    replace(state.items.where((v) => !removedIds.contains(v.id)).toList());
    final token = video.dontRecommendChannelFeedbackToken;
    if (token != null && token.isNotEmpty && _onDontRecommendChannel != null) {
      unawaited(_onDontRecommendChannel(token).catchError((_) {}));
    }
    return () {
      if (!mounted || generation != _generation) return;
      final restored = [...state.items];
      for (final (idx, item) in removed) {
        if (!restored.any((v) => v.id == item.id)) {
          restored.insert(idx.clamp(0, restored.length), item);
        }
      }
      replace(restored);
    };
  }
}

final feedProvider = StateNotifierProvider<FeedNotifier, FeedState>((ref) {
  // Home is personalised: sign-in, account switch, and sign-out must refetch it.
  ref.watch(
    authProvider.select((auth) => (auth.isLoggedIn, auth.sessionRevision)),
  );
  final client = ref.watch(innertubeClientProvider);
  return FeedNotifier(
    client.getHomeFeedPage,
    onNotInterested: (token) async {
      if (client.isAuthenticated) {
        await client.sendFeedback([token]);
      }
    },
    onDontRecommendChannel: (token) async {
      if (client.isAuthenticated) {
        await client.sendFeedback([token]);
      }
    },
  );
});
