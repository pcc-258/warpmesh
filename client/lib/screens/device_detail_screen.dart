import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../widgets/device_glyph.dart';
import '../widgets/ui.dart';
import 'agent_screen.dart';
import 'files_screen.dart';
import 'terminal_screen.dart';

class DeviceDetailScreen extends StatelessWidget {
  const DeviceDetailScreen({
    super.key,
    required this.controller,
    required this.device,
  });

  final AppController controller;
  final ServerDevice device;

  Future<void> _openWeb(BuildContext context, String kind) async {
    final url = controller.api.webConsoleUri(
      hash: '/$kind/${Uri.encodeComponent(device.id)}',
    );
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('打开 Web 控制台失败')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final caps = device.capabilities;
    return Scaffold(
      appBar: AppBar(
        title: Text(device.name),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: SoftBadge(
                label: device.online ? '在线' : '离线',
                icon: device.online
                    ? Icons.wifi_tethering_rounded
                    : Icons.wifi_off_rounded,
                color: device.online
                    ? const Color(0xFF22C55E)
                    : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 36),
              children: [
                SurfaceCard(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DeviceGlyph(device: device, size: 58),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              device.name,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              device.hostname.isEmpty
                                  ? device.id
                                  : device.hostname,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                SoftBadge(
                                  label: device.platformAndArch,
                                  icon: Icons.memory_rounded,
                                  dense: true,
                                ),
                                if (device.version.isNotEmpty)
                                  SoftBadge(
                                    label: 'v${device.version}',
                                    icon: Icons.tag_rounded,
                                    dense: true,
                                  ),
                                if (device.group.isNotEmpty)
                                  SoftBadge(
                                    label: device.group,
                                    icon: Icons.folder_rounded,
                                    dense: true,
                                  ),
                                SoftBadge(
                                  label: device.online
                                      ? '连接正常'
                                      : device.lastSeenLabel,
                                  icon: Icons.schedule_rounded,
                                  dense: true,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '快捷操作',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 760 ? 4 : 2;
                    final width =
                        (constraints.maxWidth - (columns - 1) * 12) / columns;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: width,
                          child: _ActionCard(
                            icon: Icons.auto_awesome_rounded,
                            title: 'Agent 会话',
                            subtitle: caps.agents
                                ? '在设备上运行 DSH / Codex / Shell'
                                : '节点未上报 Agent 能力',
                            color: scheme.primary,
                            enabled: caps.agents && device.online,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => AgentScreen(
                                  controller: controller,
                                  device: device,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: _ActionCard(
                            icon: Icons.desktop_windows_rounded,
                            title: '远程桌面',
                            subtitle: caps.screenMedia
                                ? '原生 WebRTC 视频与输入'
                                : (caps.desktop
                                      ? '当前使用 VNC Web 回退'
                                      : '桌面能力未就绪'),
                            color: const Color(0xFF3B82F6),
                            enabled:
                                device.online &&
                                (caps.screenMedia || caps.desktop),
                            onTap: () => _openWeb(context, 'desktop'),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: _ActionCard(
                            icon: Icons.folder_open_rounded,
                            title: '文件',
                            subtitle: caps.files ? '浏览、上传与下载' : '节点未上报文件能力',
                            color: const Color(0xFFF59E0B),
                            enabled: device.online && caps.files,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => FilesScreen(
                                  controller: controller,
                                  device: device,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: _ActionCard(
                            icon: Icons.terminal_rounded,
                            title: '终端',
                            subtitle: caps.terminal
                                ? 'PTY / ConPTY 交互终端'
                                : '节点未上报终端能力',
                            color: const Color(0xFF8B5CF6),
                            enabled: device.online && caps.terminal,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => TerminalScreen(
                                  controller: controller,
                                  device: device,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                if (!caps.screenMedia && device.online) ...[
                  const SizedBox(height: 14),
                  _InfoBanner(
                    icon: Icons.info_outline_rounded,
                    text: caps.desktop
                        ? '原生 WebRTC 屏幕媒体将在下一阶段接入；现在会打开现有 VNC Web 回退。'
                        : '当前节点未提供桌面能力；接入原生屏幕采集后会自动启用远程桌面。',
                  ),
                ],
                const SizedBox(height: 22),
                Text(
                  '能力',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 10),
                SurfaceCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      _CapabilityRow(
                        icon: Icons.terminal_rounded,
                        label: '终端',
                        value: caps.terminal,
                        hint: 'PTY / ConPTY shell',
                      ),
                      Divider(
                        height: 1,
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                      _CapabilityRow(
                        icon: Icons.auto_awesome_rounded,
                        label: 'Agent',
                        value: caps.agents,
                        hint: caps.agentsHint ?? 'DSH / Codex / Shell 适配器',
                      ),
                      Divider(
                        height: 1,
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                      _CapabilityRow(
                        icon: Icons.desktop_windows_rounded,
                        label: '屏幕媒体',
                        value: caps.screenMedia,
                        hint:
                            caps.screenMediaHint ??
                            (caps.desktop ? 'VNC 回退可用' : '未启用'),
                      ),
                      Divider(
                        height: 1,
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                      _CapabilityRow(
                        icon: Icons.folder_rounded,
                        label: '文件',
                        value: caps.files,
                        hint: '受限根目录下的文件传输',
                      ),
                      Divider(
                        height: 1,
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                      _CapabilityRow(
                        icon: Icons.public_rounded,
                        label: '浏览器 / 媒体',
                        value: caps.browser || caps.media,
                        hint: 'browser:open / media:play',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  '连接信息',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 10),
                SurfaceCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      _DetailRow(label: '设备 ID', value: device.id, mono: true),
                      _DetailRow(label: '操作系统', value: device.platformLabel),
                      _DetailRow(label: '架构', value: device.architectureLabel),
                      _DetailRow(
                        label: '局域网地址',
                        value: device.lanIPs.isEmpty
                            ? '未上报'
                            : device.lanIPs.join(', '),
                        mono: true,
                      ),
                      _DetailRow(
                        label: '最近在线',
                        value: device.online ? '当前在线' : device.lastSeenLabel,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: SurfaceCard(
        padding: const EdgeInsets.all(15),
        radius: 16,
        onTap: enabled ? onTap : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CapabilityRow extends StatelessWidget {
  const _CapabilityRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.hint,
  });

  final IconData icon;
  final String label;
  final bool value;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = value ? const Color(0xFF22C55E) : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hint,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          SoftBadge(label: value ? '可用' : '未启用', color: tint, dense: true),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12.5,
                color: scheme.onSurface,
                fontFamily: mono ? 'monospace' : null,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
