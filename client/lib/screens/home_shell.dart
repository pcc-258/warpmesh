import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/update_service.dart';
import '../platform/host_bridge.dart';
import '../widgets/ui.dart';
import 'devices_page.dart';
import 'local_node_page.dart';
import 'settings_page.dart';
import 'users_page.dart';

class _NavEntry {
  const _NavEntry({
    required this.icon,
    required this.label,
    required this.page,
  });

  final IconData icon;
  final String label;
  final Widget page;
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  UpdateService? _updateService;
  UpdateCheckResult? _pendingUpdate;
  bool _updating = false;
  double? _updateProgress;
  String? _updateMessage;

  @override
  void initState() {
    super.initState();
    _updateService = UpdateService(baseUrl: widget.controller.serverUrl);
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoCheckUpdate());
  }

  @override
  void dispose() {
    _updateService?.dispose();
    super.dispose();
  }

  Future<void> _autoCheckUpdate() async {
    try {
      final result = await _updateService!.checkForUpdate();
      if (!mounted) return;
      if (result.hasUpdate && result.asset != null) {
        setState(() => _pendingUpdate = result);
      }
    } catch (_) {
      // Startup check is silent; Settings keeps a manual check button.
    }
  }

  Future<void> _startUpdate() async {
    final result = _pendingUpdate;
    final service = _updateService;
    if (result == null || service == null || _updating) return;
    final asset = result.asset;
    if (asset == null) return;
    setState(() {
      _updating = true;
      _updateProgress = 0;
      _updateMessage = '正在下载 ${asset.name}…';
    });
    try {
      final bytes = await service.downloadAsset(
        asset,
        onProgress: (p) {
          if (mounted) setState(() => _updateProgress = p);
        },
      );
      if (!mounted) return;
      setState(() => _updateMessage = 'SHA-256 校验通过，正在打开系统安装器…');
      final message = await service.installDownloaded(name: asset.name, bytes: bytes);
      if (!mounted) return;
      final needsPermission = message.contains('授权页');
      setState(() {
        _updating = false;
        _updateProgress = null;
        _updateMessage = message;
        if (!needsPermission) _pendingUpdate = null;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _updating = false;
        _updateProgress = null;
        _updateMessage = e is UpdateException ? e.message : '自动更新失败，请检查网络后重试';
      });
    }
  }

  Widget _withUpdateBanner(Widget shell) {
    final pending = _pendingUpdate;
    if (pending == null && !_updating) return shell;
    final scheme = Theme.of(context).colorScheme;
    return Column(children: [
      Material(
        color: scheme.primaryContainer,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
            child: Row(children: [
              Icon(Icons.system_update_alt_rounded, size: 19, color: scheme.onPrimaryContainer),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(pending != null ? '发现新版本 ${pending.latest.tagName}（当前 v${pending.currentVersion}）' : '正在自动更新', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
                const SizedBox(height: 2),
                Text(_updateMessage ?? '应用内下载并安装，无需打开浏览器', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: scheme.onPrimaryContainer.withValues(alpha: 0.85))),
                if (_updateProgress != null) Padding(padding: const EdgeInsets.only(top: 5), child: LinearProgressIndicator(value: _updateProgress, minHeight: 3, backgroundColor: scheme.onPrimaryContainer.withValues(alpha: 0.15), color: scheme.primary)),
              ])),
              if (!_updating) ...[
                TextButton(onPressed: _startUpdate, child: Text(_updateMessage != null && _updateMessage!.contains('授权') ? '继续更新' : '立即更新')),
                IconButton(tooltip: '稍后', onPressed: () => setState(() { _pendingUpdate = null; _updateMessage = null; }), icon: Icon(Icons.close_rounded, size: 18, color: scheme.onPrimaryContainer)),
              ],
            ]),
          ),
        ),
      ),
      Expanded(child: shell),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isOwner = widget.controller.role == 'admin';
    final entries = <_NavEntry>[
      _NavEntry(
        icon: Icons.devices_rounded,
        label: '设备',
        page: DevicesPage(controller: widget.controller),
      ),
      if (hostBridgeSupported)
        _NavEntry(
          icon: Icons.computer_rounded,
          label: '本机',
          page: LocalNodePage(controller: widget.controller),
        ),
      if (isOwner)
        _NavEntry(
          icon: Icons.group_rounded,
          label: '账户',
          page: UsersPage(controller: widget.controller),
        ),
      _NavEntry(
        icon: Icons.tune_rounded,
        label: '设置',
        page: SettingsPage(controller: widget.controller),
      ),
    ];
    final index = _index.clamp(0, entries.length - 1);
    final settingsIndex = entries.length - 1;

    return _withUpdateBanner(LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 880;
        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                Container(
                  width: 232,
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(
                      right: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: SafeArea(
                    right: false,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 22, 18, 24),
                          child: Row(
                            children: [
                              const BrandMark(size: 34),
                              const SizedBox(width: 10),
                              Text(
                                'WarpMesh',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                        for (var i = 0; i < entries.length; i++) ...[
                          _NavItem(
                            icon: entries[i].icon,
                            label: entries[i].label,
                            selected: index == i,
                            onTap: () => setState(() => _index = i),
                          ),
                          if (i != entries.length - 1)
                            const SizedBox(height: 4),
                        ],
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: SurfaceCard(
                            padding: const EdgeInsets.all(12),
                            radius: 14,
                            onTap: () => setState(() => _index = settingsIndex),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 16,
                                  backgroundColor: scheme.primary.withValues(
                                    alpha: 0.14,
                                  ),
                                  child: Text(
                                    widget.controller.username.isEmpty
                                        ? '?'
                                        : widget
                                              .controller
                                              .username
                                              .characters
                                              .first
                                              .toUpperCase(),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.controller.username.isEmpty
                                            ? '未登录'
                                            : widget.controller.username,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: scheme.onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        isOwner
                                            ? 'Owner · ${widget.controller.serverHost}'
                                            : widget.controller.serverHost,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: IndexedStack(
                    index: index,
                    children: [for (final entry in entries) entry.page],
                  ),
                ),
              ],
            ),
          );
        }
        return Scaffold(
          body: IndexedStack(
            index: index,
            children: [for (final entry in entries) entry.page],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: index,
            onDestinationSelected: (value) => setState(() => _index = value),
            destinations: [
              for (var i = 0; i < entries.length; i++)
                NavigationDestination(
                  icon: Icon(_outlinedIcon(entries[i].icon)),
                  selectedIcon: Icon(entries[i].icon),
                  label: entries[i].label,
                ),
            ],
          ),
        );
      },
    ));
  }

  IconData _outlinedIcon(IconData icon) {
    if (icon == Icons.devices_rounded) return Icons.devices_outlined;
    if (icon == Icons.group_rounded) return Icons.group_outlined;
    if (icon == Icons.tune_rounded) return Icons.tune_outlined;
    if (icon == Icons.computer_rounded) return Icons.computer_outlined;
    return icon;
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: selected
            ? scheme.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 11),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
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
