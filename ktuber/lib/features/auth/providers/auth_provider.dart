import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/storage/secure_auth_store.dart';
import '../../player/providers/player_provider.dart';

class AuthState {
  final bool isLoggedIn;
  final String? userName;
  final String? userAvatar;
  final String? cookieString;
  final String? sapisid;

  const AuthState({
    this.isLoggedIn = false,
    this.userName,
    this.userAvatar,
    this.cookieString,
    this.sapisid,
  });

  AuthState copyWith({
    bool? isLoggedIn,
    String? userName,
    String? userAvatar,
    String? cookieString,
    String? sapisid,
  }) {
    return AuthState(
      isLoggedIn: isLoggedIn ?? this.isLoggedIn,
      userName: userName ?? this.userName,
      userAvatar: userAvatar ?? this.userAvatar,
      cookieString: cookieString ?? this.cookieString,
      sapisid: sapisid ?? this.sapisid,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final SecureAuthStore _store;
  final Ref _ref;

  AuthNotifier(this._store, this._ref) : super(const AuthState()) {
    checkLoginStatus();
  }

  Future<void> checkLoginStatus() async {
    final loggedIn = await _store.isLoggedIn();
    if (loggedIn) {
      final sapisid = await _store.getSapisid();
      final cookie = await _store.getCookieString();
      final name = await _store.getUserName();
      final avatar = await _store.getUserAvatar();
      final authHeader = await _store.getAuthorizationHeader();

      _ref.read(innertubeClientProvider).setAuthCredentials(
            cookie: cookie,
            authorization: authHeader,
          );

      state = AuthState(
        isLoggedIn: true,
        sapisid: sapisid,
        cookieString: cookie,
        userName: name ?? 'Người dùng Google',
        userAvatar: avatar,
      );
    } else {
      state = const AuthState(isLoggedIn: false);
    }
  }

  Future<void> saveLoginSession({
    required String sapisid,
    required String cookieString,
    String? userName,
    String? userAvatar,
  }) async {
    await _store.saveAuthSession(
      sapisid: sapisid,
      cookieString: cookieString,
      userName: userName,
      userAvatar: userAvatar,
    );
    await checkLoginStatus();
  }

  Future<void> logout() async {
    await _store.clear();
    _ref.read(innertubeClientProvider).setAuthCredentials(
          cookie: null,
          authorization: null,
        );
    state = const AuthState(isLoggedIn: false);
  }
}

final secureAuthStoreProvider = Provider<SecureAuthStore>((ref) {
  return SecureAuthStore();
});

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final store = ref.watch(secureAuthStoreProvider);
  return AuthNotifier(store, ref);
});
