import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/utils/show_blurred_dialog.dart';
import 'gamepad_console.dart';
import 'gamepad_file_browser.dart';
import 'gamepad_focus.dart';
import 'suwayomi_client.dart';
import 'suwayomi_service.dart';
import 'suwayomi_settings_sections.dart'
    show EmbeddedSettingsBridge, invokeEmbeddedSettingsBridge;
import 'suwayomi_webdav_sync.dart';
import 'xbox_gamepad_service.dart';

Future<String?> _pickDirectory(
  BuildContext context,
  String title,
  String current,
) async {
  final initial = current.isNotEmpty && await Directory(current).exists()
      ? current
      : null;
  if (!context.mounted) return null;
  final path = await pickDirectoryAdaptive(
    context,
    title: title,
    initialDirectory: initial,
  );
  final trimmed = path?.trim() ?? '';
  if (trimmed.isEmpty || p.equals(trimmed, current)) return null;
  return p.normalize(trimmed);
}

Future<bool> _prepareDirectory(String path, ValueChanged<String> notify) async {
  try {
    final dir = await Directory(path).create(recursive: true);
    // Exclusive creation keeps an existing file safe even on a name collision.
    final probe = File(p.join(
      dir.path,
      '.yomihime-${DateTime.now().microsecondsSinceEpoch}.tmp',
    ));
    await probe.create(exclusive: true);
    await probe.delete();
    return true;
  } on FileSystemException {
    notify('无法写入所选目录，请检查权限或选择其他目录');
    return false;
  }
}

Future<void> pickSuwayomiDownloadsDirectory(
  BuildContext context,
  SuwayomiService service,
  ValueChanged<String> notify,
) async {
  const offline = '后端未连接，请连接后再修改下载目录';
  if (!service.status.connected) return notify(offline);
  final client = service.client;
  final selected = await _pickDirectory(
    context,
    '选择下载目录',
    service.effectiveDownloadsPath,
  );
  if (!context.mounted || selected == null) return;
  if (!await _prepareDirectory(selected, notify) || !context.mounted) return;
  if (!service.status.connected) return notify(offline);
  if (client != service.client) return notify('后端已切换，请重新选择目录');
  try {
    await service.updateDownloadSettings(downloadsPath: selected);
    notify(p.equals(service.backendDownloadsPath, selected)
        ? '已更新下载目录'
        : '后端未确认所选目录，请检查下载设置');
  } catch (_) {
    notify('未能确认下载目录更新，请检查后端连接和目录权限');
  }
}

/// Clears backend and local chapter page caches and reports each outcome separately.
@visibleForTesting
Future<String> clearChapterPageCacheWithSummary({
  required bool connected,
  required SuwayomiClient client,
  Future<LocalImageCacheClearResult> Function()? clearLocal,
}) async {
  String backendSummary;
  if (!connected) {
    backendSummary = '后端：未连接（已跳过）';
  } else {
    try {
      final res = await client.execute(
        'mutation { clearCachedImages(input: { cachedPages: true, cachedThumbnails: false }) { cachedPages } }',
      );
      final clearedPages =
          (res['clearCachedImages'] as Map<String, dynamic>?)?['cachedPages'] ==
              true;
      backendSummary =
          clearedPages ? '后端：已清除' : '后端：清除失败（后端未返回 cachedPages=true）';
    } catch (e) {
      backendSummary = '后端：清除失败（$e）';
    }
  }
  final localResult =
      await (clearLocal ?? SuwayomiClient.clearDiskImageCacheDetailed)();
  final localParts = <String>['已清除 ${localResult.removedCount} 个文件'];
  if (localResult.failedCount > 0) {
    localParts.add('失败 ${localResult.failedCount} 个');
  }
  if (localResult.skippedActiveTempCount > 0) {
    localParts.add('跳过写入中临时文件 ${localResult.skippedActiveTempCount} 个');
  }
  final localSummary = '本地：${localParts.join('，')}（已清理内存缓存）';
  return '章节缓存清理结果 — $backendSummary；$localSummary';
}

class SuwayomiDataStoragePage extends StatefulWidget {
  const SuwayomiDataStoragePage({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<SuwayomiDataStoragePage> createState() =>
      _SuwayomiDataStoragePageState();
}

class _SuwayomiDataStoragePageState extends State<SuwayomiDataStoragePage> {
  final _service = SuwayomiService.instance;

  late final TextEditingController _webdavUrl;
  late final TextEditingController _webdavUser;
  late final TextEditingController _webdavPass;
  late final TextEditingController _webdavFolder;
  late List<String> _savedFields;
  List<String> get _webdavValues => [
        _service.webdavUrl,
        _service.webdavUsername,
        _service.webdavPassword,
        _service.webdavFolder
      ];
  bool _obscurePassword = true;

  bool _busy = false;
  bool _scanning = false;
  int _scanId = 0;
  late (String, String) _scannedPaths;
  int _downloadsBytes = 0;
  int _backupsBytes = 0;
  int _imageCacheBytes = 0;

  @override
  void initState() {
    super.initState();
    _savedFields = _webdavValues;
    _webdavUrl = TextEditingController(text: _savedFields[0]);
    _webdavUser = TextEditingController(text: _savedFields[1]);
    _webdavPass = TextEditingController(text: _savedFields[2]);
    _webdavFolder = TextEditingController(text: _savedFields[3]);
    _service.addListener(_onServiceChanged);
    _scanStorageSizes();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    _webdavUrl.dispose();
    _webdavUser.dispose();
    _webdavPass.dispose();
    _webdavFolder.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final values = _webdavValues;
    final controllers = [_webdavUrl, _webdavUser, _webdavPass, _webdavFolder];
    for (final (index, field) in controllers.indexed) {
      if (values[index] != _savedFields[index] && field.text != values[index]) {
        field.text = values[index];
      }
    }
    _savedFields = values;
    if (_scannedPaths != (_activeDownloadsPath, _appDataPath)) {
      _scanStorageSizes();
    }
    setState(() {});
  }

  String get _appDataPath => _service.effectiveAppDataDir;

  Future<void> _changeDataDirectory() => _runAction('修改数据目录失败', () async {
        final selected = await _pickDirectory(context, '选择数据目录', _appDataPath);
        if (!mounted || selected == null) return;
        final confirmed = await showBlurredDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('修改数据目录'),
            scrollable: true,
            content: Text('新目录为\n$selected\n\n'
                '重启软件或本地后端后生效。原目录中的数据会保留，不会自动迁移或删除。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('确认修改'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        if (!await _prepareDirectory(selected, _showNotice) || !mounted) return;
        await _service.setCustomAppDataDir(selected);
        _showNotice('已保存数据目录，重启软件或本地后端后生效');
      });

  void _showNotice(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final scaffold = Scaffold.maybeOf(context);
    if (messenger != null &&
        scaffold != null &&
        ScaffoldMessenger.maybeOf(scaffold.context) == messenger) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } else {
      showBlurredDialog<void>(
          context: context,
          builder: (context) => AlertDialog(content: Text(message), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('知道了'))
              ]));
    }
  }

  Future<void> _runAction(
    String failurePrefix,
    Future<void> Function() action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      _showNotice('$failurePrefix：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<int> _computeDirSize(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return 0;
    final dir = Directory(trimmed);
    if (!await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  String get _activeDownloadsPath {
    if (!_service.isEmbeddedMode) return _service.effectiveDownloadsPath;
    final library = EmbeddedSettingsBridge.library;
    if (library == null) return '';
    return library.customDownloadDir.isEmpty
        ? p.join(library.home.path, 'offline')
        : library.customDownloadDir;
  }

  Future<void> _scanStorageSizes() async {
    if (!mounted) return;
    final scanId = ++_scanId;
    _scannedPaths = (_activeDownloadsPath, _appDataPath);
    setState(() => _scanning = true);
    try {
      final downloadsPath = _activeDownloadsPath;
      final home = EmbeddedSettingsBridge.library?.home.path ??
          p.join(_appDataPath, 'embedded-v1');
      final backupsPath = _service.isEmbeddedMode
          ? p.join(home, 'backups')
          : _service.autoBackupsDir;
      final cacheDirs = _service.isEmbeddedMode
          ? [p.join(home, 'cache'), p.join(home, 'http-cache')]
          : [
              p.join(_service.effectiveServerRootDir, 'cache'),
              p.join(_service.effectiveServerRootDir, 'thumbnails'),
              p.join(_appDataPath, 'cache'),
              SuwayomiClient.imageCacheDirPath,
            ];
      final results = await Future.wait([
        _computeDirSize(downloadsPath),
        _computeDirSize(backupsPath),
        ...cacheDirs.map(_computeDirSize),
      ]);
      final diskCacheBytes =
          results.skip(2).fold<int>(0, (sum, value) => sum + value);
      final memCacheBytes =
          PaintingBinding.instance.imageCache.currentSizeBytes;
      if (!mounted || scanId != _scanId) return;
      setState(() {
        _downloadsBytes = results[0];
        _backupsBytes = results[1];
        _imageCacheBytes = diskCacheBytes + memCacheBytes;
      });
    } finally {
      if (mounted && scanId == _scanId) setState(() => _scanning = false);
    }
  }

  Future<void> _openDirectory(String path, String label) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      _showNotice('$label 路径未配置');
      return;
    }
    try {
      final dir = Directory(trimmed);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      if (Platform.isWindows) {
        await Process.run('explorer.exe', [dir.path]);
      } else {
        _showNotice('$label 路径：${dir.path}');
      }
    } catch (e) {
      _showNotice('无法打开$label：$e');
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes / 1024.0;
    var idx = 0;
    while (value >= 1024 && idx < units.length - 1) {
      value /= 1024.0;
      idx++;
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : value >= 10 ? 1 : 2)} ${units[idx]}';
  }

  String _formatTimestamp(int ms, {String emptyLabel = '尚未执行'}) {
    if (ms <= 0) return emptyLabel;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${pad(dt.month)}-${pad(dt.day)} ${pad(dt.hour)}:${pad(dt.minute)}';
  }

  Future<void> _createManualBackup() => _runAction('创建备份失败', () async {
        if (!_service.status.connected) {
          throw StateError('请先连接 Suwayomi 后端');
        }
        final client = _service.client;
        final url = await client.createBackupUrl();
        if (!mounted || !identical(client, _service.client)) return;
        final path = await saveFileAdaptive(
          context,
          title: '创建 Yomihime 备份',
          fileName: 'yomihime_${DateTime.now().millisecondsSinceEpoch}.tachibk',
          allowedExtensions: const ['tachibk', 'gz'],
        );
        if (path == null || path.isEmpty || !mounted) return;
        if (!identical(client, _service.client)) {
          throw StateError('服务器连接已切换，请重试创建备份');
        }
        await client.downloadBackupFile(url, path);
        if (!mounted) return;
        _showNotice('备份已保存到：$path');
      });

  Future<void> _restoreLocalBackup() => _runAction('还原备份失败', () async {
        if (!_service.status.connected) {
          throw StateError('请先连接 Suwayomi 后端');
        }
        final client = _service.client;
        final path = await pickFileAdaptive(
          context,
          title: '选择要还原的备份文件',
          allowedExtensions: const ['tachibk', 'gz'],
        );
        if (path == null || path.isEmpty || !mounted) return;
        if (!identical(client, _service.client)) {
          throw StateError('服务器连接已切换，请重新选择备份');
        }

        final confirmed = await showBlurredDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('确认还原备份'),
            content: Text('将从以下文件还原数据并合并到当前后端：\n$path\n\n是否继续？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('确认还原'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        if (!identical(client, _service.client)) {
          throw StateError('服务器连接已切换，请重新选择备份');
        }

        final msg = await client.restoreBackupFile(path);
        if (!identical(client, _service.client)) return;
        await Future.wait([
          _service.refreshLibrary(),
          _service.refreshHistory(),
          _service.refreshUpdates(),
          _service.refreshBrowse(),
        ]);
        if (!mounted || !identical(client, _service.client)) return;
        _showNotice(msg);
      });

  Future<void> _runAutoBackupNow() => _runAction('立即自动备份失败', () async {
        final path = await _service.runLocalAutoBackup(force: true);
        if (path.isNotEmpty) {
          _showNotice('已完成本地自动备份：$path');
          await _scanStorageSizes();
        }
      });

  Future<void> _clearChapterPageCache() => _runAction('清除章节缓存失败', () async {
        final summary = await clearChapterPageCacheWithSummary(
          connected: _service.status.connected,
          client: _service.client,
        );
        _showNotice(summary);
        await _scanStorageSizes();
      });

  Future<void> _clearThumbnailCache() => _runAction('清除缩略图缓存失败', () async {
        if (!_service.status.connected) {
          throw StateError('请先连接 Suwayomi 后端');
        }
        final client = _service.client;
        final data = await client.execute(
          'mutation { clearCachedImages(input: { cachedPages: false, cachedThumbnails: true }) { cachedThumbnails } }',
        );
        if (!identical(client, _service.client)) return;
        final cleared = (data['clearCachedImages']
                as Map<String, dynamic>?)?['cachedThumbnails'] ==
            true;
        if (!cleared) {
          throw StateError('后端未确认清除缩略图缓存');
        }
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        if (!mounted) return;
        _showNotice('已清除封面与缩略图缓存');
        await _scanStorageSizes();
      });

  Future<void> _exportLibrary(String format) => _runAction('导出书架失败', () async {
        if (_service.isEmbeddedMode) {
          throw StateError('当前为嵌入式本地引擎模式，请前往书架「离线与同步」面板进行备份与导出');
        }
        if (_service.showHiddenLocked &&
            _service.hiddenCategoryIds.isNotEmpty) {
          final confirmed = await showBlurredDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                      title: const Text('导出包含隐藏作品的书架？'),
                      content: Text(
                          '隐藏分类已解锁，${format.toUpperCase()} 文件可能包含隐藏作品的标题和分类。请妥善保管导出文件。'),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('取消')),
                        FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('继续导出')),
                      ]));
          if (!mounted || confirmed != true) return;
        }
        final path = await SuwayomiWebDavSync.exportLibraryList(
          format: format,
          context: context,
        );
        if (path != null && path.isNotEmpty) {
          _showNotice('已导出书架列表：$path');
        }
      });

  Future<void> _saveWebDavConfig({bool showToast = true}) async {
    await _service.saveWebDavConfig(
      url: _webdavUrl.text,
      username: _webdavUser.text,
      password: _webdavPass.text,
      folder: _webdavFolder.text,
    );
    if (showToast) {
      _showNotice('WebDAV 配置已保存');
    }
  }

  Future<void> _testWebDav() => _runAction('WebDAV 测试失败', () async {
        final msg = await SuwayomiWebDavSync.testConnection(
          url: _webdavUrl.text,
          username: _webdavUser.text,
          password: _webdavPass.text,
          folder: _webdavFolder.text,
        );
        _showNotice(msg);
      });

  Future<void> _uploadWebDav() => _runAction('上传同步失败', () async {
        await _saveWebDavConfig(showToast: false);
        final msg = await SuwayomiWebDavSync.uploadBackup();
        _showNotice(msg);
      });

  Future<void> _restoreWebDav() => _runAction('从云端恢复失败', () async {
        final confirmed = await showBlurredDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('从 WebDAV 云端恢复备份'),
            content: const Text(
              '确定要从 WebDAV 云端下载 ${SuwayomiWebDavSync.backupFileName} 并恢复到当前后端吗？建议在恢复前先创建本地备份。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('确认恢复'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;

        await _saveWebDavConfig(showToast: false);
        final msg = await SuwayomiWebDavSync.downloadAndRestoreBackup();
        _showNotice(msg);
        await _scanStorageSizes();
      });

  Widget _buildStorageBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final total = _downloadsBytes + _backupsBytes + _imageCacheBytes;
    int weight(int bytes) => (bytes / total * 1000).round().clamp(1, 1000);
    final segments = <(int, Color)>[
      if (_downloadsBytes > 0) (_downloadsBytes, colorScheme.primary),
      if (_backupsBytes > 0) (_backupsBytes, colorScheme.tertiary),
      if (_imageCacheBytes > 0) (_imageCacheBytes, colorScheme.secondary),
    ];
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 14,
        child: total <= 0
            ? ColoredBox(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: colorScheme.surface == Colors.black ? .85 : .75,
                ),
              )
            : Row(
                children: [
                  for (var i = 0; i < segments.length; i++) ...[
                    if (i > 0) const SizedBox(width: 2),
                    Expanded(
                      flex: weight(segments[i].$1),
                      child: ColoredBox(color: segments[i].$2),
                    ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildLegendItem({
    required BuildContext context,
    required Color color,
    required String label,
    required int bytes,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAmoled = colors.surface == Colors.black;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isAmoled ? const Color(0xFF141418) : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: isAmoled ? .48 : .30),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _formatBytes(bytes),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStorageCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isEmbedded = _service.isEmbeddedMode;
    final downloadsPath = _activeDownloadsPath;
    final total = _downloadsBytes + _backupsBytes + _imageCacheBytes;

    return _SectionCard(
      title: '存储位置与占用',
      icon: Icons.storage_outlined,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(
                alpha: colorScheme.brightness == Brightness.dark ? .18 : .10,
              ),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                '共 ${_formatBytes(total)}',
                style: textTheme.labelMedium?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: '重新统计',
            visualDensity: VisualDensity.compact,
            onPressed: _scanning ? null : _scanStorageSizes,
            icon: _scanning
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 19),
          ),
        ],
      ),
      children: [
        _buildStorageBar(context),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _buildLegendItem(
              context: context,
              color: colorScheme.primary,
              label: '下载目录',
              bytes: _downloadsBytes,
            ),
            _buildLegendItem(
              context: context,
              color: colorScheme.tertiary,
              label: '本地自动备份',
              bytes: _backupsBytes,
            ),
            _buildLegendItem(
              context: context,
              color: colorScheme.secondary,
              label: '图片缓存',
              bytes: _imageCacheBytes,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _PathRow(
          label: '下载目录',
          path: downloadsPath.isEmpty ? '未配置' : downloadsPath,
          onOpen: _busy || downloadsPath.isEmpty
              ? null
              : () => _openDirectory(downloadsPath, '下载目录'),
          onChange: _busy || isEmbedded
              ? null
              : () => _runAction(
                    '修改下载目录失败',
                    () => pickSuwayomiDownloadsDirectory(
                      context,
                      _service,
                      _showNotice,
                    ),
                  ),
        ),
        if (isEmbedded) ...[
          const SizedBox(height: 10),
          if (XboxGamepadService.instance.console.value) ...[
            PadActionRow(
              icon: Icons.storage_outlined,
              title: '打开数据与存储面板',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.openDataStorage,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.folder_outlined,
              title: '打开下载设置',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.openDownloadSettings,
                notify: _showNotice,
              ),
            ),
          ] else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.openDataStorage,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.storage_outlined, size: 18),
                  label: const Text('打开数据与存储面板'),
                ),
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.openDownloadSettings,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.folder_outlined, size: 18),
                  label: const Text('打开下载设置'),
                ),
              ],
            ),
        ],
        const SizedBox(height: 10),
        _PathRow(
          label: '数据目录',
          path: _appDataPath,
          onOpen: _busy ? null : () => _openDirectory(_appDataPath, '数据目录'),
          onChange: _busy ? null : _changeDataDirectory,
        ),
      ],
    );
  }

  Widget _buildBackupCard(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isEmbedded = _service.isEmbeddedMode;
    final connected = _service.status.connected;
    final canAct = connected && !_busy;
    const backupOptions = [
      (0, '关闭'),
      (12, '12 小时'),
      (24, '每天'),
      (168, '每周'),
    ];

    final isConsole = XboxGamepadService.instance.console.value;
    final backupLabel = backupOptions
            .where((o) => o.$1 == _service.autoBackupHours)
            .map((o) => o.$2)
            .firstOrNull ??
        '关闭';

    return _SectionCard(
      title: '备份与还原',
      icon: Icons.backup_outlined,
      children: [
        if (isEmbedded)
          if (isConsole) ...[
            PadActionRow(
              icon: Icons.sync_outlined,
              title: '打开同步与备份',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.openSyncAndBackup,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.storage_outlined,
              title: '管理本地数据',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.openDataStorage,
                notify: _showNotice,
              ),
            ),
          ] else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.openSyncAndBackup,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.sync_outlined, size: 18),
                  label: const Text('打开同步与备份'),
                ),
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.openDataStorage,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.storage_outlined, size: 18),
                  label: const Text('管理本地数据'),
                ),
              ],
            )
        else if (isConsole) ...[
          PadActionRow(
            icon: Icons.download_outlined,
            title: '创建备份',
            onTap: canAct ? _createManualBackup : null,
          ),
          PadActionRow(
            icon: Icons.restore_outlined,
            title: '还原备份',
            onTap: canAct ? _restoreLocalBackup : null,
          ),
          PadActionRow(
            icon: Icons.backup_outlined,
            title: '立即自动备份',
            onTap: canAct ? _runAutoBackupNow : null,
          ),
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: canAct ? _createManualBackup : null,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('创建备份'),
              ),
              OutlinedButton.icon(
                onPressed: canAct ? _restoreLocalBackup : null,
                icon: const Icon(Icons.restore_outlined, size: 18),
                label: const Text('还原备份'),
              ),
              FilledButton.tonalIcon(
                onPressed: canAct ? _runAutoBackupNow : null,
                icon: const Icon(Icons.backup_outlined, size: 18),
                label: const Text('立即自动备份'),
              ),
            ],
          ),
        const SizedBox(height: 14),
        if (isConsole)
          PadActionRow(
            icon: Icons.schedule_outlined,
            title: '自动备份频率',
            trailingText: backupLabel,
            onTap: _busy
                ? null
                : () async {
                    final chosen = await showPadChoiceDialog<int>(
                      context: context,
                      title: '自动备份频率',
                      current: _service.autoBackupHours,
                      options: [
                        for (final (hours, label) in backupOptions)
                          (value: hours, label: label, subtitle: null),
                      ],
                    );
                    if (chosen != null && mounted) {
                      _service.setAutoBackupHours(chosen);
                    }
                  },
          )
        else ...[
          Text('自动备份频率', style: textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final (hours, label) in backupOptions)
                ChoiceChip(
                  label: Text(label),
                  selected: _service.autoBackupHours == hours,
                  onSelected:
                      _busy ? null : (_) => _service.setAutoBackupHours(hours),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Text(
          '上次自动备份：${_formatTimestamp(_service.lastAutoBackupMs, emptyLabel: '尚未自动备份')}',
          style: textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildCacheCard() {
    final isEmbedded = _service.isEmbeddedMode;
    final canAct = _service.status.connected && !_busy;
    final isConsole = XboxGamepadService.instance.console.value;
    final clearOnStartSubtitle = isEmbedded
        ? '每次启动后仅清理内置书架的章节页面缓存（保留封面与下载）'
        : '每次启动并连接后端时自动清理已缓存的章节页面图片';

    return _SectionCard(
      title: '缓存管理',
      icon: Icons.cleaning_services_outlined,
      children: [
        if (isEmbedded)
          if (isConsole) ...[
            PadActionRow(
              icon: Icons.cleaning_services_outlined,
              title: '清除章节页面缓存',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.clearChapterImageCache,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.image_not_supported_outlined,
              title: '清除封面与缩略图缓存',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.clearCoverCache,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.delete_sweep_outlined,
              title: '一键清理全部缓存',
              destructive: true,
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.clearImageCache,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.folder_delete_outlined,
              title: '清理未使用扩展 JAR',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.cleanupUnusedJars,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.logout_outlined,
              title: '清除全部会话',
              destructive: true,
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.clearAllSessions,
                notify: _showNotice,
              ),
            ),
          ] else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.clearChapterImageCache,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: const Text('清除章节页面缓存'),
                ),
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.clearCoverCache,
                    notify: _showNotice,
                  ),
                  icon:
                      const Icon(Icons.image_not_supported_outlined, size: 18),
                  label: const Text('清除封面与缩略图缓存'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.clearImageCache,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('一键清理全部缓存'),
                ),
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.cleanupUnusedJars,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.folder_delete_outlined, size: 18),
                  label: const Text('清理未使用扩展 JAR'),
                ),
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.clearAllSessions,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.logout_outlined, size: 18),
                  label: const Text('清除全部会话'),
                ),
              ],
            )
        else if (isConsole) ...[
          PadActionRow(
            icon: Icons.cleaning_services_outlined,
            title: '清除章节页面缓存',
            onTap: canAct ? _clearChapterPageCache : null,
          ),
          PadActionRow(
            icon: Icons.image_not_supported_outlined,
            title: '清除封面与缩略图缓存',
            onTap: canAct ? _clearThumbnailCache : null,
          ),
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: canAct ? _clearChapterPageCache : null,
                icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                label: const Text('清除章节页面缓存'),
              ),
              OutlinedButton.icon(
                onPressed: canAct ? _clearThumbnailCache : null,
                icon: const Icon(Icons.image_not_supported_outlined, size: 18),
                label: const Text('清除封面与缩略图缓存'),
              ),
            ],
          ),
        const SizedBox(height: 8),
        if (isConsole)
          PadSwitchRow(
            icon: Icons.auto_delete_outlined,
            title: '启动时清除章节缓存',
            subtitle: clearOnStartSubtitle,
            value: _service.clearChapterCacheOnStart,
            onChanged: _busy ? null : _service.setClearChapterCacheOnStart,
          )
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('启动时清除章节缓存'),
            subtitle: Text(clearOnStartSubtitle),
            value: _service.clearChapterCacheOnStart,
            onChanged: _busy ? null : _service.setClearChapterCacheOnStart,
          ),
      ],
    );
  }

  Widget _buildExportCard(BuildContext context) {
    final isEmbedded = _service.isEmbeddedMode;
    final isConsole = XboxGamepadService.instance.console.value;
    return _SectionCard(
      title: '导出书架列表',
      icon: Icons.file_download_outlined,
      children: [
        Text(
          '仅导出当前可见的书架条目，会自动排除隐藏/锁定分类中的漫画。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        if (isEmbedded)
          if (isConsole) ...[
            PadActionRow(
              icon: Icons.table_chart_outlined,
              title: '导出 CSV',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.exportLibraryCsv,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.data_object_outlined,
              title: '导出 JSON',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.exportLibraryJson,
                notify: _showNotice,
              ),
            ),
            PadActionRow(
              icon: Icons.file_download_outlined,
              title: '打开同步与备份',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.openSyncAndBackup,
                notify: _showNotice,
              ),
            ),
          ] else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.exportLibraryCsv,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.table_chart_outlined, size: 18),
                  label: const Text('导出 CSV'),
                ),
                OutlinedButton.icon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.exportLibraryJson,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.data_object_outlined, size: 18),
                  label: const Text('导出 JSON'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.openSyncAndBackup,
                    notify: _showNotice,
                  ),
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('打开同步与备份'),
                ),
              ],
            )
        else if (isConsole) ...[
          PadActionRow(
            icon: Icons.table_chart_outlined,
            title: '导出 CSV',
            onTap: _busy ? null : () => _exportLibrary('csv'),
          ),
          PadActionRow(
            icon: Icons.data_object_outlined,
            title: '导出 JSON',
            onTap: _busy ? null : () => _exportLibrary('json'),
          ),
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _exportLibrary('csv'),
                icon: const Icon(Icons.table_chart_outlined, size: 18),
                label: const Text('导出 CSV'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _exportLibrary('json'),
                icon: const Icon(Icons.data_object_outlined, size: 18),
                label: const Text('导出 JSON'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildWebDavCard(BuildContext context) {
    final isEmbedded = _service.isEmbeddedMode;
    final isConsole = XboxGamepadService.instance.console.value;
    if (isEmbedded) {
      return _SectionCard(
        title: '云同步与备份',
        icon: Icons.cloud_sync_outlined,
        children: [
          Text(
            '嵌入式本地引擎的云端同步与备份恢复已统一整合至内置书架「同步与备份」面板。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 10),
          if (isConsole)
            PadActionRow(
              icon: Icons.cloud_sync_outlined,
              title: '打开同步与备份面板',
              onTap: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.openSyncAndBackup,
                notify: _showNotice,
              ),
            )
          else
            FilledButton.tonalIcon(
              onPressed: () => invokeEmbeddedSettingsBridge(
                context,
                EmbeddedSettingsBridge.openSyncAndBackup,
                notify: _showNotice,
              ),
              icon: const Icon(Icons.cloud_sync_outlined, size: 18),
              label: const Text('打开同步与备份面板'),
            ),
        ],
      );
    }
    final textTheme = Theme.of(context).textTheme;
    final syncing = _service.webdavSyncing;
    final controlsDisabled = _busy || syncing;
    final canSync = _service.status.connected && !controlsDisabled;

    const syncOptions = [
      (0, '手动'),
      (6, '6 小时'),
      (12, '12 小时'),
      (24, '每天'),
      (168, '每周'),
    ];

    return _SectionCard(
      title: 'WebDAV 云同步',
      icon: Icons.cloud_sync_outlined,
      children: [
        TextField(
          controller: _webdavUrl,
          enabled: !controlsDisabled,
          decoration: const InputDecoration(
            labelText: '服务器 URL',
            hintText: 'https://dav.example.com/dav',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final userField = TextField(
              controller: _webdavUser,
              enabled: !controlsDisabled,
              decoration: const InputDecoration(
                labelText: '用户名',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            );
            final passField = TextField(
              controller: _webdavPass,
              enabled: !controlsDisabled,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: '密码',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
            );
            if (constraints.maxWidth < 460) {
              return Column(
                children: [userField, const SizedBox(height: 10), passField],
              );
            }
            return Row(
              children: [
                Expanded(child: userField),
                const SizedBox(width: 10),
                Expanded(child: passField),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _webdavFolder,
          enabled: !controlsDisabled,
          decoration: const InputDecoration(
            labelText: '数据文件夹',
            hintText: 'Yomihime',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        if (isConsole) ...[
          PadActionRow(
            icon: Icons.save_outlined,
            title: '保存配置',
            onTap: controlsDisabled ? null : () => _saveWebDavConfig(),
          ),
          PadActionRow(
            icon: Icons.wifi_tethering_outlined,
            title: '测试连接',
            onTap: controlsDisabled ? null : _testWebDav,
          ),
          PadActionRow(
            icon: Icons.cloud_upload_outlined,
            title: '上传同步',
            onTap: canSync ? _uploadWebDav : null,
          ),
          PadActionRow(
            icon: Icons.cloud_download_outlined,
            title: '从云端恢复',
            onTap: canSync ? _restoreWebDav : null,
          ),
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: controlsDisabled ? null : () => _saveWebDavConfig(),
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('保存配置'),
              ),
              OutlinedButton.icon(
                onPressed: controlsDisabled ? null : _testWebDav,
                icon: const Icon(Icons.wifi_tethering_outlined, size: 18),
                label: const Text('测试连接'),
              ),
              FilledButton.icon(
                onPressed: canSync ? _uploadWebDav : null,
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: const Text('上传同步'),
              ),
              OutlinedButton.icon(
                onPressed: canSync ? _restoreWebDav : null,
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: const Text('从云端恢复'),
              ),
            ],
          ),
        if (syncing && _service.webdavShowProgress) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],
        const SizedBox(height: 14),
        if (isConsole)
          PadActionRow(
            icon: Icons.schedule_outlined,
            title: '自动同步频率',
            trailingText: syncOptions
                    .where((o) => o.$1 == _service.webdavAutoSyncHours)
                    .map((o) => o.$2)
                    .firstOrNull ??
                '手动',
            onTap: controlsDisabled
                ? null
                : () async {
                    final chosen = await showPadChoiceDialog<int>(
                      context: context,
                      title: '自动同步频率',
                      current: _service.webdavAutoSyncHours,
                      options: [
                        for (final (hours, label) in syncOptions)
                          (value: hours, label: label, subtitle: null),
                      ],
                    );
                    if (chosen != null && mounted) {
                      _service.saveWebDavConfig(
                        url: _webdavUrl.text,
                        username: _webdavUser.text,
                        password: _webdavPass.text,
                        folder: _webdavFolder.text,
                        autoSyncHours: chosen,
                      );
                    }
                  },
          )
        else ...[
          Text('自动同步频率', style: textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final (hours, label) in syncOptions)
                ChoiceChip(
                  label: Text(label),
                  selected: _service.webdavAutoSyncHours == hours,
                  onSelected: controlsDisabled
                      ? null
                      : (_) => _service.saveWebDavConfig(
                            url: _webdavUrl.text,
                            username: _webdavUser.text,
                            password: _webdavPass.text,
                            folder: _webdavFolder.text,
                            autoSyncHours: hours,
                          ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        if (isConsole)
          PadSwitchRow(
            icon: Icons.linear_scale_outlined,
            title: '显示同步进度',
            subtitle: '在执行 WebDAV 上传或恢复时显示进度条',
            value: _service.webdavShowProgress,
            onChanged: controlsDisabled
                ? null
                : (value) => _service.saveWebDavConfig(
                      url: _webdavUrl.text,
                      username: _webdavUser.text,
                      password: _webdavPass.text,
                      folder: _webdavFolder.text,
                      showProgress: value,
                    ),
          )
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('显示同步进度'),
            subtitle: const Text('在执行 WebDAV 上传或恢复时显示进度条'),
            value: _service.webdavShowProgress,
            onChanged: controlsDisabled
                ? null
                : (value) => _service.saveWebDavConfig(
                      url: _webdavUrl.text,
                      username: _webdavUser.text,
                      password: _webdavPass.text,
                      folder: _webdavFolder.text,
                      showProgress: value,
                    ),
          ),
        const Divider(height: 16),
        Text(
          '上次同步：${_formatTimestamp(_service.webdavLastSyncMs, emptyLabel: '尚未同步')}',
          style: textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (_service.webdavLastStatus case final status? when status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: status.contains('失败')
                    ? Theme.of(context)
                        .colorScheme
                        .errorContainer
                        .withValues(alpha: .42)
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Text(
                  '状态：$status',
                  style: textTheme.bodySmall?.copyWith(
                    color: status.contains('失败')
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: XboxGamepadService.instance.console,
      builder: (context, isConsole, _) {
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildStorageCard(context),
            const SizedBox(height: 12),
            _buildBackupCard(context),
            const SizedBox(height: 12),
            _buildCacheCard(),
            const SizedBox(height: 12),
            _buildExportCard(context),
            const SizedBox(height: 12),
            _buildWebDavCard(context),
          ],
        );

        if (widget.embedded) return content;

        final scrollBody = SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: content,
            ),
          ),
        );

        if (isConsole) {
          return PadShell(
            pageTitle: '数据与存储',
            onBack: () => Navigator.of(context).maybePop(),
            headerStatus: [
              PadTile(
                borderRadius: 999,
                onTap: _scanning ? () {} : _scanStorageSizes,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.refresh,
                        size: 18,
                        color: _scanning
                            ? Theme.of(context).disabledColor
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                      const SizedBox(width: 6),
                      const Text('重新统计'),
                    ],
                  ),
                ),
              ),
            ],
            child: scrollBody,
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: const Text('数据与存储'),
            actions: [
              IconButton(
                tooltip: '重新统计存储占用',
                onPressed: _scanning ? null : _scanStorageSizes,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: scrollBody,
        );
      },
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.children,
    this.icon,
    this.trailing,
  });

  final String title;
  final IconData? icon;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAmoled = colors.surface == Colors.black;
    final isDark = colors.brightness == Brightness.dark;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isAmoled ? const Color(0xFF0B0B0E) : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: isAmoled ? .62 : .42),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color:
                          colors.primary.withValues(alpha: isDark ? .18 : .10),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, size: 17, color: colors.primary),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: .35),
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _PathRow extends StatelessWidget {
  const _PathRow({
    required this.label,
    required this.path,
    required this.onOpen,
    required this.onChange,
  });

  final String label;
  final String path;
  final VoidCallback? onOpen;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    if (XboxGamepadService.instance.console.value) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PadActionRow(
            icon: Icons.folder_open_outlined,
            title: '打开$label',
            subtitle: path,
            onTap: onOpen,
          ),
          if (onChange != null)
            PadActionRow(
              icon: Icons.edit_outlined,
              title: '修改$label',
              onTap: onChange,
            ),
        ],
      );
    }
    final textTheme = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final isAmoled = colors.surface == Colors.black;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: isAmoled ? const Color(0xFF141418) : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: isAmoled ? .48 : .30),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: textTheme.labelLarge),
              const SizedBox(height: 2),
              SelectableText(
                path,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          );
          final actions = Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.folder_open_outlined, size: 17),
                label: const Text('打开目录'),
              ),
              OutlinedButton.icon(
                onPressed: onChange,
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('修改目录'),
              ),
            ],
          );
          if (constraints.maxWidth < 520) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [details, const SizedBox(height: 8), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: details),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * .65,
                ),
                child: actions,
              ),
            ],
          );
        },
      ),
    );
  }
}
