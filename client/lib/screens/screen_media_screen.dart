import 'package:flutter/gestures.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/screen_media_client.dart';
import '../widgets/device_glyph.dart';
import '../widgets/ui.dart';

class ScreenMediaScreen extends StatefulWidget {
  const ScreenMediaScreen({
    super.key,
    required this.controller,
    required this.device,
  });

  final AppController controller;
  final ServerDevice device;

  @override
  State<ScreenMediaScreen> createState() => _ScreenMediaScreenState();
}

class _ScreenMediaScreenState extends State<ScreenMediaScreen> {
  late final ScreenMediaClient _client;
  final _textController = TextEditingController();
  Size _viewSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _client = ScreenMediaClient(
      api: widget.controller.api,
      deviceId: widget.device.id,
      e2eeKey: widget.device.capabilities.e2eeKey,
      onChanged: _onChanged,
    );
    _client.connect();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _tapAt(Offset localPosition, int button, String mode) {
    if (_viewSize.width <= 0 || _viewSize.height <= 0) return;
    _client.sendPointer(
      x: localPosition.dx / _viewSize.width,
      y: localPosition.dy / _viewSize.height,
      button: button,
      mode: mode,
    );
  }

  void _sendText() {
    final text = _textController.text;
    if (text.isEmpty) return;
    _client.sendText(text);
    _textController.clear();
  }

  @override
  void dispose() {
    _client.dispose();
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final renderer = _client.renderer;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            DeviceGlyph(device: widget.device, size: 32),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'WebRTC · H.264 硬件编码',
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: SoftBadge(
                label: _client.connected
                    ? (_client.videoReady ? 'WebRTC · H264 直播' : '已连接 · 等待视频')
                    : (_client.connecting ? '连接中' : '未连接'),
                icon: _client.connected
                    ? Icons.desktop_windows_rounded
                    : Icons.link_off_rounded,
                color: _client.connected
                    ? const Color(0xFF22C55E)
                    : scheme.onSurfaceVariant,
                dense: true,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (_client.error != null && _client.error!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: InlineError(message: _client.error!),
              ),
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF06090D),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 3456 / 2234,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        _viewSize = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        return Listener(
                          onPointerSignal: (event) {
                            if (event is PointerScrollEvent) {
                              _client.sendScroll(
                                event.scrollDelta.dx / 20,
                                event.scrollDelta.dy / 20,
                              );
                            }
                          },
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (details) =>
                                _tapAt(details.localPosition, 1, 'click'),
                            onSecondaryTapDown: (details) =>
                                _tapAt(details.localPosition, 2, 'click'),
                            onPanUpdate: (details) => _client.sendPointer(
                              x: (details.localPosition.dx / _viewSize.width)
                                  .clamp(0, 1),
                              y: (details.localPosition.dy / _viewSize.height)
                                  .clamp(0, 1),
                              button: 0,
                              mode: 'move',
                            ),
                            child: renderer == null || !_client.videoReady
                                ? Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_client.connecting ||
                                            _client.connected)
                                          const CircularProgressIndicator(),
                                        const SizedBox(height: 14),
                                        Text(
                                          _client.connected
                                              ? '正在协商 WebRTC H.264 视频…'
                                              : (_client.connecting
                                                    ? '正在连接…'
                                                    : '尚未连接'),
                                          style: const TextStyle(
                                            color: Color(0xFF9FB0C3),
                                            fontSize: 13,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        const Text(
                                          'macOS 首次使用需要在系统设置中允许屏幕录制',
                                          style: TextStyle(
                                            color: Color(0xFF6B7C90),
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : RTCVideoView(
                                    renderer,
                                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                                    mirror: false,
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: SurfaceCard(
                padding: const EdgeInsets.all(8),
                radius: 16,
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        enabled: _client.connected,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendText(),
                        decoration: InputDecoration(
                          hintText: _client.connected ? '输入文本发送到远端' : '远程桌面未连接',
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Enter',
                      onPressed: _client.connected
                          ? () => _client.sendKey('enter')
                          : null,
                      icon: const Icon(Icons.keyboard_return_rounded),
                    ),
                    IconButton(
                      tooltip: 'Esc',
                      onPressed: _client.connected
                          ? () => _client.sendKey('escape')
                          : null,
                      icon: const Icon(Icons.keyboard_command_key_rounded),
                    ),
                    IconButton(
                      tooltip: 'Tab',
                      onPressed: _client.connected
                          ? () => _client.sendKey('tab')
                          : null,
                      icon: const Icon(Icons.keyboard_tab_rounded),
                    ),
                    FilledButton(
                      onPressed: _client.connected ? _sendText : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(46, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: const Icon(Icons.send_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
