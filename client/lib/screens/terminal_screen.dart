import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/terminal_client.dart';
import '../widgets/device_glyph.dart';
import '../widgets/ui.dart';

class TerminalScreen extends StatefulWidget {
  const TerminalScreen({
    super.key,
    required this.controller,
    required this.device,
  });

  final AppController controller;
  final ServerDevice device;

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  late final TerminalClient _client;
  final _scroll = ScrollController();
  final _input = TextEditingController();
  int _lastLength = 0;

  @override
  void initState() {
    super.initState();
    _client = TerminalClient(
      api: widget.controller.api,
      deviceId: widget.device.id,
      onChanged: _onChanged,
    );
    _client.connect();
  }

  void _onChanged() {
    if (!mounted) return;
    final grew = _client.output.length > _lastLength;
    _lastLength = _client.output.length;
    setState(() {});
    if (grew) _scrollBottom();
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
      );
    });
  }

  void _send() {
    if (!_client.connected) return;
    final text = _input.text;
    _client.sendLine(text);
    _input.clear();
  }

  @override
  void dispose() {
    _client.dispose();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
                    '终端',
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
                    ? '已连接'
                    : (_client.connecting ? '连接中' : '未连接'),
                icon: _client.connected
                    ? Icons.link_rounded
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
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_client.error != null && _client.error!.isNotEmpty) ...[
                InlineError(message: _client.error!),
                const SizedBox(height: 10),
              ],
              Expanded(
                child: SurfaceCard(
                  padding: EdgeInsets.zero,
                  radius: 20,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      color: const Color(0xFF0B1117),
                      child: Scrollbar(
                        controller: _scroll,
                        child: SingleChildScrollView(
                          controller: _scroll,
                          padding: const EdgeInsets.all(16),
                          child: SizedBox(
                            width: double.infinity,
                            child: SelectableText(
                              _client.output.isEmpty
                                  ? (_client.connecting
                                        ? '正在连接终端…'
                                        : '等待 shell 输出…')
                                  : _client.output,
                              style: const TextStyle(
                                color: Color(0xFFD7E2EE),
                                fontFamily: 'monospace',
                                fontSize: 12.5,
                                height: 1.55,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SurfaceCard(
                padding: const EdgeInsets.all(10),
                radius: 18,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        enabled: _client.connected,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: _client.connected
                              ? '输入命令，Enter 发送'
                              : '终端未连接',
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 11,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Ctrl+C',
                      onPressed: _client.connected ? _client.interrupt : null,
                      icon: const Icon(Icons.stop_circle_outlined),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: _client.connected ? _send : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Icon(Icons.arrow_upward_rounded, size: 19),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
