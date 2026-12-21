import '../core/host_bridge_types.dart';

bool get hostBridgeSupported => false;

Future<HostStatus?> hostStatus() async => null;

Future<HostActionResult> hostRegister({
  required String server,
  required String code,
  required String name,
}) async {
  return const HostActionResult(ok: false, error: '本机节点注册仅在 macOS 客户端可用');
}

Future<HostActionResult> hostStart() async {
  return const HostActionResult(ok: false, error: '本机节点启动仅在 macOS 客户端可用');
}

Future<HostActionResult> hostStop() async {
  return const HostActionResult(ok: false, error: '本机节点停止仅在 macOS 客户端可用');
}

Future<String> hostLogs() async => '';
