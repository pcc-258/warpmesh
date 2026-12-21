import 'package:material_ui/material_ui.dart';

import '../core/agent_client.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../widgets/device_glyph.dart';
import '../widgets/ui.dart';

class AgentScreen extends StatefulWidget {
  const AgentScreen({
    super.key,
    required this.controller,
    required this.device,
  });

  final AppController controller;
  final ServerDevice device;

  @override
  State<AgentScreen> createState() => _AgentScreenState();
}

class _AgentScreenState extends State<AgentScreen> {
  late final AgentClient _client;
  final _outputScroll = ScrollController();
  final _inputController = TextEditingController();
  int _lastOutputLength = 0;

  @override
  void initState() {
    super.initState();
    _client = AgentClient(
      api: widget.controller.api,
      deviceId: widget.device.id,
      onChanged: _onChanged,
    );
    _client.connect();
  }

  void _onChanged() {
    if (!mounted) return;
    final grew = _client.output.length > _lastOutputLength;
    _lastOutputLength = _client.output.length;
    setState(() {});
    if (grew) _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_outputScroll.hasClients) return;
      _outputScroll.animateTo(
        _outputScroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  void _start(AgentInfo agent) {
    if (_client.running || _client.starting) return;
    _client.startAgent(agent);
    _lastOutputLength = 0;
  }

  void _send() {
    final text = _inputController.text;
    if (text.trim().isEmpty || !_client.running) return;
    _client.sendInput(text);
    _inputController.clear();
    _scrollToBottom();
  }

  @override
  void dispose() {
    _client.dispose();
    _outputScroll.dispose();
    _inputController.dispose();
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
                    'Agent 工作台',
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
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 920;
            final console = _buildConsole(context);
            final sidebar = _buildAgentPanel(context, wide: wide);
            if (wide) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 300, child: sidebar),
                    const SizedBox(width: 18),
                    Expanded(child: console),
                  ],
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: 124, child: sidebar),
                  const SizedBox(height: 12),
                  Expanded(child: console),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildAgentPanel(BuildContext context, {required bool wide}) {
    final scheme = Theme.of(context).colorScheme;
    final panel = SurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 17, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                'Agent 适配器',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const Spacer(),
              if (_client.connected && _client.agents.isNotEmpty)
                Text(
                  '${_client.agents.length}',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_client.connecting)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (!_client.connected)
            Expanded(
              child: Center(
                child: TextButton.icon(
                  onPressed: _client.connect,
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: const Text('重新连接'),
                ),
              ),
            )
          else if (_client.agents.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  '该节点尚未配置 Agent',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: wide
                  ? ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: _client.agents.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 9),
                      itemBuilder: (context, index) => _AgentTile(
                        agent: _client.agents[index],
                        active:
                            _client.activeAgentId == _client.agents[index].id &&
                            (_client.running || _client.starting),
                        busy: _client.running || _client.starting,
                        onTap: () => _start(_client.agents[index]),
                      ),
                    )
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _client.agents.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, index) => _AgentTile(
                        agent: _client.agents[index],
                        active:
                            _client.activeAgentId == _client.agents[index].id &&
                            (_client.running || _client.starting),
                        busy: _client.running || _client.starting,
                        onTap: () => _start(_client.agents[index]),
                        horizontal: true,
                      ),
                    ),
            ),
        ],
      ),
    );
    return panel;
  }

  Widget _buildConsole(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_client.error != null && _client.error!.isNotEmpty) ...[
          InlineError(message: _client.error!, onDismiss: _client.clearError),
          const SizedBox(height: 10),
        ],
        Expanded(
          child: SurfaceCard(
            padding: EdgeInsets.zero,
            radius: 20,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(
                        alpha: 0.45,
                      ),
                      border: Border(
                        bottom: BorderSide(color: scheme.outlineVariant),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: _client.running
                                ? const Color(0xFF22C55E)
                                : (_client.starting
                                      ? const Color(0xFFF59E0B)
                                      : scheme.outline),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            _client.activeAgentName == null
                                ? '选择左侧 Agent 开始会话'
                                : '${_client.activeAgentName}${_client.starting ? ' · 启动中' : (_client.running ? ' · 运行中' : ' · 已结束')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        if (_client.output.isNotEmpty)
                          IconButton(
                            tooltip: '清空输出',
                            onPressed: _client.clearOutput,
                            icon: const Icon(
                              Icons.cleaning_services_outlined,
                              size: 18,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Container(
                      color: const Color(0xFF0B1117),
                      child: Scrollbar(
                        controller: _outputScroll,
                        child: SingleChildScrollView(
                          controller: _outputScroll,
                          padding: const EdgeInsets.all(16),
                          child: SizedBox(
                            width: double.infinity,
                            child: SelectableText(
                              _client.output.isEmpty
                                  ? (_client.running
                                        ? '等待输出…'
                                        : '选择一个 Agent 开始会话。支持 Shell、DSH、Codex（按节点已安装的可执行文件探测）。')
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
                ],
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
                  controller: _inputController,
                  enabled: _client.running,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: _client.running
                        ? '输入指令，Enter 发送'
                        : 'Agent 运行后可输入',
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
              if (_client.running)
                IconButton(
                  tooltip: '中断当前任务',
                  onPressed: _client.interrupt,
                  icon: const Icon(Icons.stop_circle_outlined),
                ),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: _client.running ? _send : null,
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
    );
  }
}

class _AgentTile extends StatelessWidget {
  const _AgentTile({
    required this.agent,
    required this.active,
    required this.busy,
    required this.onTap,
    this.horizontal = false,
  });

  final AgentInfo agent;
  final bool active;
  final bool busy;
  final VoidCallback onTap;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = agent.available && (!busy || active);
    final icon = switch (agent.id) {
      'shell' => Icons.terminal_rounded,
      'dsh' => Icons.hub_rounded,
      'codex' => Icons.code_rounded,
      _ => Icons.smart_toy_outlined,
    };
    final tile = Container(
      width: horizontal ? 154 : null,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: active
            ? scheme.primary.withValues(alpha: 0.12)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active
              ? scheme.primary.withValues(alpha: 0.55)
              : scheme.outlineVariant,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: (enabled ? scheme.primary : scheme.onSurfaceVariant)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              icon,
              size: 18,
              color: enabled ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  agent.name.isEmpty ? agent.id : agent.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  agent.available ? agent.kind : (agent.hint ?? '未安装'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: enabled ? scheme.onSurfaceVariant : scheme.error,
                  ),
                ),
              ],
            ),
          ),
          if (active) Icon(Icons.circle, size: 8, color: scheme.primary),
        ],
      ),
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Opacity(opacity: enabled ? 1 : 0.72, child: tile),
      ),
    );
  }
}
