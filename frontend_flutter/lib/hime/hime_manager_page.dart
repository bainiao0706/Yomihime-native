/// Management UI for `.hime` application extensions inside Labs settings.
library;

import 'dart:async';
import 'dart:io';
import '../embedded/classic_more_pages.dart';
import '../pages/logs_page.dart';
import '../pages/settings/settings_page.dart';
import '../suwayomi/suwayomi_about_page.dart';
import '../suwayomi/suwayomi_settings_sections.dart';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/hime/hime_declarative_page.dart';
import 'package:pica_comic/hime/hime_installer.dart';
import 'package:pica_comic/hime/hime_permissions.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/hime/hime_runtime.dart';
import 'package:pica_comic/pages/settings/labs_settings_page.dart';
import 'package:pica_comic/utils/show_blurred_dialog.dart';

/// Wires [HimeManagerPage] into [LabsSettingsPage.pluginsBuilder].
void registerHimePluginsPanel() {
  LabsSettingsPage.pluginsBuilder =
      (context) => HimeManagerPage(onNavigate: (route) async {
            if (!context.mounted) throw StateError('页面已关闭');
            final library = EmbeddedSettingsBridge.library;
            final Widget page = switch (route) {
              'settings' => const SettingsPage(),
              'labs' => const LabsSettingsPage(embedded: true),
              'about' => const SuwayomiAboutPage(embedded: true),
              'logs' => const LogsPage(),
              'downloads' when library != null =>
                EmbeddedDownloadQueuePage(library: library),
              _ => throw StateError('页面不可用'),
            };
            unawaited(Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => page)));
          });
  LabsSettingsPage.notifyHooksChanged();
}

/// Manages `.hime` app extensions (separate from manga source APKs/JARs).
class HimeManagerPage extends StatefulWidget {
  const HimeManagerPage({
    super.key,
    this.registry,
    this.runtime,
    this.pickHimeFile,
    this.onNavigate,
  });

  final HimeRegistry? registry;
  final HimeRestrictedRuntime? runtime;
  final Future<String?> Function()? pickHimeFile;
  final Future<void> Function(String route)? onNavigate;

  @override
  State<HimeManagerPage> createState() => _HimeManagerPageState();
}

class _HimeManagerPageState extends State<HimeManagerPage> {
  bool _busy = false;

  HimeRegistry get _registry => widget.registry ?? HimeRegistry.instance;
  HimeRestrictedRuntime get _runtime =>
      widget.runtime ?? HimeRestrictedRuntime.instance;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _runRegistryAction(
    Future<void> Function() action, {
    String? successMessage,
    required String failurePrefix,
  }) async {
    try {
      await action();
      if (!mounted) return;
      if (successMessage != null) {
        _snack(successMessage);
      }
    } catch (e) {
      if (!mounted) return;
      _snack('$failurePrefix：$e');
    }
  }

  Future<void> _importArchive() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final path = widget.pickHimeFile != null
          ? await widget.pickHimeFile!()
          : (await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: const <String>['hime', 'zip'],
            ))
              ?.files
              .firstOrNull
              ?.path;
      if (path == null || path.trim().isEmpty || !mounted) return;
      final file = File(path);
      final preview = await HimeInstaller.previewArchive(file, _registry);
      if (!mounted) return;
      final confirmed = await _showInstallPreviewDialog(preview);
      if (confirmed != true || !mounted) return;
      await HimeInstaller.installFromArchive(
        file,
        _registry,
        confirmed: true,
        expectedSha256: preview.archiveSha256,
      );
      _snack(
        preview.isUpgrade
            ? '已升级 ${preview.manifest.name} 至 v${preview.manifest.version}'
            : '已安装 ${preview.manifest.name} v${preview.manifest.version}',
      );
    } catch (e) {
      if (mounted) {
        await showBlurredDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('导入失败'),
            content: Text('$e'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('知道了'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _showInstallPreviewDialog(HimeInstallPreview preview) {
    final m = preview.manifest;
    final diff = preview.permissionDiff;
    final theme = Theme.of(context);
    return showBlurredDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(preview.isUpgrade ? '确认升级拓展' : '确认安装拓展'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${m.name} v${m.version}',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'ID：${m.id}\n发布者声明：${m.publisher}\n大小：${(preview.archiveSizeBytes / 1024).toStringAsFixed(1)} KiB（解压 ${(preview.uncompressedBytes / 1024).toStringAsFixed(1)} KiB，${preview.entryCount} 项）',
                  style: theme.textTheme.bodySmall,
                ),
                if (preview.isUpgrade && preview.existingVersion != null) ...[
                  const SizedBox(height: 8),
                  Text('当前已安装版本：v${preview.existingVersion}'),
                ],
                if (m.description.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(m.description),
                ],
                const SizedBox(height: 12),
                Text(
                  diff.requiresReauth ? '申请权限（含新增权限，需重新授权）' : '申请权限',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                if (m.permissions.isEmpty)
                  const Text('未申请任何权限')
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final perm in m.permissions)
                        Chip(
                          label: Text(
                            diff.added.contains(perm)
                                ? '新增：${HimePermissions.catalog[perm]?.label ?? perm}'
                                : (HimePermissions.catalog[perm]?.label ??
                                    perm),
                          ),
                          backgroundColor: diff.added.contains(perm)
                              ? theme.colorScheme.errorContainer
                              : null,
                        ),
                    ],
                  ),
                if (preview.conflicts.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('冲突提示', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  for (final c in preview.conflicts)
                    Text('• $c', style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认安装'),
          ),
        ],
      ),
    );
  }

  Future<void> _showLogsDialog(HimeInstalledPlugin plugin) async {
    final logs = _runtime.logsFor(plugin.id);
    await showBlurredDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('调试日志 · ${plugin.manifest.name}'),
        content: SizedBox(
          width: 480,
          height: 280,
          child: logs.isEmpty
              ? const Center(child: Text('暂无日志'))
              : ListView.builder(
                  itemCount: logs.length,
                  itemBuilder: (_, i) => Text(
                    logs[i].toString(),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              _runtime.clearLogs(plugin.id);
              Navigator.of(ctx).pop();
            },
            child: const Text('清空日志'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmUninstall(HimeInstalledPlugin plugin) async {
    var deleteData = false;
    final confirmed = await showBlurredDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('卸载 ${plugin.manifest.name}？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('卸载后立即还原其主题、语言包与页面注册。'),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteData,
                onChanged: (v) => setDialogState(() => deleteData = v == true),
                title: const Text('同时删除独立插件数据'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('卸载'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      if (!mounted) return;
      await _runRegistryAction(
        () => _registry.uninstall(plugin.id, deleteData: deleteData),
        successMessage: '已卸载 ${plugin.manifest.name}',
        failurePrefix: '卸载失败',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _registry,
      builder: (context, _) {
        final plugins = _registry.plugins;
        final safeModeList = _registry.safeModeDisabledPlugins;
        final pages = _registry.registeredPages;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (safeModeList.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('hime-safe-mode-banner'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '安全模式已自动停用启动异常拓展：${safeModeList.map((e) => e.id).join('、')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const ValueKey('hime-import-button'),
                onPressed: _busy ? null : _importArchive,
                icon: const Icon(Icons.extension_outlined),
                label: const Text('导入 .hime 拓展'),
              ),
            ),
            const SizedBox(height: 12),
            if (plugins.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    '尚未安装任何 .hime 应用拓展',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              for (var i = 0; i < plugins.length; i++) ...[
                _buildPluginCard(
                  context,
                  plugins[i],
                  index: i,
                  total: plugins.length,
                  registeredPages: pages
                      .where((p) => p.pluginId == plugins[i].id)
                      .toList(growable: false),
                ),
                const SizedBox(height: 8),
              ],
          ],
        );
      },
    );
  }

  Widget _buildPluginCard(
    BuildContext context,
    HimeInstalledPlugin plugin, {
    required int index,
    required int total,
    required List<HimeRegisteredPage> registeredPages,
  }) {
    final theme = Theme.of(context);
    final m = plugin.manifest;
    return Card(
      key: ValueKey('hime-plugin-${plugin.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${m.name} v${m.version}',
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        '${m.id} · ${m.publisher}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '上移优先级',
                  onPressed: index > 0
                      ? () => unawaited(_runRegistryAction(
                            () => _registry.moveUp(plugin.id),
                            failurePrefix: '上移优先级失败',
                          ))
                      : null,
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  tooltip: '下移优先级',
                  onPressed: index + 1 < total
                      ? () => unawaited(_runRegistryAction(
                            () => _registry.moveDown(plugin.id),
                            failurePrefix: '下移优先级失败',
                          ))
                      : null,
                  icon: const Icon(Icons.arrow_downward),
                ),
                Switch(
                  value: plugin.enabled,
                  onChanged: (v) => unawaited(_runRegistryAction(
                    () => _registry.setEnabled(plugin.id, v),
                    failurePrefix: v ? '启用插件失败' : '停用插件失败',
                  )),
                ),
              ],
            ),
            if (m.description.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(m.description, style: theme.textTheme.bodySmall),
            ],
            if (m.permissions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final perm in m.permissions)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        HimePermissions.catalog[perm]?.label ?? perm,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final page in registeredPages)
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => HimeDeclarativePage.fromRegistered(
                            page,
                            registry: _registry,
                            runtime: _runtime,
                            onNavigate: widget.onNavigate,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text(page.page.title),
                  ),
                if (plugin.hasPreviousVersion)
                  OutlinedButton(
                    onPressed: () async {
                      try {
                        final ok = await _registry.rollback(plugin.id);
                        if (!mounted) return;
                        _snack(ok ? '已回滚至上一版本' : '回滚失败');
                      } catch (e) {
                        if (!mounted) return;
                        _snack('回滚失败：$e');
                      }
                    },
                    child: const Text('回滚'),
                  ),
                OutlinedButton(
                  onPressed: () => _showLogsDialog(plugin),
                  child: const Text('调试日志'),
                ),
                OutlinedButton(
                  onPressed: () => unawaited(_runRegistryAction(
                    () => _registry.clearPluginData(plugin.id),
                    successMessage: '已清除插件数据',
                    failurePrefix: '清除插件数据失败',
                  )),
                  child: const Text('清除数据'),
                ),
                TextButton(
                  onPressed: () => _confirmUninstall(plugin),
                  child: const Text('卸载'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
