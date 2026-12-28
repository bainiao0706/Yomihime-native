/// Permission catalog, validation, diffing, and exceptions for `.hime` v1 plugins.
library;

/// Metadata describing a single `.hime` v1 permission.
class HimePermissionInfo {
  const HimePermissionInfo({
    required this.id,
    required this.label,
    required this.description,
    required this.risk,
  }) : assert(risk == 'low' || risk == 'medium');

  final String id;
  final String label;
  final String description;

  /// Risk level: `'low'` or `'medium'`.
  final String risk;
}

/// Difference between previously granted permissions and newly requested ones.
class HimePermissionDiff {
  const HimePermissionDiff({
    required this.added,
    required this.removed,
    required this.unchanged,
  });

  final Set<String> added;
  final Set<String> removed;
  final Set<String> unchanged;

  /// Whether the user must explicitly re-authorize newly added permissions.
  bool get requiresReauth => added.isNotEmpty;

  /// Whether any permission was added or removed.
  bool get hasChanges => added.isNotEmpty || removed.isNotEmpty;
}

/// Thrown when a plugin attempts an action without holding the required permission.
class HimePermissionDeniedException implements Exception {
  const HimePermissionDeniedException({
    required this.permission,
    required this.pluginId,
    required this.message,
  });

  final String permission;
  final String pluginId;
  final String message;

  @override
  String toString() =>
      'HimePermissionDeniedException($pluginId, $permission): $message';
}

/// Registry of all supported and explicitly forbidden `.hime` v1 permissions.
class HimePermissions {
  const HimePermissions._();

  static const String themeWrite = 'theme.write';
  static const String i18nExtend = 'i18n.extend';
  static const String pageRegister = 'page.register';
  static const String storageLocal = 'storage.local';
  static const String eventsRead = 'events.read';
  static const String navOpen = 'nav.open';
  static const String scriptRun = 'script.run';

  /// All 7 allowed permissions in `.hime` v1.
  static const List<String> known = <String>[
    themeWrite,
    i18nExtend,
    pageRegister,
    storageLocal,
    eventsRead,
    navOpen,
    scriptRun,
  ];

  /// Human-readable Chinese catalog for UI display and review dialogs.
  static const Map<String, HimePermissionInfo> catalog =
      <String, HimePermissionInfo>{
    themeWrite: HimePermissionInfo(
      id: themeWrite,
      label: '主题定制',
      description: '修改应用背景图、透明度、主题强调色或字体样式。',
      risk: 'low',
    ),
    i18nExtend: HimePermissionInfo(
      id: i18nExtend,
      label: '语言包扩展',
      description: '提供额外的界面翻译或覆盖现有界面文案。',
      risk: 'low',
    ),
    pageRegister: HimePermissionInfo(
      id: pageRegister,
      label: '注册扩展页面',
      description: '在应用内注册并展示插件提供的自定义页面。',
      risk: 'medium',
    ),
    storageLocal: HimePermissionInfo(
      id: storageLocal,
      label: '独立本地存储',
      description: '在插件专属隔离目录中读写最多 1 MiB 的本地数据。',
      risk: 'low',
    ),
    eventsRead: HimePermissionInfo(
      id: eventsRead,
      label: '读取应用事件',
      description: '订阅应用内只读状态与生命周期事件。',
      risk: 'low',
    ),
    navOpen: HimePermissionInfo(
      id: navOpen,
      label: '打开应用页面',
      description: '请求跳转到应用内受支持的导航目标页面。',
      risk: 'medium',
    ),
    scriptRun: HimePermissionInfo(
      id: scriptRun,
      label: '运行受限脚本',
      description: '在受限沙盒环境中执行插件声明的扩展脚本。',
      risk: 'medium',
    ),
  };

  /// Explicitly unsupported / forbidden capability patterns in `.hime` v1.
  static const List<String> unsupportedCapabilities = <String>[
    'network.*',
    'fs.*',
    'db.*',
    'auth.*',
    'process.*',
    'downloader.executable',
    'ffi.*',
    'dll.*',
    'lockscreen.override',
  ];

  /// Returns `true` if [id] is one of the 7 known `.hime` v1 permissions.
  static bool isKnown(String id) => known.contains(id);

  /// Returns `true` if [id] matches any forbidden/unsupported capability pattern.
  static bool isForbidden(String id) {
    final normalized = id.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    for (final pattern in unsupportedCapabilities) {
      final lowerPattern = pattern.toLowerCase();
      if (lowerPattern.endsWith('.*')) {
        final prefix = lowerPattern.substring(0, lowerPattern.length - 2);
        if (normalized == lowerPattern ||
            normalized == prefix ||
            normalized.startsWith('$prefix.')) {
          return true;
        }
      } else if (normalized == lowerPattern) {
        return true;
      }
    }
    return false;
  }

  /// Computes the permission diff between [existing] and [requested].
  static HimePermissionDiff diff({
    required Set<String> existing,
    required Set<String> requested,
  }) {
    final added = Set<String>.unmodifiable(requested.difference(existing));
    final removed = Set<String>.unmodifiable(existing.difference(requested));
    final unchanged = Set<String>.unmodifiable(existing.intersection(requested));
    return HimePermissionDiff(
      added: added,
      removed: removed,
      unchanged: unchanged,
    );
  }
}
