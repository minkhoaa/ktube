import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'sapisid_hasher.dart';

class SecureAuthStore {
  final FlutterSecureStorage _storage;

  static const String _keySapisid = 'auth_sapisid';
  static const String _keyCookieString = 'auth_cookie_string';
  static const String _keyUserName = 'auth_user_name';
  static const String _keyUserAvatar = 'auth_user_avatar';

  SecureAuthStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  Future<void> saveAuthSession({
    required String sapisid,
    required String cookieString,
    String? userName,
    String? userAvatar,
  }) async {
    await _storage.write(key: _keySapisid, value: sapisid);
    await _storage.write(key: _keyCookieString, value: cookieString);
    if (userName != null) {
      await _storage.write(key: _keyUserName, value: userName);
    }
    if (userAvatar != null) {
      await _storage.write(key: _keyUserAvatar, value: userAvatar);
    }
  }

  Future<String?> getSapisid() => _storage.read(key: _keySapisid);
  Future<String?> getCookieString() => _storage.read(key: _keyCookieString);
  Future<String?> getUserName() => _storage.read(key: _keyUserName);
  Future<String?> getUserAvatar() => _storage.read(key: _keyUserAvatar);

  Future<String?> getAuthorizationHeader() async {
    final sapisid = await getSapisid();
    if (sapisid == null || sapisid.isEmpty) return null;
    return SapisidHasher.generateHeader(sapisid: sapisid);
  }

  Future<bool> isLoggedIn() async {
    final sapisid = await getSapisid();
    return sapisid != null && sapisid.isNotEmpty;
  }

  Future<void> clear() async {
    await _storage.delete(key: _keySapisid);
    await _storage.delete(key: _keyCookieString);
    await _storage.delete(key: _keyUserName);
    await _storage.delete(key: _keyUserAvatar);
  }
}
