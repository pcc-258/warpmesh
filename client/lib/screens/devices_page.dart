import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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

  Future<void> _openWebConsole() async {
    final url = widget.controller.api.webConsoleUri();
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('打开 Web 控制台失败')));
    }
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
                            const SizedBox(width: 6),
                            OutlinedButton.icon(
                              onPressed: _openWebConsole,
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 17,
                              ),
                              label: const Text('Web 控制台'),
                            ),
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
                          ? '在服务器控制台创建一个设备密钥或邀请码，然后运行 warpmesh-node enroll 将设备接入。'
                          : '换一个关键词，或清空搜索后查看全部设备。',
                      action: controller.devices.isEmpty
                          ? FilledButton.icon(
                              onPressed: _openWebConsole,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('打开控制台添加设备'),
                            )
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
                      '${device.platformAndArch} · ${device.version.isEmpty ? '版本未知' : 'v${device.version}'}',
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
