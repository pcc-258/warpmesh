import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

import '../core/agent_client.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../widgets/device_glyph.dart';
import '../widgets/terminal_toolbar.dart';
import '../widgets/ui.dart';

class AgentScreen extends StatefulWidget {
  const AgentScreen({super.key, required this.controller, required this.device});
  final AppController controller;
  final ServerDevice device;

  @override
  State<AgentScreen> createState() => _AgentScreenState();
}

class _AgentScreenState extends State<AgentScreen> {
  late final Terminal _terminal;
  late final TerminalController _terminalController;
  late final AgentClient _client;
  final _terminalKey = GlobalKey<TerminalViewState>();
  final _promptController = TextEditingController();
  final _chatScroll = ScrollController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  String? _selectedWorkspace;
  Map<String, String> _sessionTitles = {};

  Future<void> _loadTitles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('wm.agent.sessionTitles');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> && mounted) {
          setState(() => _sessionTitles = decoded.map((k, v) => MapEntry(k, v.toString())));
        }
      }
    } catch (_) {}
  }

  Future<void> _renameSession(String sid, String fallback) async {
    final controller = TextEditingController(text: _sessionTitles[sid] ?? fallback);
    final title = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('重命名会话'),
      content: TextField(controller: controller, autofocus: true, maxLength: 40, decoration: const InputDecoration(hintText: '会话标题（仅保存在本机）')),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()), child: const Text('保存'))],
    ));
    if (title == null) return;
    setState(() {
      if (title.isEmpty) { _sessionTitles.remove(sid); } else { _sessionTitles[sid] = title; }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('wm.agent.sessionTitles', jsonEncode(_sessionTitles));
    } catch (_) {}
  }

  String _sessionLabel(String sid, String cwd) {
    final title = _sessionTitles[sid];
    if (title != null && title.isNotEmpty) return title;
    final shortId = sid.length > 12 ? sid.substring(sid.length - 10) : sid;
    return '${_baseName(cwd)} · $shortId';
  }

  @override
  void initState() {
    super.initState();
    _loadTitles();
    _terminalController = TerminalController();
    _terminal = Terminal(
      maxLines: 10000,
      platform: TerminalTargetPlatform.linux,
      onOutput: (data) => _client.sendRaw(data),
      onResize: (cols, rows, _, _) => _client.resize(cols, rows),
    );
    _client = AgentClient(
      api: widget.controller.api,
      deviceId: widget.device.id,
      e2eeKey: widget.device.capabilities.e2eeKey,
      onChanged: _onChanged,
      onOutput: (text) => _terminal.write(text),
      onReset: () => _terminal.write('\x1bc'),
    );
    _client.connect();
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  void _scrollToBottom() {
    if (_chatScroll.hasClients) {
      _chatScroll.animateTo(_chatScroll.position.maxScrollExtent, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
    }
  }

  void _start(AgentInfo agent) {
    if (_client.running || _client.starting) return;
    _client.startAgent(agent, cols: _terminal.viewWidth, rows: _terminal.viewHeight);
  }

  void _sendPrompt([String? preset]) {
    final text = (preset ?? _promptController.text).trim();
    if (text.isEmpty || !_client.running || _client.chatBusy) return;
    if (!_sessionReady) { _openDrawer(); return; }
    if (preset == null) _promptController.clear();
    _client.sendPrompt(text);
  }

  @override
  void dispose() {
    _client.dispose();
    _terminalController.dispose();
    _promptController.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  bool get _isAcp => _client.activeAgentKind == 'acp';
  bool get _isChat => _client.activeAgentKind == 'acp' || _client.activeAgentKind == 'codex-json';
  bool get _sessionReady => !_isAcp || _client.activeRemoteSessionId != null;

  String _baseName(String path) {
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? path : parts.last;
  }

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      key: _scaffoldKey,
      drawer: (_isAcp && _client.running) ? Drawer(width: 320, child: Builder(builder: (dctx) => _buildSessionDrawer(dctx))) : null,
      appBar: AppBar(
        title: Row(children: [
          DeviceGlyph(device: widget.device, size: 32),
          const SizedBox(width: 10),
          Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.device.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text('Agent 工作台', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500)),
          ])),
        ]),
        actions: [
          Padding(padding: const EdgeInsets.only(right: 14), child: Center(child: SoftBadge(
            label: _client.connected ? '已连接' : (_client.connecting ? '连接中' : '未连接'),
            icon: _client.connected ? Icons.link_rounded : Icons.link_off_rounded,
            color: _client.connected ? const Color(0xFF22C55E) : scheme.onSurfaceVariant,
            dense: true,
          ))),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, constraints) {
          final wide = constraints.maxWidth >= 920;
          final main = _isChat ? _buildChat(context) : _buildConsole(context);
          if (wide) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(width: 300, child: _buildAgentPanel(context, wide: true)),
                const SizedBox(width: 18),
                Expanded(child: main),
              ]),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(height: 122, child: _buildAgentPanel(context, wide: false)),
              const SizedBox(height: 10),
              Expanded(child: main),
            ]),
          );
        }),
      ),
    );
  }

  Widget _buildAgentPanel(BuildContext context, {required bool wide}) {
    final scheme = Theme.of(context).colorScheme;
    Widget tile(AgentInfo a, {bool horizontal = false}) => _AgentTile(agent: a, active: _client.activeAgentId == a.id && (_client.running || _client.starting), busy: _client.running || _client.starting, onTap: () => _start(a), horizontal: horizontal);
    if (!wide) {
      return SurfaceCard(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(Icons.auto_awesome_rounded, size: 15, color: scheme.primary), const SizedBox(width: 6), Text('Agent 引擎', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.onSurface)), const Spacer(), if (_client.connected && _client.agents.isNotEmpty) Text('${_client.agents.length} 个可用', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant))]),
        const SizedBox(height: 7),
        Expanded(child: _client.connecting ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : (!_client.connected ? Center(child: TextButton.icon(onPressed: _client.connect, icon: const Icon(Icons.refresh_rounded, size: 15), label: const Text('重新连接', style: TextStyle(fontSize: 11)))) : (_client.agents.isEmpty ? Center(child: Text('该节点未配置 AI Agent', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant))) : ListView.separated(scrollDirection: Axis.horizontal, itemCount: _client.agents.length, separatorBuilder: (_, _) => const SizedBox(width: 8), itemBuilder: (_, i) => tile(_client.agents[i], horizontal: true))))),
      ]));
    }
    return SurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.auto_awesome_rounded, size: 17, color: scheme.primary),
          const SizedBox(width: 8),
          Text('Agent 引擎', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurface)),
          const Spacer(),
          if (_client.connected && _client.agents.isNotEmpty) Text('${_client.agents.length}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ]),
        const SizedBox(height: 4),
        Text('选择远端机器上的 Agent；DSH 使用 ACP 会话管理，Codex 使用 exec-json 对话。', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        if (_client.connecting)
          const Expanded(child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))))
        else if (!_client.connected)
          Expanded(child: Center(child: TextButton.icon(onPressed: _client.connect, icon: const Icon(Icons.refresh_rounded, size: 17), label: const Text('重新连接'))))
        else if (_client.agents.isEmpty)
          Expanded(child: Center(child: Text('该节点未配置 AI Agent', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))))
        else if (wide)
          Expanded(child: ListView.separated(padding: EdgeInsets.zero, itemCount: _client.agents.length, separatorBuilder: (_, _) => const SizedBox(height: 9), itemBuilder: (_, i) => tile(_client.agents[i])))
        else
          Expanded(child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: _client.agents.length, separatorBuilder: (_, _) => const SizedBox(width: 10), itemBuilder: (_, i) => tile(_client.agents[i], horizontal: true))),
      ]),
    );
  }

  Widget _buildWelcome(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(radius: 20, child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 58, height: 58, decoration: BoxDecoration(gradient: LinearGradient(colors: [scheme.primary, const Color(0xFF6366F1)]), borderRadius: BorderRadius.circular(18)), child: Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 30)),
      const SizedBox(height: 16),
      Text('选择一个 Agent 开始', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: scheme.onSurface)),
      const SizedBox(height: 6),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Text('运行引擎在远端电脑上，手机只是对话与操作壳子。\nDSH 使用 ACP 工作区/会话管理与模型切换；Codex 使用 exec-json 对话。', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, height: 1.5, color: scheme.onSurfaceVariant))),
    ])));
  }

  Widget _buildConsole(BuildContext context) {
    if (!_client.running && !_client.starting && _client.activeAgentId == null) {
      return Column(children: [
        if (_client.error != null && _client.error!.isNotEmpty) ...[InlineError(message: _client.error!, onDismiss: _client.clearError), const SizedBox(height: 10)],
        Expanded(child: _buildWelcome(context)),
      ]);
    }
    final scheme = Theme.of(context).colorScheme;
    final hasSession = _client.running || _client.starting;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_client.error != null && _client.error!.isNotEmpty) ...[InlineError(message: _client.error!, onDismiss: _client.clearError), const SizedBox(height: 10)],
      Expanded(child: SurfaceCard(padding: EdgeInsets.zero, radius: 20, child: ClipRRect(borderRadius: BorderRadius.circular(20), child: Column(children: [
        Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.45), border: Border(bottom: BorderSide(color: scheme.outlineVariant))), child: Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: _client.running ? const Color(0xFF22C55E) : (_client.starting ? const Color(0xFFF59E0B) : scheme.outline), shape: BoxShape.circle)),
          const SizedBox(width: 9),
          Expanded(child: Text('${_client.activeAgentName ?? 'Agent'} · 终端模式${_client.starting ? ' · 启动中' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurface))),
          IconButton(tooltip: '清屏', onPressed: _client.clearOutput, icon: const Icon(Icons.cleaning_services_outlined, size: 18), visualDensity: VisualDensity.compact),
          if (hasSession) IconButton(tooltip: '结束会话', onPressed: _client.closeAgent, icon: const Icon(Icons.close_rounded, size: 18), visualDensity: VisualDensity.compact),
        ])),
        Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(18), child: TerminalView(_terminal, key: _terminalKey, controller: _terminalController, theme: TerminalThemes.defaultTheme, textStyle: const TerminalStyle(fontSize: 12.5, height: 1.35, fontFamily: 'JetBrainsMono', fontFamilyFallback: ['Menlo', 'Courier New', 'monospace']), padding: const EdgeInsets.all(12), autofocus: true, deleteDetection: true, keyboardType: TextInputType.text))),
      ])))),
      const SizedBox(height: 10),
      TerminalToolbar(terminal: _terminal, controller: _terminalController, terminalKey: _terminalKey, onInterrupt: _client.running ? _client.interrupt : null, interruptLabel: '中断'),
    ]);
  }

  Widget _buildSessionDrawer(BuildContext drawerContext) {
    final scheme = Theme.of(context).colorScheme;
    final wsList = <String>[..._client.workspaces];
    if (_client.activeWorkspace != null && !wsList.contains(_client.activeWorkspace)) wsList.add(_client.activeWorkspace!);
    final selectedWs = _selectedWorkspace ?? _client.activeWorkspace ?? (wsList.isNotEmpty ? wsList.first : null);
    final sessions = _client.remoteSessions.where((s) => selectedWs == null || (s['cwd'] as String? ?? '') == selectedWs).toList();
    Map<String, dynamic>? modelOpt;
    for (final o in _client.configOptions) { if (o['id'] == 'model') { modelOpt = o; break; } }
    final choices = (modelOpt?['choices'] as List? ?? const []).whereType<Map<String, dynamic>>().toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 14, 8, 8), child: Row(children: [
        Container(width: 34, height: 34, decoration: BoxDecoration(gradient: LinearGradient(colors: [scheme.primary, const Color(0xFF6366F1)]), borderRadius: BorderRadius.circular(10)), child: const Icon(Icons.hub_rounded, size: 18, color: Colors.white)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('DSH 会话管理', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface)), Text('工作区 · 会话 · 模型', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant))])),
        IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(drawerContext).pop()),
      ])),
      const Divider(height: 1),
      Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 24), children: [
        Row(children: [Text('工作区', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface)), const Spacer(), TextButton.icon(onPressed: () => _client.refreshSessions(cwd: selectedWs), icon: const Icon(Icons.refresh_rounded, size: 15), label: const Text('刷新', style: TextStyle(fontSize: 11)))]),
        const SizedBox(height: 4),
        if (wsList.isEmpty) Text('暂无可用工作区（由节点 allow-paths 提供）', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        for (final ws in wsList) Padding(padding: const EdgeInsets.only(bottom: 6), child: InkWell(borderRadius: BorderRadius.circular(10), onTap: () => setState(() => _selectedWorkspace = ws), child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), decoration: BoxDecoration(color: ws == selectedWs ? scheme.primary.withValues(alpha: 0.14) : scheme.surfaceContainerHighest.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(10), border: Border.all(color: ws == selectedWs ? scheme.primary.withValues(alpha: 0.55) : scheme.outlineVariant)), child: Row(children: [Icon(Icons.folder_outlined, size: 16, color: ws == selectedWs ? scheme.primary : scheme.onSurfaceVariant), const SizedBox(width: 8), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_baseName(ws), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface)), Text(ws, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: scheme.onSurfaceVariant))])), if (ws == selectedWs) Icon(Icons.check_circle_rounded, size: 16, color: scheme.primary)])))),
        const SizedBox(height: 6),
        FilledButton.icon(onPressed: selectedWs == null ? null : () { _client.createSession(selectedWs); Navigator.of(drawerContext).pop(); }, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('在此工作区新建会话')),
        const SizedBox(height: 16),
        Row(children: [Text('会话', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface)), const SizedBox(width: 6), Text('${sessions.length}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant))]),
        const SizedBox(height: 6),
        if (_client.sessionsLoading) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))),
        if (!_client.sessionsLoading && sessions.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('该工作区还没有历史会话，点上方按钮新建。', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant))),
        for (final sess in sessions) Builder(builder: (_) {
          final sid = sess['sessionId'] as String? ?? '';
          final cwd = sess['cwd'] as String? ?? '';
          final active = sid == _client.activeRemoteSessionId;
          final shortId = sid.length > 14 ? sid.substring(sid.length - 12) : sid;
          final label = _sessionLabel(sid, cwd);
          return Padding(padding: const EdgeInsets.only(bottom: 6), child: InkWell(borderRadius: BorderRadius.circular(10), onTap: () { _client.resumeSession(sid, cwd); Navigator.of(drawerContext).pop(); }, child: Container(padding: const EdgeInsets.fromLTRB(10, 8, 4, 8), decoration: BoxDecoration(color: active ? scheme.primary.withValues(alpha: 0.14) : scheme.surfaceContainerHighest.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(10), border: Border.all(color: active ? scheme.primary.withValues(alpha: 0.5) : scheme.outlineVariant)), child: Row(children: [Icon(Icons.chat_bubble_outline_rounded, size: 15, color: active ? scheme.primary : scheme.onSurfaceVariant), const SizedBox(width: 8), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurface)), Text(cwd, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: scheme.onSurfaceVariant))])), IconButton(tooltip: '重命名会话', visualDensity: VisualDensity.compact, icon: Icon(Icons.edit_outlined, size: 16, color: scheme.onSurfaceVariant), onPressed: () => _renameSession(sid, label)), IconButton(tooltip: '删除会话', visualDensity: VisualDensity.compact, icon: Icon(Icons.delete_outline_rounded, size: 17, color: scheme.onSurfaceVariant), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: const Text('删除这个会话？'), content: Text('DSH 将关闭并删除会话 $shortId。'), actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('删除'))])); if (ok == true) _client.closeRemoteSession(sid); })]) )));
        }),
        if (modelOpt != null) ...[
          const SizedBox(height: 14),
          Text('模型', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: choices.map((c) { final value = c['value'] as String? ?? ''; final selected = value == modelOpt!['currentValue']; return ChoiceChip(label: Text(c['name'] as String? ?? value, style: const TextStyle(fontSize: 11)), selected: selected, onSelected: (_) => _client.setConfigOption('model', value)); }).toList()),
        ],
      ])),
    ]);
  }

  Widget _buildSessionGate(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final firstWs = _client.workspaces.isNotEmpty ? _client.workspaces.first : null;
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 54, height: 54, decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primary.withValues(alpha: 0.14)), child: Icon(Icons.folder_open_rounded, color: scheme.primary, size: 27)),
      const SizedBox(height: 12),
      Text('选择工作区与会话', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: scheme.onSurface)),
      const SizedBox(height: 5),
      Text('DSH 支持多工作区和历史会话恢复。\n先打开侧栏选择工作区，再新建或恢复会话。', textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.45)),
      const SizedBox(height: 14),
      FilledButton.icon(onPressed: _openDrawer, icon: const Icon(Icons.menu_rounded, size: 18), label: const Text('打开工作区与会话')),
      if (firstWs != null) TextButton(onPressed: () => _client.createSession(firstWs), child: Text('直接在 ${_baseName(firstWs)} 新建会话', style: const TextStyle(fontSize: 11.5))),
    ])));
  }

  Widget _buildChat(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final messages = _client.chatMessages;
    return Column(children: [
      if (_client.error != null && _client.error!.isNotEmpty) ...[InlineError(message: _client.error!, onDismiss: _client.clearError), const SizedBox(height: 8)],
      Expanded(child: SurfaceCard(padding: EdgeInsets.zero, radius: 20, child: ClipRRect(borderRadius: BorderRadius.circular(20), child: Column(children: [
        Container(padding: const EdgeInsets.fromLTRB(16, 12, 10, 12), decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.45), border: Border(bottom: BorderSide(color: scheme.outlineVariant))), child: Row(children: [
          Container(width: 34, height: 34, decoration: BoxDecoration(gradient: LinearGradient(colors: [scheme.primary, const Color(0xFF6366F1)]), borderRadius: BorderRadius.circular(11)), child: const Icon(Icons.hub_rounded, size: 18, color: Colors.white)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_client.activeAgentName ?? 'DSH', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: scheme.onSurface)),
            const SizedBox(height: 1),
            Text(_isAcp ? '工作区 ${_client.activeWorkspace == null ? '未选择' : _baseName(_client.activeWorkspace!)}${_client.currentModelName == null ? '' : ' · ${_client.currentModelName}'}${_client.chatBusy ? ' · 生成中…' : ''}' : 'Codex · exec-json 对话${_client.chatBusy ? ' · 生成中…' : ' · 在线'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
          ])),
          if (_isAcp) IconButton(tooltip: '工作区与会话', onPressed: _openDrawer, icon: const Icon(Icons.menu_rounded, size: 19), visualDensity: VisualDensity.compact),
          IconButton(tooltip: '新对话', onPressed: _client.chatBusy ? null : _client.clearOutput, icon: const Icon(Icons.add_comment_outlined, size: 18), visualDensity: VisualDensity.compact),
          IconButton(tooltip: '结束会话', onPressed: _client.closeAgent, icon: const Icon(Icons.close_rounded, size: 18), visualDensity: VisualDensity.compact),
        ])),
        Expanded(child: (_isAcp && !_sessionReady) ? _buildSessionGate(context) : (messages.isEmpty ? _buildChatEmpty(context) : ListView.builder(controller: _chatScroll, padding: const EdgeInsets.fromLTRB(14, 14, 14, 18), itemCount: messages.length, itemBuilder: (_, i) => _ChatBubble(message: messages[i])))),
      ])))),
      const SizedBox(height: 10),
      Container(decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(22), border: Border.all(color: scheme.outlineVariant)), padding: const EdgeInsets.fromLTRB(14, 6, 6, 6), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: TextField(controller: _promptController, minLines: 1, maxLines: 4, textInputAction: TextInputAction.newline, decoration: InputDecoration(hintText: !_sessionReady ? '先打开工作区与会话' : (_client.chatBusy ? '${_client.activeAgentName ?? 'Agent'} 正在回复…' : '给 ${_client.activeAgentName ?? 'Agent'} 发消息…'), border: InputBorder.none, isDense: true), enabled: _client.running && _sessionReady)),
        const SizedBox(width: 6),
        _client.chatBusy
          ? IconButton(onPressed: _client.interrupt, style: IconButton.styleFrom(backgroundColor: scheme.errorContainer, foregroundColor: scheme.onErrorContainer), icon: const Icon(Icons.stop_rounded, size: 20))
          : IconButton(onPressed: (_client.running && _sessionReady) ? _sendPrompt : null, style: IconButton.styleFrom(backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary), icon: const Icon(Icons.arrow_upward_rounded, size: 20)),
      ])),
    ]);
  }

  Widget _buildChatEmpty(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final suggestions = ['分析当前项目结构', '检查最近的代码改动', '帮我排查一个报错'];
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 54, height: 54, decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primary.withValues(alpha: 0.14)), child: Icon(Icons.auto_awesome_rounded, color: scheme.primary, size: 28)),
      const SizedBox(height: 12),
      Text('和远端 ${_client.activeAgentName ?? 'Agent'} 对话', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: scheme.onSurface)),
      const SizedBox(height: 5),
      Text('引擎运行在远端电脑，回复通过 WebRTC 之外的 E2EE 通道传回。', textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.45)),
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: suggestions.map((s) => ActionChip(label: Text(s, style: const TextStyle(fontSize: 11.5)), onPressed: () { _promptController.text = s; _sendPrompt(); })).toList()),
    ])));
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});
  final AgentChatMessage message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (message.role == 'system') {
      return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Center(child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)), child: Text(message.text, style: TextStyle(fontSize: 10.5, color: message.kind == 'error' ? scheme.error : scheme.onSurfaceVariant)))));
    }
    if (message.role == 'tool') {
      return Padding(padding: const EdgeInsets.only(bottom: 10, left: 36), child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7), decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(10), border: Border.all(color: scheme.outlineVariant)), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.build_outlined, size: 13, color: scheme.primary), const SizedBox(width: 6), Flexible(child: Text(message.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontFamily: 'JetBrainsMono', color: scheme.onSurfaceVariant)))])));
    }
    final isUser = message.role == 'user';
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isUser ? scheme.primary : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
        borderRadius: BorderRadius.only(topLeft: const Radius.circular(18), topRight: const Radius.circular(18), bottomLeft: Radius.circular(isUser ? 18 : 5), bottomRight: Radius.circular(isUser ? 5 : 18)),
        border: isUser ? null : Border.all(color: scheme.outlineVariant.withValues(alpha: 0.75)),
      ),
      child: SelectableText(
        message.kind == 'thought' ? '思考：${message.text}${message.streaming ? '▍' : ''}' : '${message.text}${message.streaming ? '▍' : ''}',
        style: TextStyle(fontSize: 13, height: 1.5, color: isUser ? scheme.onPrimary : (message.kind == 'thought' ? scheme.onSurfaceVariant : scheme.onSurface), fontStyle: message.kind == 'thought' ? FontStyle.italic : FontStyle.normal),
      ),
    );
    if (isUser) return Padding(padding: const EdgeInsets.only(bottom: 12, left: 44), child: Align(alignment: Alignment.centerRight, child: bubble));
    return Padding(padding: const EdgeInsets.only(bottom: 12, right: 24), child: Row(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Container(width: 28, height: 28, margin: const EdgeInsets.only(top: 2), decoration: BoxDecoration(gradient: LinearGradient(colors: [scheme.primary, const Color(0xFF6366F1)]), borderRadius: BorderRadius.circular(9)), child: const Icon(Icons.auto_awesome_rounded, size: 15, color: Colors.white)),
      const SizedBox(width: 8),
      Flexible(child: bubble),
    ]));
  }
}

class _AgentTile extends StatelessWidget {
  const _AgentTile({required this.agent, required this.active, required this.busy, required this.onTap, this.horizontal = false});
  final AgentInfo agent;
  final bool active;
  final bool busy;
  final VoidCallback onTap;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = agent.available && (!busy || active);
    final isAcp = agent.kind == 'acp';
    final isChat = agent.kind == 'acp' || agent.kind == 'codex-json';
    final icon = switch (agent.id) { 'shell' => Icons.terminal_rounded, 'dsh' => Icons.hub_rounded, 'codex' => Icons.code_rounded, _ => isAcp ? Icons.auto_awesome_rounded : Icons.smart_toy_outlined };
    final tile = Container(
      width: horizontal ? 168 : null,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: active ? scheme.primary.withValues(alpha: 0.14) : scheme.surfaceContainerHighest.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(14), border: Border.all(color: active ? scheme.primary.withValues(alpha: 0.6) : scheme.outlineVariant)),
      child: Row(children: [
        Container(width: 34, height: 34, decoration: BoxDecoration(color: (enabled ? scheme.primary : scheme.onSurfaceVariant).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)), child: Icon(icon, size: 18, color: enabled ? scheme.primary : scheme.onSurfaceVariant)),
        const SizedBox(width: 10),
        Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(agent.name.isEmpty ? agent.id : agent.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: enabled ? scheme.onSurface : scheme.onSurfaceVariant)),
          const SizedBox(height: 3),
          Text(agent.available ? (isAcp ? '会话 · ACP' : (isChat ? '对话 · Codex' : '终端 · PTY')) : (agent.hint ?? '未安装'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: enabled ? scheme.onSurfaceVariant : scheme.error)),
        ])),
        if (active) Icon(Icons.circle, size: 8, color: scheme.primary),
      ]),
    );
    return Material(color: Colors.transparent, child: InkWell(onTap: enabled ? onTap : null, borderRadius: BorderRadius.circular(14), child: Opacity(opacity: enabled ? 1 : 0.72, child: tile)));
  }
}
