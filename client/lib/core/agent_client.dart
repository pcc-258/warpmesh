import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'models.dart';
import 'e2ee_client.dart';

/// Transport for one /ws/agent connection. The control plane authenticates the
/// session, issues a single-use ticket and routes messages to the target node.
class AgentClient {
  AgentClient({
    required this.api,
    required this.deviceId,
    required this.onChanged,
    this.onOutput,
    this.onReset,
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
  final void Function()? onReset;
  final String? e2eeKey;
  E2EEClient? _e2ee;
  Future<void> _incoming = Future.value();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  late final StreamController<List<int>> _rawBytes;
  late final StreamSubscription<String> _decoded;

  bool connected = false;
  bool connecting = false;
  bool running = false;
  bool starting = false;
  String? error;
  String? sessionId;
  String? activeAgentId;
  String? activeAgentName;
  List<AgentInfo> agents = const [];
  int lastSeq = 0;
  bool _disposed = false;

  Future<void> connect() async {
    if (_disposed || connecting || connected) return;
    connecting = true;
    error = null;
    onChanged();
    try {
      final ticket = await api.wsTicket(deviceId, 'agent');
      final channel = WebSocketChannel.connect(
        api.wsUri('/ws/agent', {'device': deviceId}),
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
      _send({'type': 'agent:list', 'sessionId': '', if (_e2ee != null) 'e2eePub': _e2ee!.publicKey});
    } catch (e) {
      error = e is ApiException ? e.message : 'Agent 连接失败，请检查设备是否在线';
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
      final message = decoded;
      final incomingSession = message['sessionId'];
      if (incomingSession is String && incomingSession.isNotEmpty) {
        sessionId = incomingSession;
      }
      final type = message['type'] as String? ?? '';
      switch (type) {
        case 'agent:list:result':
          final rawAgents = message['agents'];
          agents = rawAgents is List
              ? rawAgents
                    .whereType<Map<String, dynamic>>()
                    .map(AgentInfo.fromJson)
                    .toList(growable: false)
              : const [];
          error = null;
        case 'agent:started':
          starting = false;
          running = true;
          activeAgentId = message['agentId'] as String?;
          activeAgentName = (message['agentName'] as String?) ?? activeAgentId;
          error = null;
        case 'agent:output':
          final bytes = await openSessionPayload(_e2ee, message);
          if (bytes != null && bytes.isNotEmpty) _rawBytes.add(bytes);
          final seq = message['seq'];
          if (seq is num) lastSeq = seq.toInt();
        case 'agent:exit':
          running = false;
          starting = false;
          final code = message['code'];
          _rawBytes.add(
            utf8.encode('\r\n[进程已退出${code == null ? '' : '，code=$code'}]\r\n'),
          );
          activeAgentId = null;
          activeAgentName = null;
        case 'agent:error':
          starting = false;
          error = (message['error'] as String?) ?? 'Agent 操作失败';
        case 'rpc:result':
          if (message['error'] is String &&
              (message['error'] as String).isNotEmpty) {
            error = message['error'] as String;
          }
        default:
          break;
      }
    } catch (_) {
      error = '收到格式异常的 Agent 消息';
    }
    onChanged();
  }

  void _handleDone() {
    if (_disposed) return;
    connected = false;
    running = false;
    starting = false;
    _channel = null;
    _subscription = null;
    error ??= 'Agent 连接已断开';
    onChanged();
  }

  void _handleError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    connected = false;
    running = false;
    starting = false;
    this.error = 'Agent 连接异常';
    onChanged();
  }

  void _send(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null || !connected) {
      error = 'Agent 尚未连接';
      onChanged();
      return;
    }
    channel.sink.add(jsonEncode(payload));
  }

  void startAgent(AgentInfo agent, {int cols = 120, int rows = 36}) {
    if (starting || running) return;
    lastSeq = 0;
    onReset?.call();
    activeAgentId = agent.id;
    activeAgentName = agent.name;
    starting = true;
    error = null;
    _send({
      'type': 'agent:start',
      'agentId': agent.id,
      'path': '',
      'cols': cols,
      'rows': rows,
      if (_e2ee != null) 'e2eePub': _e2ee!.publicKey,
    });
    onChanged();
  }

  void sendInput(String text) {
    if (!running) return;
    unawaited(_sendEncrypted('agent:input', '$text\n'));
  }

  void sendRaw(String data) {
    if (!running || data.isEmpty) return;
    unawaited(_sendEncrypted('agent:input', data));
  }

  void resize(int cols, int rows) {
    if (!running) return;
    _send({'type': 'agent:resize', 'cols': cols, 'rows': rows, if (_e2ee != null) 'e2eePub': _e2ee!.publicKey});
  }

  Future<void> _sendEncrypted(String type, String plaintext) async {
    if (_disposed) return;
    final channel = _channel;
    if (channel == null || !connected) return;
    Map<String, dynamic> payload;
    if (_e2ee != null) {
      payload = {'type': type, ...await _e2ee!.payloadFields(plaintext)};
    } else {
      payload = {'type': type, 'data': plaintext};
    }
    channel.sink.add(jsonEncode(payload));
  }

  void interrupt() {
    if (!running) return;
    _send({'type': 'agent:interrupt'});
  }

  void closeAgent() {
    if (!connected) return;
    _send({'type': 'agent:close'});
    running = false;
    starting = false;
    activeAgentId = null;
    activeAgentName = null;
    onChanged();
  }

  void clearOutput() {
    lastSeq = 0;
    onReset?.call();
    onChanged();
  }

  void clearError() {
    error = null;
    onChanged();
  }

  Future<void> dispose() async {
    _disposed = true;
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
