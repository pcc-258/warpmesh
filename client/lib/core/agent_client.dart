import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'models.dart';
import 'e2ee_client.dart';

class AgentChatMessage {
  AgentChatMessage({required this.role, this.text = '', this.kind = 'text', this.streaming = false});
  final String role; // user / assistant / system / tool
  String text;
  final String kind; // text / thought / tool / error
  bool streaming;
}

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
  String? activeAgentKind;
  final List<AgentChatMessage> chatMessages = [];
  bool chatBusy = false;
  List<Map<String, dynamic>> remoteSessions = [];
  List<String> workspaces = [];
  String? activeRemoteSessionId;
  String? activeWorkspace;
  List<Map<String, dynamic>> configOptions = [];
  bool sessionsLoading = false;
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
          activeAgentKind = (message['agentKind'] as String?) ?? 'pty';
          chatBusy = false;
          error = null;
          remoteSessions = [];
          workspaces = [];
          activeRemoteSessionId = null;
          activeWorkspace = null;
          configOptions = [];
          if (activeAgentKind == 'acp') {
            sessionsLoading = true;
            _send({'type': 'agent:sessions'});
          }
        case 'agent:output':
          final bytes = await openSessionPayload(_e2ee, message);
          if (bytes != null && bytes.isNotEmpty) _rawBytes.add(bytes);
          final seq = message['seq'];
          if (seq is num) lastSeq = seq.toInt();
        case 'agent:message':
          final bytes = await openSessionPayload(_e2ee, message);
          if (bytes != null && bytes.isNotEmpty) {
            _handleAgentMessage(utf8.decode(bytes));
          }
        case 'agent:sessions:result':
          _applySessionList(message);
        case 'agent:session:state':
          _applySessionState(message);
        case 'agent:exit':
          running = false;
          starting = false;
          chatBusy = false;
          if (activeAgentKind == 'acp') {
            chatMessages.add(AgentChatMessage(role: 'system', text: '会话已结束'));
          }
          final code = message['code'];
          _rawBytes.add(
            utf8.encode('\r\n[进程已退出${code == null ? '' : '，code=$code'}]\r\n'),
          );
          activeAgentId = null;
          activeAgentName = null;
        case 'agent:error':
          starting = false;
          chatBusy = false;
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

  void _handleAgentMessage(String text) {
    try {
      final obj = jsonDecode(text);
      if (obj is! Map<String, dynamic>) return;
      final kind = obj['kind'] as String? ?? '';
      switch (kind) {
        case 'agent_message_chunk':
          final chunk = obj['text'] as String? ?? '';
          if (chunk.isEmpty) break;
          if (chatMessages.isNotEmpty && chatMessages.last.role == 'assistant' && chatMessages.last.streaming && chatMessages.last.kind == 'text') {
            chatMessages.last.text += chunk;
          } else {
            chatMessages.add(AgentChatMessage(role: 'assistant', text: chunk, streaming: true));
          }
        case 'agent_thought_chunk':
          final chunk = obj['text'] as String? ?? '';
          if (chunk.isEmpty) break;
          if (chatMessages.isNotEmpty && chatMessages.last.kind == 'thought' && chatMessages.last.streaming) {
            chatMessages.last.text += chunk;
          } else {
            chatMessages.add(AgentChatMessage(role: 'assistant', text: chunk, kind: 'thought', streaming: true));
          }
        case 'tool_call':
        case 'tool_call_update':
          final title = obj['title'] as String? ?? '工具调用';
          final status = obj['status'] as String? ?? '';
          if (chatMessages.isNotEmpty && chatMessages.last.kind == 'tool' && chatMessages.last.streaming && status != 'completed') {
            chatMessages.last.text = '$title${status.isEmpty ? '' : ' · $status'}';
          } else {
            chatMessages.add(AgentChatMessage(role: 'tool', text: '$title${status.isEmpty ? '' : ' · $status'}', kind: 'tool', streaming: status != 'completed'));
          }
        case 'done':
          chatBusy = false;
          for (final m in chatMessages) { m.streaming = false; }
        case 'error':
          chatBusy = false;
          chatMessages.add(AgentChatMessage(role: 'system', text: (obj['error'] as String?) ?? 'Agent 返回错误', kind: 'error'));
        default:
          break;
      }
    } catch (_) {}
  }

  Map<String, dynamic>? _decodeControl(Map<String, dynamic> message) {
    final raw = message['data'];
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = utf8.decode(base64Decode(raw));
      final obj = jsonDecode(decoded);
      return obj is Map<String, dynamic> ? obj : null;
    } catch (_) {
      return null;
    }
  }

  void _applySessionList(Map<String, dynamic> message) {
    final obj = _decodeControl(message);
    if (obj == null) return;
    sessionsLoading = false;
    final rawSessions = obj['sessions'];
    remoteSessions = rawSessions is List ? rawSessions.whereType<Map<String, dynamic>>().toList(growable: false) : [];
    final rawWs = obj['workspaces'];
    workspaces = rawWs is List ? rawWs.whereType<String>().toList(growable: false) : [];
    final active = obj['activeSessionId'];
    if (active is String && active.isNotEmpty) activeRemoteSessionId = active;
    onChanged();
  }

  void _applySessionState(Map<String, dynamic> message) {
    final obj = _decodeControl(message);
    if (obj == null) return;
    if (obj['closed'] is String) {
      final closed = obj['closed'] as String;
      remoteSessions = remoteSessions.where((s) => s['sessionId'] != closed).toList(growable: false);
      if (closed == activeRemoteSessionId) {
        activeRemoteSessionId = null;
        activeWorkspace = null;
        chatMessages.clear();
      }
      onChanged();
      return;
    }
    final sid = obj['sessionId'] as String?;
    if (sid == null || sid.isEmpty) return;
    final isNewSelection = sid != activeRemoteSessionId;
    activeRemoteSessionId = sid;
    activeWorkspace = obj['cwd'] as String?;
    final rawOpts = obj['configOptions'];
    configOptions = rawOpts is List ? rawOpts.whereType<Map<String, dynamic>>().toList(growable: false) : [];
    if (isNewSelection) {
      chatMessages.clear();
      chatBusy = false;
      final ws = activeWorkspace ?? '';
      final base = ws.split('/').where((p) => p.isNotEmpty).lastOrNull ?? ws;
      chatMessages.add(AgentChatMessage(role: 'system', text: '会话已就绪 · 工作区 $base'));
    }
    if (activeWorkspace != null) {
      if (!workspaces.contains(activeWorkspace)) workspaces = [...workspaces, activeWorkspace!];
      final exists = remoteSessions.any((s) => s['sessionId'] == sid);
      if (!exists) {
        remoteSessions = [...remoteSessions, {'sessionId': sid, 'cwd': activeWorkspace}];
      }
    }
    onChanged();
  }

  void refreshSessions({String? cwd}) {
    if (!connected || activeAgentKind != 'acp') return;
    sessionsLoading = true;
    _send({'type': 'agent:sessions', if (cwd != null && cwd.isNotEmpty) 'path': cwd});
    onChanged();
  }

  void createSession(String cwd) {
    if (!connected || activeAgentKind != 'acp') return;
    chatMessages.clear();
    chatBusy = false;
    _send({'type': 'agent:session:new', 'path': cwd});
    onChanged();
  }

  void resumeSession(String sessionId, String cwd) {
    if (!connected || activeAgentKind != 'acp') return;
    chatBusy = false;
    _send({'type': 'agent:session:resume', 'remoteSessionId': sessionId, 'path': cwd});
    onChanged();
  }

  void closeRemoteSession(String sessionId) {
    if (!connected || activeAgentKind != 'acp') return;
    _send({'type': 'agent:session:close', 'remoteSessionId': sessionId});
  }

  void setConfigOption(String configId, String value) {
    if (!connected || activeAgentKind != 'acp') return;
    _send({'type': 'agent:config:set', 'configId': configId, 'configValue': value});
  }

  String? get currentModelName {
    for (final o in configOptions) {
      if (o['id'] == 'model') {
        final value = o['currentValue'] as String? ?? '';
        for (final c in (o['choices'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
          if (c['value'] == value) return c['name'] as String? ?? value;
        }
        return value;
      }
    }
    return null;
  }

  void sendPrompt(String text) {
    if (!running || text.trim().isEmpty) return;
    if (activeAgentKind == 'acp') {
      chatMessages.add(AgentChatMessage(role: 'user', text: text.trim()));
      chatMessages.add(AgentChatMessage(role: 'assistant', streaming: true));
    }
    chatBusy = true;
    unawaited(_sendEncrypted('agent:prompt', text));
    onChanged();
  }

  void _handleDone() {
    if (_disposed) return;
    connected = false;
    running = false;
    starting = false;
    chatBusy = false;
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
    chatMessages.clear();
    chatBusy = false;
    activeAgentId = agent.id;
    activeAgentName = agent.name;
    activeAgentKind = agent.kind;
    remoteSessions = [];
    workspaces = [];
    activeRemoteSessionId = null;
    activeWorkspace = null;
    configOptions = [];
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
    chatBusy = false;
    activeAgentId = null;
    activeAgentName = null;
    activeAgentKind = null;
    remoteSessions = [];
    workspaces = [];
    activeRemoteSessionId = null;
    activeWorkspace = null;
    configOptions = [];
    onChanged();
  }

  void clearOutput() {
    lastSeq = 0;
    chatMessages.clear();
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
