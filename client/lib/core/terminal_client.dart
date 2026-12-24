import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'e2ee_client.dart';

class TerminalClient {
  TerminalClient({
    required this.api,
    required this.deviceId,
    required this.onChanged,
    this.onOutput,
    this.e2eeKey,
  }) {
    _rawBytes = StreamController<List<int>>();
    _decoded = const Utf8Decoder(allowMalformed: true)
        .bind(_rawBytes.stream)
        .listen((text) {
          if (!_disposed) onOutput?.call(text);
        });
  }

  final ApiClient api;
  final String deviceId;
  final void Function() onChanged;
  final void Function(String text)? onOutput;
  final String? e2eeKey;
  E2EEClient? _e2ee;
  Future<void> _incoming = Future.value();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  late final StreamController<List<int>> _rawBytes;
  late final StreamSubscription<String> _decoded;

  bool connected = false;
  bool connecting = false;
  bool exited = false;
  String? error;
  int cols = 120;
  int rows = 36;
  bool _disposed = false;

  Future<void> connect() async {
    if (_disposed || connecting || connected) return;
    connecting = true;
    error = null;
    exited = false;
    onChanged();
    try {
      final ticket = await api.wsTicket(deviceId, 'terminal');
      final channel = WebSocketChannel.connect(
        api.wsUri('/ws/terminal', {
          'device': deviceId,
          'cols': '$cols',
          'rows': '$rows',
        }),
        protocols: [ticket.protocol],
      );
      await channel.ready.timeout(const Duration(seconds: 12));
      if (_disposed) {
        await channel.sink.close();
        return;
      }
      _e2ee = await E2EEClient.create(e2eeKey);
      if (_disposed) { await channel.sink.close(); return; }
      _channel = channel;
      _subscription = channel.stream.listen(
        _handleMessage,
        onDone: _handleDone,
        onError: _handleError,
      );
      connected = true;
      _sendResize(cols, rows);
    } catch (e) {
      error = e is ApiException ? e.message : '终端连接失败，请检查设备是否在线';
    } finally {
      connecting = false;
      if (!_disposed) onChanged();
    }
  }

  void _handleMessage(dynamic raw) {
    if (_disposed) return;
    _incoming = _incoming.then((_) => _handleMessageAsync(raw));
  }

  Future<void> _handleMessageAsync(dynamic raw) async {
    if (_disposed) return;
    try {
      final decoded = jsonDecode(
        raw is String ? raw : utf8.decode(raw as List<int>),
      );
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'] as String? ?? '';
      switch (type) {
        case 'terminal:output':
          final data = await openSessionPayload(_e2ee, decoded);
          if (data != null && data.isNotEmpty) {
            _rawBytes.add(data);
          }
        case 'terminal:exit':
          exited = true;
          connected = false;
          final code = decoded['code'];
          _rawBytes.add(
            utf8.encode('\r\n[终端已退出${code == null ? '' : '，code=$code'}]\r\n'),
          );
        case 'terminal:error':
          error = (decoded['error'] as String?) ?? '终端错误';
      }
    } catch (_) {
      error = '收到格式异常的终端消息';
    }
    onChanged();
  }

  void _handleDone() {
    if (_disposed) return;
    connected = false;
    _channel = null;
    _subscription = null;
    if (error == null && !exited) error = '终端连接已断开';
    onChanged();
  }

  void _handleError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    connected = false;
    this.error = '终端连接异常';
    onChanged();
  }

  void sendRaw(String data) {
    if (data.isEmpty) return;
    unawaited(_sendInput(data));
  }

  Future<void> _sendInput(String data) async {
    final channel = _channel;
    if (channel == null || !connected) return;
    Map<String, dynamic> payload;
    if (_e2ee != null) {
      payload = {'type': 'terminal:input', ...await _e2ee!.payloadFields(data)};
    } else {
      payload = {'type': 'terminal:input', 'data': data};
    }
    if (_disposed) return;
    channel.sink.add(jsonEncode(payload));
  }

  void sendLine(String text) {
    sendRaw('$text\n');
  }

  void interrupt() {
    sendRaw('\u0003');
  }

  void resize(int newCols, int newRows) {
    cols = newCols;
    rows = newRows;
    _sendResize(cols, rows);
  }

  void _sendResize(int newCols, int newRows) {
    final channel = _channel;
    if (channel == null || !connected) return;
    channel.sink.add(jsonEncode({
      'type': 'terminal:resize',
      'cols': newCols,
      'rows': newRows,
      if (_e2ee != null) 'e2eePub': _e2ee!.publicKey,
    }));
  }

  Future<void> dispose() async {
    _disposed = true;
    if (connected) {
      try {
        _channel?.sink.add(jsonEncode({'type': 'terminal:stop'}));
      } catch (_) {}
    }
    await _subscription?.cancel();
    _subscription = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        await channel.sink.close();
      } catch (_) {}
    }
    await _rawBytes.close();
    await _decoded.cancel();
  }
}
