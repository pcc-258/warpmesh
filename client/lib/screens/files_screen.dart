import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/app_controller.dart';
import '../core/files_client.dart';
import '../core/models.dart';
import '../platform/file_save.dart';
import '../widgets/device_glyph.dart';
import '../widgets/ui.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({
    super.key,
    required this.controller,
    required this.device,
  });

  final AppController controller;
  final ServerDevice device;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  late final FilesClient _client;
  final Set<String> _downloading = {};
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _client = FilesClient(
      api: widget.controller.api,
      deviceId: widget.device.id,
      e2eeKey: widget.device.capabilities.e2eeKey,
      onChanged: _onChanged,
    );
    _client.connect();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _download(RemoteFileEntry entry) async {
    if (_downloading.contains(entry.path)) return;
    setState(() => _downloading.add(entry.path));
    try {
      final bytes = await _client.download(entry.path);
      final saved = await saveDownloadedFile(entry.name, bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已下载：$saved')));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('文件下载失败')));
    } finally {
      if (mounted) setState(() => _downloading.remove(entry.path));
    }
  }

  Future<void> _pickAndUpload() async {
    final dir = _client.currentPath;
    if (_uploading || dir == null || dir.isEmpty) return;
    try {
      final file = await FilePicker.pickFile();
      if (file == null) return;
      final bytes = await file.readAsBytes();
      setState(() => _uploading = true);
      await _client.upload(dir, file.name, bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已上传：${file.name}（${bytes.length} B）')));
      if (_client.connected) {
        _client.refresh();
      } else {
        await _client.connect();
        if (_client.connected) _client.list(dir);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('文件上传失败')));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _goUp() {
    final current = _client.currentPath;
    if (current == null || current.isEmpty) return;
    final parent = _parentPath(current);
    if (parent != null) _client.list(parent);
  }

  String? _parentPath(String path) {
    var trimmed = path;
    while (trimmed.length > 1 &&
        (trimmed.endsWith('/') || trimmed.endsWith('\\'))) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    final slash = trimmed.lastIndexOf('/');
    final backslash = trimmed.lastIndexOf('\\');
    final index = slash > backslash ? slash : backslash;
    if (index <= 0) return null;
    if (index == 2 && trimmed.length > 2 && trimmed[1] == ':') {
      return trimmed.substring(0, 3);
    }
    return trimmed.substring(0, index);
  }

  @override
  void dispose() {
    _client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = _client.currentPath;
    final canGoUp = current != null && _parentPath(current) != null;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            DeviceGlyph(device: widget.device, size: 32),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '文件',
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '上传文件到当前目录',
            onPressed: (_client.connected && !_uploading && (current ?? '').isNotEmpty) ? _pickAndUpload : null,
            icon: _uploading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.upload_file_rounded),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: _client.connected ? _client.refresh : _client.connect,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_client.error != null && _client.error!.isNotEmpty) ...[
                    InlineError(message: _client.error!),
                    const SizedBox(height: 10),
                  ],
                  if (_client.roots.isNotEmpty)
                    SizedBox(
                      height: 40,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _client.roots.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final root = _client.roots[index];
                          final selected = current == root.path;
                          return ChoiceChip(
                            label: Text(
                              root.name.isEmpty ? root.path : root.name,
                            ),
                            selected: selected,
                            onSelected: (_) => _client.list(root.path),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 10),
                  SurfaceCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    radius: 16,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '上一级',
                          onPressed: canGoUp ? _goUp : null,
                          icon: const Icon(
                            Icons.arrow_upward_rounded,
                            size: 19,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: SelectableText(
                            current ?? '正在读取目录…',
                            maxLines: 2,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontFamily: 'monospace',
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        if (_client.loading)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: SurfaceCard(
                      padding: EdgeInsets.zero,
                      radius: 18,
                      child: _client.connecting && _client.entries.isEmpty
                          ? const Center(child: CircularProgressIndicator())
                          : _client.entries.isEmpty
                          ? EmptyState(
                              icon: Icons.folder_open_rounded,
                              title: _client.connected ? '这个目录是空的' : '正在连接文件会话',
                              description: _client.connected
                                  ? '选择其他根目录，或返回上一级。'
                                  : '请等待设备响应。',
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              itemCount: _client.entries.length,
                              separatorBuilder: (context, index) => Divider(
                                height: 1,
                                color: scheme.outlineVariant.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              itemBuilder: (context, index) {
                                final entry = _client.entries[index];
                                final downloading = _downloading.contains(
                                  entry.path,
                                );
                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    entry.isDir
                                        ? Icons.folder_rounded
                                        : Icons.insert_drive_file_outlined,
                                    color: entry.isDir
                                        ? const Color(0xFFF59E0B)
                                        : scheme.onSurfaceVariant,
                                  ),
                                  title: Text(
                                    entry.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  subtitle: entry.isDir
                                      ? null
                                      : Text(
                                          _formatSize(entry.size),
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                  trailing: entry.isDir
                                      ? Icon(
                                          Icons.chevron_right_rounded,
                                          color: scheme.onSurfaceVariant,
                                        )
                                      : downloading
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : IconButton(
                                          tooltip: '下载',
                                          onPressed: () => _download(entry),
                                          icon: const Icon(
                                            Icons.download_rounded,
                                            size: 20,
                                          ),
                                        ),
                                  onTap: entry.isDir
                                      ? () => _client.list(entry.path)
                                      : () => _download(entry),
                                );
                              },
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
