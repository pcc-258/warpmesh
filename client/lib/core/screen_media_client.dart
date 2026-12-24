import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'e2ee_client.dart';

/// WebRTC screen-media client: H.264 video arrives over SRTP/RTP and renders
/// through [renderer]; control input travels over the E2EE WebSocket channel.
/// The legacy JPEG frame path is kept only as a compatibility fallback.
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

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  RTCPeerConnection? _pc;
  RTCVideoRenderer? _renderer;
  MediaStream? _remoteStream;
  E2EEClient? _e2ee;
  Future<void> _incoming = Future.value();

  bool connected = false;
  bool connecting = false;
  bool videoReady = false;
  String? error;
  Uint8List? frame;
  int frameCount = 0;
  bool _disposed = false;

  RTCVideoRenderer? get renderer => _renderer;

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
      final renderer = RTCVideoRenderer();
      await renderer.initialize();
      _renderer = renderer;

      Map<String, dynamic> iceConfig = const {};
      try {
        final cfg = await api.rtcConfig(deviceId: deviceId);
        iceConfig = cfg;
      } catch (_) {}
      final rawServers = iceConfig['iceServers'];
      final iceServers = rawServers is List ? rawServers : const [];
      final pc = await createPeerConnection({
        'iceServers': iceServers,
        'sdpSemantics': 'unified-plan',
      });
      _pc = pc;

      pc.onIceCandidate = (RTCIceCandidate candidate) {
        final map = <String, dynamic>{
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        };
        if (candidate.usernameFragment != null) {
          map['usernameFragment'] = candidate.usernameFragment;
        }
        _send({
          'type': 'screen-media:ice',
          'data': base64Encode(utf8.encode(jsonEncode(map))),
        });
      };
      pc.onTrack = (RTCTrackEvent event) {
        if (event.streams.isNotEmpty) {
          _remoteStream = event.streams.first;
          _renderer?.srcObject = _remoteStream;
          _renderer?.onResize = () {
            if (!_disposed) onChanged();
          };
          videoReady = true;
          error = null;
          onChanged();
        }
      };
      pc.onConnectionState = (RTCPeerConnectionState state) {
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          videoReady = true;
          error = null;
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          error = 'WebRTC 视频连接失败';
          videoReady = false;
        }
        onChanged();
      };

      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      _channel = channel;
      _subscription = channel.stream.listen(
        _handleMessage,
        onDone: _handleDone,
        onError: _handleError,
      );
      connected = true;
      _send({
        'type': 'screen-media:offer',
        'data': base64Encode(utf8.encode(jsonEncode({
          'type': offer.type,
          'sdp': offer.sdp,
        }))),
      });
      // Establish the E2EE input key for the WebSocket session.
      if (_e2ee != null) {
        _send({'type': 'input:text', 'data': '', 'e2eePub': _e2ee!.publicKey});
      }
    } catch (e) {
      error = e is ApiException ? e.message : '远程桌面连接失败：$e';
      videoReady = false;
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
        case 'screen-media:answer':
          final data = decoded['data'] as String?;
          if (data != null && _pc != null) {
            final obj = jsonDecode(utf8.decode(base64Decode(data)));
            if (obj is Map<String, dynamic>) {
              await _pc!.setRemoteDescription(RTCSessionDescription(
                obj['sdp'] as String?,
                obj['type'] as String?,
              ));
            }
          }
        case 'screen-media:ice':
          final data = decoded['data'] as String?;
          if (data != null && _pc != null) {
            final obj = jsonDecode(utf8.decode(base64Decode(data)));
            if (obj is Map<String, dynamic>) {
              await _pc!.addCandidate(RTCIceCandidate(
                obj['candidate'] as String?,
                obj['sdpMid'] as String?,
                (obj['sdpMLineIndex'] as num?)?.toInt(),
                usernameFragment: obj['usernameFragment'] as String?,
              ));
            }
          }
        case 'screen-media:frame':
          // Legacy JPEG fallback from older nodes.
          final bytes = await openSessionPayload(_e2ee, decoded);
          if (!_disposed && bytes != null && bytes.isNotEmpty) {
            frame = bytes;
            frameCount++;
            error = null;
            onChanged();
          }
        case 'screen-media:error':
          error = (decoded['error'] as String?) ?? '远程桌面错误';
        default:
          break;
      }
    } catch (_) {
      error = '收到格式异常的远程桌面消息';
    }
    if (!_disposed) onChanged();
  }

  void _handleDone() {
    if (_disposed) return;
    connected = false;
    videoReady = false;
    _channel = null;
    _subscription = null;
    error ??= '远程桌面连接已断开';
    onChanged();
  }

  void _handleError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    connected = false;
    videoReady = false;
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

  void sendScroll(double dx, double dy) {
    _send({'type': 'input:scroll', 'deltaX': dx, 'deltaY': dy});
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
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
    _remoteStream = null;
    try {
      await _renderer?.dispose();
    } catch (_) {}
    _renderer = null;
  }
}
