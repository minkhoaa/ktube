import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/innertube/endpoints/account_endpoint.dart';
import '../../../core/storage/secure_auth_store.dart';
import '../../player/providers/player_provider.dart';
import '../services/silent_cookie_refresher.dart';

class AuthState {
  final bool isLoggedIn, isRestoring, sessionExpired;
  final String? userName, channelHandle, userAvatar, errorMessage, activePageId;
  final List<AccountChannel> availableChannels;
  final int sessionRevision;

  const AuthState({
    this.isLoggedIn = false,
    this.isRestoring = false,
    this.sessionExpired = false,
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

  /// W2.7: non-blocking best-effort revocation of native account-scoped
  /// playback context when auth identity is cleared or switched.
  void _resetPlaybackIdentityContext() {
    try {
      unawaited(
        _ref
            .read(playerServiceProvider)
            .resetPlaybackIdentityContext()
            .catchError((_) => false),
      );
    } catch (_) {
      // Unauthenticated playback must never be blocked by identity cleanup.
    }
  }

  AuthNotifier(this._store, this._ref)
    : super(const AuthState(isRestoring: true)) {
    try {
      _ref
          .read(innertubeClientProvider)
          .setSessionExpiredRefresher(_trySilentRefreshForClient);
    } catch (_) {
      // Minimal test doubles may not implement optional refresher registration.
    }
    checkLoginStatus();
  }

  @override
  void dispose() {
    try {
      _ref.read(innertubeClientProvider).setSessionExpiredRefresher(null);
    } catch (_) {}
    super.dispose();
  }

  // Feed and subscriptions watch `isLoggedIn`, so login/logout refreshes them.
  void _publish(AuthState next) => state = next;

  Future<bool> _trySilentRefreshForClient() async {
    if (!mounted || !state.isLoggedIn) return false;
    final generation = _generation;
    final refreshed = await _ref.read(silentCookieRefresherProvider).refresh();
    if (!mounted || generation != _generation || refreshed == null) {
      return false;
    }
    final client = _ref.read(innertubeClientProvider);
    try {
      final profile = await client.fetchAccountMenu(
        cookie: refreshed.cookieString,
        sapisid: refreshed.sapisid,
        pageId: _activePageId,
      );
      if (!mounted || generation != _generation) return false;
      await _store.saveAuthSession(
        sapisid: refreshed.sapisid,
        cookieString: refreshed.cookieString,
        userName: profile.userName,
        userAvatar: profile.userAvatar,
        pageId: _activePageId,
      );
      if (!mounted || generation != _generation) return false;
      _activeSapisid = refreshed.sapisid;
      _activeCookie = refreshed.cookieString;
      client.setAuthCredentials(
        cookie: refreshed.cookieString,
        sapisid: refreshed.sapisid,
        pageId: _activePageId,
      );
      _publish(
        AuthState(
          isLoggedIn: true,
          userName: profile.userName,
          channelHandle: profile.channelHandle,
          userAvatar: profile.userAvatar,
          activePageId: _activePageId,
          availableChannels: state.availableChannels,
          sessionRevision: _sessionRevision,
        ),
      );
      return true;
    } on SessionExpired {
      if (!mounted || generation != _generation) return false;
      await _expireSession();
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _expireSession() async {
    _resetPlaybackIdentityContext();
    _activeSapisid = null;
    _activeCookie = null;
    _activePageId = null;
    _sessionRevision++;
    _ref.read(innertubeClientProvider).setAuthCredentials();
    _publish(
      AuthState(sessionExpired: true, sessionRevision: _sessionRevision),
    );
    await Future.wait([
      _store.clear(),
      _ref.read(clearLoginCookiesProvider)(),
    ]);
  }

  Future<void> checkLoginStatus() async {
    final generation = ++_generation;
    try {
      final key = await _store.getSapisid();
      final cookie = await _store.getCookieString();
      final pageId = await _store.getPageId();
      if (!mounted || generation != _generation) return;
      if (key == null || key.isEmpty || cookie == null || cookie.isEmpty) {
        if (_activeSapisid != null) _resetPlaybackIdentityContext();
        _activeSapisid = null;
        _activeCookie = null;
        _activePageId = null;
        _publish(const AuthState());
        return;
      }
      await _validate(
        key,
        cookie,
        generation,
        save: false,
        pageId: pageId,
        allowSilentRefresh: true,
      );
    } catch (_) {
      if (mounted && generation == _generation && !state.sessionExpired) {
        _publish(
          const AuthState(
            errorMessage: 'Không thể xác minh tài khoản. Vui lòng thử lại.',
          ),
        );
      }
    }
  }

  Future<void> _validate(
    String key,
    String cookie,
    int generation, {
    required bool save,
    String? pageId,
    bool allowSilentRefresh = false,
  }) async {
    final client = _ref.read(innertubeClientProvider);
    final normalizedPageId =
        (pageId != null && pageId.isNotEmpty) ? pageId : null;
    try {
      final profile = await client.fetchAccountMenu(
        cookie: cookie,
        sapisid: key,
        pageId: normalizedPageId,
      );
      if (!mounted || generation != _generation) return;
      if (save) {
        await _store.saveAuthSession(
          sapisid: key,
          cookieString: cookie,
          userName: profile.userName,
          userAvatar: profile.userAvatar,
          pageId: normalizedPageId,
        );
        if (!mounted || generation != _generation) return;
      }
      if ((_activeSapisid != null && _activeSapisid != key) ||
          (_activePageId != null && _activePageId != normalizedPageId)) {
        _resetPlaybackIdentityContext();
      }
      final changed =
          !state.isLoggedIn ||
          _activeSapisid != key ||
          _activePageId != normalizedPageId;
      _activeSapisid = key;
      _activeCookie = cookie;
      _activePageId = normalizedPageId;
      if (changed) _sessionRevision++;
      client.setAuthCredentials(
        cookie: cookie,
        sapisid: key,
        pageId: normalizedPageId,
      );
      _publish(
        AuthState(
          isLoggedIn: true,
          userName: profile.userName,
          channelHandle: profile.channelHandle,
          userAvatar: profile.userAvatar,
          activePageId: normalizedPageId,
          availableChannels: state.availableChannels,
          sessionRevision: _sessionRevision,
        ),
      );
      unawaited(_loadAvailableChannels(cookie, key, generation));
    } on SessionExpired {
      if (!mounted || generation != _generation) return;
      if (allowSilentRefresh) {
        final refreshed = await _ref
            .read(silentCookieRefresherProvider)
            .refresh();
        if (!mounted || generation != _generation) return;
        if (refreshed != null &&
            (refreshed.sapisid != key || refreshed.cookieString != cookie)) {
          await _validate(
            refreshed.sapisid,
            refreshed.cookieString,
            generation,
            save: true,
            pageId: normalizedPageId,
            allowSilentRefresh: false,
          );
          return;
        }
      }
      await _expireSession();
      rethrow;
    }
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
      _publish(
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
    } catch (_) {
      // Accounts list is optional enrichment; keep current session intact.
    }
  }

  Future<void> switchChannel(AccountChannel channel) async {
    final sapisid = _activeSapisid;
    final cookie = _activeCookie;
    if (!state.isLoggedIn || sapisid == null || cookie == null) return;
    final nextPageId =
        (channel.pageId != null && channel.pageId!.isNotEmpty)
            ? channel.pageId
            : null;
    if (nextPageId == _activePageId) return;

    ++_generation;
    _resetPlaybackIdentityContext();
    _activePageId = nextPageId;
    _sessionRevision++;

    await _store.savePageId(nextPageId);
    if (!mounted) return;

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

    _publish(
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
  }) => _validate(sapisid, cookieString, ++_generation, save: true);

  Future<void> logout() async {
    ++_generation;
    _resetPlaybackIdentityContext();
    _activeSapisid = null;
    _activeCookie = null;
    _activePageId = null;
    _sessionRevision++;
    _ref.read(innertubeClientProvider).setAuthCredentials();
    try {
      await Future.wait([
        _store.clear(),
        _ref.read(clearLoginCookiesProvider)(),
      ]);
    } finally {
      if (mounted) _publish(AuthState(sessionRevision: _sessionRevision));
    }
  }
}

final secureAuthStoreProvider = Provider<SecureAuthStore>(
  (ref) => SecureAuthStore(),
);

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref.watch(secureAuthStoreProvider), ref);
});
