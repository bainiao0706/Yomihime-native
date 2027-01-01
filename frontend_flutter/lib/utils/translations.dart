import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pica_comic/foundation/app.dart';
import '../foundation/app_languages.dart';

/// Lightweight translation bundle contributed by an active `.hime` locale plugin.
///
/// Defined directly in `translations.dart` to avoid circular imports between
/// core translation utilities and the `.hime` plugin subsystem.
class PluginLocaleBundle {
  const PluginLocaleBundle({
    required this.code,
    required this.name,
    this.fallback,
    this.rtl = false,
    this.fontFamily,
    this.strings = const {},
  });

  final String code;
  final String name;
  final String? fallback;
  final bool rtl;
  final String? fontFamily;
  final Map<String, String> strings;
}

extension AppTranslation on String {
  static const Set<String> _builtInRtlLanguages = <String>{
    'ar',
    'fa',
    'he',
    'ur',
  };

  /// Active plugin locale bundles indexed by canonical locale code.
  static Map<String, PluginLocaleBundle> _pluginLocales = const {};

  /// Normalized lookup index (`lang_COUNTRY` / `lang` -> bundle).
  static Map<String, PluginLocaleBundle> _pluginLocalesIndex = const {};

  @visibleForTesting
  static Locale? debugLocaleOverride;

  /// Atomically replaces all active plugin locale bundles.
  ///
  /// Passing `const {}` immediately restores built-in translations.
  static void setPluginLocales(Map<String, PluginLocaleBundle> locales) {
    if (locales.isEmpty) {
      _pluginLocales = const {};
      _pluginLocalesIndex = const {};
      App.pluginLocaleResolver = null;
      return;
    }

    final byCode = <String, PluginLocaleBundle>{};
    final index = <String, PluginLocaleBundle>{};
    for (final entry in locales.entries) {
      final bundle = entry.value;
      final code =
          bundle.code.trim().isNotEmpty ? bundle.code.trim() : entry.key.trim();
      if (code.isEmpty) continue;
      final normalizedBundle = PluginLocaleBundle(
        code: code,
        name: bundle.name,
        fallback: bundle.fallback,
        rtl: bundle.rtl,
        fontFamily: bundle.fontFamily,
        strings: Map<String, String>.unmodifiable(bundle.strings),
      );
      byCode[code] = normalizedBundle;

      final normCode = _normalizeLocaleKey(code);
      if (normCode.isNotEmpty) {
        index[normCode] = normalizedBundle;
      }
      final normEntryKey = _normalizeLocaleKey(entry.key);
      if (normEntryKey.isNotEmpty) {
        index.putIfAbsent(normEntryKey, () => normalizedBundle);
      }
    }

    _pluginLocales = Map<String, PluginLocaleBundle>.unmodifiable(byCode);
    _pluginLocalesIndex = Map<String, PluginLocaleBundle>.unmodifiable(index);
    App.pluginLocaleResolver = _pluginLocales.isEmpty
        ? null
        : (code) {
            final direct = _pluginLocales[code];
            if (direct != null) return parseLocaleCode(direct.code);
            final normalized = _pluginLocalesIndex[_normalizeLocaleKey(code)];
            if (normalized != null) return parseLocaleCode(normalized.code);
            return null;
          };
  }

  /// All currently active plugin locale bundles, sorted by [PluginLocaleBundle.code].
  static List<PluginLocaleBundle> get availablePluginLocales {
    if (_pluginLocales.isEmpty) return const [];
    final list = _pluginLocales.values.toList(growable: false)
      ..sort((a, b) => a.code.compareTo(b.code));
    return List<PluginLocaleBundle>.unmodifiable(list);
  }

  /// Parses a locale code such as `'zh-HK'`, `'zh_HK'`, `'zh-Hant-HK'`, or `'ar'`.
  static Locale parseLocaleCode(String code) {
    final parts = code
        .trim()
        .split(RegExp(r'[-_]'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) {
      return const Locale('zh', 'CN');
    }
    final lang = parts[0].toLowerCase();
    if (parts.length == 1) {
      return Locale(lang);
    }
    if (parts.length == 2) {
      if (parts[1].length == 4) {
        return Locale.fromSubtags(
          languageCode: lang,
          scriptCode: _capitalizeScript(parts[1]),
        );
      }
      return Locale(lang, parts[1].toUpperCase());
    }
    return Locale.fromSubtags(
      languageCode: lang,
      scriptCode: _capitalizeScript(parts[1]),
      countryCode: parts[2].toUpperCase(),
    );
  }

  /// Returns whether [locale] should render right-to-left.
  static bool isRtl(Locale locale) {
    final bundle = _lookupPluginBundle(locale);
    if (bundle != null) {
      return bundle.rtl;
    }
    return _builtInRtlLanguages.contains(locale.languageCode.toLowerCase());
  }

  /// Returns an optional font family declared by an active plugin locale for [locale].
  static String? pluginFontFamily(Locale locale) {
    final visited = <String>{};
    PluginLocaleBundle? current = _lookupPluginBundle(locale);
    while (current != null) {
      final norm = _normalizeLocaleKey(current.code);
      if (!visited.add(norm)) break;
      final font = current.fontFamily?.trim();
      if (font != null && font.isNotEmpty) {
        return font;
      }
      final fallbackCode = current.fallback?.trim();
      if (fallbackCode == null || fallbackCode.isEmpty) break;
      current = _lookupPluginBundleByCode(fallbackCode);
    }
    return null;
  }

  static String _capitalizeScript(String raw) {
    if (raw.isEmpty) return raw;
    return raw[0].toUpperCase() + raw.substring(1).toLowerCase();
  }

  static String _normalizeLocaleKey(String code) {
    final parts = code
        .trim()
        .split(RegExp(r'[-_]'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return '';
    final lang = parts[0].toLowerCase();
    return [
      lang,
      for (final part in parts.skip(1))
        part.length == 4 ? _capitalizeScript(part) : part.toUpperCase()
    ].join('_');
  }

  static String _localeToKey(Locale locale) =>
      _normalizeLocaleKey(locale.toLanguageTag());

  static PluginLocaleBundle? _lookupPluginBundle(Locale locale) =>
      _lookupPluginBundleByCode(_localeToKey(locale));

  static PluginLocaleBundle? _lookupPluginBundleByCode(String code) {
    if (_pluginLocalesIndex.isEmpty) return null;
    final norm = _normalizeLocaleKey(code);
    final parts = norm.split('_');
    return _pluginLocalesIndex[norm] ??
        (parts.length == 3
            ? _pluginLocalesIndex['${parts.first}_${parts[1]}'] ??
                _pluginLocalesIndex['${parts.first}_${parts.last}']
            : null) ??
        _pluginLocalesIndex[parts.first];
  }

  static String? _lookupBuiltIn(String localeKey, String source) {
    final direct = _translations[localeKey]?[source];
    if (direct != null) return direct;
    if (localeKey == 'en' || localeKey.startsWith('en_')) {
      return _translations['en_US']?[source];
    }
    return null;
  }

  String _translateForLocale(Locale locale) {
    final visited = <String>{};

    // 1. Plugin locale strings for normalized key (lang_COUNTRY / lang-COUNTRY / lang).
    final primaryBundle = _lookupPluginBundle(locale);
    if (primaryBundle != null) {
      visited.add(_normalizeLocaleKey(primaryBundle.code));
      final hit = primaryBundle.strings[this];
      if (hit != null) return hit;

      // 2. Plugin locale's fallback chain (e.g. zh-HK -> zh_TW -> zh_CN or en_US).
      String? nextFallback = primaryBundle.fallback;
      while (nextFallback != null && nextFallback.trim().isNotEmpty) {
        final fbNorm = _normalizeLocaleKey(nextFallback);
        if (fbNorm.isEmpty || !visited.add(fbNorm)) break;

        final fbBundle = _lookupPluginBundleByCode(fbNorm);
        final fbPluginHit = fbBundle?.strings[this];
        if (fbPluginHit != null) return fbPluginHit;

        final fbBuiltInHit = _lookupBuiltIn(fbNorm, this);
        if (fbBuiltInHit != null) return fbBuiltInHit;

        nextFallback = fbBundle?.fallback;
      }
    }

    // 3. Built-in _translations[localeKey].
    final scriptKey = [
      locale.languageCode.toLowerCase(),
      if (locale.scriptCode != null && locale.scriptCode!.isNotEmpty)
        _capitalizeScript(locale.scriptCode!),
      if (locale.countryCode != null && locale.countryCode!.isNotEmpty)
        locale.countryCode!.toUpperCase(),
    ].join('_');
    var key = [
      locale.languageCode.toLowerCase(),
      if (locale.countryCode != null && locale.countryCode!.isNotEmpty)
        locale.countryCode!.toUpperCase()
    ].join('_');
    if (locale.languageCode.toLowerCase() == 'en') {
      key = 'en_US';
    }
    final mapped = AppLanguages.choices[locale.languageCode]?.$2;
    final builtInHit = _translations[scriptKey]?[this] ??
        _translations[key]?[this] ??
        (mapped == null ? null : _translations[_localeToKey(mapped)]?[this]);
    if (builtInHit != null) return builtInHit;

    // 4. Built-in _translations[fallbackKey].
    final fallbackKey = switch (locale.languageCode.toLowerCase()) {
      'en' => 'en_US',
      'zh' => 'zh_CN',
      _ when mapped != null => 'en_US',
      _ => null,
    };
    if (fallbackKey != null && fallbackKey != key) {
      final builtInFallbackHit = _translations[fallbackKey]?[this];
      if (builtInFallbackHit != null) return builtInFallbackHit;
    }

    // 5. Raw source string.
    return this;
  }

  String _translate() {
    final locale = debugLocaleOverride ?? App.locale;
    return _translateForLocale(locale);
  }

  String get tl => _translate();

  String get tlEN => _translations["en_US"]?[this] ?? this;

  static Map<String, String>? _enToZhCache;

  /// Reverse index: lowercase English translation -> Chinese source string.
  /// PicaComic stores Chinese source strings and translates them to English in
  /// the "en_US" section, so this lets the settings search match Chinese
  /// queries against the (English) search index titles.
  static Map<String, String> get _enToZh {
    if (_enToZhCache != null) return _enToZhCache!;
    final en = _translations["en_US"];
    final map = <String, String>{};
    if (en != null) {
      for (final entry in en.entries) {
        map.putIfAbsent(entry.value.toLowerCase(), () => entry.key);
      }
    }
    _enToZhCache = map;
    return map;
  }

  /// Returns the Chinese source string whose English translation is [english],
  /// or null when there is no such entry.
  static String? zhSource(String english) => _enToZh[english.toLowerCase()];

  String tlParams(Map<String, String> values) {
    var res = _translate();
    if (values.isEmpty) return res;
    final keys = values.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final pattern = RegExp('@(${keys.map(RegExp.escape).join('|')})');
    final used = <String>{};
    return res.replaceAllMapped(pattern, (match) {
      final key = match.group(1)!;
      if (used.add(key)) {
        return values[key]!;
      }
      return match.group(0)!;
    });
  }

  static bool _initialized = false;
  static Map<String, Map<String, String>> _translations = const {};

  @visibleForTesting
  static void setBuiltInTranslationsForTesting(
    Map<String, Map<String, String>> translations,
  ) {
    _translations = {
      for (final e in translations.entries)
        e.key: Map<String, String>.unmodifiable(e.value),
    };
    _enToZhCache = null;
    _initialized = true;
  }

  static Future<void> init() async {
    if (_initialized) {
      return;
    }
    var data = await rootBundle.load("assets/translation.json");
    var json = jsonDecode(utf8.decode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    ));
    final extra = jsonDecode(
            await rootBundle.loadString('assets/interface_languages.json'))
        as Map<String, dynamic>;
    for (final entry in extra.entries) {
      (json[entry.key] ??= <String, dynamic>{}).addAll(entry.value as Map);
    }
    _translations = {
      for (var e in json.entries) e.key: Map<String, String>.from(e.value)
    };
    _enToZhCache = null;
    _initialized = true;
  }
}

extension ListTranslation on List<String> {
  List<String> _translate() {
    return List.generate(length, (index) => this[index].tl);
  }

  List<String> get tl => _translate();
}
