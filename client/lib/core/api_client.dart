import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

String normalizeServerUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) {
    throw const ApiException('请输入服务器地址');
  }
  if (!value.startsWith('http://') && !value.startsWith('https://')) {
    value = 'https://$value';
  }
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) {
    throw const ApiException('服务器地址格式无效');
  }
  return value;
}

class ApiClient {
  ApiClient({String baseUrl = '', String? token, http.Client? httpClient})
    : _baseUrl = baseUrl.isEmpty ? '' : normalizeServerUrl(baseUrl),
      _http = httpClient ?? http.Client(),
      _ownsHttp = httpClient == null {
    _token = token;
  }

  String _baseUrl;
  String? _token;
  final http.Client _http;
  final bool _ownsHttp;

  String get baseUrl => _baseUrl;
  String? get token => _token;

  void configure({String? baseUrl, String? token}) {
    if (baseUrl != null && baseUrl.isNotEmpty) {
      _baseUrl = normalizeServerUrl(baseUrl);
    }
    _token = token;
  }

  void dispose() {
    if (_ownsHttp) _http.close();
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    if (_baseUrl.isEmpty) throw const ApiException('尚未配置服务器地址');
    final base = Uri.parse(_baseUrl);
    return base.replace(path: path, queryParameters: query);
  }

  Map<String, String> _headers({bool json = false}) {
    final headers = <String, String>{'Accept': 'application/json'};
    if (json) headers['Content-Type'] = 'application/json';
    final token = _token;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Future<Map<String, dynamic>> _decodeJson(http.Response response) async {
    Map<String, dynamic> body = <String, dynamic>{};
    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) body = decoded;
      } on FormatException {
        if (response.statusCode >= 400) {
          throw ApiException(
            '服务器返回了无效响应（${response.statusCode}）',
            statusCode: response.statusCode,
          );
        }
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message =
          (body['error'] as String?) ?? _messageForStatus(response.statusCode);
      throw ApiException(message, statusCode: response.statusCode);
    }
    return body;
  }

  String _messageForStatus(int status) {
    switch (status) {
      case 401:
        return '登录已失效，请重新登录';
      case 403:
        return '没有权限访问该资源';
      case 404:
        return '资源不存在';
      case 429:
        return '操作过于频繁，请稍后再试';
      default:
        return '服务器请求失败（$status）';
    }
  }

  Future<LoginResult> login({
    required String username,
    required String password,
  }) async {
    final response = await _http
        .post(
          _uri('/api/login'),
          headers: _headers(json: true),
          body: jsonEncode({'username': username, 'password': password}),
        )
        .timeout(const Duration(seconds: 15));
    final body = await _decodeJson(response);
    final result = LoginResult.fromJson(body);
    if (result.token.isEmpty) {
      throw const ApiException('服务器没有返回登录凭据');
    }
    _token = result.token;
    return result;
  }

  Future<void> logout() async {
    final token = _token;
    if (token == null || token.isEmpty) return;
    try {
      await _http
          .post(_uri('/api/logout'), headers: _headers())
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      // Local sign-out still proceeds when the server is unreachable.
    }
  }

  Future<List<ServerDevice>> listDevices() async {
    final response = await _http
        .get(_uri('/api/devices'), headers: _headers())
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 401) {
      throw ApiException(_messageForStatus(401), statusCode: 401);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = _messageForStatus(response.statusCode);
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw ApiException(message, statusCode: response.statusCode);
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! List) throw const ApiException('设备列表格式无效');
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(ServerDevice.fromJson)
        .toList(growable: false);
  }

  Future<({String ticket, String protocol})> wsTicket(
    String deviceId,
    String kind,
  ) async {
    final response = await _http
        .post(
          _uri('/api/ws-ticket', {'device': deviceId, 'kind': kind}),
          headers: _headers(),
        )
        .timeout(const Duration(seconds: 10));
    final body = await _decodeJson(response);
    final ticket = (body['ticket'] as String?) ?? '';
    final protocol =
        (body['protocol'] as String?) ??
        (ticket.isEmpty ? '' : 'warpmesh-ticket.$ticket');
    if (ticket.isEmpty) throw const ApiException('服务器没有返回 WebSocket ticket');
    return (ticket: ticket, protocol: protocol);
  }

  Future<Map<String, dynamic>> rtcConfig({String? deviceId}) async {
    final query = <String, String>{};
    if (deviceId != null && deviceId.isNotEmpty) query['device'] = deviceId;
    final response = await _http
        .get(
          _uri('/api/rtc-config', query.isEmpty ? null : query),
          headers: _headers(),
        )
        .timeout(const Duration(seconds: 10));
    return _decodeJson(response);
  }

  Uri wsUri(String path, Map<String, String> query) {
    final base = Uri.parse(_baseUrl);
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    return base.replace(scheme: scheme, path: path, queryParameters: query);
  }

  /// Builds the web console URL for features still backed by the React UI.
  Uri webConsoleUri({String? hash}) {
    final base = Uri.parse(_baseUrl);
    return base.replace(fragment: hash ?? '');
  }
}
