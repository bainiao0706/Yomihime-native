import 'dart:ui';

abstract final class AppLanguages {
  static const choices = <String, (String, Locale)>{
    'cn': ('简体中文', Locale('zh', 'CN')),
    'tw': ('繁體中文', Locale('zh', 'TW')),
    'en': ('English', Locale('en', 'US')),
    'ja': ('日本語', Locale('ja', 'JP')),
    'ko': ('한국어', Locale('ko', 'KR')),
    'es': ('Español', Locale('es', 'ES')),
    'fr': ('Français', Locale('fr', 'FR')),
    'de': ('Deutsch', Locale('de', 'DE')),
    'pt': ('Português (Brasil)', Locale('pt', 'BR')),
    'ru': ('Русский', Locale('ru', 'RU')),
  };

  static Locale resolve(String code, List<Locale> devices,
      {Locale? Function(String)? plugin}) {
    if (code.isNotEmpty) {
      final explicit = choices[code]?.$2 ?? plugin?.call(code);
      if (explicit != null) return explicit;
    }
    for (final locale in devices) {
      final match = plugin?.call(locale.toLanguageTag());
      if (match != null) return match;
      if (locale.languageCode == 'zh') {
        final traditional = locale.scriptCode == 'Hant' ||
            (locale.scriptCode != 'Hans' &&
                const {'TW', 'HK', 'MO'}.contains(locale.countryCode));
        return choices[traditional ? 'tw' : 'cn']!.$2;
      }
      final builtin = choices[locale.languageCode];
      if (builtin != null) return builtin.$2;
      final generic = plugin?.call(locale.languageCode);
      if (generic != null) return generic;
    }
    return choices['en']!.$2;
  }
}
