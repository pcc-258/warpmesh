import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

Future<String> saveDownloadedFile(String name, Uint8List bytes) async {
  Directory? directory;
  try {
    directory = await getDownloadsDirectory();
  } catch (_) {}
  directory ??= await getApplicationDocumentsDirectory();
  final safeName = name.replaceAll(RegExp(r'[/\\]'), '_');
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
