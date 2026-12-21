import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../widgets/ui.dart';
import '../widgets/update_card.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('退出后需要重新输入账户密码才能访问设备。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 24, 18, 36),
            children: [
              Text(
                '设置',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '客户端外观、账户与连接信息。',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 22),
              _SectionTitle(label: '外观'),
              const SizedBox(height: 10),
              SurfaceCard(
                padding: const EdgeInsets.all(18),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final label = Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.11),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            Icons.palette_outlined,
                            color: scheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '主题',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '跟随系统，或固定浅色 / 深色',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                    final selector = SegmentedButton<ThemeMode>(
                      segments: const [
                        ButtonSegment(
                          value: ThemeMode.system,
                          icon: Icon(Icons.brightness_auto_rounded, size: 17),
                          tooltip: '跟随系统',
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          icon: Icon(Icons.light_mode_rounded, size: 17),
                          tooltip: '浅色',
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          icon: Icon(Icons.dark_mode_rounded, size: 17),
                          tooltip: '深色',
                        ),
                      ],
                      selected: {controller.themeMode},
                      onSelectionChanged: (selected) =>
                          controller.setThemeMode(selected.first),
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        shape: WidgetStatePropertyAll(
                          RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                      ),
                    );
                    if (constraints.maxWidth < 560) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          label,
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: selector,
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: label),
                        const SizedBox(width: 12),
                        selector,
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 22),
              _SectionTitle(label: '账户'),
              const SizedBox(height: 10),
              SurfaceCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final identity = Row(
                          children: [
                            CircleAvatar(
                              radius: 21,
                              backgroundColor: scheme.primary.withValues(
                                alpha: 0.14,
                              ),
                              child: Text(
                                controller.username.isEmpty
                                    ? '?'
                                    : controller.username.characters.first
                                          .toUpperCase(),
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    controller.username,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    controller.role.isEmpty
                                        ? '用户'
                                        : controller.role,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                        final button = OutlinedButton.icon(
                          onPressed: () => _confirmLogout(context),
                          icon: const Icon(Icons.logout_rounded, size: 17),
                          label: const Text('退出登录'),
                        );
                        if (constraints.maxWidth < 520) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              identity,
                              const SizedBox(height: 12),
                              button,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: identity),
                            const SizedBox(width: 12),
                            button,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    Divider(
                      color: scheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                    const SizedBox(height: 14),
                    _SettingRow(
                      label: '服务器',
                      value: controller.serverUrl,
                      icon: Icons.dns_rounded,
                    ),
                    const SizedBox(height: 10),
                    _SettingRow(
                      label: '传输',
                      value: 'TLS / WSS + WebRTC DTLS-SRTP',
                      icon: Icons.verified_user_outlined,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              _SectionTitle(label: '节点能力'),
              const SizedBox(height: 10),
              SurfaceCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '常驻模式、开机启动、VNC 回退、中继偏好与剪贴板同步属于节点或服务器配置，接入后在设备详情和 Web 控制台中管理。',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.55,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: const [
                        SoftBadge(
                          label: 'Agent 网关',
                          icon: Icons.auto_awesome_rounded,
                          dense: true,
                        ),
                        SoftBadge(
                          label: '动态 ICE / TURN',
                          icon: Icons.swap_horiz_rounded,
                          dense: true,
                        ),
                        SoftBadge(
                          label: 'WebRTC 屏幕媒体 · 下一阶段',
                          icon: Icons.desktop_windows_rounded,
                          dense: true,
                        ),
                        SoftBadge(
                          label: '剪贴板 · 暂不启用',
                          icon: Icons.content_paste_rounded,
                          dense: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              _SectionTitle(label: '软件更新'),
              const SizedBox(height: 10),
              UpdateCard(controller: controller),
              const SizedBox(height: 22),
              _SectionTitle(label: '关于'),
              const SizedBox(height: 10),
              SurfaceCard(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    const BrandMark(size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'WarpMesh Workbench',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Flutter 客户端 · Go 控制面 · 自托管',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '1.0.0',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      label,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: scheme.onSurfaceVariant,
        letterSpacing: 0.2,
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 17, color: scheme.onSurfaceVariant),
        const SizedBox(width: 10),
        SizedBox(
          width: 64,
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
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    );
  }
}
