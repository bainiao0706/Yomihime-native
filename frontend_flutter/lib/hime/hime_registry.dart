/// Persistence, priority ordering, safe-mode recovery, and resource resolution
/// for installed `.hime` v1 plugins.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/foundation/log.dart';

import 'hime_manifest.dart';
import 'hime_permissions.dart';

/// Thrown when plugin local storage exceeds its quota or cannot be persisted.
class HimeStorageException implements Exception {
  const HimeStorageException(this.message);

  final String message;

  @override
  String toString() => 'HimeStorageException: $message';
}

/// Metadata and runtime state of an installed `.hime` plugin.
class HimeInstalledPlugin {
  const HimeInstalledPlugin({
    required this.manifest,
    required this.enabled,
    required this.priority,
    required this.grantedPermissions,
    required this.installDir,
    this.previousDir,
    required this.installedAt,
    required this.updatedAt,
    this.crashCount = 0,
    this.safeModeDisabled = false,
    this.lastError,
  });

  final HimeManifest manifest;
  final bool enabled;
  final int priority;
  final Set<String> grantedPermissions;
  final String installDir;
  final String? previousDir;
  final DateTime installedAt;
  final DateTime updatedAt;
  final int crashCount;
  final bool safeModeDisabled;
  final String? lastError;

  String get id => manifest.id;

  bool get isActive => enabled && !safeModeDisabled;

  bool get hasPreviousVersion =>
      previousDir != null &&
      previousDir!.isNotEmpty &&
      Directory(previousDir!).existsSync();

  HimeInstalledPlugin copyWith({
    HimeManifest? manifest,
    bool? enabled,
    int? priority,
    Set<String>? grantedPermissions,
    String? installDir,
    String? previousDir,
    bool clearPreviousDir = false,
    DateTime? installedAt,
    DateTime? updatedAt,
    int? crashCount,
    bool? safeModeDisabled,
    String? lastError,
    bool clearLastError = false,
  }) {
    return HimeInstalledPlugin(
      manifest: manifest ?? this.manifest,
      enabled: enabled ?? this.enabled,
      priority: priority ?? this.priority,
      grantedPermissions: grantedPermissions != null
          ? Set<String>.unmodifiable(grantedPermissions)
          : this.grantedPermissions,
      installDir: installDir ?? this.installDir,
      previousDir: clearPreviousDir ? null : (previousDir ?? this.previousDir),
      installedAt: installedAt ?? this.installedAt,
      updatedAt: updatedAt ?? this.updatedAt,
      crashCount: crashCount ?? this.crashCount,
      safeModeDisabled: safeModeDisabled ?? this.safeModeDisabled,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'manifest': manifest.toJson(),
      'enabled': enabled,
      'priority': priority,
      'grantedPermissions': grantedPermissions.toList(growable: false),
      'installDir': installDir,
      if (previousDir != null) 'previousDir': previousDir,
      'installedAt': installedAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'crashCount': crashCount,
      'safeModeDisabled': safeModeDisabled,
      if (lastError != null) 'lastError': lastError,
    };
  }

  factory HimeInstalledPlugin.fromJson(
    Map<String, dynamic> json, {
    Directory? rootDir,
  }) {
    final manifestJson = json['manifest'];
    if (manifestJson is! Map) {
      throw const FormatException('Missing manifest in registry entry');
    }
    final manifest =
        HimeManifest.fromJson(Map<String, dynamic>.from(manifestJson));
    final rawPerms = json['grantedPermissions'];
    final granted = <String>{};
    if (rawPerms is List) {
      for (final item in rawPerms) {
        if (item is String && HimePermissions.isKnown(item)) {
          granted.add(item);
        }
      }
    }
    final installedAt = DateTime.tryParse(json['installedAt']?.toString() ?? '')
            ?.toUtc() ??
        DateTime.now().toUtc();
    final updatedAt = DateTime.tryParse(json['updatedAt']?.toString() ?? '')
            ?.toUtc() ??
        installedAt;

    final installDir = json['installDir']?.toString() ?? '';
    final previousDir = json['previousDir']?.toString();
    if (rootDir != null) {
      _validateContainedDir(installDir, rootDir, field: 'installDir');
      if (previousDir != null && previousDir.isNotEmpty) {
        _validateContainedDir(previousDir, rootDir, field: 'previousDir');
      }
    }

    return HimeInstalledPlugin(
      manifest: manifest,
      enabled: json['enabled'] == true,
      priority: (json['priority'] is int) ? json['priority'] as int : 0,
      grantedPermissions: Set<String>.unmodifiable(granted),
      installDir: installDir,
      previousDir: previousDir,
      installedAt: installedAt,
      updatedAt: updatedAt,
      crashCount: (json['crashCount'] is int) ? json['crashCount'] as int : 0,
      safeModeDisabled: json['safeModeDisabled'] == true,
      lastError: json['lastError']?.toString(),
    );
  }

  static void _validateContainedDir(
    String rawPath,
    Directory rootDir, {
    required String field,
  }) {
    if (rawPath.trim().isEmpty) {
      throw FormatException('Invalid empty $field in registry entry');
    }
    final normalizedRoot = p.normalize(p.absolute(rootDir.path));
    final normalizedCandidate = p.normalize(p.absolute(rawPath));
    if (!p.isWithin(normalizedRoot, normalizedCandidate)) {
      throw FormatException(
        'Registry entry $field escapes plugins root: "$rawPath"',
      );
    }
    final candidateDir = Directory(normalizedCandidate);
    final isLink = FileSystemEntity.isLinkSync(normalizedCandidate);
    if (rootDir.existsSync() && (candidateDir.existsSync() || isLink)) {
      try {
        final canonicalRoot = p.normalize(rootDir.resolveSymbolicLinksSync());
        final canonicalCandidate =
            p.normalize(candidateDir.resolveSymbolicLinksSync());
        if (!p.isWithin(canonicalRoot, canonicalCandidate)) {
          throw FormatException(
            'Registry entry $field resolves outside plugins root: "$rawPath"',
          );
        }
      } on FormatException {
        rethrow;
      } catch (e) {
        throw FormatException(
          'Failed to verify canonical path for $field: $e',
        );
      }
    }
  }
}

/// Active theme resolved from the highest-priority enabled theme plugin.
class HimeResolvedTheme {
  const HimeResolvedTheme({
    required this.pluginId,
    this.backgroundPath,
    required this.opacity,
    this.accentColor,
    this.fontFamily,
  });

  final String pluginId;
  final String? backgroundPath;
  final double opacity;
  final String? accentColor;
  final String? fontFamily;
}

/// Merged locale dictionary resolved across enabled `i18n.extend` plugins.
class HimeResolvedLocale {
  const HimeResolvedLocale({
    required this.code,
    required this.name,
    this.fallback,
    required this.rtl,
    this.fontFamily,
    required this.strings,
    required this.sourcePluginIds,
  });

  final String code;
  final String name;
  final String? fallback;
  final bool rtl;
  final String? fontFamily;
  final Map<String, String> strings;
  final List<String> sourcePluginIds;
}

/// Registered custom page from an active `page.register` plugin.
class HimeRegisteredPage {
  const HimeRegisteredPage({
    required this.pluginId,
    required this.pluginName,
    required this.page,
    required this.absolutePath,
    required this.grantedPermissions,
  });

  final String pluginId;
  final String pluginName;
  final HimePageEntry page;
  final String absolutePath;
  final Set<String> grantedPermissions;
}

/// Central registry managing installed `.hime` plugins, priority, isolation,
/// safe mode, and resolved runtime resources.
class HimeRegistry extends ChangeNotifier {
  HimeRegistry._({Directory? rootDir}) : _overrideRootDir = rootDir {
    _unregisterLabsHook =
        LabsConfig.instance.registerResetHook(_handleLabsReset);
  }

  static HimeRegistry? _instance;

  /// Singleton registry using `${App.dataPath}/hime_plugins`.
  static HimeRegistry get instance => _instance ??= HimeRegistry._();

  /// Isolated registry instance backed by [root] for unit tests.
  factory HimeRegistry.forTesting(Directory root) {
    return HimeRegistry._(rootDir: root);
  }

  /// Maximum serialized UTF-8 byte size for a plugin's `storage.json` (1 MiB).
  static const int maxStorageBytes = 1024 * 1024;

  static const String _registryFileName = 'registry.json';
  static const String _bootingMarkerName = '.booting';

  final Directory? _overrideRootDir;
  VoidCallback? _unregisterLabsHook;

  final List<HimeInstalledPlugin> _plugins = <HimeInstalledPlugin>[];
  HimeResolvedTheme? _activeTheme;
  Map<String, HimeResolvedLocale> _activeLocales =
      const <String, HimeResolvedLocale>{};
  List<HimeRegisteredPage> _registeredPages = const <HimeRegisteredPage>[];
  bool _loaded = false;

  bool get loaded => _loaded;

  Directory get rootDir {
    final override = _overrideRootDir;
    if (override != null) {
      return override;
    }
    return Directory(p.join(App.dataPath, 'hime_plugins'));
  }

  File get _registryFile => File(p.join(rootDir.path, _registryFileName));

  /// All installed plugins sorted by priority (index 0 = highest priority).
  List<HimeInstalledPlugin> get plugins =>
      List<HimeInstalledPlugin>.unmodifiable(_plugins);

  /// Plugins currently auto-disabled due to a startup/runtime crash.
  List<HimeInstalledPlugin> get safeModeDisabledPlugins =>
      List<HimeInstalledPlugin>.unmodifiable(
        _plugins.where((plugin) => plugin.safeModeDisabled),
      );

  /// Highest-priority active plugin theme, or `null` if none active.
  HimeResolvedTheme? get activeTheme => _activeTheme;

  /// Merged locale dictionaries across active `i18n.extend` plugins.
  Map<String, HimeResolvedLocale> get activeLocales => _activeLocales;

  /// Active custom pages across active `page.register` plugins in priority order.
  List<HimeRegisteredPage> get registeredPages => _registeredPages;

  /// Looks up an installed plugin by [id].
  HimeInstalledPlugin? getPlugin(String id) {
    for (final plugin in _plugins) {
      if (plugin.id == id) {
        return plugin;
      }
    }
    return null;
  }

  /// Loads `registry.json` from [rootDir], auto-disables any plugin with an
  /// unfinished boot marker (crash recovery), and rebuilds resolved caches.
  Future<void> load() async {
    if (!await rootDir.exists()) {
      await rootDir.create(recursive: true);
    }

    _plugins.clear();
    var dirty = false;

    if (await _registryFile.exists()) {
      try {
        final raw = await _registryFile.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            final rawPlugins = decoded['plugins'];
            if (rawPlugins is List) {
              for (final item in rawPlugins) {
                if (item is Map) {
                  try {
                    _plugins.add(
                      HimeInstalledPlugin.fromJson(
                        Map<String, dynamic>.from(item),
                        rootDir: rootDir,
                      ),
                    );
                  } catch (e, s) {
                    LogManager.addLog(
                      LogLevel.warning,
                      'HimeRegistry',
                      'Skipping invalid plugin entry in registry.json: $e\n$s',
                    );
                    dirty = true;
                  }
                }
              }
            }
          }
        }
      } catch (e, s) {
        LogManager.addLog(
          LogLevel.warning,
          'HimeRegistry',
          'Failed to parse registry.json: $e\n$s',
        );
      }
    }

    _plugins.sort((a, b) => a.priority.compareTo(b.priority));
    _normalizePriorities();

    // Detect unfinished boot markers from a prior crash and enter safe mode.
    for (var i = 0; i < _plugins.length; i++) {
      final plugin = _plugins[i];
      final marker = _bootMarkerFile(plugin.id);
      if (await marker.exists()) {
        try {
          await marker.delete();
        } catch (_) {}
        _plugins[i] = plugin.copyWith(
          enabled: false,
          safeModeDisabled: true,
          crashCount: plugin.crashCount + 1,
          lastError: '插件在上次启动过程中异常中断，已自动进入安全模式并禁用',
          updatedAt: DateTime.now().toUtc(),
        );
        dirty = true;
      }
    }

    if (await _initializePlugins()) dirty = true;
    _loaded = true;
    if (dirty) {
      await _save();
    }
    notifyListeners();
  }

  /// Enables or disables plugin [id]. Re-enabling clears safe-mode lock and
  /// resets crash state.
  Future<void> setEnabled(String id, bool enabled) async {
    final index = _plugins.indexWhere((plugin) => plugin.id == id);
    if (index < 0) {
      return;
    }
    final current = _plugins[index];
    _plugins[index] = current.copyWith(
      enabled: enabled,
      safeModeDisabled: enabled ? false : current.safeModeDisabled,
      crashCount: enabled ? 0 : current.crashCount,
      clearLastError: enabled,
      updatedAt: DateTime.now().toUtc(),
    );
    await _save();
    _rebuildResolvedCaches();
    notifyListeners();
  }

  /// Reorders plugins using Flutter's [ReorderableListView] index semantics
  /// (if `oldIndex < newIndex`, `newIndex` is decremented by 1 before insert).
  Future<void> reorder(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _plugins.length) {
      return;
    }
    var targetIndex = newIndex;
    if (oldIndex < targetIndex) {
      targetIndex -= 1;
    }
    if (targetIndex < 0 || targetIndex >= _plugins.length) {
      return;
    }
    if (oldIndex == targetIndex) {
      return;
    }
    final item = _plugins.removeAt(oldIndex);
    _plugins.insert(targetIndex, item);
    _normalizePriorities();
    await _save();
    _rebuildResolvedCaches();
    notifyListeners();
  }

  /// Moves plugin [id] one slot higher in priority (toward index 0).
  Future<void> moveUp(String id) async {
    final index = _plugins.indexWhere((plugin) => plugin.id == id);
    if (index <= 0) {
      return;
    }
    final item = _plugins.removeAt(index);
    _plugins.insert(index - 1, item);
    _normalizePriorities();
    await _save();
    _rebuildResolvedCaches();
    notifyListeners();
  }

  /// Moves plugin [id] one slot lower in priority (away from index 0).
  Future<void> moveDown(String id) async {
    final index = _plugins.indexWhere((plugin) => plugin.id == id);
    if (index < 0 || index >= _plugins.length - 1) {
      return;
    }
    final item = _plugins.removeAt(index);
    _plugins.insert(index + 1, item);
    _normalizePriorities();
    await _save();
    _rebuildResolvedCaches();
    notifyListeners();
  }

  /// Registers a newly installed plugin or updates an existing one in place.
  Future<void> registerInstalled(HimeInstalledPlugin plugin) async {
    final before = _plugins.toList();
    final index = _plugins.indexWhere((existing) => existing.id == plugin.id);
    if (index >= 0) {
      final existing = _plugins[index];
      _plugins[index] = plugin.copyWith(
        priority: existing.priority,
        installedAt: existing.installedAt,
        safeModeDisabled: false,
        crashCount: 0,
        clearLastError: true,
      );
    } else {
      _plugins.add(plugin.copyWith(priority: _plugins.length));
    }
    _normalizePriorities();
    try {
      await _save();
    } catch (_) {
      _plugins
        ..clear()
        ..addAll(before);
      rethrow;
    }
    _rebuildResolvedCaches();
    notifyListeners();
  }

  /// Rolls back plugin [id] by swapping `previous/` back to `current/` and
  /// re-reading its manifest. Returns `false` if no previous version exists.
  Future<bool> rollback(String id) async {
    final index = _plugins.indexWhere((plugin) => plugin.id == id);
    if (index < 0) {
      return false;
    }
    final plugin = _plugins[index];
    final previousPath = plugin.previousDir;
    if (previousPath == null || previousPath.isEmpty) {
      return false;
    }
    final currentDir = Directory(plugin.installDir);
    final previousDir = Directory(previousPath);
    if (!await previousDir.exists()) {
      return false;
    }

    final pluginRoot = Directory(p.join(rootDir.path, id));
    final tempDir = Directory(
      p.join(
        pluginRoot.path,
        '.rollback_tmp_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );

    final canonicalRoot = p.normalize(rootDir.resolveSymbolicLinksSync());
    final canonicalPrev = p.normalize(previousDir.resolveSymbolicLinksSync());
    if (!p.isWithin(canonicalRoot, canonicalPrev)) {
      throw StateError('待回滚的插件目录越界');
    }

    final manifestFile = File(p.join(canonicalPrev, 'manifest.json'));
    if (!await manifestFile.exists()) {
      throw StateError('待回滚的插件目录缺少 manifest.json');
    }
    final canonicalManifest =
        p.normalize(manifestFile.resolveSymbolicLinksSync());
    if (!p.isWithin(canonicalPrev, canonicalManifest)) {
      throw StateError('待回滚的 manifest.json 越界');
    }
    final decoded = jsonDecode(await manifestFile.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw StateError('待回滚的 manifest.json 格式无效');
    }
    final restoredManifest = HimeManifest.fromJson(decoded);
    final restoredPerms = plugin.grantedPermissions
        .intersection(restoredManifest.permissions.toSet());

    if (restoredManifest.id != id) throw StateError('回滚包 ID 不匹配');
    for (final path in restoredManifest.referencedFiles) {
      final refFile = File(
        p.joinAll(<String>[canonicalPrev, ...path.split('/')]),
      );
      if (!await refFile.exists()) {
        throw StateError('回滚包缺少文件 $path');
      }
      final canonicalRef = p.normalize(refFile.resolveSymbolicLinksSync());
      if (!p.isWithin(canonicalPrev, canonicalRef)) {
        throw StateError('回滚包引用文件越界: $path');
      }
    }
    var moved = false, promoted = false, swapped = false;
    try {
      if (await currentDir.exists()) {
        await currentDir.rename(tempDir.path);
        moved = true;
      }
      await previousDir.rename(currentDir.path);
      promoted = true;
      if (moved) {
        await tempDir.rename(previousDir.path);
        swapped = true;
      }
      _plugins[index] = plugin.copyWith(
        manifest: restoredManifest,
        grantedPermissions: restoredPerms,
        previousDir: await previousDir.exists() ? previousDir.path : null,
        clearPreviousDir: !await previousDir.exists(),
        safeModeDisabled: false,
        crashCount: 0,
        clearLastError: true,
        updatedAt: DateTime.now().toUtc(),
      );
      await _save();
    } catch (_) {
      _plugins[index] = plugin;
      if (swapped) {
        try {
          if (await previousDir.exists() && !await tempDir.exists()) {
            await previousDir.rename(tempDir.path);
          }
        } catch (_) {}
      }
      if (promoted) {
        try {
          if (await currentDir.exists() && !await previousDir.exists()) {
            await currentDir.rename(previousDir.path);
          }
        } catch (_) {}
      }
      if (moved) {
        try {
          if (await tempDir.exists() && !await currentDir.exists()) {
            await tempDir.rename(currentDir.path);
          }
        } catch (_) {}
      }
      rethrow;
    }
    _rebuildResolvedCaches();
    notifyListeners();
    return true;
  }

  String _validatePluginId(String id) {
    if (!isValidHimePluginId(id)) {
      throw ArgumentError.value(id, 'id', '无效的插件 ID');
    }
    return id;
  }

  /// Uninstalls plugin [id]. By default preserves `<root>/<id>/data/` unless
  /// [deleteData] is `true`.
  Future<void> uninstall(String id, {bool deleteData = false}) async {
    _validatePluginId(id);
    final index = _plugins.indexWhere((plugin) => plugin.id == id);
    HimeInstalledPlugin? removed;
    if (index >= 0) {
      removed = _plugins.removeAt(index);
    }

    final pluginRoot = Directory(p.join(rootDir.path, id));
    if (deleteData) {
      if (await pluginRoot.exists()) {
        await pluginRoot.delete(recursive: true);
      }
    } else {
      final currentDir = removed != null
          ? Directory(removed.installDir)
          : Directory(p.join(pluginRoot.path, 'current'));
      final previousDir = (removed?.previousDir != null)
          ? Directory(removed!.previousDir!)
          : Directory(p.join(pluginRoot.path, 'previous'));
      final bootMarker = _bootMarkerFile(id);

      if (await currentDir.exists()) {
        await currentDir.delete(recursive: true);
      }
      if (await previousDir.exists()) {
        await previousDir.delete(recursive: true);
      }
      if (await bootMarker.exists()) {
        await bootMarker.delete();
      }
    }

    _normalizePriorities();
    await _save();
    _rebuildResolvedCaches();
    notifyListeners();
  }

  /// Clears isolated user data at `<root>/<id>/data/`.
  Future<void> clearPluginData(String id) async {
    _validatePluginId(id);
    final dataDir = Directory(p.join(rootDir.path, id, 'data'));
    if (await dataDir.exists()) {
      await dataDir.delete(recursive: true);
    }
  }

  File _storageFile(String id) {
    _validatePluginId(id);
    return File(p.join(rootDir.path, id, 'data', 'storage.json'));
  }

  /// Reads the plugin's isolated JSON storage map at `<root>/<id>/data/storage.json`.
  Map<String, dynamic> readStorage(String id) {
    final file = _storageFile(id);
    if (!file.existsSync()) {
      return <String, dynamic>{};
    }
    try {
      final raw = file.readAsStringSync();
      if (raw.trim().isEmpty) {
        return <String, dynamic>{};
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (e, s) {
      LogManager.addLog(
        LogLevel.warning,
        'HimeRegistry',
        'Failed to read storage for $id: $e\n$s',
      );
    }
    return <String, dynamic>{};
  }

  /// Writes [data] to `<root>/<id>/data/storage.json`, enforcing the 1 MiB cap.
  Future<void> writeStorage(String id, Map<String, dynamic> data) async {
    final encoded = jsonEncode(data);
    final bytes = utf8.encode(encoded);
    if (bytes.length > maxStorageBytes) {
      throw HimeStorageException(
        '插件 "$id" 的本地存储超出 1 MiB 上限（当前 ${bytes.length} 字节）',
      );
    }
    final file = _storageFile(id);
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final tmpFile = File(
      '${file.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      tmpFile.writeAsBytesSync(bytes, flush: true);
      tmpFile.renameSync(file.path);
    } catch (_) {
      try {
        if (tmpFile.existsSync()) {
          tmpFile.deleteSync();
        }
      } catch (_) {}
      rethrow;
    }
  }

  File _bootMarkerFile(String id) {
    _validatePluginId(id);
    return File(p.join(rootDir.path, id, _bootingMarkerName));
  }

  /// Marks that plugin [id] is starting up; if the process terminates before
  /// [markBootComplete], the next [load] auto-disables it in safe mode.
  Future<void> markBootStart(String id) async {
    final marker = _bootMarkerFile(id);
    if (!await marker.parent.exists()) {
      await marker.parent.create(recursive: true);
    }
    await marker.writeAsString(DateTime.now().toUtc().toIso8601String(),
        flush: true);
  }

  /// Clears the boot marker once plugin [id] finishes starting cleanly.
  Future<void> markBootComplete(String id) async {
    final marker = _bootMarkerFile(id);
    if (await marker.exists()) {
      await marker.delete();
    }
  }

  /// Records a runtime crash for plugin [id], disables it in safe mode, and
  /// persists the error.
  Future<void> recordCrash(String id, Object error) async {
    await markBootComplete(id);
    final index = _plugins.indexWhere((plugin) => plugin.id == id);
    if (index < 0) {
      return;
    }
    final current = _plugins[index];
    _plugins[index] = current.copyWith(
      enabled: false,
      safeModeDisabled: true,
      crashCount: current.crashCount + 1,
      lastError: error.toString(),
      updatedAt: DateTime.now().toUtc(),
    );
    await _save();
    _rebuildResolvedCaches();
    notifyListeners();
  }

  /// Resolves [relativePath] safely within plugin [id]'s `installDir`,
  /// returning `null` if the plugin does not exist or the path escapes root.
  String? resolvePluginFile(String id, String relativePath) {
    final plugin = getPlugin(id);
    if (plugin == null || plugin.installDir.isEmpty) {
      return null;
    }
    final String safeRelative;
    try {
      safeRelative = validateRelativePath(relativePath);
    } on HimeManifestException {
      return null;
    }

    final rootPath = p.normalize(p.absolute(plugin.installDir));
    final joinedPath = p.normalize(p.joinAll(<String>[
      rootPath,
      ...safeRelative.split('/'),
    ]));

    if (!p.isWithin(rootPath, joinedPath)) {
      return null;
    }

    // Also guard against symlinks pointing outside the plugin root.
    final rootDirEntity = Directory(rootPath);
    final targetFile = File(joinedPath);
    if (rootDirEntity.existsSync()) {
      try {
        final canonicalRoot =
            p.normalize(rootDirEntity.resolveSymbolicLinksSync());
        final targetIsLink = FileSystemEntity.isLinkSync(joinedPath);
        if (targetFile.existsSync() || targetIsLink) {
          final canonicalTarget =
              p.normalize(targetFile.resolveSymbolicLinksSync());
          if (!p.isWithin(canonicalRoot, canonicalTarget)) {
            return null;
          }
        } else {
          // Verify nearest existing ancestor directory does not escape root.
          var ancestor = targetFile.parent;
          while (!ancestor.existsSync() &&
              ancestor.path != ancestor.parent.path) {
            ancestor = ancestor.parent;
          }
          if (ancestor.existsSync()) {
            final canonicalAncestor =
                p.normalize(ancestor.resolveSymbolicLinksSync());
            if (canonicalAncestor != canonicalRoot &&
                !p.isWithin(canonicalRoot, canonicalAncestor)) {
              return null;
            }
          }
        }
      } catch (_) {
        return null;
      }
    }

    return joinedPath;
  }

  /// Returns `true` if plugin [id] is installed and holds [permission].
  bool hasPermission(String id, String permission) {
    if (!HimePermissions.isKnown(permission)) {
      return false;
    }
    final plugin = getPlugin(id);
    if (plugin == null) {
      return false;
    }
    return LabsConfig.instance.unlocked &&
        plugin.isActive &&
        plugin.grantedPermissions.contains(permission);
  }

  /// Throws [HimePermissionDeniedException] if plugin [id] lacks [permission].
  void requirePermission(String id, String permission) {
    if (!hasPermission(id, permission)) {
      throw HimePermissionDeniedException(
        permission: permission,
        pluginId: id,
        message: '插件 "$id" 未获得权限 "$permission"',
      );
    }
  }

  Future<void> _handleLabsReset() async {
    var changed = false;
    final now = DateTime.now().toUtc();
    for (var i = 0; i < _plugins.length; i++) {
      if (_plugins[i].enabled) {
        _plugins[i] = _plugins[i].copyWith(enabled: false, updatedAt: now);
        changed = true;
      }
    }
    if (!changed) {
      return;
    }
    await _save();
    _rebuildResolvedCaches();
    notifyListeners();
  }

  void _normalizePriorities() {
    for (var i = 0; i < _plugins.length; i++) {
      if (_plugins[i].priority != i) {
        _plugins[i] = _plugins[i].copyWith(priority: i);
      }
    }
  }

  Future<void> _save() async {
    if (!rootDir.existsSync()) {
      rootDir.createSync(recursive: true);
    }
    final payload = <String, dynamic>{
      'version': 1,
      'plugins': _plugins.map((e) => e.toJson()).toList(growable: false),
    };
    final tmpFile = File(
      '${_registryFile.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      tmpFile.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(payload),
        flush: true,
      );
      tmpFile.renameSync(_registryFile.path);
    } catch (_) {
      try {
        if (tmpFile.existsSync()) {
          tmpFile.deleteSync();
        }
      } catch (_) {}
      rethrow;
    }
  }

  Future<bool> _initializePlugins() async {
    final locales = <String, _LocaleBuilder>{};
    final pages = <HimeRegisteredPage>[];
    _activeTheme = null;
    var dirty = false;
    for (var i = 0; i < _plugins.length; i++) {
      final plugin = _plugins[i];
      if (!plugin.isActive) continue;
      await markBootStart(plugin.id);
      try {
        final single = [plugin];
        final theme = _activeTheme ?? _computeActiveTheme(single);
        final registered = _computeRegisteredPages(single);
        _collectLocales(single, locales);
        pages.addAll(registered);
        _activeTheme = theme;
      } catch (error) {
        _plugins[i] = plugin.copyWith(
            enabled: false,
            safeModeDisabled: true,
            crashCount: plugin.crashCount + 1,
            lastError: error.toString());
        dirty = true;
      } finally {
        await markBootComplete(plugin.id);
      }
    }
    _registeredPages = List.unmodifiable(pages);
    _activeLocales = _freezeLocales(locales);
    if (dirty) _rebuildResolvedCaches();
    return dirty;
  }

  void _rebuildResolvedCaches() {
    _activeTheme = _computeActiveTheme(_plugins);
    final locales = <String, _LocaleBuilder>{};
    _collectLocales(_plugins, locales);
    _activeLocales = _freezeLocales(locales);
    _registeredPages = _computeRegisteredPages(_plugins);
  }

  HimeResolvedTheme? _computeActiveTheme(
      Iterable<HimeInstalledPlugin> plugins) {
    for (final plugin in plugins) {
      if (!plugin.isActive) {
        continue;
      }
      if (!plugin.grantedPermissions.contains(HimePermissions.themeWrite)) {
        continue;
      }
      final theme = plugin.manifest.theme;
      if (theme == null) {
        continue;
      }
      String? bgPath;
      if (theme.background != null) {
        final resolved = resolvePluginFile(plugin.id, theme.background!);
        if (resolved != null && File(resolved).existsSync()) {
          bgPath = resolved;
        }
      }
      return HimeResolvedTheme(
        pluginId: plugin.id,
        backgroundPath: bgPath,
        opacity: theme.opacity,
        accentColor: theme.accentColor,
        fontFamily: theme.fontFamily,
      );
    }
    return null;
  }

  void _collectLocales(Iterable<HimeInstalledPlugin> plugins,
      Map<String, _LocaleBuilder> builders) {
    for (final plugin in plugins) {
      if (!plugin.isActive) {
        continue;
      }
      if (!plugin.grantedPermissions.contains(HimePermissions.i18nExtend)) {
        continue;
      }
      for (final locale in plugin.manifest.locales.values) {
        final filePath = resolvePluginFile(plugin.id, locale.file);
        if (filePath == null) {
          continue;
        }
        final file = File(filePath);
        if (!file.existsSync()) {
          continue;
        }
        Map<String, String> parsedStrings;
        try {
          final decoded = jsonDecode(file.readAsStringSync());
          if (decoded is! Map) {
            continue;
          }
          parsedStrings = <String, String>{};
          decoded.forEach((key, value) {
            if (key is String && value != null) {
              parsedStrings[key] = value.toString();
            }
          });
        } catch (e, s) {
          LogManager.addLog(
            LogLevel.warning,
            'HimeRegistry',
            'Failed to parse locale file "$filePath" for ${plugin.id}: $e\n$s',
          );
          continue;
        }

        final builder = builders.putIfAbsent(
          locale.code,
          () => _LocaleBuilder(
            code: locale.code,
            name: locale.name,
            fallback: locale.fallback,
            rtl: locale.rtl,
            fontFamily: locale.fontFamily,
          ),
        );
        // Priority order: index 0 is highest priority, so putIfAbsent lets
        // higher-priority plugins win on duplicate keys.
        parsedStrings.forEach((k, v) {
          builder.strings.putIfAbsent(k, () => v);
        });
        if (!builder.sourcePluginIds.contains(plugin.id)) {
          builder.sourcePluginIds.add(plugin.id);
        }
      }
    }
  }

  Map<String, HimeResolvedLocale> _freezeLocales(
      Map<String, _LocaleBuilder> builders) {
    final result = <String, HimeResolvedLocale>{};
    builders.forEach((code, builder) {
      result[code] = HimeResolvedLocale(
        code: builder.code,
        name: builder.name,
        fallback: builder.fallback,
        rtl: builder.rtl,
        fontFamily: builder.fontFamily,
        strings: Map<String, String>.unmodifiable(builder.strings),
        sourcePluginIds: List<String>.unmodifiable(builder.sourcePluginIds),
      );
    });
    return Map<String, HimeResolvedLocale>.unmodifiable(result);
  }

  List<HimeRegisteredPage> _computeRegisteredPages(
      Iterable<HimeInstalledPlugin> plugins) {
    final pages = <HimeRegisteredPage>[];
    for (final plugin in plugins) {
      if (!plugin.isActive) {
        continue;
      }
      if (!plugin.grantedPermissions.contains(HimePermissions.pageRegister)) {
        continue;
      }
      for (final page in plugin.manifest.pages) {
        final absolutePath = resolvePluginFile(plugin.id, page.file);
        if (absolutePath == null || !File(absolutePath).existsSync()) {
          continue;
        }
        pages.add(
          HimeRegisteredPage(
            pluginId: plugin.id,
            pluginName: plugin.manifest.name,
            page: page,
            absolutePath: absolutePath,
            grantedPermissions: plugin.grantedPermissions,
          ),
        );
      }
    }
    return List<HimeRegisteredPage>.unmodifiable(pages);
  }

  @override
  void dispose() {
    _unregisterLabsHook?.call();
    _unregisterLabsHook = null;
    super.dispose();
  }
}

class _LocaleBuilder {
  _LocaleBuilder({
    required this.code,
    required this.name,
    required this.fallback,
    required this.rtl,
    required this.fontFamily,
  });

  final String code;
  final String name;
  final String? fallback;
  final bool rtl;
  final String? fontFamily;
  final Map<String, String> strings = <String, String>{};
  final List<String> sourcePluginIds = <String>[];
}
