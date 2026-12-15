import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/innertube/endpoints/account_endpoint.dart';
import '../../../core/storage/secure_auth_store.dart';
import '../../player/providers/player_provider.dart';

class AuthState {
  final bool isLoggedIn, isRestoring, sessionExpired;
  final String? userName, userAvatar, errorMessage;

  const AuthState({
    this.isLoggedIn = false,
    this.isRestoring = false,
    this.sessionExpired = false,
    this.userName,
    this.userAvatar,
    this.errorMessage,
  });
}

final clearLoginCookiesProvider = Provider<Future<void> Function()>(
  (_) => () async {
    await WebViewCookieManager().clearCookies();
  },
);

class AuthNotifier extends StateNotifier<AuthState> {
  final SecureAuthStore _store;
  final Ref _ref;
  int _generation = 0;

  AuthNotifier(this._store, this._ref)
    : super(const AuthState(isRestoring: true)) {
    checkLoginStatus();
  }

  // Feed and subscriptions watch `isLoggedIn`, so login/logout refreshes them.
  void _publish(AuthState next) => state = next;

  Future<void> checkLoginStatus() async {
    final generation = ++_generation;
    try {
      final key = await _store.getSapisid();
      final cookie = await _store.getCookieString();
      if (!mounted || generation != _generation) return;
      if (key == null || key.isEmpty || cookie == null || cookie.isEmpty) {
        _publish(const AuthState());
        return;
      }
      await _validate(key, cookie, generation, save: false);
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
  }) async {
    final client = _ref.read(innertubeClientProvider);
    try {
      final profile = await client.fetchAccountMenu(
        cookie: cookie,
        sapisid: key,
      );
      if (!mounted || generation != _generation) return;
      if (save) {
        await _store.saveAuthSession(
          sapisid: key,
          cookieString: cookie,
          userName: profile.userName,
          userAvatar: profile.userAvatar,
        );
        if (!mounted || generation != _generation) return;
      }
      client.setAuthCredentials(cookie: cookie, sapisid: key);
      _publish(
        AuthState(
          isLoggedIn: true,
          userName: profile.userName,
          userAvatar: profile.userAvatar,
        ),
      );
    } on SessionExpired {
      if (!mounted || generation != _generation) return;
      client.setAuthCredentials();
      _publish(const AuthState(sessionExpired: true));
      await Future.wait([
        _store.clear(),
        _ref.read(clearLoginCookiesProvider)(),
      ]);
      rethrow;
    }
  }

  Future<void> saveLoginSession({
    required String sapisid,
    required String cookieString,
    String? userName,
    String? userAvatar,
  }) => _validate(sapisid, cookieString, ++_generation, save: true);

  Future<void> logout() async {
    ++_generation;
    _ref.read(innertubeClientProvider).setAuthCredentials();
    try {
      await Future.wait([
        _store.clear(),
        _ref.read(clearLoginCookiesProvider)(),
      ]);
    } finally {
      if (mounted) _publish(const AuthState());
    }
  }
}

final secureAuthStoreProvider = Provider<SecureAuthStore>(
  (ref) => SecureAuthStore(),
);

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref.watch(secureAuthStoreProvider), ref);
});
