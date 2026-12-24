import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'e2ee_client.dart';

class ScreenMediaClient {
  ScreenMediaClient({
    required this.api,
    required this.deviceId,
    required this.onChanged,
    this.e2eeKey,
  });

  final ApiClient api;
  final String deviceId;
  final void Function() onChanged;
  final String? e2eeKey;
  E2EEClient? _e2ee;
  Future<void> _incoming = Future.value();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;

  bool connected = false;
  bool connecting = false;
  String? error;
  Uint8List? frame;
  int frameCount = 0;
  bool _disposed = false;

  Future<void> connect() async {
    if (_disposed || connecting || connected) return;
    connecting = true;
    error = null;
    onChanged();
    try {
      final ticket = await api.wsTicket(deviceId, 'screen-media');
      final channel = WebSocketChannel.connect(
        api.wsUri('/ws/screen-media', {'device': deviceId}),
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
      _send({
        'type': 'screen-media:start',
        'displayId': 'main',
        'maxFps': 24, 'qualityMode': 'clarity',
        'width': 1440,
        if (_e2ee != null) 'e2eePub': _e2ee!.publicKey,
      });
    } catch (e) {
      error = e is ApiException ? e.message : '远程桌面连接失败，请检查设备是否在线';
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
        case 'screen-media:frame':
          final bytes = await openSessionPayload(_e2ee, decoded);
          if (_disposed) return;
          if (bytes != null && bytes.isNotEmpty) {
            frame = bytes;
            frameCount++;
            error = null;
          }
        case 'screen-media:error':
          error = (decoded['error'] as String?) ?? '远程桌面错误';
        case 'screen-media:ready':
        case 'screen-media:displays:result':
        case 'screen-media:stats':
          break;
      }
    } catch (_) {
      error = '收到格式异常的远程桌面消息';
    }
    onChanged();
  }

  void _handleDone() {
    if (_disposed) return;
    connected = false;
    _channel = null;
    _subscription = null;
    error ??= '远程桌面连接已断开';
    onChanged();
  }

  void _handleError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    connected = false;
    this.error = '远程桌面连接异常';
    onChanged();
  }

  void _send(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null || !connected) return;
    channel.sink.add(jsonEncode(payload));
  }

  void sendPointer({
    required double x,
    required double y,
    int button = 1,
    String mode = 'click',
  }) {
    _send({
      'type': 'input:pointer',
      'x': x.clamp(0, 1),
      'y': y.clamp(0, 1),
      'button': button,
      'data': mode,
    });
  }

  void sendText(String text) {
    if (text.isEmpty) return;
    unawaited(_sendEncrypted('input:text', text));
  }

  void sendKey(String key) {
    unawaited(_sendEncrypted('input:key', key));
  }

  Future<void> _sendEncrypted(String type, String plaintext) async {
    final channel = _channel;
    if (_disposed || channel == null || !connected) return;
    Map<String, dynamic> payload;
    if (_e2ee != null) {
      payload = {'type': type, ...await _e2ee!.payloadFields(plaintext)};
    } else {
      payload = {'type': type, 'data': plaintext};
    }
    channel.sink.add(jsonEncode(payload));
  }

  void sendScroll(double dx, double dy) {
    _send({'type': 'input:scroll', 'deltaX': dx, 'deltaY': dy});
  }

  Future<void> dispose() async {
    _disposed = true;
    if (connected) {
      try {
        _channel?.sink.add(jsonEncode({'type': 'screen-media:stop'}));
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
  }
}
