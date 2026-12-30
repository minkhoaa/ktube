import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/network_recovery.dart';
import '../../../core/innertube/innertube_client.dart'
    show HomeVerificationPending;
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/incognito_mode_provider.dart';
import '../../player/providers/player_provider.dart';

const feedFeedbackUndoWindow = Duration(seconds: 4);

class FeedState extends HomePage {
  final String? selectedChipToken;
  final bool isLoading;
  final bool isLoadingMore;
  final bool verificationPending;
  final String? errorMessage;
  final String? refreshError;
  const FeedState({
    super.items = const [],
    super.shortsShelf,
    super.shortsShelfAnchorIndex,
    super.shelves,
    super.chips,
    super.continuationToken,
    super.hasHistoryNudge,
    this.verificationPending = false,
    this.selectedChipToken,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.errorMessage,
    this.refreshError,
  });

  bool get hasContent =>
      items.isNotEmpty || shortsShelf.isNotEmpty || shelves.isNotEmpty;

  FeedState update({
    List<VideoItem>? items,
    List<HomeVideoShelf>? shelves,
    bool loading = false,
    bool more = false,
    String? error,
    String? refreshError,
  }) => FeedState(
    items: items ?? this.items,
    hasHistoryNudge: hasHistoryNudge,
    verificationPending: verificationPending,
    chips: chips,
    selectedChipToken: selectedChipToken,
    shortsShelf: shortsShelf,
    shortsShelfAnchorIndex: shortsShelfAnchorIndex,
    shelves: shelves ?? this.shelves,
    continuationToken: continuationToken,
    isLoading: loading,
    isLoadingMore: more,
    errorMessage: error,
    refreshError: refreshError,
  );
}

class FeedNotifier extends StateNotifier<FeedState> {
  final Future<HomePage> Function({String? continuation}) _fetch;
  final Future<void> Function(String feedbackToken)? _onNotInterested;
  final Future<void> Function(String feedbackToken)? _onDontRecommendChannel;
  final int? Function()? _readFeedbackProfile;
  final Duration undoWindow;
  final RecoverySlot? recovery;
  final Future<void> Function()? verifyAccount;
  final _pendingFeedback = <Object, void Function()>{};

  FeedNotifier(
    this._fetch, {
    Future<void> Function(String feedbackToken)? onNotInterested,
    Future<void> Function(String feedbackToken)? onDontRecommendChannel,
    int? Function()? readFeedbackProfile,
    this.undoWindow = feedFeedbackUndoWindow,
    this.recovery,
    this.verifyAccount,
    bool verificationPending = false,
  }) : _onNotInterested = onNotInterested,
       _onDontRecommendChannel = onDontRecommendChannel,
       _readFeedbackProfile = readFeedbackProfile,
       super(FeedState(verificationPending: verificationPending)) {
    if (!verificationPending) reload();
  }
  int _generation = 0;
  final _cachedTopics = <String?, FeedState>{};

  void resetCountry() {
    _cachedTopics.clear();
    state = const FeedState();
    unawaited(reload());
  }

  Future<void> selectChip(String? token) async {
    if (token == state.selectedChipToken) return;
    if (token != null && !state.chips.any((chip) => chip.token == token)) {
      return;
    }
    ++_generation;
    final previous = state.selectedChipToken;
    if (previous != null && state.isLoading) {
      _cachedTopics.remove(previous);
    } else if (state.hasContent) {
      _cachedTopics[previous] = state.update();
    }
    final cached = _cachedTopics[token];
    if (cached != null) {
      state = cached;
      return;
    }
    state = FeedState(chips: state.chips, selectedChipToken: token);
    await reload();
  }

  Future<void> reload() async {
    if (state.isLoading) return;
    final generation = ++_generation;
    final attempt = recovery?.begin();
    final token = state.selectedChipToken;
    state = state.update(loading: true);
    try {
      if (state.verificationPending && verifyAccount != null) {
        await verifyAccount!();
        if (mounted && generation == _generation) state = state.update();
        return;
      }
      final page = await _fetch(continuation: token);
      if (!mounted || generation != _generation) return;
      state = FeedState(
        items: page.items,
        hasHistoryNudge: page.hasHistoryNudge,
        shortsShelf: page.shortsShelf,
        shortsShelfAnchorIndex: page.shortsShelfAnchorIndex,
        shelves: page.shelves,
        chips: token == null ? page.chips : state.chips,
        selectedChipToken: token,
        continuationToken: page.continuationToken,
      );
    } on HomeVerificationPending {
      if (mounted && generation == _generation) {
        state = const FeedState(verificationPending: true);
      }
    } catch (e) {
      if (mounted && generation == _generation) {
        attempt?.failed(
          e,
          reload,
          when: () => mounted && generation == _generation,
        );
        final hasContent = state.hasContent;
        state = state.update(
          error: hasContent ? null : e.toString(),
          refreshError: hasContent ? e.toString() : null,
        );
      }
    }
  }

  Future<void> loadMore() async {
    final token = state.continuationToken;
    if (token == null || state.isLoading || state.isLoadingMore) return;
    final generation = _generation;
    final attempt = recovery?.begin();
    state = state.update(more: true);
    try {
      final page = await _fetch(continuation: token);
      if (!mounted || generation != _generation) return;
      final baseItemCount = state.items.length;
      final existingIds = <String>{
        ...state.items.map((v) => v.id),
        ...state.shortsShelf.map((v) => v.id),
        for (final shelf in state.shelves) ...shelf.videos.map((v) => v.id),
      };
      final keptBefore = List<int>.filled(page.items.length + 1, 0);
      final mergedItems = [...state.items];
      for (var i = 0; i < page.items.length; i++) {
        final item = page.items[i];
        final kept = existingIds.add(item.id);
        if (kept) mergedItems.add(item);
        keptBefore[i + 1] = keptBefore[i] + (kept ? 1 : 0);
      }
      int remapAnchor(int rawAnchor) =>
          baseItemCount + keptBefore[rawAnchor.clamp(0, page.items.length)];
      final mergedShorts = [
        ...state.shortsShelf,
        ...page.shortsShelf.where((v) => existingIds.add(v.id)),
      ];
      final mergedShortsAnchor = state.shortsShelf.isNotEmpty
          ? state.shortsShelfAnchorIndex
          : mergedShorts.isNotEmpty
          ? (page.shortsShelfAnchorIndex != null
                ? remapAnchor(page.shortsShelfAnchorIndex!)
                : baseItemCount)
          : null;
      final mergedShelves = [...state.shelves];
      final shelfIndexByTitle = <String, int>{
        for (var i = 0; i < mergedShelves.length; i++)
          mergedShelves[i].title.trim().toLowerCase(): i,
      };
      for (final shelf in page.shelves) {
        final newVideos = shelf.videos
            .where((v) => existingIds.add(v.id))
            .toList();
        if (newVideos.isEmpty) continue;
        final normalizedTitle = shelf.title.trim().toLowerCase();
        final existingIdx = shelfIndexByTitle[normalizedTitle];
        if (existingIdx != null) {
          final existing = mergedShelves[existingIdx];
          mergedShelves[existingIdx] = existing.copyWith(
            subtitle: existing.subtitle ?? shelf.subtitle,
            videos: [...existing.videos, ...newVideos],
          );
        } else {
          shelfIndexByTitle[normalizedTitle] = mergedShelves.length;
          mergedShelves.add(
            shelf.copyWith(
              videos: newVideos,
              anchorIndex: remapAnchor(shelf.anchorIndex),
            ),
          );
        }
      }
      state = FeedState(
        items: mergedItems,
        hasHistoryNudge: page.hasHistoryNudge,
        chips: state.chips,
        selectedChipToken: state.selectedChipToken,
        shortsShelf: mergedShorts,
        shortsShelfAnchorIndex: mergedShortsAnchor,
        shelves: mergedShelves,
        continuationToken: page.continuationToken == state.continuationToken
            ? null
            : page.continuationToken,
      );
    } on HomeVerificationPending {
      if (mounted && generation == _generation) {
        state = const FeedState(verificationPending: true);
      }
    } catch (e) {
      if (mounted && generation == _generation) {
        attempt?.failed(
          e,
          loadMore,
          when: () =>
              mounted &&
              generation == _generation &&
              state.continuationToken == token,
        );
        state = state.update(error: e.toString());
      }
    }
  }

  void Function() hide(VideoItem video, {Future<void>? undoUntil}) {
    if (!mounted) return () {};
    final generation = _generation;
    void replace({List<VideoItem>? items, List<HomeVideoShelf>? shelves}) {
      state = state.update(
        items: items,
        shelves: shelves,
        loading: state.isLoading,
        more: state.isLoadingMore,
        error: state.errorMessage,
      );
    }

    final index = state.items.indexOf(video);
    if (index >= 0) {
      replace(items: [...state.items]..removeAt(index));
      final cancel = _deferFeedback(
        video.notInterestedFeedbackToken,
        _onNotInterested,
        undoUntil,
      );
      return () {
        if (cancel() &&
            mounted &&
            generation == _generation &&
            !state.items.any((v) => v.id == video.id)) {
          replace(
            items: [...state.items]
              ..insert(index.clamp(0, state.items.length), video),
          );
        }
      };
    }

    var shelfIndex = -1;
    var videoIndex = -1;
    for (var i = 0; i < state.shelves.length; i++) {
      final candidate = state.shelves[i].videos.indexOf(video);
      if (candidate >= 0) {
        shelfIndex = i;
        videoIndex = candidate;
        break;
      }
    }
    if (shelfIndex < 0) return () {};

    final targetShelf = state.shelves[shelfIndex];
    final targetKey = targetShelf.title.trim().toLowerCase();
    final remaining = [...targetShelf.videos]..removeAt(videoIndex);
    final updatedShelves = [...state.shelves];
    if (remaining.isEmpty) {
      updatedShelves.removeAt(shelfIndex);
    } else {
      updatedShelves[shelfIndex] = targetShelf.copyWith(videos: remaining);
    }
    replace(shelves: updatedShelves);
    final cancel = _deferFeedback(
      video.notInterestedFeedbackToken,
      _onNotInterested,
      undoUntil,
    );
    return () {
      if (!cancel() || !mounted || generation != _generation) return;
      final restoredShelves = [...state.shelves];
      final existingIdx = restoredShelves.indexWhere(
        (s) => s.title.trim().toLowerCase() == targetKey,
      );
      if (existingIdx >= 0) {
        final existing = restoredShelves[existingIdx];
        if (!existing.videos.any((v) => v.id == video.id)) {
          final restoredVideos = [...existing.videos]
            ..insert(videoIndex.clamp(0, existing.videos.length), video);
          restoredShelves[existingIdx] = existing.copyWith(
            videos: restoredVideos,
          );
        }
      } else {
        restoredShelves.insert(
          shelfIndex.clamp(0, restoredShelves.length),
          targetShelf.copyWith(videos: [video]),
        );
      }
      replace(shelves: restoredShelves);
    };
  }

  void Function() dontRecommendChannel(
    VideoItem video, {
    Future<void>? undoUntil,
  }) {
    if (!mounted) return () {};
    final generation = _generation;
    final channelId = video.channelId;
    bool matchesTarget(VideoItem item) =>
        channelId != null && channelId.isNotEmpty
        ? item.channelId == channelId
        : item.id == video.id;

    final removedFeed = <(int, VideoItem)>[];
    for (var i = 0; i < state.items.length; i++) {
      final item = state.items[i];
      if (matchesTarget(item)) removedFeed.add((i, item));
    }

    final removedShelves =
        <(int, HomeVideoShelf, List<(int, VideoItem)>)>[];
    final nextShelves = <HomeVideoShelf>[];
    for (var i = 0; i < state.shelves.length; i++) {
      final shelf = state.shelves[i];
      final removedFromShelf = <(int, VideoItem)>[];
      final remaining = <VideoItem>[];
      for (var j = 0; j < shelf.videos.length; j++) {
        final item = shelf.videos[j];
        if (matchesTarget(item)) {
          removedFromShelf.add((j, item));
        } else {
          remaining.add(item);
        }
      }
      if (removedFromShelf.isNotEmpty) {
        removedShelves.add((i, shelf, removedFromShelf));
      }
      if (remaining.isNotEmpty) {
        nextShelves.add(
          removedFromShelf.isEmpty ? shelf : shelf.copyWith(videos: remaining),
        );
      }
    }

    if (removedFeed.isEmpty && removedShelves.isEmpty) return () {};
    void replace({List<VideoItem>? items, List<HomeVideoShelf>? shelves}) {
      state = state.update(
        items: items,
        shelves: shelves,
        loading: state.isLoading,
        more: state.isLoadingMore,
        error: state.errorMessage,
      );
    }

    final removedFeedIds = removedFeed.map((e) => e.$2.id).toSet();
    replace(
      items: removedFeed.isEmpty
          ? null
          : state.items.where((v) => !removedFeedIds.contains(v.id)).toList(),
      shelves: removedShelves.isEmpty ? null : nextShelves,
    );
    final cancel = _deferFeedback(
      video.dontRecommendChannelFeedbackToken,
      _onDontRecommendChannel,
      undoUntil,
    );
    return () {
      if (!cancel() || !mounted || generation != _generation) return;
      List<VideoItem>? restoredItems;
      if (removedFeed.isNotEmpty) {
        restoredItems = [...state.items];
        for (final (idx, item) in removedFeed) {
          if (!restoredItems.any((v) => v.id == item.id)) {
            restoredItems.insert(idx.clamp(0, restoredItems.length), item);
          }
        }
      }
      List<HomeVideoShelf>? restoredShelves;
      if (removedShelves.isNotEmpty) {
        restoredShelves = [...state.shelves];
        for (final (shelfIdx, originalShelf, items) in removedShelves) {
          final key = originalShelf.title.trim().toLowerCase();
          final existingIdx = restoredShelves.indexWhere(
            (s) => s.title.trim().toLowerCase() == key,
          );
          if (existingIdx >= 0) {
            final existing = restoredShelves[existingIdx];
            final restoredVideos = [...existing.videos];
            for (final (idx, item) in items) {
              if (!restoredVideos.any((v) => v.id == item.id)) {
                restoredVideos.insert(idx.clamp(0, restoredVideos.length), item);
              }
            }
            restoredShelves[existingIdx] = existing.copyWith(
              videos: restoredVideos,
            );
          } else {
            restoredShelves.insert(
              shelfIdx.clamp(0, restoredShelves.length),
              originalShelf.copyWith(videos: items.map((e) => e.$2).toList()),
            );
          }
        }
      }
      replace(items: restoredItems, shelves: restoredShelves);
    };
  }

  bool Function() _deferFeedback(
    String? token,
    Future<void> Function(String)? send,
    Future<void>? undoUntil,
  ) {
    if (token == null || token.isEmpty || send == null) return () => true;
    final profile = _readFeedbackProfile?.call();
    final key = Object();
    Timer? timer;
    bool cancel() {
      timer?.cancel();
      return _pendingFeedback.remove(key) != null;
    }

    void commit() {
      if (cancel() && _readFeedbackProfile?.call() == profile) {
        unawaited(Future.sync(() => send(token)).catchError((_) {}));
      }
    }

    _pendingFeedback[key] = commit;
    if (undoUntil == null) {
      timer = Timer(undoWindow, commit);
    } else {
      unawaited(
        undoUntil.then((_) => commit(), onError: (Object _) => commit()),
      );
    }
    return cancel;
  }

  @override
  void dispose() {
    for (final commit in _pendingFeedback.values.toList()) {
      commit();
    }
    super.dispose();
  }
}

final feedProvider = StateNotifierProvider<FeedNotifier, FeedState>((ref) {
  final incognito = ref.watch(incognitoModeProvider);
  final pending = ref.watch(authProvider.select((a) => a.verificationPending));
  ref.watch(
    authProvider.select((auth) => (auth.isLoggedIn, auth.sessionRevision)),
  );
  final client = ref.watch(innertubeClientProvider);
  int? readFeedbackProfile() {
    try {
      return client.profileRevision;
    } catch (_) {
      return null;
    }
  }

  Future<void> sendFeedback(String token) async {
    if (client.isAuthenticated) await client.sendFeedback([token]);
  }

  ref.read(requestCountryProvider);
  final notifier = FeedNotifier(
    client.getHomeFeedPage,
    recovery: RecoverySlot(ref),
    verificationPending: pending && !incognito,
    verifyAccount: pending && !incognito
        ? ref.read(authProvider.notifier).checkLoginStatus
        : null,
    onNotInterested: sendFeedback,
    onDontRecommendChannel: sendFeedback,
    readFeedbackProfile: readFeedbackProfile,
  );
  ref.listen(requestCountryProvider, (_, _) => notifier.resetCountry());
  return notifier;
});
