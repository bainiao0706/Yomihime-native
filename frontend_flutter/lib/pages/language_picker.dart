import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/app_languages.dart';
import 'package:pica_comic/main.dart';
import '../components/expandable_selector.dart';

import 'package:pica_comic/utils/translations.dart';

class LanguagePicker extends StatefulWidget {
  const LanguagePicker({super.key, this.onChanged});
  final VoidCallback? onChanged;
  @override
  State<LanguagePicker> createState() => _LanguagePickerState();
}

class _LanguagePickerState extends State<LanguagePicker> {
  @override
  Widget build(BuildContext context) {
    final devices = PlatformDispatcher.instance.locales;
    final detected =
        AppLanguages.resolve('', devices, plugin: App.pluginLocaleResolver);
    final names = {
      for (final entry in AppLanguages.choices.entries)
        entry.key: entry.value.$1
    };
    final byLocale = {
      for (final entry in AppLanguages.choices.values) entry.$2: entry.$1
    };
    for (final plugin in AppTranslation.availablePluginLocales) {
      final locale = AppTranslation.parseLocaleCode(plugin.code);
      if (byLocale.containsKey(locale) ||
          names.containsKey(plugin.code) ||
          plugin.code.isEmpty) {
        continue;
      }
      names[plugin.code] = plugin.name;
      byLocale[locale] = plugin.name;
    }
    final value = appdata.settings[50];
    final options = {
      '': '${'自动检测'.tl} · ${byLocale[detected] ?? detected.toLanguageTag()}',
      ...names
    };
    final current = options.containsKey(value) ? value : '';
    void applyCode(String? code) {
      if (code == null || code == value) return;
      setState(() => appdata.settings[50] = code);
      appdata.updateSettings(false);
      widget.onChanged?.call();
      MyApp.updater?.call();
    }

    return AppExpandableSelector(
      key: const ValueKey('interface-language'),
      title: '语言'.tl,
      value: current,
      options: options,
      quickKeys: const ['', 'cn', 'en', 'tw', 'ja'],
      onChanged: applyCode,
    );
  }
}
