import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/hime/hime_hooks.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/suwayomi/suwayomi_privacy_advanced_pages.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimal valid 1x1 transparent PNG bytes for testing `Image.file`.
final List<int> _kTransparent1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _FakeResolvedTheme implements HimeResolvedTheme {
  _FakeResolvedTheme({
    required this.pluginId,
    this.backgroundPath,
    this.opacity = 0.25,
    this.fontFamily,
  });

  @override
  final String pluginId;

  @override
  final String? backgroundPath;

  @override
  final double opacity;

  @override
  Null get accentColor => null;

  @override
  final String? fontFamily;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeResolvedLocale implements HimeResolvedLocale {
  _FakeResolvedLocale({
    required this.code,
    required this.name,
    this.fallback,
    this.rtl = false,
    this.fontFamily,
    this.strings = const <String, String>{},
  });

  @override
  final String code;

  @override
  final String name;

  @override
  final String? fallback;

  @override
  final bool rtl;

  @override
  final String? fontFamily;

  @override
  final Map<String, String> strings;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHimeRegistry extends ChangeNotifier implements HimeRegistry {
  HimeResolvedTheme? _activeTheme;
  Map<String, HimeResolvedLocale> _activeLocales =
      const <String, HimeResolvedLocale>{};

  @override
  HimeResolvedTheme? get activeTheme => _activeTheme;

  @override
  Map<String, HimeResolvedLocale> get activeLocales => _activeLocales;

  void setActiveTheme(HimeResolvedTheme? theme) {
    _activeTheme = theme;
    notifyListeners();
  }

  void setActiveLocales(Map<String, HimeResolvedLocale> locales) {
    _activeLocales = locales;
    notifyListeners();
  }

  @override
  Future<void> load() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  tearDown(() {
    HimeHooks.detach();
    AppTranslation.setPluginLocales(const <String, PluginLocaleBundle>{});
    AppTranslation.debugLocaleOverride = null;
    LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
  });

  group('AppTranslation plugin locales', () {
    setUp(() {
      AppTranslation.setBuiltInTranslationsForTesting(<String, Map<String, String>>{
        'zh_TW': <String, String>{
          '设置': '設定',
          '下载': '下載',
          '共 @count 本漫画': '共 @count 本漫畫',
        },
        'en_US': <String, String>{
          '设置': 'Settings',
          '下载': 'Downloads',
          '共 @count 本漫画': 'Total @count comics',
        },
      });
    });

    test('supports new zh-HK locale, fallback to zh_TW/built-in, @param, and instant restore', () {
      AppTranslation.setPluginLocales(<String, PluginLocaleBundle>{
        'zh-HK': const PluginLocaleBundle(
          code: 'zh-HK',
          name: '繁體中文（香港）',
          fallback: 'zh_TW',
          rtl: false,
          fontFamily: 'Noto Sans HK',
          strings: <String, String>{
            '设置': '設定（香港）',
            '共 @count 本漫画': '總共 @count 本漫畫',
          },
        ),
        'ar': const PluginLocaleBundle(
          code: 'ar',
          name: 'العربية',
          fallback: 'en_US',
          rtl: true,
          fontFamily: 'Noto Sans Arabic',
          strings: <String, String>{
            '设置': 'الإعدادات',
          },
        ),
      });

      // Sorted by code
      expect(
        AppTranslation.availablePluginLocales.map((b) => b.code).toList(),
        <String>['ar', 'zh-HK'],
      );

      // parseLocaleCode handles hyphen, underscore, and language-only codes
      expect(AppTranslation.parseLocaleCode('zh-HK'), const Locale('zh', 'HK'));
      expect(AppTranslation.parseLocaleCode('zh_HK'), const Locale('zh', 'HK'));
      expect(AppTranslation.parseLocaleCode('ar'), const Locale('ar'));

      // Direct plugin lookup for zh-HK
      AppTranslation.debugLocaleOverride = const Locale('zh', 'HK');
      expect('设置'.tl, '設定（香港）');
      // Missing key falls back to zh_TW built-in
      expect('下载'.tl, '下載');
      // Missing key everywhere returns raw source string
      expect('未翻译词条'.tl, '未翻译词条');
      // @param substitution preserved
      expect('共 @count 本漫画'.tlParams(<String, String>{'count': '42'}), '總共 42 本漫畫');

      // RTL & fontFamily detection
      expect(AppTranslation.isRtl(const Locale('zh', 'HK')), isFalse);
      expect(AppTranslation.isRtl(const Locale('ar')), isTrue);
      expect(AppTranslation.pluginFontFamily(const Locale('zh', 'HK')), 'Noto Sans HK');
      expect(AppTranslation.pluginFontFamily(const Locale('ar')), 'Noto Sans Arabic');

      // Instant restore via setPluginLocales(const {})
      AppTranslation.setPluginLocales(const <String, PluginLocaleBundle>{});
      expect(AppTranslation.availablePluginLocales, isEmpty);
      expect(AppTranslation.pluginFontFamily(const Locale('zh', 'HK')), isNull);
      AppTranslation.debugLocaleOverride = const Locale('zh', 'TW');
      expect('设置'.tl, '設定');
    });
  });

  group('HimeHooks.syncTranslations and Labs locking', () {
    test('clears plugin locales immediately when Labs is locked', () async {
      final registry = _FakeHimeRegistry();
      registry.setActiveLocales(<String, HimeResolvedLocale>{
        'zh-HK': _FakeResolvedLocale(
          code: 'zh-HK',
          name: '繁體中文（香港）',
          fallback: 'zh_TW',
          rtl: false,
          fontFamily: 'LocaleHKFont',
          strings: const <String, String>{'设置': '設定（香港）'},
        ),
      });

      LabsConfig.instance.resetForTesting(unlocked: true, loaded: true);
      HimeHooks.attach(registry: registry, labs: LabsConfig.instance);

      AppTranslation.debugLocaleOverride = const Locale('zh', 'HK');
      expect(AppTranslation.availablePluginLocales.length, 1);
      expect('设置'.tl, '設定（香港）');
      expect(
        HimeHooks.activeFontFamily(
          registry: registry,
          labs: LabsConfig.instance,
          locale: const Locale('zh', 'HK'),
        ),
        'LocaleHKFont',
      );
      expect(HimeHooks.isThemeActive(registry: registry, labs: LabsConfig.instance), isFalse);

      registry.setActiveTheme(
        _FakeResolvedTheme(
          pluginId: 'theme.demo',
          fontFamily: 'ThemeDemoFont',
        ),
      );
      expect(HimeHooks.isThemeActive(registry: registry, labs: LabsConfig.instance), isTrue);
      expect(
        HimeHooks.activeFontFamily(
          registry: registry,
          labs: LabsConfig.instance,
          locale: const Locale('zh', 'HK'),
        ),
        'ThemeDemoFont',
      );

      // Lock Labs -> plugin locales, theme, and font override must be disabled immediately.
      await LabsConfig.instance.lockAndResetDefaults();
      expect(AppTranslation.availablePluginLocales, isEmpty);
      expect('设置'.tl, '设置');
      expect(HimeHooks.isThemeActive(registry: registry, labs: LabsConfig.instance), isFalse);
      expect(
        HimeHooks.activeFontFamily(
          registry: registry,
          labs: LabsConfig.instance,
          locale: const Locale('zh', 'HK'),
        ),
        isNull,
      );
    });
  });

  group('HimeBackgroundLayer & AppLock stacking safety', () {
    late Directory tempDir;
    late File bgFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('hime_bg_test_');
      bgFile = File('${tempDir.path}${Platform.pathSeparator}bg.png')
        ..writeAsBytesSync(_kTransparent1x1Png);
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('renders behind child with IgnorePointer and strictly below SuwayomiAppLockOverlay',
        (tester) async {
      final registry = _FakeHimeRegistry();
      registry.setActiveTheme(
        _FakeResolvedTheme(
          pluginId: 'theme.wallpaper',
          backgroundPath: bgFile.path,
          opacity: 0.3,
        ),
      );

      // Start locked in Labs -> background must NOT render.
      LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
      var tapped = 0;

      Widget buildApp({required bool appLocked}) {
        return MaterialApp(
          home: Stack(
            children: <Widget>[
              IgnorePointer(
                ignoring: appLocked,
                child: HimeBackgroundLayer(
                  registry: registry,
                  labs: LabsConfig.instance,
                  child: Scaffold(
                    body: Center(
                      child: ElevatedButton(
                        onPressed: () => tapped++,
                        child: const Text('Tap Me'),
                      ),
                    ),
                  ),
                ),
              ),
              if (appLocked)
                const Positioned.fill(
                  child: SuwayomiAppLockOverlay(),
                ),
            ],
          ),
        );
      }

      await tester.pumpWidget(buildApp(appLocked: false));
      expect(find.byType(Image), findsNothing);

      // Unlock Labs -> background renders behind child, never steals taps.
      await LabsConfig.instance.unlock();
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);

      // Verify IgnorePointer wraps the background Image.
      final ignorePointerAncestor = find.ancestor(
        of: find.byType(Image),
        matching: find.byWidgetPredicate(
          (w) => w is IgnorePointer && w.ignoring,
        ),
      );
      expect(ignorePointerAncestor, findsWidgets);

      // Tapping button inside child still succeeds.
      await tester.tap(find.text('Tap Me'));
      await tester.pump();
      expect(tapped, 1);

      // When AppLock is active, SuwayomiAppLockOverlay is stacked ABOVE HimeBackgroundLayer.
      await tester.pumpWidget(buildApp(appLocked: true));
      await tester.pump();

      final rootStack = tester.widget<Stack>(
        find
            .ancestor(
              of: find.byType(SuwayomiAppLockOverlay),
              matching: find.byType(Stack),
            )
            .first,
      );
      expect(rootStack.children.length, 2);
      expect(
        rootStack.children.last,
        isA<Positioned>().having(
          (p) => p.child,
          'child',
          isA<SuwayomiAppLockOverlay>(),
        ),
      );
      expect(find.byType(SuwayomiAppLockOverlay), findsOneWidget);

      // Disabling theme removes background immediately.
      registry.setActiveTheme(null);
      await tester.pump();
      expect(find.byType(Image), findsNothing);
    });
  });

  group('HimeEventBus & extension point declarations', () {
    test('enforces bounded ring buffer and delivers broadcast stream events', () async {
      final bus = HimeEventBus(maxEvents: 5);
      addTearDown(bus.dispose);

      final received = <HimeEvent>[];
      final sub = bus.stream.listen(received.add);
      addTearDown(sub.cancel);

      for (var i = 0; i < 12; i++) {
        bus.emit(HimeEventBus.readerPageChanged, <String, Object?>{'page': i});
      }
      await Future<void>.delayed(Duration.zero);

      expect(received.length, 12);
      expect(received.first.version, HimeEvent.currentVersion);
      expect(bus.bufferedCount, 5);

      final recentAll = bus.recentEvents(limit: 50);
      expect(recentAll.length, 5);
      expect(
        recentAll.map((e) => e.payload['page']).toList(),
        <Object?>[7, 8, 9, 10, 11],
      );

      final recentTwo = bus.recentEvents(limit: 2);
      expect(
        recentTwo.map((e) => e.payload['page']).toList(),
        <Object?>[10, 11],
      );
    });

    test('documents supported and unsupported extension points honestly', () {
      expect(kSupportedExtensionPoints, isNotEmpty);
      expect(kUnsupportedExtensionPoints, isNotEmpty);
      expect(
        kUnsupportedExtensionPoints.any((e) => e['id'] == 'security.applock_override'),
        isTrue,
      );
    });
  });
}
