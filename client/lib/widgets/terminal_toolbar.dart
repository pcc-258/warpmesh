import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import 'ui.dart';

class TerminalToolbar extends StatelessWidget {
  const TerminalToolbar({
    super.key,
    required this.terminal,
    required this.controller,
    required this.terminalKey,
    this.onInterrupt,
    this.interruptLabel = '中断',
  });

  final Terminal terminal;
  final TerminalController controller;
  final GlobalKey<TerminalViewState> terminalKey;
  final VoidCallback? onInterrupt;
  final String interruptLabel;

  void _sendKey(TerminalKey key, {bool ctrl = false}) {
    terminal.keyInput(key, ctrl: ctrl);
    terminalKey.currentState?.requestKeyboard();
  }

  Future<void> _copySelection(BuildContext context) async {
    final selection = controller.selection;
    if (selection == null) {
      _snack(context, '先长按终端选择文本，再点复制');
      return;
    }
    final text = terminal.buffer.getText(selection);
    if (text.isEmpty) {
      _snack(context, '没有选中可复制的文本');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    controller.clearSelection();
    if (!context.mounted) return;
    _snack(context, '已复制 ${text.length} 个字符');
  }

  Future<void> _pasteClipboard(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!context.mounted) return;
    final text = data?.text;
    if (text == null || text.isEmpty) {
      _snack(context, '剪贴板为空');
      return;
    }
    terminal.paste(text);
    _snack(context, '已粘贴 ${text.length} 个字符');
  }

  void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      radius: 16,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _TermButton(
              icon: Icons.keyboard_rounded,
              label: '键盘',
              onTap: () => terminalKey.currentState?.requestKeyboard(),
            ),
            _TermButton(
              icon: Icons.copy_rounded,
              label: '复制',
              onTap: () => _copySelection(context),
            ),
            _TermButton(
              icon: Icons.paste_rounded,
              label: '粘贴',
              onTap: () => _pasteClipboard(context),
            ),
            const SizedBox(width: 4),
            if (onInterrupt != null)
              _TermButton(
                icon: Icons.stop_circle_outlined,
                label: interruptLabel,
                onTap: onInterrupt!,
              ),
            _TermButton(
              icon: Icons.stop_circle_outlined,
              label: 'Ctrl+C',
              onTap: () => _sendKey(TerminalKey.keyC, ctrl: true),
            ),
            _TermButton(
              label: 'Esc',
              onTap: () => _sendKey(TerminalKey.escape),
            ),
            _TermButton(label: 'Tab', onTap: () => _sendKey(TerminalKey.tab)),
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
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          foregroundColor: scheme.onSurface,
        ),
        icon: icon == null ? null : Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 11.5)),
      ),
    );
  }
}
