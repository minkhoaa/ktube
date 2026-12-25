import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/playback_history_reporter.dart';
import '../../history/providers/history_provider.dart';
import '../../player/providers/player_provider.dart';
import '../../player/providers/video_rating_provider.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import 'auth_provider.dart';

class PersonalizationSyncState {
  final bool isSyncing;
  final DateTime? lastSyncedAt;
  final String? errorMessage;
  final bool historySynced;
  final bool playlistsSynced;
  final bool subscriptionsSynced;

  const PersonalizationSyncState({
    this.isSyncing = false,
    this.lastSyncedAt,
    this.errorMessage,
    this.historySynced = false,
    this.playlistsSynced = false,
    this.subscriptionsSynced = false,
  });

  PersonalizationSyncState copyWith({
    bool? isSyncing,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    bool? historySynced,
    bool? playlistsSynced,
    bool? subscriptionsSynced,
  }) => PersonalizationSyncState(
    isSyncing: isSyncing ?? this.isSyncing,
    lastSyncedAt: clearLastSyncedAt ? null : (lastSyncedAt ?? this.lastSyncedAt),
    errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    historySynced: historySynced ?? this.historySynced,
    playlistsSynced: playlistsSynced ?? this.playlistsSynced,
    subscriptionsSynced: subscriptionsSynced ?? this.subscriptionsSynced,
  );
}

final playbackHistoryReporterProvider = Provider<PlaybackHistoryReporter>((ref) {
  var disposed = false;
  final reporter = PlaybackHistoryReporter(
    client: ref.watch(innertubeClientProvider),
    isHistoryPaused: () {
      if (disposed) return true;
      try {
        return ref.read(historyProvider).isPaused;
      } catch (_) {
        return true;
      }
    },
  );
  ref.onDispose(() {
    disposed = true;
    reporter.reset(flush: false);
  });
  return reporter;
});

/// Coordinates full user personalization & history synchronization across
/// Watch History, Watch Later, Liked Videos, Custom Playlists, and Subscribed
/// Channels whenever the Google account signs in, switches, or logs out.
class PersonalizationSyncNotifier
    extends StateNotifier<PersonalizationSyncState> {
  final Ref _ref;
  int _generation = 0;
  int? _lastSyncedRevision;
  bool _wasLoggedIn = false;

  PersonalizationSyncNotifier(this._ref)
    : super(const PersonalizationSyncState()) {
    final auth = _ref.read(authProvider);
    _wasLoggedIn = auth.isLoggedIn;
    if (auth.isLoggedIn) {
      // Defer initial sync by a microtask so Home Feed's first browse request
      // runs first without contention.
      Future.microtask(() {
        if (mounted && _ref.read(authProvider).isLoggedIn) {
          unawaited(syncAll());
        }
      });
    }
  }

  void handleAuthChange(AuthState previous, AuthState next) {
    if (!mounted) return;
    final switchedAccount =
        previous.isLoggedIn &&
        next.isLoggedIn &&
        previous.sessionRevision != next.sessionRevision;

    if (!next.isLoggedIn && (_wasLoggedIn || previous.isLoggedIn)) {
      _wasLoggedIn = false;
      _lastSyncedRevision = null;
      unawaited(clearAccountData());
      return;
    }

    if (next.isLoggedIn &&
        (!_wasLoggedIn ||
            switchedAccount ||
            _lastSyncedRevision != next.sessionRevision)) {
      _wasLoggedIn = true;
      unawaited(
        switchedAccount
            ? clearAccountData().then((_) => syncAll(force: true))
            : syncAll(force: true),
      );
    }
  }

  Future<void> syncAll({bool force = false}) async {
    final auth = _ref.read(authProvider);
    final client = _ref.read(innertubeClientProvider);
    if (!auth.isLoggedIn || !client.isAuthenticated) return;
    if (!force &&
        (state.isSyncing || _lastSyncedRevision == auth.sessionRevision)) {
      return;
    }

    final gen = ++_generation;
    _lastSyncedRevision = auth.sessionRevision;
    state = state.copyWith(isSyncing: true, clearErrorMessage: true);

    var historyOk = false;
    var playlistsOk = false;
    var subsOk = false;
    String? firstError;

    await Future.wait<void>([
      () async {
        try {
          await _ref.read(historyProvider.notifier).syncFromYouTube();
          final err = _ref.read(historyProvider).syncError;
          if (err == null) {
            historyOk = true;
          } else {
            firstError ??= err;
          }
        } catch (e) {
          firstError ??= e.toString();
        }
      }(),
      () async {
        try {
          await _ref.read(userPlaylistsProvider.notifier).syncFromYouTube();
          playlistsOk = true;
        } catch (e) {
          firstError ??= e.toString();
        }
      }(),
      () async {
        try {
          await _ref.read(localSubscribedIdsProvider.notifier).syncFromYouTube();
          subsOk = true;
        } catch (e) {
          firstError ??= e.toString();
        }
      }(),
    ]);

    if (!mounted || gen != _generation) return;
    final anySucceeded = historyOk || playlistsOk || subsOk;
    state = state.copyWith(
      isSyncing: false,
      lastSyncedAt: anySucceeded ? DateTime.now() : state.lastSyncedAt,
      historySynced: historyOk || state.historySynced,
      playlistsSynced: playlistsOk || state.playlistsSynced,
      subscriptionsSynced: subsOk || state.subscriptionsSynced,
      errorMessage: anySucceeded ? null : firstError,
      clearErrorMessage: anySucceeded,
    );
  }

  Future<void> clearAccountData() async {
    final gen = ++_generation;
    _lastSyncedRevision = null;
    _ref.read(playbackHistoryReporterProvider).reset(flush: false);
    _ref.read(videoRatingProvider.notifier).clearRemoteState();
    await Future.wait([
      _ref.read(historyProvider.notifier).clearRemoteHistory(),
      _ref.read(userPlaylistsProvider.notifier).clearRemotePlaylists(),
      _ref
          .read(localSubscribedIdsProvider.notifier)
          .clearRemoteSubscriptions(),
    ]);
    if (!mounted || gen != _generation) return;
    state = const PersonalizationSyncState();
  }
}

final personalizationSyncProvider =
    StateNotifierProvider<PersonalizationSyncNotifier, PersonalizationSyncState>(
      (ref) {
        final notifier = PersonalizationSyncNotifier(ref);
        ref.listen<AuthState>(authProvider, (previous, next) {
          notifier.handleAuthChange(previous ?? const AuthState(), next);
        });
        return notifier;
      },
    );
