import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/app_controller.dart';
import '../core/host_bridge_types.dart';
import '../platform/host_bridge.dart';
import '../widgets/ui.dart';

class LocalNodePage extends StatefulWidget {
  const LocalNodePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<LocalNodePage> createState() => _LocalNodePageState();
}

class _LocalNodePageState extends State<LocalNodePage> {
  final _serverController = TextEditingController(
    text: 'https://warpmesh.duckdns.org',
  );
  final _codeController = TextEditingController();
  final _nameController = TextEditingController(text: 'MacBook');
  HostStatus? _status;
  bool _loading = true;
  bool _busy = false;
  bool _showForm = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _serverController.dispose();
    _codeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!hostBridgeSupported) {
      setState(() {
        _loading = false;
        _error = '本机节点管理仅在 macOS 客户端中可用';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final status = await hostStatus();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _status = status;
      if (status != null) {
        if (_serverController.text.trim().isEmpty ||
            _serverController.text == 'https://warpmesh.duckdns.org') {
          _serverController.text = status.server.isEmpty
              ? 'https://warpmesh.duckdns.org'
              : status.server;
        }
        if (_nameController.text.trim().isEmpty ||
            _nameController.text == 'MacBook') {
          _nameController.text = status.name.isEmpty ? 'MacBook' : status.name;
        }
        if (!status.registered) _showForm = true;
      } else {
        _error ??= '读取本机节点状态失败';
      }
    });
  }

  Future<void> _register() async {
    if (_busy) return;
    final server = _serverController.text.trim();
    final code = _codeController.text.trim();
    final name = _nameController.text.trim();
    if (server.isEmpty || code.isEmpty || name.isEmpty) {
      setState(() => _error = '请填写服务器地址、邀请码和设备名称');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final result = await hostRegister(
      server: normalizeServerUrl(server),
      code: code,
      name: name,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.ok) {
        _status = result.status;
        _showForm = false;
        _codeController.clear();
        _notice = '本机注册成功，节点已启动';
      } else {
        _error = result.error;
      }
    });
    if (result.ok) {
      await widget.controller.refreshDevices();
    }
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final result = await hostStart();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.ok) {
        _status = result.status;
        _notice = '本机节点已启动';
      } else {
        _error = result.error;
      }
    });
    if (result.ok) await widget.controller.refreshDevices();
  }

  Future<void> _stop() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final result = await hostStop();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.ok) {
        _status = result.status;
        _notice = '本机节点已停止';
      } else {
        _error = result.error;
      }
    });
    if (result.ok) await widget.controller.refreshDevices();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = _status;
    final registered = status?.registered ?? false;
    final running = status?.running ?? false;
    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 36),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '本机',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '把当前 Mac 注册为节点，并由客户端启动、停止和管理。',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '刷新本机状态',
                  onPressed: _loading ? null : _refresh,
                  icon: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_error != null && _error!.isNotEmpty) ...[
              InlineError(message: _error!),
              const SizedBox(height: 12),
            ],
            if (_notice != null && _notice!.isNotEmpty) ...[
              SurfaceCard(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      color: const Color(0xFF22C55E),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _notice!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            SurfaceCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.computer_rounded,
                          color: scheme.primary,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '这台 Mac',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              !registered
                                  ? '尚未注册为 WarpMesh 节点'
                                  : (running ? '已注册，节点运行中' : '已注册，节点已停止'),
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SoftBadge(
                        label: !registered ? '未注册' : (running ? '运行中' : '已停止'),
                        icon: running
                            ? Icons.play_circle_outline_rounded
                            : Icons.pause_circle_outline_rounded,
                        color: running
                            ? const Color(0xFF22C55E)
                            : (registered
                                  ? const Color(0xFFF59E0B)
                                  : scheme.onSurfaceVariant),
                        dense: true,
                      ),
                    ],
                  ),
                  if (status != null) ...[
                    const SizedBox(height: 16),
                    _InfoRow(label: '服务器', value: status.server),
                    if (status.deviceId.isNotEmpty)
                      _InfoRow(label: '设备 ID', value: status.deviceId),
                    _InfoRow(label: '设备名称', value: status.name),
                    if (running && status.pid > 0)
                      _InfoRow(label: '进程 PID', value: '${status.pid}'),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (registered && !running)
                        FilledButton.icon(
                          onPressed: _busy ? null : _start,
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: const Text('启动本机节点'),
                        ),
                      if (registered && running)
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _stop,
                          icon: const Icon(
                            Icons.stop_circle_outlined,
                            size: 18,
                          ),
                          label: const Text('停止本机节点'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _showForm = true;
                                _error = null;
                                _notice = null;
                              }),
                        icon: Icon(
                          registered ? Icons.sync_rounded : Icons.add_rounded,
                          size: 18,
                        ),
                        label: Text(registered ? '重新注册' : '注册本机'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (!registered || _showForm) ...[
              const SizedBox(height: 14),
              SurfaceCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      registered ? '重新注册这台 Mac' : '注册这台 Mac',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '邀请码在「设备」页右上角「添加设备」生成。注册后客户端会自动启动本机节点。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _serverController,
                      decoration: const InputDecoration(
                        labelText: '服务器地址',
                        hintText: 'https://warpmesh.duckdns.org',
                      ),
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _codeController,
                      decoration: const InputDecoration(
                        labelText: '邀请码',
                        hintText: 'inv-...',
                      ),
                      autocorrect: false,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: '设备名称',
                        hintText: 'MacBook',
                      ),
                      textInputAction: TextInputAction.done,
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (_showForm && registered)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() => _showForm = false),
                            child: const Text('取消'),
                          ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _busy ? null : _register,
                          icon: _busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.link_rounded, size: 18),
                          label: Text(_busy ? '正在注册…' : '注册并启动本机节点'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (status != null && status.log.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              SurfaceCard(
                padding: EdgeInsets.zero,
                radius: 18,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    color: const Color(0xFF0B1117),
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '节点日志',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SelectableText(
                          status.log,
                          style: const TextStyle(
                            color: Color(0xFFD7E2EE),
                            fontFamily: 'JetBrainsMono',
                            fontSize: 11,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12.5,
                fontFamily: 'JetBrainsMono',
                color: scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
