import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class SessionStore {
  SessionStore({FlutterSecureStorage? secureStorage})
    : _secure = secureStorage ?? const FlutterSecureStorage();

  static const _tokenKey = 'warpmesh.token';
  static const _usernameKey = 'warpmesh.username';
  static const _roleKey = 'warpmesh.role';
  static const _serverKey = 'warpmesh.server_url';
  static const _themeKey = 'warpmesh.theme_mode';

  final FlutterSecureStorage _secure;

  Future<StoredSession> load() async {
    final prefs = await SharedPreferences.getInstance();
    String token = '';
    String username = '';
    String role = '';
    try {
      token = await _secure.read(key: _tokenKey) ?? '';
      username = await _secure.read(key: _usernameKey) ?? '';
      role = await _secure.read(key: _roleKey) ?? '';
    } catch (_) {
      token = '';
      username = '';
      role = '';
    }
    return StoredSession(
      serverUrl: prefs.getString(_serverKey) ?? '',
      token: token,
      username: username,
      role: role,
      themeMode: prefs.getString(_themeKey) ?? 'system',
    );
  }

  Future<void> saveLogin({
    required String username,
    required String role,
    required String token,
  }) async {
    await _secure.write(key: _tokenKey, value: token);
    await _secure.write(key: _usernameKey, value: username);
    await _secure.write(key: _roleKey, value: role);
  }

  Future<void> clearLogin() async {
    try {
      await _secure.delete(key: _tokenKey);
      await _secure.delete(key: _usernameKey);
      await _secure.delete(key: _roleKey);
    } catch (_) {
      // Clearing local state below still signs the user out of this device.
    }
  }

  Future<void> saveServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverKey, url);
  }

  Future<void> saveThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode);
  }
}
