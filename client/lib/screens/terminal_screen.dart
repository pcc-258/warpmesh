import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/terminal_client.dart';
import '../widgets/device_glyph.dart';
import '../widgets/terminal_toolbar.dart';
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
  late final Terminal _terminal;
  late final TerminalController _terminalController;
  late final TerminalClient _client;
  final _terminalKey = GlobalKey<TerminalViewState>();

  @override
  void initState() {
    super.initState();
    _terminalController = TerminalController();
    _terminal = Terminal(
      maxLines: 10000,
      platform: TerminalTargetPlatform.linux,
      onOutput: (data) {
        _client.sendRaw(data);
      },
      onResize: (cols, rows, _, _) {
        _client.resize(cols, rows);
      },
    );
    _client = TerminalClient(
      api: widget.controller.api,
      deviceId: widget.device.id,
      e2eeKey: widget.device.capabilities.e2eeKey,
      onChanged: _onChanged,
      onOutput: (text) {
        _terminal.write(text);
      },
    );
    _client.connect();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _client.dispose();
    _terminalController.dispose();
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
          IconButton(
            tooltip: '重连终端',
            onPressed: _client.connecting ? null : _client.connect,
            icon: _client.connecting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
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
        child: Column(
          children: [
            if (_client.error != null && _client.error!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: InlineError(message: _client.error!),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: TerminalView(
                    _terminal,
                    key: _terminalKey,
                    controller: _terminalController,
                    theme: TerminalThemes.defaultTheme,
                    textStyle: const TerminalStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      fontFamily: 'JetBrainsMono',
                      fontFamilyFallback: ['Menlo', 'Courier New', 'monospace'],
                    ),
                    padding: const EdgeInsets.all(12),
                    autofocus: true,
                    deleteDetection: true,
                    keyboardType: TextInputType.text,
                  ),
                ),
              ),
            ),
            TerminalToolbar(
              terminal: _terminal,
              controller: _terminalController,
              terminalKey: _terminalKey,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
