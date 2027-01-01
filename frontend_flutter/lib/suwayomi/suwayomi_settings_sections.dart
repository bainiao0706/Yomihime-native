import 'package:pica_comic/embedded/library.dart' show Library, Catalog;
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/base.dart' show appdata;
import 'package:pica_comic/main.dart' show MyApp;
import 'package:pica_comic/pages/welcome_page.dart';

import 'suwayomi_data_storage_page.dart' show pickSuwayomiDownloadsDirectory;
import 'gamepad_console.dart';
import 'gamepad_file_browser.dart';
import 'suwayomi_kosync_page.dart';
import 'suwayomi_models.dart';
import 'suwayomi_nav_order_dialog.dart';
import 'suwayomi_process.dart';
import 'suwayomi_server_settings_page.dart';
import 'suwayomi_service.dart';
import 'suwayomi_tracker_page.dart';
import 'suwayomi_win_notify.dart';
import 'xbox_gamepad_service.dart';

class EmbeddedSettingsBridge {
  static Library? library;
  static VoidCallback? openDownloadSettings;
  static VoidCallback? openSyncAndBackup;
  static VoidCallback? openTrackers;
  static VoidCallback? openKoSync;
  static VoidCallback? openSearchSources;
  static VoidCallback? openRepositories;
  static VoidCallback? openCookieManager;
  static VoidCallback? openDataStorage;
  static VoidCallback? clearImageCache;
  static VoidCallback? clearChapterImageCache;
  static VoidCallback? clearCoverCache;
  static VoidCallback? exportLibraryCsv;
  static VoidCallback? exportLibraryJson;
  static VoidCallback? cleanupUnusedJars;
  static VoidCallback? clearAllSessions;
}

const String _kEmbeddedSettingsBridgeHint = '请从书架「更多」或「设置」面板操作';

void invokeEmbeddedSettingsBridge(
  BuildContext context,
  VoidCallback? callback, {
  void Function(String message)? notify,
}) {
  if (callback != null) {
    callback();
    return;
  }
  if (notify != null) {
    notify(_kEmbeddedSettingsBridgeHint);
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  final scaffold = Scaffold.maybeOf(context);
  if (messenger != null &&
      scaffold != null &&
      ScaffoldMessenger.maybeOf(scaffold.context) == messenger) {
    messenger.showSnackBar(
      const SnackBar(content: Text(_kEmbeddedSettingsBridgeHint)),
    );
  }
}

PageRouteBuilder<void> _slideRoute(Widget page) => PageRouteBuilder<void>(
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionDuration: const Duration(milliseconds: 240),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          SlideTransition(
        position: Tween(begin: const Offset(1.0, 0.0), end: Offset.zero)
            .chain(CurveTween(curve: Curves.easeOutCubic))
            .animate(animation),
        child: child,
      ),
    );

abstract class _SettingsSectionState<T extends StatefulWidget>
    extends State<T> {
  final service = SuwayomiService.instance;
  bool busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    service.addListener(serviceChanged);
  }

  @override
  void dispose() {
    service.removeListener(serviceChanged);
    super.dispose();
  }

  void serviceChanged() {
    if (mounted) setState(() {});
  }

  void notify(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final scaffold = Scaffold.maybeOf(context);
    if (messenger != null &&
        scaffold != null &&
        ScaffoldMessenger.maybeOf(scaffold.context) == messenger) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } else {
      setState(() => _notice = message);
    }
  }

  Future<void> run(String failure, Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      _notice = null;
    });
    try {
      await action();
    } catch (error) {
      notify('$failure：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget section(List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...children,
          if (_notice case final message?)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Semantics(liveRegion: true, child: Text(message)),
            ),
        ],
      );
}

class SuwayomiBackendSyncSettingsSection extends StatefulWidget {
  const SuwayomiBackendSyncSettingsSection({super.key});

  @override
  State<SuwayomiBackendSyncSettingsSection> createState() =>
      _SuwayomiBackendSyncSettingsSectionState();
}

class _SuwayomiBackendSyncSettingsSectionState
    extends _SettingsSectionState<SuwayomiBackendSyncSettingsSection> {
  late final _url = TextEditingController(text: service.serverUrl);
  late final _username = TextEditingController(text: service.username);
  late final _password = TextEditingController(text: service.password);
  late final _jar = TextEditingController(text: service.jarPath);
  late SuwayomiAuthMode _mode;
  late var _saved = _connectionFields;

  (String, String, String, String, SuwayomiAuthMode) get _connectionFields => (
        service.serverUrl,
        service.username,
        service.password,
        service.jarPath,
        service.authMode,
      );

  @override
  void initState() {
    super.initState();
    _mode = service.authMode;
    _saved = _connectionFields;
  }

  @override
  void serviceChanged() {
    final next = _connectionFields;
    _syncField(_url, _saved.$1, next.$1);
    _syncField(_username, _saved.$2, next.$2);
    _syncField(_password, _saved.$3, next.$3);
    _syncField(_jar, _saved.$4, next.$4);
    if (_mode == _saved.$5) _mode = next.$5;
    _saved = next;
    super.serviceChanged();
  }

  void _syncField(
      TextEditingController controller, String previous, String next) {
    if (previous != next && controller.text == previous) controller.text = next;
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    _jar.dispose();
    super.dispose();
  }

  Future<void> _pickJar() => run('选择 JAR 失败', () async {
        final path = await pickFileAdaptive(
          context,
          title: '选择本地 Suwayomi-Server JAR',
          allowedExtensions: const ['jar'],
        );
        if (mounted && path != null && path.isNotEmpty) _jar.text = path;
      });

  Future<void> _exportBackup() => run('导出备份失败', () async {
        if (service.isEmbeddedMode) {
          throw StateError(SuwayomiService.embeddedModeDisabledMessage);
        }
        final client = service.client;
        final url = await client.createBackupUrl();
        if (!mounted || !identical(client, service.client)) return;
        final path = await saveFileAdaptive(
          context,
          title: '导出 Yomihime 备份',
          fileName: 'yomihime_${DateTime.now().millisecondsSinceEpoch}.tachibk',
          allowedExtensions: const ['tachibk', 'gz'],
        );
        if (path == null || path.isEmpty || !mounted) return;
        if (!identical(client, service.client)) {
          throw StateError('服务器连接已切换，请重新导出备份。');
        }
        await client.downloadBackupFile(url, path);
        if (!mounted) return;
        notify('备份已导出到：$path');
      });

  Future<void> _restoreBackup() => run('恢复备份失败', () async {
        if (service.isEmbeddedMode) {
          throw StateError(SuwayomiService.embeddedModeDisabledMessage);
        }
        final client = service.client;
        final path = await pickFileAdaptive(
          context,
          title: '导入恢复备份',
          allowedExtensions: const ['tachibk', 'gz'],
        );
        if (path == null || path.isEmpty || !mounted) return;
        if (client != service.client) throw StateError('服务器连接已切换，请重新选择备份。');
        final message = await client.restoreBackupFile(path);
        if (client == service.client) {
          await Future.wait([
            service.refreshLibrary(),
            service.refreshHistory(),
            service.refreshUpdates(),
            service.refreshBrowse(),
          ]);
        }
        if (!mounted) return;
        notify(message);
      });

  Widget _field(TextEditingController controller, String label,
          {bool obscure = false, String? hintText, Widget? suffix}) =>
      TextField(
        controller: controller,
        enabled: !busy,
        obscureText: obscure,
        decoration: InputDecoration(
          labelText: label,
          hintText: hintText,
          border: const OutlineInputBorder(),
          isDense: true,
          suffixIcon: suffix,
        ),
      );

  Widget _connectionCard() {
    final status = service.status;
    final running = service.processManager.isRunning;
    final isLoopback = service.isLoopbackServer;
    final effectiveJar = service.effectiveJarPath;
    final jarCheck = isLoopback && !running
        ? SuwayomiProcessManager.validateJarFile(
            _jar.text.trim().isNotEmpty ? _jar.text.trim() : effectiveJar,
          )
        : null;
    final notice = service.managedNotice;
    final noticeIsError = notice != null &&
        (notice.contains('过低') ||
            notice.contains('未检测到') ||
            notice.contains('找不到') ||
            notice.contains('未找到') ||
            notice.contains('无法读取') ||
            notice.contains('失败') ||
            notice.contains('超时') ||
            notice.contains('Exception'));
    final cs = Theme.of(context).colorScheme;
    return _SettingsCard(
      title: 'Suwayomi-Server 连接与本地托管',
      icon: Icons.dns_outlined,
      children: [
        _field(_url, '服务器地址'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final mode in SuwayomiAuthMode.values)
              ChoiceChip(
                label: Text(mode.label),
                selected: _mode == mode,
                onSelected: busy ? null : (_) => setState(() => _mode = mode),
              ),
          ],
        ),
        if (_mode != SuwayomiAuthMode.none) ...[
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, constraints) {
            final username = _field(_username, '用户名');
            final password = _field(_password, '密码', obscure: true);
            return constraints.maxWidth < 440
                ? Column(
                    children: [username, const SizedBox(height: 10), password])
                : Row(children: [
                    Expanded(child: username),
                    const SizedBox(width: 10),
                    Expanded(child: password)
                  ]);
          }),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: busy
                  ? null
                  : () => run('保存连接失败', () async {
                        await service.saveConnection(
                            url: _url.text,
                            mode: _mode,
                            user: _username.text,
                            pass: _password.text);
                        if (!mounted) return;
                        _url.text = service.serverUrl;
                        _username.text = service.username;
                      }),
              child: const Text('保存并连接'),
            ),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => run('测试连接失败', () async {
                        final connected = await service.checkConnection();
                        notify(connected
                            ? '连接成功'
                            : '连接失败：${service.status.error ?? '无法连接后端'}');
                      }),
              child: const Text('测试连接'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          status.connected
              ? '已连接 (${status.version})'
              : status.error ?? '未连接后端',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const Divider(height: 24),
        if (service.isEmbeddedMode)
          Text(
            SuwayomiService.embeddedModeDisabledMessage,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          )
        else if (!isLoopback)
          Text(
            '当前为远程服务器地址，无需本地 Suwayomi-Server JAR 或 Java 运行环境。',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          )
        else ...[
          _field(
            _jar,
            '本地 Suwayomi-Server JAR 路径',
            hintText: effectiveJar.isNotEmpty
                ? '自动：$effectiveJar'
                : '留空自动查找应用目录或开发目录 JAR',
            suffix: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_jar.text.isNotEmpty)
                  IconButton(
                    tooltip: '恢复自动查找',
                    onPressed: busy ? null : () => setState(() => _jar.clear()),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                IconButton(
                  tooltip: '选择 JAR 文件',
                  onPressed: busy ? null : _pickJar,
                  icon: const Icon(Icons.folder_open),
                ),
              ],
            ),
          ),
          if (jarCheck != null && !jarCheck.ok) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: 16, color: cs.error),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${jarCheck.error}（本地托管需要 JDK ${SuwayomiProcessManager.minimumJavaMajorVersion}+）',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.error),
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : _pickJar,
                  child: const Text('选择 JAR'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (running)
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => run('停止本地后端失败', service.stopManagedServer),
                  child: const Text('停止本地后端'),
                )
              else
                FilledButton.tonal(
                  onPressed: busy
                      ? null
                      : () => run('启动本地后端失败',
                          () => service.startManagedServer(_jar.text)),
                  child: const Text('启动本地后端'),
                ),
              Text(
                notice ?? (running ? '本地后端运行中' : '本地后端未运行'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: noticeIsError ? cs.error : null,
                    ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (service.isEmbeddedMode) {
      final cs = Theme.of(context).colorScheme;
      return section([
        _SettingsCard(
          title: '嵌入式本地引擎已启用',
          icon: Icons.dns_outlined,
          children: [
            Text(
              '当前版本已完全切换为嵌入式本地引擎，不再需要外部 Suwayomi-Server。'
              '旧版服务器地址、端口、JAR 路径与本地后端自动启动/托管设置已禁用。',
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Text(
              SuwayomiService.embeddedModeDisabledMessage,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SettingsCard(
          title: '备份与恢复（旧版服务器入口已停用）',
          icon: Icons.backup_outlined,
          children: [
            Text(
              '嵌入式模式下请前往内置书架的数据/备份入口导入或导出备份，无需连接旧版后端服务器。',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ]);
    }
    final enabled = !busy && service.status.connected;
    return section([
      _connectionCard(),
      const SizedBox(height: 12),
      _SettingsCard(
        title: '备份与恢复',
        icon: Icons.backup_outlined,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.backup_outlined, size: 18),
                label: const Text('导出备份'),
                onPressed: enabled ? _exportBackup : null,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.restore_outlined, size: 18),
                label: const Text('导入恢复备份'),
                onPressed: enabled ? _restoreBackup : null,
              ),
            ],
          ),
        ],
      ),
    ]);
  }
}

class SuwayomiAppearanceExtraSection extends StatefulWidget {
  const SuwayomiAppearanceExtraSection({super.key});

  @override
  State<SuwayomiAppearanceExtraSection> createState() =>
      _SuwayomiAppearanceExtraSectionState();
}

class _SuwayomiAppearanceExtraSectionState
    extends _SettingsSectionState<SuwayomiAppearanceExtraSection> {
  @override
  Widget build(BuildContext context) {
    final isEmbedded = service.isEmbeddedMode;
    return section([
      _SettingsCard(
        title: '外观与桌面美学',
        icon: Icons.palette_outlined,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('AMOLED 纯黑深色模式'),
            value: appdata.settings.length > 84 && appdata.settings[84] == "1",
            onChanged: (value) async {
              setState(() {
                while (appdata.settings.length <= 84) {
                  appdata.settings.add("0");
                }
                appdata.settings[84] = value ? "1" : "0";
              });
              await appdata.updateSettings();
              MyApp.updater?.call();
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('详情页全景封面'),
            value: service.panoramaCover,
            onChanged: service.setPanoramaCover,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('紧凑桌面卡片密度'),
            value: service.compactCardDensity,
            onChanged: service.setCompactCardDensity,
          ),
        ],
      ),
      const SizedBox(height: 12),
      _SettingsActionCard(
        icon: Icons.reorder_outlined,
        title: '自定义导航栏排序',
        subtitle: formatNavTabOrder(service.navTabOrder),
        onTap: () => showNavTabOrderDialog(context),
      ),
      const SizedBox(height: 12),
      Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: _settingsCardColor(context),
        shape: _settingsCardShape(context),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          leading: const _SettingsIconBadge(icon: Icons.rocket_launch_outlined),
          title: const Text('重新查看首次引导'),
          subtitle: Text(
            isEmbedded ? '重新打开语言、外观与阅读偏好引导' : '重新打开外观、连接与阅读偏好引导向导',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute<void>(builder: (_) => const WelcomePage()),
          ),
        ),
      ),
    ]);
  }
}

class SuwayomiLibraryBrowseSettingsSection extends StatefulWidget {
  const SuwayomiLibraryBrowseSettingsSection({super.key});

  @override
  State<SuwayomiLibraryBrowseSettingsSection> createState() =>
      _SuwayomiLibraryBrowseSettingsSectionState();
}

class _SuwayomiLibraryBrowseSettingsSectionState
    extends _SettingsSectionState<SuwayomiLibraryBrowseSettingsSection> {
  Widget _switchRow({
    required String title,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    if (XboxGamepadService.instance.console.value) {
      return PadSwitchRow(
        title: title,
        value: value,
        onChanged: onChanged,
      );
    }
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: value,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final console = XboxGamepadService.instance.console.value;
    final isEmbedded = service.isEmbeddedMode;
    final categories = {
      for (final c in service.categories)
        if (service.showHiddenLocked || !c.isHidden) c.id: c
    };
    final defaultCategoryId = service.libraryDefaultCategoryId;
    final library = EmbeddedSettingsBridge.library;
    return section([
      _SettingsCard(
        title: '浏览与书架行为',
        icon: Icons.explore_outlined,
        children: [
          _switchRow(
            title: '隐藏「订阅」标签页',
            value: service.browseHideFeedTab,
            onChanged: (value) => service.setBrowseHideFeedTab(value),
          ),
          _switchRow(
            title: '将「订阅」设为浏览默认第一标签',
            value: service.browseFeedTabFirst,
            onChanged: service.browseHideFeedTab
                ? null
                : (value) => service.setBrowseFeedTabFirst(value),
          ),
          _switchRow(
            title: '图源与聚合搜索中隐藏已在书架的作品',
            value: service.browseHideInLibrarySources,
            onChanged: (value) => service.setBrowseHideInLibrarySources(value),
          ),
          _switchRow(
            title: '图源浏览默认展开筛选',
            value: service.expandSearchFiltersDefault,
            onChanged: service.setExpandSearchFiltersDefault,
          ),
          _switchRow(
            title: '漫画详情页显示相关推荐',
            value: service.browseShowRecommendations,
            onChanged: (value) => service.setBrowseShowRecommendations(value),
          ),
          _switchRow(
            title: '显示书架顶部继续阅读栏',
            value: service.showContinueReadingStrip,
            onChanged: service.setShowContinueReadingStrip,
          ),
          if (isEmbedded && library != null)
            ListenableBuilder(
                listenable: library,
                builder: (_, __) {
                  final names = library.orderedCategories
                      .where((name) =>
                          library.hiddenCategoriesUnlocked ||
                          library.categoryMeta(name)['isHidden'] != true)
                      .toList();
                  final current = names.contains(library.defaultCategory)
                      ? library.defaultCategory
                      : '';
                  if (console) {
                    return PadActionRow(
                      icon: Icons.folder_special_outlined,
                      title: '添加到书架的默认分类',
                      trailingText: current.isEmpty ? '默认' : current,
                      onTap: () async {
                        final chosen = await showPadChoiceDialog<String>(
                          context: context,
                          title: '添加到书架的默认分类',
                          current: current,
                          options: [
                            const (value: '', label: '默认', subtitle: null),
                            for (final name in names)
                              (value: name, label: name, subtitle: null),
                          ],
                        );
                        if (chosen != null) {
                          library.setDefaultCategory(chosen);
                        }
                      },
                    );
                  }
                  return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('添加到书架的默认分类'),
                      trailing: DropdownButton<String>(
                          value: current,
                          items: [
                            const DropdownMenuItem(
                                value: '', child: Text('默认')),
                            for (final name in names)
                              DropdownMenuItem(value: name, child: Text(name))
                          ],
                          onChanged: (v) {
                            if (v != null) library.setDefaultCategory(v);
                          }));
                }),
          if (isEmbedded && library != null)
            ListenableBuilder(
                listenable: library,
                builder: (_, __) {
                  if (console) {
                    final current = library.gridColumns;
                    return PadActionRow(
                      icon: Icons.grid_view_outlined,
                      title: '书架网格列数',
                      trailingText: current == 0 ? '自动' : '$current 列',
                      onTap: () async {
                        final chosen = await showPadChoiceDialog<int>(
                          context: context,
                          title: '书架网格列数',
                          current: current,
                          options: [
                            const (value: 0, label: '自动', subtitle: null),
                            for (var i = 1; i <= 10; i++)
                              (value: i, label: '$i 列', subtitle: null),
                          ],
                        );
                        if (chosen != null) {
                          library.setGridColumns(chosen);
                        }
                      },
                    );
                  }
                  return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('书架网格列数'),
                      trailing: DropdownButton<int>(
                          value: library.gridColumns,
                          items: [
                            const DropdownMenuItem(
                                value: 0, child: Text('自动')),
                            for (var i = 1; i <= 10; i++)
                              DropdownMenuItem(value: i, child: Text('$i 列'))
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              library.setGridColumns(value);
                            }
                          }));
                }),
          if (!isEmbedded)
            if (console)
              Builder(builder: (context) {
                final currentId = categories.containsKey(defaultCategoryId)
                    ? defaultCategoryId
                    : null;
                final currentLabel =
                    currentId == null ? '默认' : categories[currentId]!.name;
                return PadActionRow(
                  icon: Icons.folder_special_outlined,
                  title: '添加到书架的默认分类',
                  trailingText: currentLabel,
                  onTap: () async {
                    final chosen = await showPadChoiceDialog<int>(
                      context: context,
                      title: '添加到书架的默认分类',
                      current: currentId ?? -1,
                      options: [
                        const (value: -1, label: '默认', subtitle: null),
                        for (final category in categories.values)
                          (
                            value: category.id,
                            label: category.name,
                            subtitle: null,
                          ),
                      ],
                    );
                    if (chosen != null) {
                      service.setLibraryDefaultCategoryId(
                        chosen == -1 ? null : chosen,
                      );
                    }
                  },
                );
              })
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('添加到书架的默认分类'),
                trailing: DropdownButton<int?>(
                  value: categories.containsKey(defaultCategoryId)
                      ? defaultCategoryId
                      : null,
                  underline: const SizedBox.shrink(),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('默认'),
                    ),
                    for (final category in categories.values)
                      DropdownMenuItem<int?>(
                        value: category.id,
                        child: Text(category.name),
                      ),
                  ],
                  onChanged: (value) =>
                      service.setLibraryDefaultCategoryId(value),
                ),
              ),
          _switchRow(
            title: '添加到书架时自动拉取章节与元数据',
            value: service.libraryAutoFetchOnAdd,
            onChanged: (value) => service.setLibraryAutoFetchOnAdd(value),
          ),
          _switchRow(
            title: '按分类独立记住书架排序',
            value: service.libraryPerCategorySort,
            onChanged: (value) => service.setLibraryPerCategorySort(value),
          ),
        ],
      ),
      if (isEmbedded) ...[
        const SizedBox(height: 12),
        _SettingsActionCard(
          icon: Icons.travel_explore_outlined,
          title: '聚合搜索与图源范围',
          subtitle: '管理参与搜索与浏览的内置图源及语言筛选',
          onTap: () => invokeEmbeddedSettingsBridge(
            context,
            EmbeddedSettingsBridge.openSearchSources,
            notify: notify,
          ),
        ),
        const SizedBox(height: 12),
        _SettingsActionCard(
          icon: Icons.extension_outlined,
          title: '扩展仓库管理',
          subtitle: '添加、刷新或移除扩展仓库索引',
          onTap: () => invokeEmbeddedSettingsBridge(
            context,
            EmbeddedSettingsBridge.openRepositories,
            notify: notify,
          ),
        ),
        const SizedBox(height: 12),
        _SettingsActionCard(
          icon: Icons.cookie_outlined,
          title: '图源 Cookie 与登录态',
          subtitle: '查看、导入或清理各图源的本地 Cookie',
          onTap: () => invokeEmbeddedSettingsBridge(
            context,
            EmbeddedSettingsBridge.openCookieManager,
            notify: notify,
          ),
        ),
      ],
    ]);
  }
}

class SuwayomiTrackingSettingsSection extends StatefulWidget {
  const SuwayomiTrackingSettingsSection({super.key});

  @override
  State<SuwayomiTrackingSettingsSection> createState() =>
      _SuwayomiTrackingSettingsSectionState();
}

class _SuwayomiTrackingSettingsSectionState
    extends _SettingsSectionState<SuwayomiTrackingSettingsSection> {
  @override
  Widget build(BuildContext context) {
    final isEmbedded = service.isEmbeddedMode;
    final enabled = !busy && !isEmbedded && service.status.connected;
    void openTrackers() {
      if (isEmbedded) {
        invokeEmbeddedSettingsBridge(
          context,
          EmbeddedSettingsBridge.openTrackers,
          notify: notify,
        );
        return;
      }
      Navigator.of(context).push(
        _slideRoute(const SuwayomiTrackersSettingsPage()),
      );
    }

    void openKoSync() {
      if (isEmbedded) {
        invokeEmbeddedSettingsBridge(
          context,
          EmbeddedSettingsBridge.openKoSync,
          notify: notify,
        );
        return;
      }
      Navigator.of(context).push(
        _slideRoute(const SuwayomiKoSyncPage()),
      );
    }

    final console = XboxGamepadService.instance.console.value;
    final trackingEnabled = service.trackingSyncEnabled;
    if (console) {
      return section([
        PadActionRow(
          icon: Icons.track_changes_outlined,
          title: '追踪器账号',
          subtitle: isEmbedded
              ? '管理内置书架第三方追踪平台，同步阅读进度与评分'
              : '登录第三方追踪平台，同步阅读进度与评分',
          trailingText: '管理账号',
          onTap: isEmbedded || enabled ? openTrackers : null,
        ),
        const SizedBox(height: 8),
        PadSwitchRow(
          icon: Icons.sync_rounded,
          title: '启用追踪与同步',
          subtitle: '关闭时添加到书架不会弹出追踪与同步窗口，也不会自动同步阅读进度',
          value: trackingEnabled,
          onChanged: service.setTrackingSyncEnabled,
        ),
        PadSwitchRow(
          title: '添加到书架时自动打开进度记录菜单',
          value: service.trackAutoOpenOnAdd,
          onChanged: trackingEnabled
              ? (value) => service.setTrackAutoOpenOnAdd(value)
              : null,
        ),
        PadSwitchRow(
          title: '阅读后自动同步进度',
          value: service.trackAutoSyncAfterRead,
          onChanged: trackingEnabled
              ? (value) => service.setTrackAutoSyncAfterRead(value)
              : null,
        ),
        PadSwitchRow(
          title: '标记为已读时同步章节进度',
          value: service.trackSyncOnManualRead,
          onChanged: trackingEnabled
              ? (value) => service.setTrackSyncOnManualRead(value)
              : null,
        ),
        const SizedBox(height: 8),
        PadActionRow(
          icon: Icons.sync_outlined,
          title: 'KOReader 同步',
          subtitle: isEmbedded
              ? '打开内置书架 KOReader 同步账号与策略设置'
              : '管理同步账号与阅读进度同步策略',
          onTap: isEmbedded || enabled ? openKoSync : null,
        ),
      ]);
    }

    return section([
      _SettingsActionCard(
        icon: Icons.track_changes_outlined,
        title: '追踪器账号',
        subtitle:
            isEmbedded ? '管理内置书架第三方追踪平台，同步阅读进度与评分' : '登录第三方追踪平台，同步阅读进度与评分',
        onTap: isEmbedded || enabled ? openTrackers : null,
        trailing: FilledButton.tonal(
          onPressed: isEmbedded || enabled ? openTrackers : null,
          child: const Text('管理账号'),
        ),
      ),
      const SizedBox(height: 12),
      _SettingsCard(
        title: '进度记录自动化',
        icon: Icons.auto_mode_outlined,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('启用追踪与同步'),
            subtitle: const Text('关闭时添加到书架不会弹出追踪与同步窗口，也不会自动同步阅读进度'),
            value: trackingEnabled,
            onChanged: service.setTrackingSyncEnabled,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('添加到书架时自动打开进度记录菜单'),
            value: service.trackAutoOpenOnAdd,
            onChanged: trackingEnabled
                ? (value) => service.setTrackAutoOpenOnAdd(value)
                : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('阅读后自动同步进度'),
            value: service.trackAutoSyncAfterRead,
            onChanged: trackingEnabled
                ? (value) => service.setTrackAutoSyncAfterRead(value)
                : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('标记为已读时同步章节进度'),
            value: service.trackSyncOnManualRead,
            onChanged: trackingEnabled
                ? (value) => service.setTrackSyncOnManualRead(value)
                : null,
          ),
        ],
      ),
      const SizedBox(height: 12),
      _SettingsActionCard(
        icon: Icons.sync_outlined,
        title: 'KOReader 同步',
        subtitle: isEmbedded ? '打开内置书架 KOReader 同步账号与策略设置' : '管理同步账号与阅读进度同步策略',
        onTap: isEmbedded || enabled ? openKoSync : null,
      ),
    ]);
  }
}

class SuwayomiDownloadUpdateSettingsSection extends StatefulWidget {
  const SuwayomiDownloadUpdateSettingsSection({super.key});

  @override
  State<SuwayomiDownloadUpdateSettingsSection> createState() =>
      _SuwayomiDownloadUpdateSettingsSectionState();
}

class _SuwayomiDownloadUpdateSettingsSectionState
    extends _SettingsSectionState<SuwayomiDownloadUpdateSettingsSection> {
  Future<void> _openDownloadsDirectory() => run('打开下载目录失败', () async {
        final path = service.effectiveDownloadsPath;
        if (path.isEmpty) return;
        final directory = await Directory(path).create(recursive: true);
        final command = Platform.isWindows
            ? 'explorer.exe'
            : Platform.isMacOS
                ? 'open'
                : 'xdg-open';
        final result = await Process.run(command, [directory.absolute.path]);
        if (result.exitCode != 0 &&
            !(Platform.isWindows && result.exitCode == 1)) {
          throw ProcessException(
              command, [path], '${result.stderr}', result.exitCode);
        }
      });

  Future<void> _pickDownloadsDirectory() => run(
        '修改下载目录失败',
        () => pickSuwayomiDownloadsDirectory(context, service, notify),
      );

  Widget _switchRow({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    if (XboxGamepadService.instance.console.value) {
      return PadSwitchRow(
        title: title,
        subtitle: subtitle,
        value: value,
        onChanged: onChanged,
      );
    }
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final console = XboxGamepadService.instance.console.value;
    final isEmbedded = service.isEmbeddedMode;
    final path = isEmbedded ? '' : service.effectiveDownloadsPath;
    final enabled = !busy && !isEmbedded && service.status.connected;
    return section([
      _SettingsCard(
        title: '下载目录与格式',
        icon: Icons.folder_outlined,
        children: [
          Text(
              isEmbedded
                  ? '下载目录、CBZ 格式与离线队列由嵌入式本地引擎管理，可点击下方按钮打开完整下载设置。'
                  : (path.isEmpty ? '未连接后端' : path),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  )),
          const SizedBox(height: 10),
          if (isEmbedded)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.tune_outlined, size: 18),
                  label: const Text('打开下载设置'),
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.openDownloadSettings,
                    notify: notify,
                  ),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.storage_outlined, size: 18),
                  label: const Text('数据与存储'),
                  onPressed: () => invokeEmbeddedSettingsBridge(
                    context,
                    EmbeddedSettingsBridge.openDataStorage,
                    notify: notify,
                  ),
                ),
              ],
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('打开下载目录'),
                  onPressed:
                      busy || path.isEmpty ? null : _openDownloadsDirectory,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('修改目录'),
                  onPressed: enabled ? _pickDownloadsDirectory : null,
                ),
                if (service.backendDownloadsPath.isNotEmpty)
                  TextButton(
                    onPressed: enabled
                        ? () => run(
                            '恢复默认目录失败',
                            () => service.updateDownloadSettings(
                                downloadsPath: ''))
                        : null,
                    child: const Text('恢复默认'),
                  ),
              ],
            ),
            _switchRow(
              title: '下载为 CBZ 压缩包',
              subtitle: '关闭时按文件夹保存图片',
              value: service.backendDownloadAsCbz,
              onChanged: enabled
                  ? (value) => run(
                      '更新设置失败',
                      () =>
                          service.updateDownloadSettings(downloadAsCbz: value))
                  : null,
            ),
          ],
        ],
      ),
      const SizedBox(height: 12),
      _DownloadPathRulesCard(service: service, notify: notify),
      const SizedBox(height: 12),
      if (isEmbedded)
        _SettingsActionCard(
            title: '下载自动化',
            subtitle: '阅读预下载、读完清理、保留最近章节与书签保护',
            icon: Icons.downloading_outlined,
            onTap: () => invokeEmbeddedSettingsBridge(
                context, EmbeddedSettingsBridge.openDownloadSettings,
                notify: notify))
      else
        _SettingsCard(
          title: '下载自动化',
          icon: Icons.downloading_outlined,
          children: [
            if (console)
              Builder(builder: (context) {
                const modes = [
                  (0, '关闭'),
                  (1, '读完当前话即删'),
                  (2, '保留最近 1 话'),
                  (3, '保留最近 2 话'),
                ];
                final currentLabel = modes
                        .where((e) => e.$1 == service.downloadAutoDeleteMode)
                        .firstOrNull
                        ?.$2 ??
                    '关闭';
                return PadActionRow(
                  icon: Icons.auto_delete_outlined,
                  title: '读完自动删除已下载章节',
                  trailingText: currentLabel,
                  onTap: () async {
                    final chosen = await showPadChoiceDialog<int>(
                      context: context,
                      title: '读完自动删除已下载章节',
                      current: service.downloadAutoDeleteMode,
                      options: [
                        for (final (v, label) in modes)
                          (value: v, label: label, subtitle: null),
                      ],
                    );
                    if (chosen != null) {
                      service.setDownloadAutoDeleteMode(chosen);
                    }
                  },
                );
              })
            else ...[
              Text('读完自动删除已下载章节', style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final (value, label) in const [
                    (0, '关闭'),
                    (1, '读完当前话即删'),
                    (2, '保留最近 1 话'),
                    (3, '保留最近 2 话'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: service.downloadAutoDeleteMode == value,
                      onSelected: (_) =>
                          service.setDownloadAutoDeleteMode(value),
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            _switchRow(
              title: '手动标记为已读后删除',
              value: service.downloadDeleteOnManualRead,
              onChanged: (value) =>
                  service.setDownloadDeleteOnManualRead(value),
            ),
            _switchRow(
              title: '允许删除添加了书签的章节',
              value: service.downloadAllowDeleteBookmarked,
              onChanged: (value) =>
                  service.setDownloadAllowDeleteBookmarked(value),
            ),
            if (console)
              Builder(builder: (context) {
                const counts = [
                  (0, '关闭'),
                  (1, '1 话'),
                  (2, '2 话'),
                  (3, '3 话'),
                  (5, '5 话'),
                ];
                final currentLabel = counts
                        .where((e) => e.$1 == service.downloadReadAheadCount)
                        .firstOrNull
                        ?.$2 ??
                    '关闭';
                return PadActionRow(
                  icon: Icons.downloading_outlined,
                  title: '阅读时预先下载下一话',
                  trailingText: currentLabel,
                  onTap: () async {
                    final chosen = await showPadChoiceDialog<int>(
                      context: context,
                      title: '阅读时预先下载下一话',
                      current: service.downloadReadAheadCount,
                      options: [
                        for (final (v, label) in counts)
                          (value: v, label: label, subtitle: null),
                      ],
                    );
                    if (chosen != null) {
                      service.setDownloadReadAheadCount(chosen);
                    }
                  },
                );
              })
            else ...[
              const SizedBox(height: 8),
              Text('阅读时预先下载下一话', style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final (value, label) in const [
                    (0, '关闭'),
                    (1, '1 话'),
                    (2, '2 话'),
                    (3, '3 话'),
                    (5, '5 话'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: service.downloadReadAheadCount == value,
                      onSelected: (_) =>
                          service.setDownloadReadAheadCount(value),
                    ),
                ],
              ),
            ],
          ],
        ),
      const SizedBox(height: 12),
      _SettingsActionCard(
        icon: Icons.tune_outlined,
        title: '更新策略与缓存清理',
        subtitle: isEmbedded ? '管理自动更新与定时任务' : '并发下载、自动更新与缓存清理',
        onTap: isEmbedded
            ? () => invokeEmbeddedSettingsBridge(
                  context,
                  EmbeddedSettingsBridge.openSyncAndBackup,
                  notify: notify,
                )
            : () => Navigator.of(context).push(
                  _slideRoute(const SuwayomiServerSettingsPage()),
                ),
      ),
      if (Platform.isWindows) ...[
        const SizedBox(height: 12),
        _SettingsCard(
          title: '系统通知',
          icon: Icons.notifications_outlined,
          children: [
            _switchRow(
              title: 'Windows 原生更新通知',
              subtitle: '书架检查更新完成后发送系统通知',
              value: service.enableUpdateNotifications,
              onChanged: (value) => service.setEnableUpdateNotifications(value),
            ),
            _switchRow(
              title: '下载完成系统通知',
              subtitle: '章节下载批次完成后发送 Windows 原生通知',
              value: service.downloadNotifyOnComplete,
              onChanged: (value) => service.setDownloadNotifyOnComplete(value),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.notifications_active_outlined, size: 18),
                label: const Text('测试通知'),
                onPressed: () async {
                  await SuwayomiWinNotify.show(
                    title: 'Yomihime',
                    body: 'Windows 原生更新通知已就绪',
                  );
                  notify('已发送测试通知');
                },
              ),
            ),
          ],
        ),
      ],
    ]);
  }
}

Color _settingsCardColor(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return colors.surface == Colors.black
      ? const Color(0xFF0B0B0E)
      : colors.surfaceContainerLow;
}

RoundedRectangleBorder _settingsCardShape(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  final isAmoled = colors.surface == Colors.black;
  return RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: BorderSide(
      color: colors.outlineVariant.withValues(alpha: isAmoled ? .62 : .42),
    ),
  );
}

class _SettingsIconBadge extends StatelessWidget {
  const _SettingsIconBadge({required this.icon, this.size = 36});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = colors.brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: isDark ? .18 : .10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: size * 0.54, color: colors.primary),
    );
  }
}

class _SettingsActionCard extends StatelessWidget {
  const _SettingsActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: _settingsCardColor(context),
      shape: _settingsCardShape(context),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: _SettingsIconBadge(icon: icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: trailing ?? const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

class _DownloadPathRulesCard extends StatefulWidget {
  const _DownloadPathRulesCard({required this.service, required this.notify});

  final SuwayomiService service;
  final void Function(String message) notify;

  @override
  State<_DownloadPathRulesCard> createState() => _DownloadPathRulesCardState();
}

class _DownloadPathRulesCardState extends State<_DownloadPathRulesCard> {
  static const _presets = <(String, String)>[
    ('默认（遵循开关）', ''),
    ('来源 / 漫画 / 章节', '{source}/{manga}/{scanlatorPrefix}{chapter}'),
    ('漫画 / 章节', '{manga}/{chapter}'),
    ('来源 / 漫画 - 章节', '{source}/{manga} - {chapter}'),
    ('平铺：漫画 - 章节', '{manga} - {chapter}'),
    ('作者 / 漫画 / 章节', '{author}/{manga}/{chapter}'),
  ];

  static const _tokens = <String>[
    '{source}',
    '{sourceId}',
    '{manga}',
    '{mangaId}',
    '{author}',
    '{chapter}',
    '{chapterId}',
    '{chapterNumber}',
    '{scanlator}',
    '{scanlatorPrefix}',
  ];

  late final TextEditingController _templateCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _templateCtrl =
        TextEditingController(text: widget.service.downloadPathTemplate);
  }

  @override
  void dispose() {
    _templateCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveTemplate(String value) async {
    setState(() => _saving = true);
    try {
      await widget.service.setDownloadPathPolicy(pathTemplate: value);
      if (!mounted) return;
      final syncErr = widget.service.lastDownloadPathPolicySyncError;
      if (widget.service.isEmbeddedMode) {
        widget.notify('命名模板已本地保存（嵌入式模式无需同步到旧版后端）');
      } else if (!widget.service.status.connected) {
        widget.notify('命名模板已本地保存，连接后端后自动同步');
      } else if (syncErr != null) {
        widget.notify('命名模板已保存（后端同步失败：$syncErr）');
      } else {
        widget.notify('已保存并同步下载路径规则');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final colors = Theme.of(context).colorScheme;
    final preview = s.previewDownloadPath(pathTemplate: _templateCtrl.text);
    final ext = s.backendDownloadAsCbz ? '.cbz' : '/';
    final usingCustom = _templateCtrl.text.trim().isNotEmpty;
    final syncText = s.isEmbeddedMode
        ? '嵌入式模式：仅本地保存规则，无需连接旧版 Suwayomi-Server'
        : !s.status.connected
            ? '后端未连接，连接后自动同步'
            : s.lastDownloadPathPolicySyncError != null
                ? '后端同步失败：${s.lastDownloadPathPolicySyncError}'
                : '已同步到后端（仅影响新下载）';

    final console = XboxGamepadService.instance.console.value;
    Widget switchRow({
      required String title,
      required String subtitle,
      required bool value,
      required ValueChanged<bool>? onChanged,
    }) {
      if (console) {
        return PadSwitchRow(
          title: title,
          subtitle: subtitle,
          value: value,
          onChanged: onChanged,
        );
      }
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(subtitle),
        value: value,
        onChanged: onChanged,
      );
    }

    return _SettingsCard(
      title: '下载路径与命名规则',
      icon: Icons.drive_file_rename_outline,
      children: [
        switchRow(
          title: '按来源/网站创建子文件夹',
          subtitle:
              usingCustom ? '已使用自定义路径模板，此开关暂被模板覆盖' : '关闭后不再按图源名称创建一级目录',
          value: s.downloadCreateSourceFolder,
          onChanged: usingCustom || _saving
              ? null
              : (v) => s.setDownloadPathPolicy(createSourceFolder: v),
        ),
        switchRow(
          title: '按漫画名创建子文件夹',
          subtitle: usingCustom
              ? '已使用自定义路径模板，此开关暂被模板覆盖'
              : '关闭后将自动在章节名前拼接漫画名，防止重名覆盖',
          value: s.downloadCreateMangaFolder,
          onChanged: usingCustom || _saving
              ? null
              : (v) => s.setDownloadPathPolicy(createMangaFolder: v),
        ),
        switchRow(
          title: '自动生成 ComicInfo.xml 元数据',
          subtitle: '关闭后下载文件夹或 CBZ 内仅保留漫画图片',
          value: s.downloadIncludeComicInfo,
          onChanged: _saving
              ? null
              : (v) => s.setDownloadPathPolicy(includeComicInfo: v),
        ),
        const Divider(height: 20),
        if (console)
          Builder(builder: (context) {
            final current = _templateCtrl.text.trim();
            final matchedLabel = _presets
                    .where((e) => e.$2 == current)
                    .firstOrNull
                    ?.$1 ??
                '自定义模板';
            return PadActionRow(
              icon: Icons.folder_copy_outlined,
              title: '常用路径模板',
              trailingText: matchedLabel,
              onTap: _saving
                  ? null
                  : () async {
                      final chosen = await showPadChoiceDialog<String>(
                        context: context,
                        title: '常用路径模板',
                        current: current,
                        options: [
                          for (final (label, tpl) in _presets)
                            (
                              value: tpl,
                              label: label,
                              subtitle: tpl.isEmpty ? null : tpl,
                            ),
                        ],
                      );
                      if (chosen != null && mounted) {
                        setState(() => _templateCtrl.text = chosen);
                        await _saveTemplate(chosen);
                      }
                    },
            );
          })
        else ...[
          Text('常用路径模板', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final (label, tpl) in _presets)
                ChoiceChip(
                  label: Text(label),
                  selected: _templateCtrl.text.trim() == tpl,
                  onSelected: _saving
                      ? null
                      : (_) {
                          setState(() => _templateCtrl.text = tpl);
                          _saveTemplate(tpl);
                        },
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _templateCtrl,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: '自定义路径 / 命名模板（留空遵循上方开关）',
            hintText: '例如：{source}/{manga}/{scanlatorPrefix}{chapter}',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final token in _tokens)
              ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text(token, style: const TextStyle(fontSize: 11)),
                onPressed: _saving
                    ? null
                    : () {
                        final text = _templateCtrl.text;
                        final sel = _templateCtrl.selection;
                        final next = sel.isValid && sel.start >= 0
                            ? text.replaceRange(sel.start, sel.end, token)
                            : '$text$token';
                        setState(() {
                          _templateCtrl.text = next;
                          _templateCtrl.selection = TextSelection.collapsed(
                            offset: next.length,
                          );
                        });
                      },
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '预览路径：$preview$ext',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                '$syncText；系统会自动清洗非法字符并禁止路径穿越（..）。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 11,
                    ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.save_outlined, size: 18),
              label: const Text('保存模板'),
              onPressed:
                  _saving ? null : () => _saveTemplate(_templateCtrl.text),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.restore_outlined, size: 18),
              label: const Text('恢复默认'),
              onPressed: _saving
                  ? null
                  : () async {
                      setState(() => _templateCtrl.text = '');
                      await s.setDownloadPathPolicy(
                        createSourceFolder: true,
                        createMangaFolder: true,
                        pathTemplate: '',
                        includeComicInfo: true,
                      );
                      if (mounted) widget.notify('已恢复默认下载路径与命名规则');
                    },
            ),
          ],
        ),
      ],
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.title,
    required this.children,
    this.icon,
  });

  final String title;
  final IconData? icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: _settingsCardColor(context),
      shape: _settingsCardShape(context),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  _SettingsIconBadge(icon: icon!, size: 30),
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
              ],
            ),
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: .38),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}
