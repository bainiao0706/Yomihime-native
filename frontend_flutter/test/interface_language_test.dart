import 'dart:io';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/app_languages.dart';
import 'package:pica_comic/pages/welcome_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    App.dataPath = Directory.systemTemp.createTempSync('language_check_').path;
    SharedPreferences.setMockInitialValues({});
    await AppTranslation.init();
    await SuwayomiService.instance.init(preferencesOnly: true);
  });
  tearDownAll(() async {
    await Directory(App.dataPath).delete(recursive: true);
  });
  test('system matches scripts, regions and preferred languages', () {
    Locale auto(List<Locale> locales) => AppLanguages.resolve('', locales);
    expect(auto([const Locale('zh', 'HK')]), const Locale('zh', 'TW'));
    expect(auto([const Locale('zh', 'MO')]), const Locale('zh', 'TW'));
    expect(
        auto([
          const Locale.fromSubtags(
              languageCode: 'zh', scriptCode: 'Hans', countryCode: 'HK')
        ]),
        const Locale('zh', 'CN'));
    expect(
        auto(
            [const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')]),
        const Locale('zh', 'TW'));
    expect(auto([const Locale('it'), const Locale('pt', 'PT')]),
        const Locale('pt', 'BR'));
    expect(auto([]), const Locale('en', 'US'));
    expect(AppLanguages.resolve('cn', [const Locale('en')]),
        const Locale('zh', 'CN'));
    expect(AppLanguages.resolve('tw', [const Locale('ja')]),
        const Locale('zh', 'TW'));
    expect(AppLanguages.resolve('en', [const Locale('zh')]),
        const Locale('en', 'US'));
  });
  test('ten locales with translated onboarding, menus and settings', () {
    expect(AppLanguages.choices.length, 10);
    for (final code in AppLanguages.choices.keys) {
      appdata.settings[50] = code;
      expect(App.locale, AppLanguages.choices[code]!.$2);
      if (code != 'cn') expect('欢迎使用 Yomihime'.tl, isNot('欢迎使用 Yomihime'));
      if (code != 'cn' && code != 'tw') {
        for (final key in [
          '语言',
          '书架',
          '自动检测',
          '阅读偏好',
          '下一步',
          '外观与主题',
          '迁移与开始',
          '设置'
        ]) {
          expect(key.tl, isNot(key), reason: '$code $key');
        }
      }
    }
  });
  testWidgets('first page changes and persists language', (tester) async {
    appdata.settings[50] = 'cn';
    await tester.pumpWidget(const MaterialApp(home: WelcomePage()));
    await tester.pumpAndSettle();
    expect(find.text('欢迎使用 Yomihime'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('interface-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(find.text('Welcome to Yomihime'), findsOneWidget);
    expect(appdata.settings[50], 'en');
    final file = File('${App.dataPath}/settings');
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump();
    }
    expect(jsonDecode(file.readAsStringSync())[50], 'en');
  });
  testWidgets('embedded wizard fits narrow and desktop layouts',
      (tester) async {
    for (final width in [480.0, 1050.0]) {
      for (final code in AppLanguages.choices.keys) {
        appdata.settings[50] = code;
        await tester.binding.setSurfaceSize(Size(width, 700));
        await tester.pumpWidget(
            MaterialApp(key: ValueKey(code), home: const WelcomePage()));
        await tester.pumpAndSettle();
        for (var step = 0; step < 3; step++) {
          await tester.tap(find.text('下一步'.tl));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$code step $step');
        }
        expect(find.text('开始使用 Yomihime'.tl), findsOneWidget);
      }
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'welcome uses centered progress and edge actions across resize and scaling',
      (tester) async {
    appdata.settings[50] = 'cn';
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final pair in [
      (const Size(793, 985), 1.0),
      (const Size(380, 600), 1.3),
      (const Size(620, 480), 1.5),
      (const Size(820, 580), 1.0),
      (const Size(1366, 720), 1.0)
    ]) {
      final size = pair.$1;
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(MaterialApp(
          key: ValueKey(size),
          home: Builder(
              builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(pair.$2)),
                  child: const WelcomePage()))));
      await tester.pumpAndSettle();
      expect(find.text('内置引擎'), findsNothing);
      final mid = size.width / 2;
      expect(tester.getCenter(find.text('跳过')).dx,
          greaterThan(mid + size.width * .19));
      expect(tester.getCenter(find.text('下一步')).dx,
          greaterThan(mid + size.width * .19));
      if (find.text('1 / 4').evaluate().isNotEmpty) {
        expect(tester.getCenter(find.text('1 / 4')).dx, closeTo(mid, 1));
      }
      final first = tester.getRect(find.text('原生阅读'));
      final second = tester.getRect(find.text('自由扩展'));
      if ((first.top - second.top).abs() > 1) {
        expect(first.left, closeTo(second.left, 1));
      }
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('下一步'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size step $i');
      }
      expect(find.text('开始使用 Yomihime'), findsOneWidget);
    }
  });
}
