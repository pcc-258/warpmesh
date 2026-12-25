import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../platform/update_installer.dart';

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  final String name;
  final Uri downloadUrl;
  final int size;

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) {
    final rawSize = json['size'];
    return ReleaseAsset(
      name: (json['name'] as String?) ?? '',
      downloadUrl: Uri.parse((json['browser_download_url'] as String?) ?? ''),
      size: rawSize is num ? rawSize.toInt() : 0,
    );
  }
}

class LatestRelease {
  const LatestRelease({
    required this.tagName,
    required this.name,
    required this.body,
    required this.htmlUrl,
    required this.assets,
  });

  final String tagName;
  final String name;
  final String body;
  final Uri htmlUrl;
  final List<ReleaseAsset> assets;

  factory LatestRelease.fromJson(Map<String, dynamic> json) {
    final rawAssets = json['assets'];
    return LatestRelease(
      tagName: (json['tag_name'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      body: (json['body'] as String?) ?? '',
      htmlUrl: Uri.parse((json['html_url'] as String?) ?? ''),
      assets: rawAssets is List
          ? rawAssets
                .whereType<Map<String, dynamic>>()
                .map(ReleaseAsset.fromJson)
                .toList(growable: false)
          : const [],
    );
  }

  ReleaseAsset? assetForCurrentPlatform({String? androidAbi}) {
    if (kIsWeb) return null;
    String key;
    final extensions = <String>[];
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        key = 'android';
        extensions.addAll(['.apk']);
      case TargetPlatform.windows:
        key = 'windows';
        extensions.addAll(['.exe', '.msi', '.zip']);
      case TargetPlatform.macOS:
        key = 'macos';
        extensions.addAll(['.dmg', '.zip']);
      case TargetPlatform.linux:
        key = 'linux';
        extensions.addAll(['.appimage', '.tar.gz', '.zip']);
      case TargetPlatform.iOS:
      case TargetPlatform.fuchsia:
        return null;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      ReleaseAsset? universal;
      final apks = assets.where((a) {
        final lower = a.name.toLowerCase();
        return lower.contains('android') && lower.endsWith('.apk');
      }).toList(growable: false);
      if (androidAbi != null && androidAbi.isNotEmpty) {
        final abi = androidAbi.toLowerCase();
        for (final asset in apks) {
          if (asset.name.toLowerCase().contains(abi)) return asset;
        }
      }
      for (final asset in apks) {
        if (asset.name.toLowerCase() == 'warpmesh-workbench-android.apk') {
          universal = asset;
          break;
        }
      }
      if (universal != null) return universal;
      if (apks.isNotEmpty) return apks.first;
      return null;
    }
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (lower.contains(key) && extensions.any(lower.endsWith)) return asset;
    }
    return null;
  }

  ReleaseAsset? checksumAssetFor(ReleaseAsset asset) {
    final wanted = '${asset.name}.sha256'.toLowerCase();
    for (final candidate in assets) {
      if (candidate.name.toLowerCase() == wanted) return candidate;
    }
    return null;
  }

  Future<String?> androidAbi() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await const MethodChannel('com.pcc258.warpmesh_workbench/updater').invokeMethod<String>('abi');
    } catch (_) {
      return null;
    }
  }
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.latest,
    required this.hasUpdate,
    this.asset,
  });

  final String currentVersion;
  final LatestRelease latest;
  final bool hasUpdate;
  final ReleaseAsset? asset;
}

class UpdateService {
  UpdateService({required this.baseUrl, http.Client? client})
    : _client = client ?? http.Client();

  static const releasesPageUrl =
      'https://github.com/pcc-258/warpmesh/releases/latest';
  static const repository = 'pcc-258/warpmesh';

  final String baseUrl;
  final http.Client _client;

  Uri get _releaseEndpoint {
    final base = baseUrl.trim().isEmpty
        ? 'https://warpmesh.duckdns.org'
        : baseUrl.trim();
    return Uri.parse(
      '${base.replaceAll(RegExp(r'/+$'), '')}/api/latest-release',
    );
  }

  Future<String> currentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  Future<String?> androidAbi() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await const MethodChannel('com.pcc258.warpmesh_workbench/updater').invokeMethod<String>('abi');
    } catch (_) {
      return null;
    }
  }

  Future<LatestRelease> fetchLatestRelease() async {
    final response = await _client
        .get(
          _releaseEndpoint,
          headers: {
            'Accept': 'application/json',
            'User-Agent': 'warpmesh-workbench',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 404) {
      throw const UpdateException('尚无 GitHub Release，请在打标签并发布 Release 后再检查');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.statusCode == 403) {
        throw const UpdateException('更新服务暂时不可用，请稍后重试');
      }
      throw UpdateException('检查更新失败（${response.statusCode}）');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const UpdateException('Release 数据格式无效');
    }
    return LatestRelease.fromJson(decoded);
  }

  Future<UpdateCheckResult> checkForUpdate() async {
    final current = await currentVersion();
    final latest = await fetchLatestRelease();
    final hasUpdate = compareVersions(latest.tagName, current) > 0;
    final abi = await androidAbi();
    return UpdateCheckResult(
      currentVersion: current,
      latest: latest,
      hasUpdate: hasUpdate,
      asset: latest.assetForCurrentPlatform(androidAbi: abi),
    );
  }

  Future<Uint8List> downloadAsset(
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
  }) async {
    final request = http.Request('GET', asset.downloadUrl);
    request.headers['User-Agent'] = 'warpmesh-workbench';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw UpdateException('下载更新失败（${response.statusCode}）');
    }
    final total = response.contentLength ?? asset.size;
    final builder = BytesBuilder(copy: false);
    var received = 0;
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 60),
    )) {
      builder.add(chunk);
      received += chunk.length;
      if (onProgress != null && total > 0) {
        onProgress(received / total);
      }
    }
    final bytes = builder.takeBytes();
    await _verifyChecksum(asset, bytes);
    return bytes;
  }

  Future<void> _verifyChecksum(ReleaseAsset asset, Uint8List bytes) async {
    final checksumUrl = Uri.parse('${asset.downloadUrl.toString()}.sha256');
    final response = await _client
        .get(checksumUrl, headers: {'User-Agent': 'warpmesh-workbench'})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) return;
    final match = RegExp(r'([0-9a-fA-F]{64})').firstMatch(response.body);
    if (match == null) return;
    final expected = match.group(1)!.toLowerCase();
    final digest = await Sha256().hash(bytes);
    final actual = digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    if (actual != expected) {
      throw const UpdateException('更新包 SHA-256 校验失败，已取消安装');
    }
  }

  Future<String> installDownloaded({
    required String name,
    required Uint8List bytes,
  }) {
    return installUpdate(
      name: name,
      bytes: bytes,
      releasePage: Uri.parse(releasesPageUrl),
    );
  }

  void dispose() => _client.close();
}

int compareVersions(String a, String b) {
  List<int> parts(String value) {
    var v = value.trim();
    if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
    final main = v.split('-').first.split('+').first;
    return main
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList(growable: false);
  }

  final left = parts(a);
  final right = parts(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l > r ? 1 : -1;
  }
  return 0;
}
