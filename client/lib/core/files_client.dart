import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'models.dart';
import 'e2ee_client.dart';

class FilesClient {
  FilesClient({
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
  bool loading = false;
  String? error;
  String? currentPath;
  String? _pendingListPath;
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
      _e2ee = await E2EEClient.create(e2eeKey);
      if (_disposed) { await channel.sink.close(); return; }
      _channel = channel;
      _subscription = channel.stream.listen(
        _handleMessage,
        onDone: _handleDone,
        onError: _handleError,
      );
      connected = true;
      _send({'type': 'file:roots', if (_e2ee != null) 'e2eePub': _e2ee!.publicKey});
    } catch (e) {
      error = e is ApiException ? e.message : '文件连接失败，请检查设备是否在线';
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
      var message = decoded;
      if (message['encrypted'] == true) {
        final enc = message['data'];
        if (enc is String) {
          final plain = await _e2ee?.decryptBase64(enc);
          if (plain != null) {
            final inner = jsonDecode(utf8.decode(plain));
            if (inner is Map<String, dynamic>) message = inner;
          }
        }
      }
      final type = decoded['type'] as String? ?? '';
      switch (type) {
        case 'file:roots:result':
          final rawEntries = message['entries'];
          roots = rawEntries is List
              ? rawEntries
                    .whereType<Map<String, dynamic>>()
                    .map(RemoteFileEntry.fromJson)
                    .toList(growable: false)
              : const [];
          if (roots.isNotEmpty) {
            final target = (_pendingListPath != null && _pendingListPath!.isNotEmpty) ? _pendingListPath! : roots.first.path;
            _pendingListPath = null;
            _send({'type': 'file:list', 'path': target, if (_e2ee != null) 'e2eePub': _e2ee!.publicKey});
            loading = true;
          }
        case 'file:list:result':
          final rawEntries = message['entries'];
          entries = rawEntries is List
              ? rawEntries
                    .whereType<Map<String, dynamic>>()
                    .map(RemoteFileEntry.fromJson)
                    .toList(growable: false)
              : const [];
          currentPath = message['path'] as String?;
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
    _pendingListPath = path;
    loading = true;
    error = null;
    onChanged();
    _send({'type': 'file:list', 'path': path, if (_e2ee != null) 'e2eePub': _e2ee!.publicKey});
  }

  void refresh() {
    final path = currentPath;
    if (path != null && path.isNotEmpty) {
      list(path);
    } else if (connected) {
      loading = true;
      onChanged();
      _send({'type': 'file:roots', if (_e2ee != null) 'e2eePub': _e2ee!.publicKey});
    }
  }

  Future<Uint8List> download(String path) async {
    final ticket = await api.wsTicket(deviceId, 'files');
    final channel = WebSocketChannel.connect(
      api.wsUri('/ws/file', {
        'device': deviceId,
        'op': 'download',
        'path': path,
        if (_e2ee != null) 'e2eePub': _e2ee!.publicKey,
      }),
      protocols: [ticket.protocol],
    );
    final completer = Completer<Uint8List>();
    final chunks = <Uint8List>[];
    StreamSubscription<dynamic>? sub;
    Timer? timer;
    var finishing = false;
    void finishError(String message) {
      if (completer.isCompleted) return;
      completer.completeError(ApiException(message));
    }

    Future<void> finishOk() async {
      if (finishing || completer.isCompleted) return;
      finishing = true;
      timer?.cancel();
      final bytes = BytesBuilder(copy: false);
      for (final chunk in chunks) {
        if (_e2ee != null) {
          final plain = await _e2ee!.decryptBase64(base64Encode(chunk));
          if (plain == null) {
            finishError('文件内容解密失败');
            sub?.cancel();
            await channel.sink.close();
            return;
          }
          bytes.add(plain);
        } else {
          bytes.add(chunk);
        }
      }
      if (!completer.isCompleted) completer.complete(bytes.takeBytes());
      await sub?.cancel();
      await channel.sink.close();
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
                unawaited(finishOk());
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
          chunks.add(Uint8List.fromList(raw));
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          if (chunks.isNotEmpty) {
            unawaited(finishOk());
          } else {
            timer?.cancel();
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

  Future<void> upload(String dirPath, String name, Uint8List bytes) async {
    final e2ee = _e2ee ?? await E2EEClient.create(e2eeKey);
    final ticket = await api.wsTicket(deviceId, 'files');
    final query = <String, String>{
      'device': deviceId,
      'op': 'upload',
      'name': name,
      'path': dirPath,
      'size': '${bytes.length}',
      if (e2ee != null) 'e2eePub': e2ee.publicKey,
    };
    final channel = WebSocketChannel.connect(api.wsUri('/ws/file', query), protocols: [ticket.protocol]);
    final completer = Completer<void>();
    StreamSubscription<dynamic>? sub;
    Timer? timer;
    void fail(String message) {
      if (!completer.isCompleted) completer.completeError(ApiException(message));
    }
    await channel.ready.timeout(const Duration(seconds: 12));
    sub = channel.stream.listen((raw) {
      if (raw is String) {
        try {
          final msg = jsonDecode(raw);
          if (msg is Map<String, dynamic>) {
            final type = msg['type'] as String? ?? '';
            if (type == 'file:done') {
              if (!completer.isCompleted) completer.complete();
            } else if (type == 'file:error') {
              fail((msg['error'] as String?) ?? '文件上传失败');
            }
          }
        } catch (_) {
          fail('文件上传响应格式异常');
        }
      }
    }, onDone: () {
      if (!completer.isCompleted) fail('文件上传连接已关闭');
    }, onError: (Object e, StackTrace st) {
      fail('文件上传连接异常');
    }, cancelOnError: true);
    timer = Timer(const Duration(seconds: 120), () => fail('文件上传超时'));
    try {
      const chunkSize = 32 * 1024;
      for (var offset = 0; offset < bytes.length; offset += chunkSize) {
        final end = offset + chunkSize < bytes.length ? offset + chunkSize : bytes.length;
        final chunk = Uint8List.sublistView(bytes, offset, end);
        if (e2ee != null) {
          final enc = await e2ee.encryptBytes(chunk);
          if (enc == null) throw const ApiException('文件上传加密失败');
          channel.sink.add(base64Decode(enc));
        } else {
          channel.sink.add(chunk);
        }
      }
      channel.sink.add(jsonEncode({'type': 'file:upload:done'}));
      await completer.future;
    } finally {
      timer.cancel();
      await sub.cancel();
      try { await channel.sink.close(); } catch (_) {}
    }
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
