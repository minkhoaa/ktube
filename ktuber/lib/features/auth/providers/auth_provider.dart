import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/innertube/endpoints/account_endpoint.dart';
import '../../../core/innertube/innertube_client.dart'
    show VerificationAvailability;
import '../../../core/storage/secure_auth_store.dart';
import '../../../core/navigation/network_recovery.dart'
    show isTransportFailure, networkRecoveryProvider;
import '../../player/providers/player_provider.dart';
import '../services/silent_cookie_refresher.dart';

class AuthState {
  final bool isLoggedIn, isRestoring, sessionExpired, verificationPending;
  final RefreshStatus? refreshStatus;
  final String? userName, channelHandle, userAvatar, errorMessage, activePageId;
  final List<AccountChannel> availableChannels;
  final int sessionRevision;

  (int, String?)? get ownerKey =>
      isLoggedIn ? (sessionRevision, activePageId) : null;

  const AuthState({
    this.isLoggedIn = false,
    this.isRestoring = false,
    this.sessionExpired = false,
    this.verificationPending = false,
    this.refreshStatus,
    this.userName,
    this.channelHandle,
    this.userAvatar,
    this.errorMessage,
    this.activePageId,
    this.availableChannels = const [],
    this.sessionRevision = 0,
  });
}

final clearLoginCookiesProvider = Provider<Future<void> Function()>(
  (_) => () async {
    await WebViewCookieManager().clearCookies();
  },
);

final silentCookieRefresherProvider = Provider<SilentCookieRefresher>(
  (_) => SilentCookieRefresher(),
);

class AuthNotifier extends StateNotifier<AuthState> {
  final SecureAuthStore _store;
  final Ref _ref;
  int _generation = 0;
  int _sessionRevision = 0;
  String? _activeSapisid;
  String? _activeCookie;
  String? _activePageId;

  void _resetPlaybackIdentityContext() {
    try {
      unawaited(
        _ref
            .read(playerServiceProvider)
            .resetPlaybackIdentityContext()
            .catchError((_) => false),
      );
    } catch (_) {}
  }

  AuthNotifier(this._store, this._ref)
    : super(const AuthState(isRestoring: true)) {
    checkLoginStatus();
  }

  void _bindRefresher(int generation) {
    try {
      _ref
          .read(innertubeClientProvider)
          .setSessionExpiredRefresher(
            () => _trySilentRefreshForClient(generation),
          );
    } catch (_) {}
  }

  Future<void> _writes = Future.value();
  Future<void> _enqueueAuthStoreWrite(
    int generation,
    Future<void> Function() write,
  ) {
    final next = _writes.then((_) async {
      if (mounted && generation == _generation) await write();
    });
    _writes = next.catchError((_) {});
    return next;
  }

  @override
  void dispose() {
    try {
      _ref.read(innertubeClientProvider).setSessionExpiredRefresher(null);
    } catch (_) {}
    super.dispose();
  }

  void _updateAuthState(AuthState next) => state = next;

  Future<bool> _trySilentRefreshForClient(int generation) async {
    if (!mounted || generation != _generation || !state.isLoggedIn) {
      return false;
    }
    return _refreshAndVerifySession(
      generation,
      state.channelHandle,
      state.activePageId,
    );
  }

  void _deferVerification(
    int generation, [
    RefreshStatus status = RefreshStatus.temporarilyUnavailable,
    Object? cause,
  ]) {
    if (!mounted || generation != _generation) return;
    _retryVerificationOnRecovery =
        status == RefreshStatus.temporarilyUnavailable &&
        (cause == null || isTransportFailure(cause));
    ++_generation;
    _activeSapisid = _activeCookie = _activePageId = null;
    final client = _ref.read(innertubeClientProvider);
    client.setAuthCredentials();
    try {
      client.setVerificationPending(true);
    } catch (_) {}
    _updateAuthState(
      AuthState(
        verificationPending: true,
        refreshStatus: status,
        sessionRevision: _sessionRevision,
        errorMessage: 'Không thể xác minh tài khoản. Vui lòng thử lại.',
      ),
    );
  }

  Future<bool> _refreshAndVerifySession(
    int generation,
    String? handle,
    String? pageId, {
    bool restoring = false,
    bool repairOnly = false,
    ExtractedAuthCookies? rejected,
  }) async {
    final client = _ref.read(innertubeClientProvider);
    try {
      final refresher = _ref.read(silentCookieRefresherProvider);
      final owner = (this, generation);
      final result = repairOnly
          ? await refresher.recollect(owner)
          : await refresher.refreshResult(owner);
      if (!mounted || generation != _generation) return false;
      final refreshed = result.credentials;
      if (refreshed == null) {
        if (repairOnly) return false;
        if (result.status == RefreshStatus.noUsableSession ||
            result.status == RefreshStatus.unsupportedPlatform) {
          await _expireSession();
        } else {
          _deferVerification(generation, result.status);
        }
        return false;
      }
      if (rejected != null && refreshed == rejected) {
        await _expireSession();
        return false;
      }
      if (handle == null || handle.trim().isEmpty) {
        if (restoring) {
          _deferVerification(generation, RefreshStatus.identityMismatch);
        }
        return false;
      }
      final profile = await client.fetchAccountMenu(
        cookie: refreshed.cookieString,
        sapisid: refreshed.sapisid,
        pageId: pageId,
      );
      if (!mounted || generation != _generation) return false;
      if (profile.channelHandle != handle ||
          (!restoring && pageId != _activePageId)) {
        if (restoring && !repairOnly) {
          _deferVerification(generation, RefreshStatus.identityMismatch);
        }
        return false;
      }
      await _activateVerifiedSession(
        generation,
        refreshed.sapisid,
        refreshed.cookieString,
        pageId,
        profile,
        save: true,
        rotation: true,
      );
      return mounted && generation == _generation;
    } on SessionExpired {
      if (!repairOnly && mounted && generation == _generation) {
        await _expireSession();
      }
    } catch (error) {
      if (!repairOnly) {
        _deferVerification(
          generation,
          RefreshStatus.temporarilyUnavailable,
          error,
        );
      }
    }
    return false;
  }

  Future<void> _expireSession() async {
    ++_generation;
    _resetPlaybackIdentityContext();
    _activeSapisid = null;
    _activeCookie = null;
    _activePageId = null;
    _sessionRevision++;
    try {
      _ref.read(innertubeClientProvider).setAuthCredentials();
    } catch (_) {}
    _updateAuthState(
      AuthState(sessionExpired: true, sessionRevision: _sessionRevision),
    );
    await Future.wait([
      _enqueueAuthStoreClear(),
      _ref.read(clearLoginCookiesProvider)(),
    ]);
  }

  Future<void> _enqueueAuthStoreClear() {
    final clear = _writes.then((_) => _store.clear());
    _writes = clear.catchError((_) {});
    return clear;
  }

  Future<void>? _verification;
  bool _retryVerificationOnRecovery = false;
  int _automaticVerifications = 0;

  Future<void> retryPendingVerification() {
    if (!mounted || !state.verificationPending) return Future.value();
    final pending = _verification;
    if (pending != null) return pending;
    if (!_retryVerificationOnRecovery || _automaticVerifications >= 2) {
      return Future.value();
    }
    _automaticVerifications++;
    return _verifyStoredCredentials();
  }

  Future<void> checkLoginStatus() {
    _automaticVerifications = 0;
    if (!state.verificationPending) return _checkLoginStatus();
    return _verification ?? _verifyStoredCredentials();
  }

  Future<void> _verifyStoredCredentials() => _verification = _checkLoginStatus()
      .whenComplete(() => _verification = null);

  Future<void> _checkLoginStatus() async {
    final deferred = state.verificationPending;
    final generation = ++_generation;
    final coordinator = _ref.read(networkRecoveryProvider.notifier);
    final revision = coordinator.revision;
    try {
      await _writes;
      final creds = await Future.wait<String?>([
        _store.getSapisid(),
        _store.getCookieString(),
        _store.getPageId(),
        _store.getChannelHandle(),
      ]);
      final key = creds[0];
      final cookie = creds[1];
      final pageId = creds[2];
      if (!mounted || generation != _generation) return;
      final anchor = creds[3];
      final normalizedPageId = pageId?.isNotEmpty == true ? pageId : null;
      if (key == null || key.isEmpty || cookie == null || cookie.isEmpty) {
        if (anchor != null && anchor.isNotEmpty) {
          final repaired = await _refreshAndVerifySession(
            generation,
            anchor,
            normalizedPageId,
            restoring: true,
            repairOnly: true,
          );
          if (!repaired) _deferVerification(generation);
          return;
        }
        if (_activeSapisid != null) _resetPlaybackIdentityContext();
        _activeSapisid = null;
        _activeCookie = null;
        _activePageId = null;
        if (deferred || state.isLoggedIn) {
          _ref.read(innertubeClientProvider).setAuthCredentials();
        }
        _updateAuthState(const AuthState());
        return;
      }
      if (!deferred) {
        _activeSapisid = key;
        _activeCookie = cookie;
        _activePageId = normalizedPageId;
        _bindRefresher(generation);
        _ref
            .read(innertubeClientProvider)
            .setAuthCredentials(
              cookie: cookie,
              sapisid: key,
              pageId: normalizedPageId,
            );
        _updateAuthState(
          AuthState(
            isLoggedIn: true,
            activePageId: normalizedPageId,
            sessionRevision: _sessionRevision,
          ),
        );
      }
      try {
        final profile = await _ref
            .read(innertubeClientProvider)
            .fetchAccountMenu(
              cookie: cookie,
              sapisid: key,
              pageId: normalizedPageId,
            );
        if (!mounted || generation != _generation) return;
        if (anchor != null &&
            anchor.isNotEmpty &&
            profile.channelHandle != anchor) {
          _deferVerification(generation, RefreshStatus.identityMismatch);
          return;
        }
        if (profile.channelHandle?.isNotEmpty == true &&
            needsCookieRepair(cookie, key)) {
          final repaired = await _refreshAndVerifySession(
            generation,
            profile.channelHandle,
            normalizedPageId,
            restoring: true,
            repairOnly: true,
          );
          if (repaired || !mounted || generation != _generation) return;
        }
        await _activateVerifiedSession(
          generation,
          key,
          cookie,
          normalizedPageId,
          profile,
          save: false,
          rotation: deferred,
        );
      } on SessionExpired {
        if (!mounted || generation != _generation) return;
        await _refreshAndVerifySession(
          generation,
          anchor,
          normalizedPageId,
          restoring: true,
          rejected: (sapisid: key, cookieString: cookie),
        );
      }
    } catch (error) {
      if (!mounted || generation != _generation) return;
      _deferVerification(
        generation,
        RefreshStatus.temporarilyUnavailable,
        error,
      );
      if (!mounted || deferred || coordinator.revision == revision) return;
      final event = _ref.read(networkRecoveryProvider);
      if (event != null && coordinator.isCurrent(event)) {
        await retryPendingVerification();
      }
    }
  }

  Future<void> _activateVerifiedSession(
    int generation,
    String key,
    String cookie,
    String? pageId,
    AccountProfile profile, {
    required bool save,
    bool rotation = false,
  }) async {
    if (!mounted || generation != _generation) return;
    await _enqueueAuthStoreWrite(generation, () async {
      if (save) {
        await _store.saveAuthSession(
          sapisid: key,
          cookieString: cookie,
          userName: profile.userName,
          userAvatar: profile.userAvatar,
          pageId: pageId,
        );
      }
      await _store.saveChannelHandle(profile.channelHandle);
    });
    if (!mounted || generation != _generation) return;
    if (!rotation &&
        (_activeSapisid != key ||
            _activeCookie != cookie ||
            _activePageId != pageId ||
            !state.isLoggedIn)) {
      if (_activeSapisid != null) _resetPlaybackIdentityContext();
      _sessionRevision++;
    }
    _automaticVerifications = 0;
    _activeSapisid = key;
    _activeCookie = cookie;
    _activePageId = pageId;
    _bindRefresher(generation);
    _ref
        .read(innertubeClientProvider)
        .setAuthCredentials(cookie: cookie, sapisid: key, pageId: pageId);
    _updateAuthState(
      AuthState(
        isLoggedIn: true,
        userName: profile.userName,
        channelHandle: profile.channelHandle,
        userAvatar: profile.userAvatar,
        activePageId: pageId,
        availableChannels: state.availableChannels,
        sessionRevision: _sessionRevision,
      ),
    );
    unawaited(_loadAvailableChannels(cookie, key, generation));
  }

  Future<void> _loadAvailableChannels(
    String cookie,
    String sapisid,
    int generation,
  ) async {
    try {
      final channels = await _ref
          .read(innertubeClientProvider)
          .fetchAccountsList(cookie: cookie, sapisid: sapisid);
      if (!mounted || generation != _generation || !state.isLoggedIn) return;
      final normalized = [
        for (final ch in channels)
          AccountChannel(
            pageId: ch.pageId,
            userName: ch.userName,
            channelHandle: ch.channelHandle,
            userAvatar: ch.userAvatar,
            subscriberCountText: ch.subscriberCountText,
            isSelected: _activePageId != null
                ? ch.pageId == _activePageId
                : ch.isSelected,
          ),
      ];
      _updateAuthState(
        AuthState(
          isLoggedIn: state.isLoggedIn,
          userName: state.userName,
          channelHandle: state.channelHandle,
          userAvatar: state.userAvatar,
          activePageId: _activePageId,
          availableChannels: normalized,
          sessionRevision: _sessionRevision,
        ),
      );
    } catch (_) {}
  }

  int? _pendingSwitch;

  Future<void> switchChannel(AccountChannel channel) async {
    final sapisid = _activeSapisid;
    final cookie = _activeCookie;
    if (!state.isLoggedIn || sapisid == null || cookie == null) return;
    final nextPageId = (channel.pageId != null && channel.pageId!.isNotEmpty)
        ? channel.pageId
        : null;
    if (nextPageId == _activePageId && _pendingSwitch == null) return;

    final generation = ++_generation;
    _pendingSwitch = generation;
    try {
      await _enqueueAuthStoreWrite(generation, () async {
        await _store.savePageId(nextPageId);
        await _store.saveChannelHandle(channel.channelHandle);
      });
    } finally {
      if (_pendingSwitch == generation) _pendingSwitch = null;
    }
    if (!mounted || generation != _generation) return;

    _resetPlaybackIdentityContext();
    _activePageId = nextPageId;
    _sessionRevision++;
    _bindRefresher(generation);

    _ref
        .read(innertubeClientProvider)
        .setAuthCredentials(
          cookie: cookie,
          sapisid: sapisid,
          pageId: nextPageId,
        );

    final updatedChannels = [
      for (final ch in state.availableChannels)
        AccountChannel(
          pageId: ch.pageId,
          userName: ch.userName,
          channelHandle: ch.channelHandle,
          userAvatar: ch.userAvatar,
          subscriberCountText: ch.subscriberCountText,
          isSelected: ch.key == channel.key,
        ),
    ];

    if (!mounted || generation != _generation) return;
    _updateAuthState(
      AuthState(
        isLoggedIn: true,
        userName: channel.userName,
        channelHandle: channel.channelHandle,
        userAvatar: channel.userAvatar ?? state.userAvatar,
        activePageId: nextPageId,
        availableChannels: updatedChannels,
        sessionRevision: _sessionRevision,
      ),
    );
  }

  Future<void> saveLoginSession({
    required String sapisid,
    required String cookieString,
    String? userName,
    String? userAvatar,
  }) async {
    final generation = ++_generation;
    final profile = await _ref
        .read(innertubeClientProvider)
        .fetchAccountMenu(cookie: cookieString, sapisid: sapisid);
    await _activateVerifiedSession(
      generation,
      sapisid,
      cookieString,
      null,
      profile,
      save: true,
    );
  }

  Future<void> logout() async {
    ++_generation;
    _resetPlaybackIdentityContext();
    _activeSapisid = null;
    _activeCookie = null;
    _activePageId = null;
    _sessionRevision++;
    _ref.read(innertubeClientProvider).setAuthCredentials();
    final clear = _enqueueAuthStoreClear();
    _updateAuthState(AuthState(sessionRevision: _sessionRevision));
    await Future.wait([clear, _ref.read(clearLoginCookiesProvider)()]);
  }
}

final secureAuthStoreProvider = Provider<SecureAuthStore>(
  (ref) => SecureAuthStore(),
);

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref.watch(secureAuthStoreProvider), ref);
});
