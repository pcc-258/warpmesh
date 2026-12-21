import 'dart:typed_data';

import 'package:url_launcher/url_launcher.dart';

Future<String> installUpdate({
  required String name,
  required Uint8List bytes,
  required Uri releasePage,
}) async {
  final ok = await launchUrl(releasePage, mode: LaunchMode.externalApplication);
  return ok ? '已打开 GitHub Releases 页面' : '打开 Release 页面失败';
}
