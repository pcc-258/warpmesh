class DeviceCapabilities {
  const DeviceCapabilities({
    this.terminal = false,
    this.files = false,
    this.desktop = false,
    this.agents = false,
    this.screenMedia = false,
    this.browser = false,
    this.media = false,
    this.desktopHint,
    this.agentsHint,
    this.screenMediaHint,
    this.e2eeKey,
  });

  final bool terminal;
  final bool files;
  final bool desktop;
  final bool agents;
  final bool screenMedia;
  final bool browser;
  final bool media;
  final String? desktopHint;
  final String? agentsHint;
  final String? screenMediaHint;
  final String? e2eeKey;

  factory DeviceCapabilities.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const DeviceCapabilities();
    return DeviceCapabilities(
      terminal: json['terminal'] == true,
      files: json['files'] == true,
      desktop: json['desktop'] == true,
      agents: json['agents'] == true,
      screenMedia: json['screenMedia'] == true,
      browser: json['browser'] == true,
      media: json['media'] == true,
      desktopHint: json['desktopHint'] as String?,
      agentsHint: json['agentsHint'] as String?,
      screenMediaHint: json['screenMediaHint'] as String?,
      e2eeKey: json['e2eeKey'] as String?,
    );
  }
}

class ServerDevice {
  const ServerDevice({
    required this.id,
    required this.name,
    required this.hostname,
    required this.os,
    required this.arch,
    required this.online,
    required this.forwardPolicy,
    required this.lanIPs,
    required this.capabilities,
    this.version = '',
    this.group = '',
    this.lastSeen,
  });

  final String id;
  final String name;
  final String hostname;
  final String os;
  final String arch;
  final bool online;
  final String forwardPolicy;
  final List<String> lanIPs;
  final DeviceCapabilities capabilities;
  final String version;
  final String group;
  final DateTime? lastSeen;

  factory ServerDevice.fromJson(Map<String, dynamic> json) {
    final rawIps = json['lanIPs'];
    final ips = rawIps is List
        ? rawIps.whereType<String>().toList(growable: false)
        : const <String>[];
    DateTime? lastSeen;
    final rawLastSeen = json['lastSeen'] as String?;
    if (rawLastSeen != null && rawLastSeen.isNotEmpty) {
      final parsed = DateTime.tryParse(rawLastSeen)?.toLocal();
      if (parsed != null && parsed.year > 1) lastSeen = parsed;
    }
    return ServerDevice(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? json['name'] as String
          : (json['hostname'] as String? ?? '未命名设备'),
      hostname: (json['hostname'] as String?) ?? '',
      os: (json['os'] as String?) ?? '',
      arch: (json['arch'] as String?) ?? '',
      online: json['online'] == true,
      forwardPolicy: (json['forwardPolicy'] as String?) ?? '',
      lanIPs: ips,
      capabilities: DeviceCapabilities.fromJson(
        json['capabilities'] as Map<String, dynamic>?,
      ),
      version: (json['version'] as String?) ?? '',
      group: (json['group'] as String?) ?? '',
      lastSeen: lastSeen,
    );
  }

  String get platformLabel {
    switch (os.toLowerCase()) {
      case 'darwin':
        return 'macOS';
      case 'windows':
        return 'Windows';
      case 'linux':
        return 'Linux';
      case 'android':
        return 'Android';
      default:
        return os.isEmpty ? '未知系统' : os;
    }
  }

  String get architectureLabel {
    switch (arch.toLowerCase()) {
      case 'amd64':
        return 'x64';
      case 'arm64':
        return 'ARM64';
      default:
        return arch;
    }
  }

  String get platformAndArch {
    if (arch.isEmpty) return platformLabel;
    return '$platformLabel · $architectureLabel';
  }

  String get lastSeenLabel {
    final seen = lastSeen;
    if (seen == null) return '从未上线';
    final diff = DateTime.now().difference(seen);
    if (diff.inSeconds < 60) return '刚刚在线';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    final y = seen.year.toString().padLeft(4, '0');
    final m = seen.month.toString().padLeft(2, '0');
    final d = seen.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  List<String> get capabilityLabels {
    final labels = <String>[];
    if (capabilities.terminal) labels.add('终端');
    if (capabilities.agents) labels.add('Agent');
    if (capabilities.screenMedia) {
      labels.add('原生桌面');
    } else if (capabilities.desktop) {
      labels.add('VNC 桌面');
    }
    if (capabilities.files) labels.add('文件');
    if (capabilities.screenMedia) labels.add('远程控制');
    return labels;
  }
}

class AgentInfo {
  const AgentInfo({
    required this.id,
    required this.name,
    required this.kind,
    required this.available,
    this.hint,
  });

  final String id;
  final String name;
  final String kind;
  final bool available;
  final String? hint;

  factory AgentInfo.fromJson(Map<String, dynamic> json) {
    return AgentInfo(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      kind: (json['kind'] as String?) ?? 'pty',
      available: json['available'] == true,
      hint: json['hint'] as String?,
    );
  }
}

class LoginResult {
  const LoginResult({
    required this.token,
    required this.username,
    required this.role,
  });

  final String token;
  final String username;
  final String role;

  factory LoginResult.fromJson(Map<String, dynamic> json) {
    return LoginResult(
      token: (json['token'] as String?) ?? '',
      username: (json['username'] as String?) ?? '',
      role: (json['role'] as String?) ?? '',
    );
  }
}

class StoredSession {
  const StoredSession({
    required this.serverUrl,
    required this.token,
    required this.username,
    required this.role,
    required this.themeMode,
  });

  final String serverUrl;
  final String token;
  final String username;
  final String role;
  final String themeMode;
}

class DeviceGrant {
  const DeviceGrant({required this.deviceId, required this.capabilities});

  final String deviceId;
  final List<String> capabilities;

  factory DeviceGrant.fromJson(Map<String, dynamic> json) {
    final caps = json['capabilities'];
    return DeviceGrant(
      deviceId: (json['deviceId'] as String?) ?? '',
      capabilities: caps is List
          ? caps.whereType<String>().toList(growable: false)
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'capabilities': capabilities,
  };
}

class UserAccount {
  const UserAccount({
    required this.id,
    required this.username,
    required this.role,
    required this.deviceIds,
    required this.grants,
    this.expiresAt,
    this.createdAt,
  });

  final int id;
  final String username;
  final String role;
  final List<String> deviceIds;
  final List<DeviceGrant> grants;
  final DateTime? expiresAt;
  final DateTime? createdAt;

  bool get isOwner => role == 'admin';

  factory UserAccount.fromJson(Map<String, dynamic> json) {
    final rawDevices = json['deviceIds'];
    final rawGrants = json['grants'];
    DateTime? parseTime(dynamic raw) {
      if (raw is! String || raw.isEmpty) return null;
      final parsed = DateTime.tryParse(raw)?.toLocal();
      if (parsed == null || parsed.year <= 1) return null;
      return parsed;
    }

    return UserAccount(
      id: (json['id'] as num?)?.toInt() ?? 0,
      username: (json['username'] as String?) ?? '',
      role: (json['role'] as String?) ?? 'operator',
      deviceIds: rawDevices is List
          ? rawDevices.whereType<String>().toList(growable: false)
          : const [],
      grants: rawGrants is List
          ? rawGrants
                .whereType<Map<String, dynamic>>()
                .map(DeviceGrant.fromJson)
                .toList(growable: false)
          : const [],
      expiresAt: parseTime(json['expiresAt']),
      createdAt: parseTime(json['createdAt']),
    );
  }
}

class UserDraft {
  const UserDraft({
    required this.username,
    required this.password,
    required this.role,
    required this.grants,
  });

  final String username;
  final String password;
  final String role;
  final List<DeviceGrant> grants;
}

class RemoteFileEntry {
  const RemoteFileEntry({
    required this.name,
    required this.path,
    required this.isDir,
    required this.size,
    this.modTime,
  });

  final String name;
  final String path;
  final bool isDir;
  final int size;
  final DateTime? modTime;

  factory RemoteFileEntry.fromJson(Map<String, dynamic> json) {
    final rawSize = json['size'];
    final rawMod = json['modTime'] as String?;
    return RemoteFileEntry(
      name: (json['name'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      isDir: json['isDir'] == true,
      size: rawSize is num ? rawSize.toInt() : 0,
      modTime: rawMod == null || rawMod.isEmpty
          ? null
          : DateTime.tryParse(rawMod)?.toLocal(),
    );
  }
}

class InviteInfo {
  const InviteInfo({required this.code, required this.name, this.expiresAt});

  final String code;
  final String name;
  final DateTime? expiresAt;

  factory InviteInfo.fromJson(Map<String, dynamic> json) {
    final raw = json['expiresAt'] as String?;
    return InviteInfo(
      code: (json['code'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      expiresAt: raw == null || raw.isEmpty
          ? null
          : DateTime.tryParse(raw)?.toLocal(),
    );
  }
}
