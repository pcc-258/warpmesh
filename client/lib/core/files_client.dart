import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'models.dart';

class FilesClient {
  FilesClient({
    required this.api,
    required this.deviceId,
    required this.onChanged,
  });

  final ApiClient api;
  final String deviceId;
  final void Function() onChanged;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;

  bool connected = false;
  bool connecting = false;
  bool loading = false;
  String? error;
  String? currentPath;
  List<RemoteFileEntry> roots = const [];
  List<RemoteFileEntry> entries = const [];
  bool _disposed = false;

  Future<void> connect() async {
    if (_disposed || connecting || connected) return;
    connecting = true;
    error = null;
    onChanged();
    try {
      final ticket = await api.wsTicket(deviceId, 'files');
      final channel = WebSocketChannel.connect(
        api.wsUri('/ws/files', {'device': deviceId}),
        protocols: [ticket.protocol],
      );
      await channel.ready.timeout(const Duration(seconds: 12));
      if (_disposed) {
        await channel.sink.close();
        return;
      }
      _channel = channel;
      _subscription = channel.stream.listen(
        _handleMessage,
        onDone: _handleDone,
        onError: _handleError,
      );
      connected = true;
      _send({'type': 'file:roots'});
    } catch (e) {
      error = e is ApiException ? e.message : '文件连接失败，请检查设备是否在线';
    } finally {
      connecting = false;
      if (!_disposed) onChanged();
    }
  }

  void _handleMessage(dynamic raw) {
    if (_disposed) return;
    try {
      final decoded = jsonDecode(
        raw is String ? raw : utf8.decode(raw as List<int>),
      );
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'] as String? ?? '';
      switch (type) {
        case 'file:roots:result':
          final rawEntries = decoded['entries'];
          roots = rawEntries is List
              ? rawEntries
                    .whereType<Map<String, dynamic>>()
                    .map(RemoteFileEntry.fromJson)
                    .toList(growable: false)
              : const [];
          if (roots.isNotEmpty) {
            _send({'type': 'file:list', 'path': roots.first.path});
            loading = true;
          }
        case 'file:list:result':
          final rawEntries = decoded['entries'];
          entries = rawEntries is List
              ? rawEntries
                    .whereType<Map<String, dynamic>>()
                    .map(RemoteFileEntry.fromJson)
                    .toList(growable: false)
              : const [];
          currentPath = decoded['path'] as String?;
          loading = false;
          error = null;
        case 'file:error':
          error = (decoded['error'] as String?) ?? '文件操作失败';
          loading = false;
      }
    } catch (_) {
      error = '收到格式异常的文件消息';
      loading = false;
    }
    onChanged();
  }

  void _handleDone() {
    if (_disposed) return;
    connected = false;
    loading = false;
    _channel = null;
    _subscription = null;
    error ??= '文件连接已断开';
    onChanged();
  }

  void _handleError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    connected = false;
    loading = false;
    this.error = '文件连接异常';
    onChanged();
  }

  void _send(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null || !connected) {
      error = '文件会话尚未连接';
      onChanged();
      return;
    }
    channel.sink.add(jsonEncode(payload));
  }

  void list(String path) {
    if (!connected) return;
    loading = true;
    error = null;
    onChanged();
    _send({'type': 'file:list', 'path': path});
  }

  void refresh() {
    final path = currentPath;
    if (path != null && path.isNotEmpty) {
      list(path);
    } else if (connected) {
      loading = true;
      onChanged();
      _send({'type': 'file:roots'});
    }
  }

  Future<Uint8List> download(String path) async {
    final ticket = await api.wsTicket(deviceId, 'files');
    final channel = WebSocketChannel.connect(
      api.wsUri('/ws/file', {
        'device': deviceId,
        'op': 'download',
        'path': path,
      }),
      protocols: [ticket.protocol],
    );
    final completer = Completer<Uint8List>();
    final bytes = BytesBuilder(copy: false);
    StreamSubscription<dynamic>? sub;
    Timer? timer;
    void finishError(String message) {
      if (completer.isCompleted) return;
      completer.completeError(ApiException(message));
    }

    timer = Timer(const Duration(seconds: 60), () {
      finishError('文件下载超时');
      sub?.cancel();
      channel.sink.close();
    });
    await channel.ready.timeout(const Duration(seconds: 12));
    sub = channel.stream.listen(
      (raw) {
        if (raw is String) {
          try {
            final msg = jsonDecode(raw);
            if (msg is Map<String, dynamic>) {
              final type = msg['type'] as String? ?? '';
              if (type == 'file:done') {
                timer?.cancel();
                if (!completer.isCompleted) {
                  completer.complete(bytes.takeBytes());
                }
                sub?.cancel();
                channel.sink.close();
              } else if (type == 'file:error') {
                timer?.cancel();
                finishError((msg['error'] as String?) ?? '文件下载失败');
                sub?.cancel();
                channel.sink.close();
              }
            }
          } catch (_) {
            timer?.cancel();
            finishError('文件下载响应格式异常');
          }
        } else if (raw is List<int>) {
          bytes.add(raw);
        }
      },
      onDone: () {
        timer?.cancel();
        if (!completer.isCompleted) {
          if (bytes.length > 0) {
            completer.complete(bytes.takeBytes());
          } else {
            finishError('文件下载连接已关闭');
          }
        }
      },
      onError: (Object err, StackTrace st) {
        timer?.cancel();
        finishError('文件下载连接异常');
      },
      cancelOnError: true,
    );
    return completer.future;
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
  }
}
