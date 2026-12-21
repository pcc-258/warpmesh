import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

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

  void _sendKey(TerminalKey key, {bool ctrl = false}) {
    _terminal.keyInput(key, ctrl: ctrl);
    _terminalKey.currentState?.requestKeyboard();
  }

  Future<void> _copySelection() async {
    final selection = _terminalController.selection;
    if (selection == null) {
      _showSnack('先长按终端选择文本，再点复制');
      return;
    }
    final text = _terminal.buffer.getText(selection);
    if (text.isEmpty) {
      _showSnack('没有选中可复制的文本');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    _terminalController.clearSelection();
    _showSnack('已复制 ${text.length} 个字符');
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) {
      _showSnack('剪贴板为空');
      return;
    }
    _terminal.paste(text);
    _showSnack('已粘贴 ${text.length} 个字符');
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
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
            SurfaceCard(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              radius: 16,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _TermButton(
                      icon: Icons.keyboard_rounded,
                      label: '键盘',
                      onTap: () => _terminalKey.currentState?.requestKeyboard(),
                    ),
                    _TermButton(
                      icon: Icons.copy_rounded,
                      label: '复制',
                      onTap: _copySelection,
                    ),
                    _TermButton(
                      icon: Icons.paste_rounded,
                      label: '粘贴',
                      onTap: _pasteClipboard,
                    ),
                    const SizedBox(width: 4),
                    _TermButton(
                      icon: Icons.stop_circle_outlined,
                      label: 'Ctrl+C',
                      onTap: () => _sendKey(TerminalKey.keyC, ctrl: true),
                    ),
                    _TermButton(
                      label: 'Esc',
                      onTap: () => _sendKey(TerminalKey.escape),
                    ),
                    _TermButton(
                      label: 'Tab',
                      onTap: () => _sendKey(TerminalKey.tab),
                    ),
                    _TermButton(
                      icon: Icons.keyboard_arrow_up_rounded,
                      label: '↑',
                      onTap: () => _sendKey(TerminalKey.arrowUp),
                    ),
                    _TermButton(
                      icon: Icons.keyboard_arrow_down_rounded,
                      label: '↓',
                      onTap: () => _sendKey(TerminalKey.arrowDown),
                    ),
                    _TermButton(
                      icon: Icons.keyboard_arrow_left_rounded,
                      label: '←',
                      onTap: () => _sendKey(TerminalKey.arrowLeft),
                    ),
                    _TermButton(
                      icon: Icons.keyboard_arrow_right_rounded,
                      label: '→',
                      onTap: () => _sendKey(TerminalKey.arrowRight),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _TermButton extends StatelessWidget {
  const _TermButton({this.icon, required this.label, required this.onTap});

  final IconData? icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          foregroundColor: scheme.onSurface,
        ),
        icon: icon == null ? null : Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 12)),
      ),
    );
  }
}
