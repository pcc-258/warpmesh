class HostStatus {
  const HostStatus({
    required this.registered,
    required this.running,
    required this.pid,
    required this.deviceId,
    required this.server,
    required this.name,
    required this.binaryExists,
    required this.log,
  });

  final bool registered;
  final bool running;
  final int pid;
  final String deviceId;
  final String server;
  final String name;
  final bool binaryExists;
  final String log;

  factory HostStatus.fromMap(Map<String, dynamic> map) {
    final rawPid = map['pid'];
    return HostStatus(
      registered: map['registered'] == true,
      running: map['running'] == true,
      pid: rawPid is num ? rawPid.toInt() : 0,
      deviceId: (map['deviceId'] as String?) ?? '',
      server: (map['server'] as String?) ?? 'https://warpmesh.duckdns.org',
      name: (map['name'] as String?) ?? 'MacBook',
      binaryExists: map['binaryExists'] == true,
      log: (map['log'] as String?) ?? '',
    );
  }
}

class HostActionResult {
  const HostActionResult({
    required this.ok,
    this.error,
    this.status,
    this.message,
  });

  final bool ok;
  final String? error;
  final HostStatus? status;
  final String? message;

  factory HostActionResult.fromMap(Map<String, dynamic> map) {
    final ok = map['ok'] == true;
    return HostActionResult(
      ok: ok,
      error: ok ? null : ((map['error'] as String?) ?? '本机节点操作失败'),
      status: ok ? HostStatus.fromMap(map) : null,
      message: ok ? '操作完成' : null,
    );
  }
}
