import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../widgets/device_glyph.dart';
import '../widgets/ui.dart';
import 'device_detail_screen.dart';

class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ServerDevice> get _filtered {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return widget.controller.devices;
    return widget.controller.devices
        .where((device) {
          final haystack =
              '${device.name} ${device.hostname} ${device.os} ${device.arch} ${device.group} ${device.id}'
                  .toLowerCase();
          return haystack.contains(query);
        })
        .toList(growable: false);
  }

  Future<void> _showAddDevice() async {
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AddDeviceDialog(controller: widget.controller),
    );
    if (created == true) await widget.controller.refreshDevices();
  }

  void _openDevice(ServerDevice device) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            DeviceDetailScreen(controller: widget.controller, device: device),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final controller = widget.controller;
    final devices = _filtered;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 1080;
          final horizontal = wide ? 36.0 : 18.0;
          return RefreshIndicator(
            onRefresh: controller.refreshDevices,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontal,
                    wide ? 28 : 18,
                    horizontal,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '设备',
                                    style: TextStyle(
                                      fontSize: wide ? 30 : 24,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.7,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    '管理你的所有节点，进入 Agent、桌面与文件。',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '刷新设备',
                              onPressed: controller.refreshing
                                  ? null
                                  : controller.refreshDevices,
                              icon: controller.refreshing
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.refresh_rounded),
                            ),
                            if (controller.role == 'admin') ...[
                              const SizedBox(width: 6),
                              FilledButton.icon(
                                onPressed: _showAddDevice,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 44),
                                ),
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: const Text('添加设备'),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            _SummaryCard(
                              label: '在线设备',
                              value: '${controller.onlineCount}',
                              icon: Icons.wifi_tethering_rounded,
                              tint: const Color(0xFF22C55E),
                            ),
                            _SummaryCard(
                              label: '设备总数',
                              value: '${controller.devices.length}',
                              icon: Icons.devices_rounded,
                              tint: scheme.primary,
                            ),
                            _SummaryCard(
                              label: 'Agent 节点',
                              value: '${controller.agentDeviceCount}',
                              icon: Icons.auto_awesome_rounded,
                              tint: const Color(0xFF8B5CF6),
                            ),
                          ],
                        ),
                        if (controller.error != null &&
                            controller.error!.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          InlineError(message: controller.error!),
                        ],
                        const SizedBox(height: 18),
                        TextField(
                          controller: _searchController,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: '搜索名称、系统、架构或设备 ID',
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 20,
                            ),
                            suffixIcon: _searchController.text.isEmpty
                                ? null
                                : IconButton(
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() {});
                                    },
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                    ),
                  ),
                ),
                if (devices.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: controller.devices.isEmpty
                          ? Icons.devices_other_rounded
                          : Icons.search_off_rounded,
                      title: controller.devices.isEmpty ? '还没有设备' : '没有匹配的设备',
                      description: controller.devices.isEmpty
                          ? '点击「添加设备」生成邀请码和注册命令，在目标设备上执行即可接入。'
                          : '换一个关键词，或清空搜索后查看全部设备。',
                      action: controller.devices.isEmpty
                          ? (controller.role == 'admin'
                                ? FilledButton.icon(
                                    onPressed: _showAddDevice,
                                    icon: const Icon(
                                      Icons.add_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('添加设备'),
                                  )
                                : null)
                          : OutlinedButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                              child: const Text('清空搜索'),
                            ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 36),
                    sliver: SliverLayoutBuilder(
                      builder: (context, sliverConstraints) {
                        final count = sliverConstraints.crossAxisExtent >= 980
                            ? 2
                            : 1;
                        return SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: count,
                                crossAxisSpacing: 16,
                                mainAxisSpacing: 16,
                                mainAxisExtent: count == 2 ? 196 : 210,
                              ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _DeviceCard(
                              device: devices[index],
                              onTap: () => _openDevice(devices[index]),
                            ),
                            childCount: devices.length,
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.tint,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: tint),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.device, required this.onTap});

  final ServerDevice device;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labels = device.capabilityLabels;
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DeviceGlyph(device: device, size: 46),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${device.platformAndArch} · ${device.version.isEmpty ? '版本未知' : (device.version.startsWith('v') || device.version.startsWith('V') ? device.version : 'v${device.version}')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SoftBadge(
                label: device.online ? '在线' : '离线',
                icon: device.online ? Icons.circle : Icons.circle_outlined,
                color: device.online
                    ? const Color(0xFF22C55E)
                    : scheme.onSurfaceVariant,
                dense: true,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: labels.isEmpty
                ? Text(
                    '等待节点上报能力',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final label in labels.take(4))
                        SoftBadge(label: label, dense: true),
                      if (labels.length > 4)
                        SoftBadge(label: '+${labels.length - 4}', dense: true),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  device.online ? '连接正常' : device.lastSeenLabel,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Icon(
                Icons.arrow_forward_rounded,
                size: 17,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class AddDeviceDialog extends StatefulWidget {
  const AddDeviceDialog({super.key, required this.controller});

  final AppController controller;

  @override
  State<AddDeviceDialog> createState() => _AddDeviceDialogState();
}

class _AddDeviceDialogState extends State<AddDeviceDialog> {
  static const _platforms = <String, String>{
    'darwin-arm64': 'macOS Apple Silicon (arm64)',
    'windows-amd64': 'Windows 10/11 x64',
    'windows-arm64': 'Windows 10/11 ARM64',
    'linux-amd64': 'Linux x64',
    'linux-arm64': 'Linux ARM64',
    'darwin-amd64': 'macOS Intel (amd64)',
  };

  final _nameController = TextEditingController();
  String _platform = 'darwin-arm64';
  bool _busy = false;
  String? _error;
  InviteInfo? _invite;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _createInvite() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入设备名称');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final invite = await widget.controller.api.createInvite(name);
      if (!mounted) return;
      setState(() {
        _invite = invite;
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '创建邀请码失败';
        _busy = false;
      });
    }
  }

  String get _commands {
    final invite = _invite;
    if (invite == null) return '';
    final server = widget.controller.serverUrl;
    final name = _nameController.text.trim().replaceAll('"', r'\"');
    final download = widget.controller.api
        .enrollDownloadUri(_platform, invite.code)
        .toString();
    if (_platform.startsWith('windows')) {
      return 'Invoke-WebRequest "$download" -OutFile warpmesh-node.exe\n'
          '.\\warpmesh-node.exe enroll -server $server -code ${invite.code} -name "$name" -data-dir .\\warpmesh-data\n'
          '.\\warpmesh-node.exe -server $server -data-dir .\\warpmesh-data -name "$name"';
    }
    return 'curl -fsSL "$download" -o warpmesh-node\n'
        'chmod +x warpmesh-node\n'
        './warpmesh-node enroll -server $server -code ${invite.code} -name "$name" -data-dir ./warpmesh-data\n'
        './warpmesh-node -server $server -data-dir ./warpmesh-data -name "$name"';
  }

  Future<void> _copyCommands() async {
    await Clipboard.setData(ClipboardData(text: _commands));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('注册命令已复制')));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final invite = _invite;
    final maxHeight = MediaQuery.sizeOf(context).height;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 680, maxHeight: maxHeight * 0.86),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '添加设备',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          invite == null
                              ? '生成一次性邀请码，并在目标设备上执行注册命令。'
                              : '在目标设备上执行下面的命令完成注册。',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(invite != null),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
                child: invite == null
                    ? _buildForm(scheme)
                    : _buildResult(scheme, invite),
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: invite == null
                    ? [
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => Navigator.of(context).pop(false),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _busy ? null : _createInvite,
                          child: Text(_busy ? '正在生成…' : '生成邀请码与命令'),
                        ),
                      ]
                    : [
                        TextButton.icon(
                          onPressed: _copyCommands,
                          icon: const Icon(Icons.copy_rounded, size: 17),
                          label: const Text('复制全部命令'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () => Navigator.of(context).pop(true),
                          child: const Text('完成'),
                        ),
                      ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildForm(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          InlineError(message: _error!),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _nameController,
          decoration: const InputDecoration(
            labelText: '设备名称',
            hintText: '例如：MacBook Pro / Office PC',
          ),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _createInvite(),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: _platform,
          decoration: const InputDecoration(labelText: '目标平台'),
          items: [
            for (final entry in _platforms.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: _busy
              ? null
              : (value) => setState(() => _platform = value ?? _platform),
        ),
        const SizedBox(height: 14),
        Text(
          '邀请码是一次性的；在目标设备执行生成的命令后，节点会接入当前服务器，并出现在设备列表中。命令以前台方式运行，暂不配置开机启动。',
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildResult(ColorScheme scheme, InviteInfo invite) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '邀请码',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              SelectableText(
                invite.code,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'monospace',
                  color: scheme.onSurface,
                ),
              ),
              if (invite.expiresAt != null) ...[
                const SizedBox(height: 5),
                Text(
                  '有效期至 ${invite.expiresAt!.toLocal()}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '在目标设备上执行',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF0B1117),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: SelectableText(
            _commands,
            style: const TextStyle(
              color: Color(0xFFD7E2EE),
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.55,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '执行完成后回到设备列表点击刷新即可看到新设备。节点二进制来自当前服务器，下载使用邀请码校验，不需要额外登录凭据。',
          style: TextStyle(
            fontSize: 11.5,
            height: 1.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
