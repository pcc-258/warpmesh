import 'dart:convert';
import 'dart:js_interop';

import '../core/host_bridge_types.dart';

@JS('warpmeshHostRequest')
external JSPromise<JSString> _hostRequest(JSString action, JSString payload);

@JS('__warpmeshHostAvailable')
external JSBoolean? get _hostAvailable;

bool get hostBridgeSupported {
  try {
    return _hostAvailable?.toDart ?? false;
  } catch (_) {
    return false;
  }
}

Future<Map<String, dynamic>> _call(
  String action, [
  Map<String, dynamic>? payload,
]) async {
  if (!hostBridgeSupported) {
    return {'ok': false, 'error': '当前环境不支持本机节点控制'};
  }
  try {
    final raw = await _hostRequest(
      action.toJS,
      jsonEncode(payload ?? <String, dynamic>{}).toJS,
    ).toDart;
    final decoded = jsonDecode(raw.toDart);
    if (decoded is Map<String, dynamic>) return decoded;
    return {'ok': false, 'error': '本机桥接返回格式异常'};
  } catch (_) {
    return {'ok': false, 'error': '本机桥接调用失败'};
  }
}

Future<HostStatus?> hostStatus() async {
  final result = await _call('status');
  if (result['ok'] != true) return null;
  return HostStatus.fromMap(result);
}

Future<HostActionResult> hostRegister({
  required String server,
  required String code,
  required String name,
}) async {
  final result = await _call('register', {
    'server': server,
    'code': code,
    'name': name,
  });
  return HostActionResult.fromMap(result);
}

Future<HostActionResult> hostStart() async {
  final result = await _call('start');
  return HostActionResult.fromMap(result);
}

Future<HostActionResult> hostStop() async {
  final result = await _call('stop');
  return HostActionResult.fromMap(result);
}

Future<String> hostLogs() async {
  final result = await _call('logs');
  return (result['log'] as String?) ?? '';
}
