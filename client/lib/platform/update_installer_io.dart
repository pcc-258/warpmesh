import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _updaterChannel = MethodChannel('com.pcc258.warpmesh_workbench/updater');

Future<String> installUpdate({
  required String name,
  required Uint8List bytes,
  required Uri releasePage,
}) async {
  final safeName = name.replaceAll(RegExp(r'[/\\]'), '_');
  if (Platform.isAndroid) {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}${Platform.pathSeparator}$safeName');
    await file.writeAsBytes(bytes, flush: true);
    try {
      final result = await _updaterChannel.invokeMethod<String>('installApk', {
        'path': file.path,
      });
      if (result == 'permission') {
        return '已打开系统“安装未知应用”授权页，允许后再次点击更新';
      }
      if (result == 'launched') {
        return '已打开系统安装器，请确认安装';
      }
      return '已开始安装';
    } on PlatformException catch (e) {
      return '启动安装器失败：${e.message ?? e.code}';
    }
  }
  Directory? dir;
  try {
    dir = await getDownloadsDirectory();
  } catch (_) {}
  dir ??= await getApplicationDocumentsDirectory();
  final file = File('${dir.path}${Platform.pathSeparator}$safeName');
  await file.writeAsBytes(bytes, flush: true);
  try {
    if (Platform.isMacOS) {
      await Process.run('open', [file.path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer.exe', [file.path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [file.path]);
    }
  } catch (_) {}
  return '已下载到：${file.path}';
}
