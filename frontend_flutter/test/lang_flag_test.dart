import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/lang_flag.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('normalizeLangCode', () {
    test('trims, lowercases, and replaces underscore with hyphen', () {
      expect(normalizeLangCode('  ZH_Hans  '), 'zh-hans');
      expect(normalizeLangCode('PT_BR'), 'pt-br');
      expect(normalizeLangCode('EN'), 'en');
      expect(normalizeLangCode('es_419'), 'es-419');
    });

    test('maps null, empty, whitespace, and multi to all', () {
      expect(normalizeLangCode(null), 'all');
      expect(normalizeLangCode(''), 'all');
      expect(normalizeLangCode('   '), 'all');
      expect(normalizeLangCode('multi'), 'all');
      expect(normalizeLangCode(' MULTI '), 'all');
    });
  });

  group('langDisplayName & langShortLabel', () {
    test('returns localized display names for known codes and uppercase fallback', () {
      expect(langDisplayName('all'), '多语言');
      expect(langDisplayName('multi'), '多语言');
      expect(langDisplayName('zh'), '中文');
      expect(langDisplayName('zh_Hans'), '简体中文');
      expect(langDisplayName('zh-CN'), '简体中文');
      expect(langDisplayName('zh-hant'), '繁体中文');
      expect(langDisplayName('zh-tw'), '繁体中文');
      expect(langDisplayName('zh-hk'), '中文（香港）');
      expect(langDisplayName('ja'), '日语');
      expect(langDisplayName('en'), '英语');
      expect(langDisplayName('ko'), '韩语');
      expect(langDisplayName('es-419'), '西班牙语（拉美）');
      expect(langDisplayName('pt-br'), '葡萄牙语（巴西）');
      expect(langDisplayName('fil'), '菲律宾语');
      expect(langDisplayName('tl'), '菲律宾语');
      expect(langDisplayName('ca'), '加泰罗尼亚语');
      expect(langDisplayName('eo'), 'EO');
    });

    test('returns compact short labels and uppercase fallback', () {
      expect(langShortLabel('all'), '多语');
      expect(langShortLabel('zh'), '中文');
      expect(langShortLabel('zh-hans'), '简中');
      expect(langShortLabel('zh-cn'), '简中');
      expect(langShortLabel('zh-hant'), '繁中');
      expect(langShortLabel('zh-tw'), '繁中');
      expect(langShortLabel('zh-hk'), '港繁');
      expect(langShortLabel('ja'), '日语');
      expect(langShortLabel('en'), '英语');
      expect(langShortLabel('ko'), '韩语');
      expect(langShortLabel('fr'), 'FR');
      expect(langShortLabel('pt_br'), 'PT-BR');
    });
  });

  group('sortLangCodes', () {
    test('deduplicates, normalizes, and sorts priority languages before alphabetical', () {
      final sorted = sortLangCodes([
        'fr',
        'EN',
        'de',
        'zh_Hans',
        'multi',
        'all',
        'ko',
        'ja',
        'zh',
        'zh-tw',
        'ar',
        'zh-hk',
        'zh-hans',
      ]);
      expect(sorted, [
        'all',
        'zh',
        'zh-hans',
        'zh-tw',
        'zh-hk',
        'ja',
        'en',
        'ko',
        'ar',
        'de',
        'fr',
      ]);
    });
  });

  group('SuwayomiService language filter persistence', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('setDisabledSourceLangs bulk updates, persists once, and notifies once', () async {
      final svc = SuwayomiService.instance;
      var notifications = 0;
      void listener() => notifications++;
      svc.addListener(listener);
      try {
        await svc.setDisabledSourceLangs({'EN', 'zh_Hans', 'multi'});
        expect(svc.disabledSourceLangs, {'en', 'zh-hans', 'all'});
        expect(notifications, 1);

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getStringList('suwayomi_disabled_langs')?.toSet(),
          {'en', 'zh-hans', 'all'},
        );
      } finally {
        svc.removeListener(listener);
        await svc.setDisabledSourceLangs(const {});
      }
    });

    test('setSelectedExtLangs updates, persists, and notifies once', () async {
      final svc = SuwayomiService.instance;
      var notifications = 0;
      void listener() => notifications++;
      svc.addListener(listener);
      try {
        await svc.setSelectedExtLangs({'JA', 'zh_CN'});
        expect(svc.selectedExtLangs, {'ja', 'zh-cn'});
        expect(notifications, 1);

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getStringList('suwayomi_ext_selected_langs')?.toSet(),
          {'ja', 'zh-cn'},
        );
      } finally {
        svc.removeListener(listener);
        await svc.setSelectedExtLangs(const {});
      }
    });
  });

  group('LanguageFlagIcon & classicLangMetaPill widgets', () {
    testWidgets('renders vector flags for common codes and ISO badge for fallback codes',
        (tester) async {
      const codes = [
        'all',
        'zh',
        'zh-hans',
        'zh-hant',
        'zh-hk',
        'ja',
        'en',
        'ko',
        'fr',
        'de',
        'es',
        'es-419',
        'pt',
        'pt-br',
        'ru',
        'it',
        'id',
        'vi',
        'th',
        'ar',
        'pl',
        'tr',
        'uk',
        'nl',
        'ro',
        'cs',
        'hu',
        'sv',
        'fi',
        'no',
        'da',
        'el',
        'he',
        'hi',
        'ms',
        'fil',
        'fa',
        'bg',
        'ca',
        'eo',
        'la-va',
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final code in codes) LanguageFlagIcon(lang: code),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(LanguageFlagIcon), findsNWidgets(codes.length));
      // Fallback ISO badges render their 2-letter uppercase codes.
      expect(find.text('EO'), findsOneWidget);
      expect(find.text('LA'), findsOneWidget);
    });

    testWidgets('classicLangMetaPill renders flag icon and uppercase code',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => classicLangMetaPill(context, 'zh_Hans'),
            ),
          ),
        ),
      );

      expect(find.byType(LanguageFlagIcon), findsOneWidget);
      expect(find.text('ZH-HANS'), findsOneWidget);
    });
  });

  group('showMultiSelectLangDialog', () {
    Future<void> openDialog(
      WidgetTester tester, {
      required List<String> availableLangs,
      required Set<String> initialSelected,
      Map<String, int>? counts,
      required ValueChanged<Set<String>?> onResult,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  final res = await showMultiSelectLangDialog(
                    context: context,
                    title: '选择语言',
                    availableLangs: availableLangs,
                    initialSelected: initialSelected,
                    counts: counts,
                  );
                  onResult(res);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    testWidgets('supports search filter, toggle, and confirm', (tester) async {
      Set<String>? result;
      await openDialog(
        tester,
        availableLangs: ['en', 'ja', 'zh', 'fr'],
        initialSelected: {'zh'},
        counts: {'zh': 12, 'ja': 8, 'en': 20, 'fr': 3},
        onResult: (r) => result = r,
      );

      expect(find.text('选择语言'), findsOneWidget);
      expect(find.text('中文'), findsOneWidget);
      expect(find.text('ZH (12)'), findsOneWidget);

      // Search by Chinese display name.
      await tester.enterText(find.byType(TextField), '日语');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(CheckboxListTile),
          matching: find.text('日语'),
        ),
        findsOneWidget,
      );
      expect(find.text('法语'), findsNothing);

      // Toggle Japanese on.
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();

      // Search by code.
      await tester.enterText(find.byType(TextField), 'fr');
      await tester.pumpAndSettle();
      expect(find.text('法语'), findsOneWidget);
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();

      // Confirm returns normalized set with zh, ja, fr.
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(result, {'zh', 'ja', 'fr'});
    });

    testWidgets('supports select all and clear actions', (tester) async {
      Set<String>? result;
      await openDialog(
        tester,
        availableLangs: ['en', 'ja', 'zh'],
        initialSelected: {'en'},
        onResult: (r) => result = r,
      );

      // Select all.
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 3 项'), findsOneWidget);

      // Clear all -> shows emptyLabel.
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(find.text('全部语言'), findsOneWidget);

      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(result, isEmpty);
    });

    testWidgets('returns null on cancel', (tester) async {
      Set<String>? result = {'sentinel'};
      await openDialog(
        tester,
        availableLangs: ['en', 'ja'],
        initialSelected: {'en'},
        onResult: (r) => result = r,
      );

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets(
      'console mode renders PadTile rows and supports multi-select',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pad = XboxGamepadService.instance;
        final prevConsole = pad.console.value;
        pad.console.value = true;
        addTearDown(() => pad.console.value = prevConsole);

        Set<String>? result;
        await openDialog(
          tester,
          availableLangs: ['en', 'ja', 'zh', 'fr'],
          initialSelected: {'zh'},
          counts: {'zh': 12, 'ja': 8, 'en': 20, 'fr': 3},
          onResult: (r) => result = r,
        );

        expect(find.text('选择语言'), findsOneWidget);
        expect(find.byType(PadSearchField), findsOneWidget);
        expect(find.byType(PadTile), findsWidgets);
        expect(find.byType(CheckboxListTile), findsNothing);
        expect(find.text('ZH (12)'), findsOneWidget);

        // Toggle Japanese on via its atomic PadTile row.
        await tester.tap(find.text('日语'));
        await tester.pumpAndSettle();
        expect(find.text('已选 2 项'), findsOneWidget);

        // Search and toggle French on.
        await tester.enterText(find.byType(TextField), 'fr');
        await tester.pumpAndSettle();
        expect(find.text('法语'), findsOneWidget);
        await tester.tap(find.text('法语'));
        await tester.pumpAndSettle();
        expect(find.text('已选 3 项'), findsOneWidget);

        // Confirm returns normalized set with zh, ja, fr.
        await tester.tap(find.text('确定'));
        await tester.pumpAndSettle();
        expect(result, {'zh', 'ja', 'fr'});
      },
    );
  });
}
