import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/permissions.dart' as perms;
import '../widgets/ui.dart';

class UsersPage extends StatefulWidget {
  const UsersPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  List<UserAccount> _users = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = await widget.controller.api.listUsers();
      if (!mounted) return;
      setState(() {
        _users = users;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '加载账户失败';
        _loading = false;
      });
    }
  }

  Future<void> _editUser([UserAccount? user]) async {
    final draft = await showDialog<UserDraft>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _UserEditorDialog(user: user, devices: widget.controller.devices),
    );
    if (draft == null || !mounted) return;
    try {
      if (user == null) {
        await widget.controller.api.createUser(
          username: draft.username,
          password: draft.password,
          grants: draft.grants,
        );
      } else {
        await widget.controller.api.updateUser(
          username: user.username,
          password: draft.password.isEmpty ? null : draft.password,
          grants: draft.grants,
        );
      }
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            user == null
                ? '已创建用户 ${draft.username}'
                : '已更新 ${draft.username} 的权限',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _deleteUser(UserAccount user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除 ${user.username}'),
        content: const Text('删除后该账户无法继续登录，现有会话也会失效。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.controller.api.deleteUser(user.username);
      if (!mounted) return;
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _transferOwner(UserAccount user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('将 Owner 转移给 ${user.username}'),
        content: const Text('转移后当前账户会变为 Operator，并需要重新登录。此操作立即生效。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('转移 Owner'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.controller.api.transferOwner(user.username);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Owner 已转移'),
          content: Text('${user.username} 现在是新的 Owner。当前账户需要重新登录。'),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('重新登录'),
            ),
          ],
        ),
      );
      if (mounted) await widget.controller.logout();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 24, 18, 36),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '账户与权限',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.6,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '唯一 Owner + 多用户；按设备和能力授权。',
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新',
                      onPressed: _loading ? null : _load,
                      icon: _loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.icon(
                      onPressed: _loading ? null : () => _editUser(),
                      icon: const Icon(
                        Icons.person_add_alt_1_rounded,
                        size: 18,
                      ),
                      label: const Text('新建用户'),
                    ),
                  ],
                ),
                if (_error != null && _error!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  InlineError(message: _error!),
                ],
                const SizedBox(height: 18),
                if (_loading && _users.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_users.isEmpty)
                  EmptyState(
                    icon: Icons.group_outlined,
                    title: '还没有用户',
                    description: '创建一个 Operator 账户，并按设备选择可用的能力。',
                    action: FilledButton.icon(
                      onPressed: () => _editUser(),
                      icon: const Icon(
                        Icons.person_add_alt_1_rounded,
                        size: 18,
                      ),
                      label: const Text('新建用户'),
                    ),
                  )
                else
                  for (final user in _users) ...[
                    _UserCard(
                      user: user,
                      devices: widget.controller.devices,
                      onEdit: () => _editUser(user),
                      onDelete: user.isOwner ? null : () => _deleteUser(user),
                      onTransfer: user.isOwner
                          ? null
                          : () => _transferOwner(user),
                    ),
                    const SizedBox(height: 12),
                  ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({
    required this.user,
    required this.devices,
    required this.onEdit,
    this.onDelete,
    this.onTransfer,
  });

  final UserAccount user;
  final List<ServerDevice> devices;
  final VoidCallback onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onTransfer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final grants = _effectiveGrants(user);
    final capCount = grants.fold<int>(
      0,
      (sum, grant) => sum + grant.capabilities.length,
    );
    final deviceNames = <String>[];
    for (final grant in grants) {
      if (grant.deviceId == '*') {
        deviceNames.add('全部设备');
      } else {
        final match = devices.where((d) => d.id == grant.deviceId);
        deviceNames.add(match.isEmpty ? grant.deviceId : match.first.name);
      }
    }
    final summary = grants.isEmpty
        ? '未授权任何设备'
        : '${grants.length} 台设备 · $capCount 项能力';
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 620;
          final identity = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor:
                    (user.isOwner ? const Color(0xFFF59E0B) : scheme.primary)
                        .withValues(alpha: 0.14),
                child: Text(
                  user.username.isEmpty
                      ? '?'
                      : user.username.characters.first.toUpperCase(),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: user.isOwner
                        ? const Color(0xFFD97706)
                        : scheme.primary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          user.username,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        SoftBadge(
                          label: perms.roleLabel(user.role),
                          icon: user.isOwner
                              ? Icons.shield_rounded
                              : Icons.person_rounded,
                          color: user.isOwner
                              ? const Color(0xFFD97706)
                              : scheme.primary,
                          dense: true,
                        ),
                        if (user.expiresAt != null)
                          SoftBadge(
                            label: '到期 ${_formatDate(user.expiresAt!)}',
                            icon: Icons.event_rounded,
                            color: scheme.onSurfaceVariant,
                            dense: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      summary,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (deviceNames.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        deviceNames.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: compact ? WrapAlignment.start : WrapAlignment.end,
            children: [
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('编辑'),
              ),
              if (onTransfer != null)
                OutlinedButton.icon(
                  onPressed: onTransfer,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                  label: const Text('转移 Owner'),
                ),
              if (onDelete != null)
                IconButton(
                  tooltip: '删除用户',
                  onPressed: onDelete,
                  icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
                ),
            ],
          );
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [identity, const SizedBox(height: 14), actions],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: identity),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  static List<DeviceGrant> _effectiveGrants(UserAccount user) {
    return user.grants;
  }

  static String _formatDate(DateTime value) {
    final y = value.year.toString().padLeft(4, '0');
    final m = value.month.toString().padLeft(2, '0');
    final d = value.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _UserEditorDialog extends StatefulWidget {
  const _UserEditorDialog({this.user, required this.devices});

  final UserAccount? user;
  final List<ServerDevice> devices;

  @override
  State<_UserEditorDialog> createState() => _UserEditorDialogState();
}

class _UserEditorDialogState extends State<_UserEditorDialog> {
  late final TextEditingController _usernameController;
  final _passwordController = TextEditingController();
  final Map<String, Set<String>> _selected = {};
  String? _error;

  bool get _editing => widget.user != null;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController(
      text: widget.user?.username ?? '',
    );
    final user = widget.user;
    if (user != null) {
      if (user.grants.isNotEmpty) {
        for (final grant in user.grants) {
          if (grant.deviceId.isEmpty || grant.deviceId == '*') continue;
          _selected[grant.deviceId] = grant.capabilities.toSet();
        }
      } else {
        for (final deviceId in user.deviceIds) {
          _selected[deviceId] = perms.workbenchCapabilities.toSet();
        }
      }
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  List<ServerDevice> get _devices {
    final byId = <String, ServerDevice>{
      for (final device in widget.devices) device.id: device,
    };
    for (final id in _selected.keys) {
      byId.putIfAbsent(
        id,
        () => ServerDevice(
          id: id,
          name: id,
          hostname: '',
          os: '',
          arch: '',
          online: false,
          forwardPolicy: '',
          lanIPs: const [],
          capabilities: const DeviceCapabilities(),
        ),
      );
    }
    final list = byId.values.toList(growable: false);
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  void _toggleDevice(ServerDevice device, bool enabled) {
    setState(() {
      if (enabled) {
        _selected[device.id] = {'device.view'};
      } else {
        _selected.remove(device.id);
      }
      _error = null;
    });
  }

  void _toggleCapability(String deviceId, String capability) {
    if (capability == 'device.view') return;
    setState(() {
      final caps = _selected[deviceId] ?? <String>{'device.view'};
      if (caps.contains(capability)) {
        caps.remove(capability);
      } else {
        caps.add(capability);
        caps.add('device.view');
      }
      _selected[deviceId] = caps;
    });
  }

  void _selectAll(String deviceId) {
    setState(() => _selected[deviceId] = perms.workbenchCapabilities.toSet());
  }

  void _selectViewOnly(String deviceId) {
    setState(() => _selected[deviceId] = {'device.view'});
  }

  void _save() {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (username.isEmpty) {
      setState(() => _error = '请输入用户名');
      return;
    }
    if (!_editing && password.isEmpty) {
      setState(() => _error = '请输入密码');
      return;
    }
    final grants = <DeviceGrant>[];
    for (final device in _devices) {
      final caps = _selected[device.id];
      if (caps == null) continue;
      final normalized = caps.toSet();
      normalized.add('device.view');
      final list = normalized.toList(growable: false)..sort();
      grants.add(DeviceGrant(deviceId: device.id, capabilities: list));
    }
    grants.sort((a, b) => a.deviceId.compareTo(b.deviceId));
    Navigator.of(context).pop(
      UserDraft(
        username: username,
        password: password,
        role: 'operator',
        grants: grants,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final devices = _devices;
    final height = MediaQuery.sizeOf(context).height;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 640, maxHeight: height * 0.86),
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
                          _editing ? '编辑用户' : '新建用户',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _editing && widget.user!.isOwner
                              ? 'Owner 拥有全部设备与能力'
                              : '按设备勾选可用能力',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null) ...[
                      InlineError(message: _error!),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      controller: _usernameController,
                      enabled: !_editing,
                      decoration: const InputDecoration(labelText: '用户名'),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordController,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: _editing ? '新密码（留空保持不变）' : '密码',
                      ),
                      textInputAction: TextInputAction.done,
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Text(
                          '设备与权限',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        const Spacer(),
                        if (devices.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() {
                              _selected.clear();
                              for (final device in devices) {
                                _selected[device.id] = perms
                                    .workbenchCapabilities
                                    .toSet();
                              }
                            }),
                            child: const Text('全部设备 · 全部能力'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (devices.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.45,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          '服务器上还没有设备。先在设备页刷新，或通过节点注册后再分配权限。',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (final device in devices) ...[
                        _DeviceGrantTile(
                          device: device,
                          selected: _selected[device.id],
                          onToggle: (enabled) => _toggleDevice(device, enabled),
                          onToggleCapability: (capability) =>
                              _toggleCapability(device.id, capability),
                          onSelectAll: () => _selectAll(device.id),
                          onViewOnly: () => _selectViewOnly(device.id),
                        ),
                        const SizedBox(height: 10),
                      ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _save,
                    child: Text(_editing ? '保存修改' : '创建用户'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeviceGrantTile extends StatelessWidget {
  const _DeviceGrantTile({
    required this.device,
    required this.selected,
    required this.onToggle,
    required this.onToggleCapability,
    required this.onSelectAll,
    required this.onViewOnly,
  });

  final ServerDevice device;
  final Set<String>? selected;
  final ValueChanged<bool> onToggle;
  final ValueChanged<String> onToggleCapability;
  final VoidCallback onSelectAll;
  final VoidCallback onViewOnly;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = selected != null;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(
          alpha: enabled ? 0.55 : 0.28,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: enabled
              ? scheme.primary.withValues(alpha: 0.45)
              : scheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => onToggle(!enabled),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: Row(
                children: [
                  Checkbox(
                    value: enabled,
                    onChanged: (value) => onToggle(value == true),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          device.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        Text(
                          '${device.platformAndArch}${device.online ? ' · 在线' : ''}',
                          style: TextStyle(
                            fontSize: 11,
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
          if (enabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final capability in perms.workbenchCapabilities)
                        FilterChip(
                          label: Text(perms.capabilityLabel(capability)),
                          selected: selected!.contains(capability),
                          onSelected: capability == 'device.view'
                              ? null
                              : (_) => onToggleCapability(capability),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      TextButton(
                        onPressed: onSelectAll,
                        child: const Text('全部能力'),
                      ),
                      TextButton(
                        onPressed: onViewOnly,
                        child: const Text('仅查看'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
