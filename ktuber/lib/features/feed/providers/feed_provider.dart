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

  FeedState update({
    List<VideoItem>? items,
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
    } else if (state.items.isNotEmpty || state.shortsShelf.isNotEmpty) {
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
        final hasContent =
            state.items.isNotEmpty || state.shortsShelf.isNotEmpty;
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
      final merged = state.append(page, (v) => v.id);
      final seen = state.shortsShelf.map((v) => v.id).toSet();
      state = FeedState(
        items: merged.items,
        hasHistoryNudge: page.hasHistoryNudge,
        chips: state.chips,
        selectedChipToken: state.selectedChipToken,
        shortsShelf: [
          ...state.shortsShelf,
          ...page.shortsShelf.where((v) => seen.add(v.id)),
        ],
        continuationToken: merged.continuationToken,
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
          [...state.items]..insert(index.clamp(0, state.items.length), video),
        );
      }
    };
  }

  void Function() dontRecommendChannel(
    VideoItem video, {
    Future<void>? undoUntil,
  }) {
    if (!mounted) return () {};
    final generation = _generation;
    final channelId = video.channelId;
    final removed = <(int, VideoItem)>[];
    for (var i = 0; i < state.items.length; i++) {
      final item = state.items[i];
      final sameChannel = channelId != null && channelId.isNotEmpty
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
    final cancel = _deferFeedback(
      video.dontRecommendChannelFeedbackToken,
      _onDontRecommendChannel,
      undoUntil,
    );
    return () {
      if (!cancel() || !mounted || generation != _generation) return;
      final restored = [...state.items];
      for (final (idx, item) in removed) {
        if (!restored.any((v) => v.id == item.id)) {
          restored.insert(idx.clamp(0, restored.length), item);
        }
      }
      replace(restored);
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
