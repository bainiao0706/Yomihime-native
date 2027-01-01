/// Manifest schema and strict validator for `.hime` v1 plugin packages.
library;

import 'hime_permissions.dart';

/// Thrown when a `.hime` manifest fails schema or security validation.
class HimeManifestException implements Exception {
  const HimeManifestException(this.message, {this.field});

  final String message;
  final String? field;

  @override
  String toString() => field != null
      ? 'HimeManifestException($field): $message'
      : 'HimeManifestException: $message';
}

final RegExp _idPattern = RegExp(r'^[a-z0-9]+(\.[a-z0-9_-]+)+$');

/// Returns `true` if [id] matches the strict reverse-domain `.hime` plugin ID pattern.
bool isValidHimePluginId(String id) => _idPattern.hasMatch(id);
final RegExp _semverPattern =
    RegExp(r'^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$');
final RegExp _driveLetterPattern = RegExp(r'^[A-Za-z]:');
final RegExp _controlCharPattern = RegExp(r'[\x00-\x1F\x7F]');
final RegExp _trailingDotOrSpacePattern = RegExp(r'[\.\s]$');
final RegExp _windowsReservedDevicePattern = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
  caseSensitive: false,
);

/// Validates that [rawPath] is a safe POSIX-style relative path within a
/// `.hime` archive or plugin root.
///
/// Rejects empty paths, null bytes or control characters, backslashes,
/// leading `/` or `\`, drive letters (`C:`), `.` or `..` segments, and
/// empty path segments.
String validateRelativePath(String rawPath, {String? fieldName}) {
  final field = fieldName ?? 'path';
  if (rawPath.isEmpty || rawPath.trim().isEmpty) {
    throw HimeManifestException('路径不能为空', field: field);
  }
  if (_controlCharPattern.hasMatch(rawPath)) {
    throw HimeManifestException('路径包含非法控制字符或空字节: "$rawPath"', field: field);
  }
  if (rawPath.contains('\\')) {
    throw HimeManifestException(
      '路径必须使用正斜杠 "/"，不允许包含反斜杠: "$rawPath"',
      field: field,
    );
  }
  if (rawPath.startsWith('/')) {
    throw HimeManifestException('不允许使用绝对路径: "$rawPath"', field: field);
  }
  if (_driveLetterPattern.hasMatch(rawPath)) {
    throw HimeManifestException('不允许包含磁盘驱动器前缀: "$rawPath"', field: field);
  }
  if (rawPath.endsWith('/')) {
    throw HimeManifestException('文件路径不能以 "/" 结尾: "$rawPath"', field: field);
  }

  final segments = rawPath.split('/');
  for (final segment in segments) {
    if (segment.isEmpty) {
      throw HimeManifestException('路径包含空分段: "$rawPath"', field: field);
    }
    if (segment == '.' || segment == '..') {
      throw HimeManifestException('检测到路径穿越或相对目录分段: "$rawPath"', field: field);
    }
    if (segment.contains(':')) {
      throw HimeManifestException('路径分段包含非法冒号: "$rawPath"', field: field);
    }
    if (_trailingDotOrSpacePattern.hasMatch(segment)) {
      throw HimeManifestException(
        '路径分段不能以点号或空白字符结尾: "$rawPath"',
        field: field,
      );
    }
    final dotIdx = segment.indexOf('.');
    final baseName = dotIdx >= 0 ? segment.substring(0, dotIdx) : segment;
    if (_windowsReservedDevicePattern.hasMatch(baseName)) {
      throw HimeManifestException(
        '路径分段使用了 Windows 保留设备名: "$rawPath"',
        field: field,
      );
    }
  }
  return rawPath;
}

/// Optional theme customization declared by a `.hime` plugin.
class HimeThemeConfig {
  const HimeThemeConfig({
    this.background,
    double opacity = defaultOpacity,
    this.accentColor,
    this.fontFamily,
  }) : opacity = opacity < 0.0
            ? 0.0
            : (opacity > 1.0 ? 1.0 : opacity);

  static const double defaultOpacity = 0.18;

  final String? background;
  final double opacity;
  final String? accentColor;
  final String? fontFamily;

  factory HimeThemeConfig.fromJson(Map<String, dynamic> json) {
    String? background;
    final rawBg = json['background'];
    if (rawBg != null) {
      if (rawBg is! String) {
        throw const HimeManifestException(
          'theme.background 必须是字符串',
          field: 'theme.background',
        );
      }
      if (rawBg.trim().isNotEmpty) {
        background = validateRelativePath(rawBg, fieldName: 'theme.background');
      }
    }

    double opacity = defaultOpacity;
    final rawOpacity = json['opacity'];
    if (rawOpacity != null) {
      if (rawOpacity is! num || rawOpacity.isNaN || rawOpacity.isInfinite) {
        throw const HimeManifestException(
          'theme.opacity 必须是有效数字',
          field: 'theme.opacity',
        );
      }
      opacity = rawOpacity.toDouble().clamp(0.0, 1.0);
    }

    String? accentColor;
    final rawAccent = json['accentColor'];
    if (rawAccent != null) {
      if (rawAccent is! String) {
        throw const HimeManifestException(
          'theme.accentColor 必须是字符串',
          field: 'theme.accentColor',
        );
      }
      final trimmed = rawAccent.trim();
      if (trimmed.isNotEmpty) {
        accentColor = trimmed;
      }
    }

    String? fontFamily;
    final rawFont = json['fontFamily'];
    if (rawFont != null) {
      if (rawFont is! String) {
        throw const HimeManifestException(
          'theme.fontFamily 必须是字符串',
          field: 'theme.fontFamily',
        );
      }
      final trimmed = rawFont.trim();
      if (trimmed.isNotEmpty) {
        fontFamily = trimmed;
      }
    }

    return HimeThemeConfig(
      background: background,
      opacity: opacity,
      accentColor: accentColor,
      fontFamily: fontFamily,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      if (background != null) 'background': background,
      'opacity': opacity,
      if (accentColor != null) 'accentColor': accentColor,
      if (fontFamily != null) 'fontFamily': fontFamily,
    };
  }
}

/// Locale extension entry declared by a `.hime` plugin.
class HimeLocaleConfig {
  const HimeLocaleConfig({
    required this.code,
    required this.file,
    required this.name,
    this.fallback,
    this.rtl = false,
    this.fontFamily,
  });

  final String code;
  final String file;
  final String name;
  final String? fallback;
  final bool rtl;
  final String? fontFamily;

  /// Parses either shorthand `"zh-HK": "locales/zh-HK.json"` or full object
  /// `"zh-HK": {"file": "...", "name": "...", "fallback": "...", "rtl": false, "fontFamily": null}`.
  factory HimeLocaleConfig.fromEntry(String code, dynamic value) {
    final trimmedCode = code.trim();
    if (trimmedCode.isEmpty) {
      throw const HimeManifestException(
        'locales 键名（语言代码）不能为空',
        field: 'locales',
      );
    }

    if (value is String) {
      final safeFile = validateRelativePath(
        value,
        fieldName: 'locales.$trimmedCode',
      );
      return HimeLocaleConfig(
        code: trimmedCode,
        file: safeFile,
        name: trimmedCode,
      );
    }

    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final rawFile = map['file'];
      if (rawFile is! String) {
        throw HimeManifestException(
          'locales.$trimmedCode.file 必须是字符串',
          field: 'locales.$trimmedCode.file',
        );
      }
      final safeFile = validateRelativePath(
        rawFile,
        fieldName: 'locales.$trimmedCode.file',
      );

      final rawName = map['name'];
      if (rawName != null && rawName is! String) {
        throw HimeManifestException(
          'locales.$trimmedCode.name 必须是字符串',
          field: 'locales.$trimmedCode.name',
        );
      }
      final name = (rawName is String && rawName.trim().isNotEmpty)
          ? rawName.trim()
          : trimmedCode;

      final rawFallback = map['fallback'];
      if (rawFallback != null && rawFallback is! String) {
        throw HimeManifestException(
          'locales.$trimmedCode.fallback 必须是字符串',
          field: 'locales.$trimmedCode.fallback',
        );
      }
      final fallback =
          (rawFallback is String && rawFallback.trim().isNotEmpty)
              ? rawFallback.trim()
              : null;

      final rawRtl = map['rtl'];
      if (rawRtl != null && rawRtl is! bool) {
        throw HimeManifestException(
          'locales.$trimmedCode.rtl 必须是布尔值',
          field: 'locales.$trimmedCode.rtl',
        );
      }

      final rawFont = map['fontFamily'];
      if (rawFont != null && rawFont is! String) {
        throw HimeManifestException(
          'locales.$trimmedCode.fontFamily 必须是字符串',
          field: 'locales.$trimmedCode.fontFamily',
        );
      }
      final fontFamily = (rawFont is String && rawFont.trim().isNotEmpty)
          ? rawFont.trim()
          : null;

      return HimeLocaleConfig(
        code: trimmedCode,
        file: safeFile,
        name: name,
        fallback: fallback,
        rtl: rawRtl == true,
        fontFamily: fontFamily,
      );
    }

    throw HimeManifestException(
      'locales.$trimmedCode 必须是文件路径字符串或配置对象',
      field: 'locales.$trimmedCode',
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'file': file,
      'name': name,
      if (fallback != null) 'fallback': fallback,
      'rtl': rtl,
      if (fontFamily != null) 'fontFamily': fontFamily,
    };
  }
}

/// Custom page entry registered by a `.hime` plugin.
class HimePageEntry {
  const HimePageEntry({
    required this.id,
    required this.title,
    this.icon,
    required this.file,
  });

  final String id;
  final String title;
  final String? icon;
  final String file;

  factory HimePageEntry.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    if (rawId is! String || rawId.trim().isEmpty) {
      throw const HimeManifestException(
        'pages[*].id 必须是非空字符串',
        field: 'pages.id',
      );
    }
    final rawTitle = json['title'];
    if (rawTitle is! String || rawTitle.trim().isEmpty) {
      throw const HimeManifestException(
        'pages[*].title 必须是非空字符串',
        field: 'pages.title',
      );
    }
    final rawIcon = json['icon'];
    if (rawIcon != null && rawIcon is! String) {
      throw const HimeManifestException(
        'pages[*].icon 必须是字符串',
        field: 'pages.icon',
      );
    }
    final rawFile = json['file'];
    if (rawFile is! String) {
      throw const HimeManifestException(
        'pages[*].file 必须是字符串',
        field: 'pages.file',
      );
    }
    final safeFile = validateRelativePath(rawFile, fieldName: 'pages.file');

    return HimePageEntry(
      id: rawId.trim(),
      title: rawTitle.trim(),
      icon: (rawIcon is String && rawIcon.trim().isNotEmpty)
          ? rawIcon.trim()
          : null,
      file: safeFile,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      if (icon != null) 'icon': icon,
      'file': file,
    };
  }
}

/// Sandboxed script entry declared by a `.hime` plugin.
class HimeScriptEntry {
  const HimeScriptEntry({
    required this.id,
    required this.file,
    this.entry = defaultEntry,
  });

  static const String defaultEntry = 'hime-script/1';

  final String id;
  final String file;
  final String entry;

  factory HimeScriptEntry.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    if (rawId is! String || rawId.trim().isEmpty) {
      throw const HimeManifestException(
        'scripts[*].id 必须是非空字符串',
        field: 'scripts.id',
      );
    }
    final rawFile = json['file'];
    if (rawFile is! String) {
      throw const HimeManifestException(
        'scripts[*].file 必须是字符串',
        field: 'scripts.file',
      );
    }
    final safeFile = validateRelativePath(rawFile, fieldName: 'scripts.file');

    final rawEntry = json['entry'];
    if (rawEntry != null && rawEntry is! String) {
      throw const HimeManifestException(
        'scripts[*].entry 必须是字符串',
        field: 'scripts.entry',
      );
    }
    final entry = (rawEntry is String && rawEntry.trim().isNotEmpty)
        ? rawEntry.trim()
        : defaultEntry;

    return HimeScriptEntry(
      id: rawId.trim(),
      file: safeFile,
      entry: entry,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'file': file,
      'entry': entry,
    };
  }
}

/// Parsed and strictly validated `.hime` v1 `manifest.json`.
class HimeManifest {
  const HimeManifest({
    required this.id,
    required this.name,
    this.publisher = defaultPublisher,
    required this.version,
    required this.apiVersion,
    this.description = '',
    required this.permissions,
    this.theme,
    required this.locales,
    required this.pages,
    required this.scripts,
  });

  static const int supportedApiVersion = 1;
  static const String defaultPublisher = 'Unknown';

  final String id;
  final String name;
  final String publisher;
  final String version;
  final int apiVersion;
  final String description;
  final List<String> permissions;
  final HimeThemeConfig? theme;
  final Map<String, HimeLocaleConfig> locales;
  final List<HimePageEntry> pages;
  final List<HimeScriptEntry> scripts;

  /// Validates a relative path using [validateRelativePath].
  static String checkRelativePath(String rawPath, {String? fieldName}) =>
      validateRelativePath(rawPath, fieldName: fieldName);

  /// All relative asset/script/locale/page file paths referenced by this manifest.
  List<String> get referencedFiles {
    final files = <String>[];
    if (theme?.background != null) {
      files.add(theme!.background!);
    }
    for (final locale in locales.values) {
      files.add(locale.file);
    }
    for (final page in pages) {
      files.add(page.file);
    }
    for (final script in scripts) {
      files.add(script.file);
    }
    return List<String>.unmodifiable(files);
  }

  factory HimeManifest.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    if (rawId is! String || !_idPattern.hasMatch(rawId)) {
      throw HimeManifestException(
        '插件 id 格式无效，必须符合反向域名格式（如 com.example.theme）: "$rawId"',
        field: 'id',
      );
    }

    final rawName = json['name'];
    if (rawName is! String || rawName.trim().isEmpty) {
      throw const HimeManifestException('插件 name 必须是非空字符串', field: 'name');
    }

    final rawPublisher = json['publisher'];
    if (rawPublisher != null && rawPublisher is! String) {
      throw const HimeManifestException(
        '插件 publisher 必须是字符串',
        field: 'publisher',
      );
    }
    final publisher = (rawPublisher is String && rawPublisher.trim().isNotEmpty)
        ? rawPublisher.trim()
        : defaultPublisher;

    final rawVersion = json['version'];
    if (rawVersion is! String || !_semverPattern.hasMatch(rawVersion)) {
      throw HimeManifestException(
        '插件 version 必须符合语义化版本格式（如 1.0.0）: "$rawVersion"',
        field: 'version',
      );
    }

    final rawApiVersion = json['apiVersion'];
    if (rawApiVersion is! int || rawApiVersion != supportedApiVersion) {
      throw HimeManifestException(
        '不支持的 apiVersion: $rawApiVersion（当前仅支持 apiVersion = $supportedApiVersion）',
        field: 'apiVersion',
      );
    }

    final rawDescription = json['description'];
    if (rawDescription != null && rawDescription is! String) {
      throw const HimeManifestException(
        '插件 description 必须是字符串',
        field: 'description',
      );
    }

    final permissions = <String>[];
    final seenPermissions = <String>{};
    final rawPermissions = json['permissions'];
    if (rawPermissions != null) {
      if (rawPermissions is! List) {
        throw const HimeManifestException(
          'permissions 必须是字符串数组',
          field: 'permissions',
        );
      }
      for (final item in rawPermissions) {
        if (item is! String || item.trim().isEmpty) {
          throw HimeManifestException(
            'permissions 包含非法的权限项: $item',
            field: 'permissions',
          );
        }
        final perm = item.trim();
        if (HimePermissions.isForbidden(perm)) {
          throw HimeManifestException(
            '包含受禁止的高危权限 "$perm"（.hime v1 不允许该能力）',
            field: 'permissions',
          );
        }
        if (!HimePermissions.isKnown(perm)) {
          throw HimeManifestException(
            '包含未知权限 "$perm"（仅允许: ${HimePermissions.known.join(", ")}）',
            field: 'permissions',
          );
        }
        if (seenPermissions.add(perm)) {
          permissions.add(perm);
        }
      }
    }

    HimeThemeConfig? theme;
    final rawTheme = json['theme'];
    if (rawTheme != null) {
      if (rawTheme is! Map) {
        throw const HimeManifestException('theme 必须是对象', field: 'theme');
      }
      theme = HimeThemeConfig.fromJson(Map<String, dynamic>.from(rawTheme));
    }

    final locales = <String, HimeLocaleConfig>{};
    final rawLocales = json['locales'];
    if (rawLocales != null) {
      if (rawLocales is! Map) {
        throw const HimeManifestException('locales 必须是对象', field: 'locales');
      }
      for (final entry in rawLocales.entries) {
        if (entry.key is! String) {
          throw const HimeManifestException(
            'locales 键名必须是字符串',
            field: 'locales',
          );
        }
        final config =
            HimeLocaleConfig.fromEntry(entry.key as String, entry.value);
        locales[config.code] = config;
      }
    }

    final pages = <HimePageEntry>[];
    final seenPageIds = <String>{};
    final rawPages = json['pages'];
    if (rawPages != null) {
      if (rawPages is! List) {
        throw const HimeManifestException('pages 必须是数组', field: 'pages');
      }
      for (final item in rawPages) {
        if (item is! Map) {
          throw const HimeManifestException(
            'pages 元素必须是对象',
            field: 'pages',
          );
        }
        final page = HimePageEntry.fromJson(Map<String, dynamic>.from(item));
        if (!seenPageIds.add(page.id)) {
          throw HimeManifestException(
            'pages 存在重复的页面 id: "${page.id}"',
            field: 'pages',
          );
        }
        pages.add(page);
      }
    }

    final scripts = <HimeScriptEntry>[];
    final seenScriptIds = <String>{};
    final rawScripts = json['scripts'];
    if (rawScripts != null) {
      if (rawScripts is! List) {
        throw const HimeManifestException('scripts 必须是数组', field: 'scripts');
      }
      for (final item in rawScripts) {
        if (item is! Map) {
          throw const HimeManifestException(
            'scripts 元素必须是对象',
            field: 'scripts',
          );
        }
        final script =
            HimeScriptEntry.fromJson(Map<String, dynamic>.from(item));
        if (!seenScriptIds.add(script.id)) {
          throw HimeManifestException(
            'scripts 存在重复的脚本 id: "${script.id}"',
            field: 'scripts',
          );
        }
        scripts.add(script);
      }
    }

    return HimeManifest(
      id: rawId,
      name: rawName.trim(),
      publisher: publisher,
      version: rawVersion,
      apiVersion: rawApiVersion,
      description: rawDescription is String ? rawDescription : '',
      permissions: List<String>.unmodifiable(permissions),
      theme: theme,
      locales: Map<String, HimeLocaleConfig>.unmodifiable(locales),
      pages: List<HimePageEntry>.unmodifiable(pages),
      scripts: List<HimeScriptEntry>.unmodifiable(scripts),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'publisher': publisher,
      'version': version,
      'apiVersion': apiVersion,
      'description': description,
      'permissions': permissions,
      if (theme != null) 'theme': theme!.toJson(),
      if (locales.isNotEmpty)
        'locales': locales.map((k, v) => MapEntry(k, v.toJson())),
      if (pages.isNotEmpty)
        'pages': pages.map((e) => e.toJson()).toList(growable: false),
      if (scripts.isNotEmpty)
        'scripts': scripts.map((e) => e.toJson()).toList(growable: false),
    };
  }
}
