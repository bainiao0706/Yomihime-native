import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/hime/hime_declarative_page.dart';
import 'package:pica_comic/hime/hime_hooks.dart';
import 'package:pica_comic/hime/hime_installer.dart';
import 'package:pica_comic/hime/hime_permissions.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/hime/hime_runtime.dart';
import 'package:pica_comic/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final distDir = Directory(
    p.normalize(p.join(Directory.current.path, '..', 'extensions', 'hime_samples', 'dist')),
  );

  late Directory root;
  late Directory tempZips;
  late HimeRegistry registry;
  late HimeRestrictedRuntime runtime;

  setUp(() async {
    LabsConfig.instance.resetForTesting(unlocked: true);
    AppTranslation.setPluginLocales(const {});
    root = Directory.systemTemp.createTempSync('hime_e2e_reg_');
    tempZips = Directory.systemTemp.createTempSync('hime_e2e_zip_');
    registry = HimeRegistry.forTesting(root);
    runtime = HimeRestrictedRuntime();
    await registry.load();
    HimeHooks.attach(registry: registry, labs: LabsConfig.instance);
  });

  tearDown(() {
    HimeHooks.detach();
    AppTranslation.setPluginLocales(const {});
    App.pluginLocaleResolver = null;
    LabsConfig.instance.resetForTesting(unlocked: false);
    if (root.existsSync()) root.deleteSync(recursive: true);
    if (tempZips.existsSync()) tempZips.deleteSync(recursive: true);
  });

  test('Sample 1 (night_study_bg.hime) activates background theme and restores on disable',
      () async {
    final file = File(p.join(distDir.path, 'night_study_bg.hime'));
    expect(file.existsSync(), isTrue);
    final preview = await HimeInstaller.previewArchive(file, registry);
    expect(preview.manifest.id, 'org.yomihime.sample.night_study');
    await _install(file, registry, confirmed: true);

    final theme = registry.activeTheme;
    expect(theme, isNotNull);
    expect(theme!.backgroundPath, isNotNull);
    expect(File(theme.backgroundPath!).existsSync(), isTrue);
    expect(theme.opacity, closeTo(0.18, 0.001));

    await registry.setEnabled(preview.manifest.id, false);
    expect(registry.activeTheme, isNull);
  });

  test('Sample 2 (zh_hk_locale.hime) adds zh-HK, translates keys, falls back on missing keys, and restores',
      () async {
    final file = File(p.join(distDir.path, 'zh_hk_locale.hime'));
    expect(file.existsSync(), isTrue);
    await _install(file, registry, confirmed: true);

    HimeHooks.syncTranslations(registry: registry, labs: LabsConfig.instance);
    expect(
      AppTranslation.availablePluginLocales.any((l) => l.code == 'zh-HK'),
      isTrue,
    );
    expect(registry.activeLocales['zh-HK']!.strings['书架'], '書櫃');
    expect(registry.activeLocales['zh-HK']!.strings['设置'], '設定');
    expect(registry.activeLocales['zh-HK']!.strings.containsKey('导出'), isFalse);

    await registry.setEnabled('org.yomihime.sample.zh_hk', false);
    HimeHooks.syncTranslations(registry: registry, labs: LabsConfig.instance);
    expect(AppTranslation.availablePluginLocales, isEmpty);
  });

  testWidgets('Sample 3 (reading_timer.hime) runs, persists across restart, records session, and resets',
      (tester) async {
    final file = File(p.join(distDir.path, 'reading_timer.hime'));
    expect(file.existsSync(), isTrue);
    await tester.runAsync(
      () => _install(file, registry, confirmed: true),
    );

    final page = registry.registeredPages
        .singleWhere((p) => p.pluginId == 'org.yomihime.sample.reading_timer');

    await tester.pumpWidget(
      MaterialApp(
        home: HimeDeclarativePage.fromRegistered(
          page,
          registry: registry,
          runtime: runtime,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('00:00'), findsOneWidget);
    await tester.tap(find.text('开始计时'));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('00:03'), findsOneWidget);

    await tester.tap(find.text('暂停并保存'));
    await tester.pumpAndSettle();

    // Simulate app restart with fresh registry instance.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final restarted = HimeRegistry.forTesting(root);
    await tester.runAsync(() => restarted.load());
    final restoredPage = restarted.registeredPages
        .singleWhere((p) => p.pluginId == 'org.yomihime.sample.reading_timer');

    await tester.pumpWidget(
      MaterialApp(
        home: HimeDeclarativePage.fromRegistered(
          restoredPage,
          registry: restarted,
          runtime: runtime,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('00:03'), findsOneWidget);

    await tester.tap(find.text('记录本次会话'));
    await tester.pumpAndSettle();
    expect(find.textContaining('00:03'), findsWidgets);

    await tester.tap(find.text('清零'));
    await tester.pumpAndSettle();
    expect(find.text('00:00'), findsOneWidget);
    expect(
      restarted.readStorage('org.yomihime.sample.reading_timer')['elapsedSeconds'],
      0,
    );
  });

  test('Resilience: corrupted archive, path traversal, permission denial, priority conflict, and safe-mode crash',
      () async {
    // Corrupted archive
    final corrupt = File(p.join(tempZips.path, 'bad.hime'))
      ..writeAsBytesSync([1, 2, 3, 4, 5]);
    await expectLater(
      HimeInstaller.previewArchive(corrupt, registry),
      throwsA(isA<HimeInstallException>()),
    );

    // Path traversal
    final evilArchive = Archive()
      ..addFile(ArchiveFile('../evil.txt', 4, utf8.encode('evil')));
    final evilFile = File(p.join(tempZips.path, 'evil.hime'))
      ..writeAsBytesSync(ZipEncoder().encode(evilArchive)!);
    await expectLater(
      HimeInstaller.previewArchive(evilFile, registry),
      throwsA(isA<HimeInstallException>()),
    );

    // 2-plugin priority conflict
    File makeLocaleZip(String name, String id, String label) {
      final a = Archive();
      final m = utf8.encode(jsonEncode({
        'apiVersion': 1,
        'id': id,
        'name': id,
        'publisher': 'T',
        'version': '1.0.0',
        'permissions': ['i18n.extend'],
        'locales': {'zh-HK': 'locales/zh-HK.json'},
      }));
      final l = utf8.encode(jsonEncode({'书架': label}));
      a.addFile(ArchiveFile('manifest.json', m.length, m));
      a.addFile(ArchiveFile('locales/zh-HK.json', l.length, l));
      return File(p.join(tempZips.path, name))
        ..writeAsBytesSync(ZipEncoder().encode(a)!);
    }

    await _install(
      makeLocaleZip('p1.hime', 'org.test.p1', '高优先'),
      registry,
      confirmed: true,
    );
    await _install(
      makeLocaleZip('p2.hime', 'org.test.p2', '低优先'),
      registry,
      confirmed: true,
    );
    expect(registry.activeLocales['zh-HK']!.strings['书架'], '高优先');
    await registry.setEnabled('org.test.p1', false);
    expect(registry.activeLocales['zh-HK']!.strings['书架'], '低优先');

    // Permission denial
    await expectLater(
      runtime.invokeRpc(registry, 'org.test.p2', 'network.fetch', {}),
      throwsA(isA<HimePermissionDeniedException>()),
    );

    // Crash safe-mode auto-disable on next reload
    await registry.markBootStart('org.test.p2');
    final afterCrash = HimeRegistry.forTesting(root);
    await afterCrash.load();
    expect(afterCrash.getPlugin('org.test.p2')!.safeModeDisabled, isTrue);
    expect(afterCrash.getPlugin('org.test.p2')!.isActive, isFalse);
  });
}

Future<HimeInstalledPlugin> _install(File file, HimeRegistry registry,
    {required bool confirmed}) async {
  final preview = await HimeInstaller.previewArchive(file, registry);
  return HimeInstaller.installFromArchive(file, registry,
      confirmed: confirmed, expectedSha256: preview.archiveSha256);
}
