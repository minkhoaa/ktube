import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/playback_history_reporter.dart';
import '../../../core/navigation/network_recovery.dart';
import '../../history/providers/history_provider.dart';
import '../../player/providers/player_provider.dart';
import '../../player/providers/video_rating_provider.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import 'auth_provider.dart';
import 'incognito_mode_provider.dart';

enum PersonalizationGroup {
  history('Lịch sử'),
  playlists('Danh sách phát'),
  subscriptions('Kênh đăng ký');

  const PersonalizationGroup(this.label);
  final String label;
}

class PersonalizationSyncState {
  final bool isSyncing;
  final DateTime? lastSyncedAt;
  final String? errorMessage;
  final Map<PersonalizationGroup, String> groupErrors;
  final bool historySynced;
  final bool playlistsSynced;
  final bool subscriptionsSynced;

  const PersonalizationSyncState({
    this.isSyncing = false,
    this.lastSyncedAt,
    this.errorMessage,
    this.groupErrors = const {},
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
    Map<PersonalizationGroup, String>? groupErrors,
    bool? historySynced,
    bool? playlistsSynced,
    bool? subscriptionsSynced,
  }) => PersonalizationSyncState(
    isSyncing: isSyncing ?? this.isSyncing,
    lastSyncedAt: clearLastSyncedAt
        ? null
        : (lastSyncedAt ?? this.lastSyncedAt),
    errorMessage: clearErrorMessage
        ? null
        : (errorMessage ?? this.errorMessage),
    groupErrors: groupErrors ?? this.groupErrors,
    historySynced: historySynced ?? this.historySynced,
    playlistsSynced: playlistsSynced ?? this.playlistsSynced,
    subscriptionsSynced: subscriptionsSynced ?? this.subscriptionsSynced,
  );
}

final playbackHistoryReporterProvider = Provider<PlaybackHistoryReporter>((
  ref,
) {
  var disposed = false;
  final reporter = PlaybackHistoryReporter(
    client: ref.watch(innertubeClientProvider),
    isHistoryPaused: () {
      if (disposed) return true;
      try {
        return ref.read(incognitoModeProvider) ||
            ref.read(historyProvider).isPaused;
      } catch (_) {
        return true;
      }
    },
  );
  ref.listen(incognitoModeProvider, (_, enabled) {
    if (enabled) reporter.reset(flush: false);
  });
  ref.onDispose(() {
    disposed = true;
    reporter.reset(flush: false);
  });
  return reporter;
});

class PersonalizationSyncNotifier
    extends StateNotifier<PersonalizationSyncState> {
  final Ref _ref;
  late final _recovery = RecoverySlot(_ref);
  int _generation = 0;
  int? _lastSyncedRevision;
  bool _wasLoggedIn = false;

  PersonalizationSyncNotifier(this._ref)
    : super(const PersonalizationSyncState()) {
    final auth = _ref.read(authProvider);
    _wasLoggedIn = auth.isLoggedIn;
    _ref.listen(incognitoModeProvider, (_, enabled) {
      if (enabled && state.isSyncing && _lastSyncedRevision != null) {
        _generation++;
        _lastSyncedRevision = null;
        state = state.copyWith(isSyncing: false);
      } else if (!enabled) {
        unawaited(syncAll());
      }
    });
    if (auth.isLoggedIn) {
      Future.microtask(() {
        if (mounted && _ref.read(authProvider).isLoggedIn) {
          unawaited(syncAll());
        }
      });
    }
  }

  void handleAuthChange(AuthState previous, AuthState next) {
    if (!mounted) return;
    if (next.verificationPending) {
      _generation++;
      _lastSyncedRevision = null;
      state = state.copyWith(isSyncing: false);
      return;
    }
    final switchedAccount =
        (previous.isLoggedIn || previous.verificationPending) &&
        next.isLoggedIn &&
        previous.sessionRevision != next.sessionRevision;

    if (!next.isLoggedIn &&
        (_wasLoggedIn || previous.isLoggedIn || previous.verificationPending)) {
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

  Future<void> syncAll({bool force = false}) => _syncPersonalizationGroups(
    PersonalizationGroup.values.toSet(),
    force: force,
  );

  Future<void> _syncPersonalizationGroups(
    Set<PersonalizationGroup> groups, {
    required bool force,
  }) async {
    final auth = _ref.read(authProvider);
    final client = _ref.read(innertubeClientProvider);
    if (_ref.read(incognitoModeProvider) ||
        !auth.isLoggedIn ||
        !client.isAuthenticated) {
      return;
    }
    if (!force &&
        (state.isSyncing || _lastSyncedRevision == auth.sessionRevision)) {
      return;
    }

    final gen = ++_generation;
    final attempt = _recovery.begin();
    _lastSyncedRevision = auth.sessionRevision;
    state = state.copyWith(isSyncing: true, clearErrorMessage: true);

    final errors = {...state.groupErrors}
      ..removeWhere((group, _) => groups.contains(group));
    final failed = <PersonalizationGroup, Object>{};
    final succeeded = <PersonalizationGroup>{};
    await Future.wait(
      groups.map((group) async {
        try {
          switch (group) {
            case PersonalizationGroup.history:
              await _ref.read(historyProvider.notifier).syncFromYouTube();
              if (!mounted || gen != _generation) return;
              final history = _ref.read(historyProvider);
              if (history.syncError != null) {
                throw history.syncFailure ?? StateError(history.syncError!);
              }
            case PersonalizationGroup.playlists:
              await _ref.read(userPlaylistsProvider.notifier).syncFromYouTube();
            case PersonalizationGroup.subscriptions:
              await _ref
                  .read(localSubscribedIdsProvider.notifier)
                  .syncFromYouTube();
          }
          succeeded.add(group);
        } catch (e) {
          errors[group] = e.toString();
          if (isTransportFailure(e)) failed[group] = e;
        }
      }),
    );

    if (!mounted || gen != _generation) return;
    if (failed.isNotEmpty) {
      attempt.failed(
        failed.values.first,
        () => _syncPersonalizationGroups(failed.keys.toSet(), force: true),
        when: () =>
            mounted &&
            gen == _generation &&
            !state.isSyncing &&
            _ref.read(authProvider).ownerKey == auth.ownerKey &&
            !_ref.read(authProvider).verificationPending,
      );
    }
    final anySucceeded = succeeded.isNotEmpty;
    final historyOk = succeeded.contains(PersonalizationGroup.history);
    final playlistsOk = succeeded.contains(PersonalizationGroup.playlists);
    final subsOk = succeeded.contains(PersonalizationGroup.subscriptions);
    state = state.copyWith(
      isSyncing: false,
      lastSyncedAt: anySucceeded ? DateTime.now() : state.lastSyncedAt,
      historySynced: historyOk || state.historySynced,
      playlistsSynced: playlistsOk || state.playlistsSynced,
      subscriptionsSynced: subsOk || state.subscriptionsSynced,
      errorMessage: errors.values.firstOrNull,
      clearErrorMessage: errors.isEmpty,
      groupErrors: Map.unmodifiable(errors),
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
      _ref.read(localSubscribedIdsProvider.notifier).clearRemoteSubscriptions(),
    ]);
    if (!mounted || gen != _generation) return;
    state = const PersonalizationSyncState();
  }
}

final personalizationSyncProvider =
    StateNotifierProvider<
      PersonalizationSyncNotifier,
      PersonalizationSyncState
    >((ref) {
      final notifier = PersonalizationSyncNotifier(ref);
      ref.listen<AuthState>(authProvider, (previous, next) {
        notifier.handleAuthChange(previous ?? const AuthState(), next);
      });
      return notifier;
    });
