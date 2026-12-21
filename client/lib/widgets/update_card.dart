import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_controller.dart';
import '../core/update_service.dart';
import 'ui.dart';

class UpdateCard extends StatefulWidget {
  const UpdateCard({super.key, required this.controller});

  final AppController controller;

  @override
  State<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends State<UpdateCard> {
  late final UpdateService _service;
  String _currentVersion = '';
  bool _checking = false;
  bool _downloading = false;
  double? _progress;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _service = UpdateService(baseUrl: widget.controller.serverUrl);
    _service.currentVersion().then((value) {
      if (mounted) setState(() => _currentVersion = value);
    });
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || _downloading) return;
    setState(() {
      _checking = true;
      _error = null;
      _status = null;
    });
    try {
      final result = await _service.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _currentVersion = result.currentVersion;
        _checking = false;
      });
      if (!result.hasUpdate) {
        setState(() => _status = '当前已是最新版本（v${result.currentVersion}）');
        return;
      }
      final confirmed = await _showReleaseDialog(result);
      if (confirmed == true && mounted) await _downloadAndInstall(result);
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = '检查更新失败，请检查网络后重试';
      });
    }
  }

  Future<bool?> _showReleaseDialog(UpdateCheckResult result) {
    final scheme = Theme.of(context).colorScheme;
    final asset = result.asset;
    final release = result.latest;
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('发现新版本 ${release.tagName}'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '当前版本：v${result.currentVersion} → ${release.tagName}',
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                if (release.body.trim().isNotEmpty) ...[
                  SelectableText(
                    release.body.trim(),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (asset != null)
                  Text(
                    '安装包：${asset.name} · ${_formatSize(asset.size)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  Text(
                    kIsWeb
                        ? 'Web 版本将打开 GitHub Releases 页面下载。'
                        : '当前平台在 Release 中没有找到安装包，将打开 GitHub Releases 页面。',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(kIsWeb || asset == null ? '打开 Releases' : '下载并安装'),
          ),
        ],
      ),
    );
  }

  Future<void> _downloadAndInstall(UpdateCheckResult result) async {
    final release = result.latest;
    if (kIsWeb) {
      final ok = await launchUrl(
        release.htmlUrl,
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) return;
      setState(
        () => _status = ok ? '已打开 GitHub Releases 页面' : '打开 Release 页面失败',
      );
      return;
    }
    final asset = result.asset;
    if (asset == null) {
      final ok = await launchUrl(
        release.htmlUrl,
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) return;
      setState(
        () => _status = ok ? '已打开 GitHub Releases 页面' : '打开 Release 页面失败',
      );
      return;
    }
    setState(() {
      _downloading = true;
      _progress = 0;
      _error = null;
      _status = '正在下载 ${asset.name}…';
    });
    try {
      final bytes = await _service.downloadAsset(
        asset,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      if (!mounted) return;
      setState(() => _status = '下载完成，正在安装…');
      final message = await _service.installDownloaded(
        name: asset.name,
        bytes: bytes,
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = null;
        _status = message;
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = null;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = null;
        _error = '更新失败，请重试或前往 GitHub Releases 手动下载';
      });
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.system_update_alt_rounded,
                  color: scheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '软件更新',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '当前版本 ${_currentVersion.isEmpty ? '…' : 'v$_currentVersion'} · 更新源 GitHub Releases（${UpdateService.repository}）',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: _checking || _downloading ? null : _check,
                icon: _checking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 17),
                label: Text(_checking ? '检查中…' : '检查更新'),
              ),
            ],
          ),
          if (_downloading) ...[
            const SizedBox(height: 14),
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 6),
            Text(
              _status ?? '正在下载…',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ] else if (_error != null) ...[
            const SizedBox(height: 12),
            InlineError(message: _error!),
          ] else if (_status != null) ...[
            const SizedBox(height: 12),
            Text(
              _status!,
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}
