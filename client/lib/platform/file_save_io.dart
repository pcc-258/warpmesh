import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

Future<String> saveDownloadedFile(String name, Uint8List bytes) async {
  Directory? directory;
  try {
    directory = await getDownloadsDirectory();
  } catch (_) {}
  directory ??= await getApplicationDocumentsDirectory();
  final safeName = name.replaceAll(RegExp(r'[/\\]'), '_');
  if (Platform.isAndroid) {
    try {
      final tempDir = await getTemporaryDirectory();
      final temp = File('${tempDir.path}${Platform.pathSeparator}$safeName');
      await temp.writeAsBytes(bytes, flush: true);
      final saved = await const MethodChannel('com.pcc258.warpmesh_workbench/updater')
          .invokeMethod<String>('saveDownload', {'path': temp.path, 'name': safeName});
      try { await temp.delete(); } catch (_) {}
      if (saved != null && saved.isNotEmpty) return saved;
    } catch (_) {
      // Fall through to the app-scoped directory if MediaStore is unavailable.
    }
  }
  File target = File('${directory.path}${Platform.pathSeparator}$safeName');
  if (await target.exists()) {
    final dot = safeName.lastIndexOf('.');
    final base = dot > 0 ? safeName.substring(0, dot) : safeName;
    final ext = dot > 0 ? safeName.substring(dot) : '';
    var index = 1;
    while (await target.exists()) {
      target = File(
        '${directory.path}${Platform.pathSeparator}$base-$index$ext',
      );
      index++;
    }
  }
  await target.writeAsBytes(bytes, flush: true);
  return target.path;
}
