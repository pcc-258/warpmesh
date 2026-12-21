import 'package:material_ui/material_ui.dart';

import 'api_client.dart';
import 'models.dart';
import 'session_store.dart';

class AppController extends ChangeNotifier {
  AppController({SessionStore? store, ApiClient? api})
    : _store = store ?? SessionStore(),
      _api = api ?? ApiClient();

  final SessionStore _store;
  final ApiClient _api;

  bool _initialized = false;
  bool _busy = false;
  bool _refreshing = false;
  String _serverUrl = '';
  String _username = '';
  String _role = '';
  String? _token;
  String? _error;
  List<ServerDevice> _devices = const [];
  ThemeMode _themeMode = ThemeMode.system;

  bool get initialized => _initialized;
  bool get busy => _busy;
  bool get refreshing => _refreshing;
  String get serverUrl => _serverUrl;
  String get username => _username;
  String get role => _role;
  String get serverHost {
    final uri = Uri.tryParse(_serverUrl);
    if (uri == null || uri.host.isEmpty) return _serverUrl;
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  String? get error => _error;
  List<ServerDevice> get devices => _devices;
  ThemeMode get themeMode => _themeMode;
  bool get loggedIn => _token != null && _token!.isNotEmpty;
  ApiClient get api => _api;
  String get themeModeName {
    switch (_themeMode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  int get onlineCount => _devices.where((d) => d.online).length;
  int get agentDeviceCount =>
      _devices.where((d) => d.capabilities.agents).length;

  Future<void> initialize() async {
    try {
      final stored = await _store.load();
      _serverUrl = stored.serverUrl;
      _username = stored.username;
      _role = stored.role;
      _token = stored.token;
      _themeMode = _parseThemeMode(stored.themeMode);
      if (_token != null && _token!.isNotEmpty && _serverUrl.isNotEmpty) {
        _api.configure(baseUrl: _serverUrl, token: _token);
        await _loadDevices();
      }
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        await _clearSession();
      } else {
        _error = e.message;
      }
    } catch (_) {
      _error = '初始化会话失败，请重新登录';
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  Future<bool> login({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final normalized = normalizeServerUrl(serverUrl);
      _api.configure(baseUrl: normalized, token: null);
      final result = await _api.login(
        username: username.trim(),
        password: password,
      );
      _serverUrl = normalized;
      _username = result.username;
      _role = result.role;
      _token = result.token;
      await _store.saveServerUrl(normalized);
      await _store.saveLogin(
        username: result.username,
        role: result.role,
        token: result.token,
      );
      await _loadDevices();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      return false;
    } catch (_) {
      _error = '连接服务器失败，请检查地址与网络';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> refreshDevices() async {
    if (_token == null || _token!.isEmpty) return;
    _refreshing = true;
    _error = null;
    notifyListeners();
    try {
      await _loadDevices();
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        await _clearSession();
      }
      _error = e.message;
    } catch (_) {
      _error = '刷新设备失败，请检查网络';
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  Future<void> _loadDevices() async {
    final loaded = await _api.listDevices();
    _devices = loaded;
  }

  Future<void> logout() async {
    _busy = true;
    notifyListeners();
    try {
      await _api.logout();
    } finally {
      await _clearSession();
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _clearSession() async {
    await _store.clearLogin();
    _token = null;
    _username = '';
    _role = '';
    _devices = const [];
    _api.configure(token: null);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _store.saveThemeMode(themeModeName);
  }

  ThemeMode _parseThemeMode(String raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }
}
