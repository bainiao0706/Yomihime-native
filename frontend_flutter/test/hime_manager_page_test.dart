import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/hime/hime_manager_page.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/hime/hime_runtime.dart';
import 'package:pica_comic/pages/settings/labs_settings_page.dart';

File _buildHimeZip(
  Directory dir,
  String fileName,
  Map<String, dynamic> manifest, {
  Map<String, String> extraFiles = const {},
}) {
  final archive = Archive();
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  archive.addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));
  for (final entry in extraFiles.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final out = File(p.join(dir.path, fileName));
  out.writeAsBytesSync(ZipEncoder().encode(archive)!);
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory archivesDir;
  late HimeRegistry registry;
  late HimeRestrictedRuntime runtime;

  setUp(() async {
    LabsConfig.instance.resetForTesting(unlocked: true);
    root = Directory.systemTemp.createTempSync('hime_mgr_reg_');
    archivesDir = Directory.systemTemp.createTempSync('hime_mgr_zip_');
    registry = HimeRegistry.forTesting(root);
    runtime = HimeRestrictedRuntime();
    await registry.load();
  });

  tearDown(() {
    LabsSettingsPage.pluginsBuilder = null;
    LabsConfig.instance.resetForTesting(unlocked: false);
    if (root.existsSync()) root.deleteSync(recursive: true);
    if (archivesDir.existsSync()) archivesDir.deleteSync(recursive: true);
  });

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      );

  testWidgets('registers panel, renders empty state, imports, upgrades, reorders, logs, rollbacks, and uninstalls',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    registerHimePluginsPanel();
    expect(LabsSettingsPage.pluginsBuilder, isNotNull);

    final v1 = _buildHimeZip(
      archivesDir,
      'alpha_v1.hime',
      {
        'apiVersion': 1,
        'id': 'org.test.alpha',
        'name': 'Alpha 拓展',
        'publisher': 'Test Studio',
        'version': '1.0.0',
        'permissions': ['page.register'],
        'pages': [
          {'id': 'home', 'title': 'Alpha 主页', 'file': 'pages/home.json'}
        ],
      },
      extraFiles: {
        'pages/home.json': jsonEncode({
          'schemaVersion': 1,
          'title': 'Alpha 主页',
          'body': [
            {'type': 'text', 'text': 'Hello Alpha'}
          ],
        }),
      },
    );
    final v2 = _buildHimeZip(
      archivesDir,
      'alpha_v2.hime',
      {
        'apiVersion': 1,
        'id': 'org.test.alpha',
        'name': 'Alpha 拓展',
        'publisher': 'Test Studio',
        'version': '2.0.0',
        'permissions': ['page.register', 'storage.local'],
        'pages': [
          {'id': 'home', 'title': 'Alpha 主页', 'file': 'pages/home.json'}
        ],
      },
      extraFiles: {
        'pages/home.json': jsonEncode({
          'schemaVersion': 1,
          'title': 'Alpha 主页',
          'body': [
            {'type': 'text', 'text': 'Hello Alpha v2'}
          ],
        }),
      },
    );
    final beta = _buildHimeZip(
      archivesDir,
      'beta.hime',
      {
        'apiVersion': 1,
        'id': 'org.test.beta',
        'name': 'Beta 拓展',
        'publisher': 'Test Studio',
        'version': '1.0.0',
        'permissions': ['i18n.extend'],
        'locales': {'zh-HK': 'locales/zh-HK.json'},
      },
      extraFiles: {
        'locales/zh-HK.json': jsonEncode({'书架': '書櫃'}),
      },
    );

    var nextPath = v1.path;
    await tester.pumpWidget(
      wrap(
        HimeManagerPage(
          registry: registry,
          runtime: runtime,
          pickHimeFile: () async => nextPath,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('完全分开管理'), findsOneWidget);
    expect(find.text('尚未安装任何 .hime 应用拓展'), findsOneWidget);

    // Helper to tap import and pump until real file IO opens the dialog.
    Future<void> tapImportAndWait() async {
      final importButton = find.byKey(const ValueKey('hime-import-button'));
      for (var i = 0; i < 400; i++) {
        if (tester.widget<ButtonStyleButton>(importButton).onPressed != null) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.tap(importButton);
      for (var i = 0; i < 400; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (find.text('确认安装拓展').evaluate().isNotEmpty ||
            find.text('确认升级拓展').evaluate().isNotEmpty ||
            find.text('导入失败').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    Future<void> confirmInstallAndWait() async {
      final beforeCount = registry.plugins.length;
      final beforeVersion =
          registry.getPlugin('org.test.alpha')?.manifest.version;
      final importButton = find.byKey(const ValueKey('hime-import-button'));
      await tester.tap(find.widgetWithText(FilledButton, '确认安装'));
      for (var i = 0; i < 400; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        final stateChanged = registry.plugins.length != beforeCount ||
            registry.getPlugin('org.test.alpha')?.manifest.version !=
                beforeVersion ||
            find.text('导入失败').evaluate().isNotEmpty;
        final importReady =
            tester.widget<ButtonStyleButton>(importButton).onPressed != null;
        if (stateChanged && importReady) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    // Import v1 -> cancel first leaves registry empty.
    await tapImportAndWait();
    expect(find.text('Alpha 拓展 v1.0.0'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(registry.plugins, isEmpty);

    // Import v1 -> confirm installs.
    await tapImportAndWait();
    await confirmInstallAndWait();
    expect(registry.plugins, hasLength(1));

    // Upgrade to v2 -> highlights newly added permission.
    nextPath = v2.path;
    await tapImportAndWait();
    expect(find.textContaining('含新增权限，需重新授权'), findsOneWidget);
    await confirmInstallAndWait();
    expect(registry.getPlugin('org.test.alpha')!.manifest.version, '2.0.0');
    expect(registry.getPlugin('org.test.alpha')!.hasPreviousVersion, isTrue);

    Future<void> pumpUntil(bool Function() predicate) async {
      for (var i = 0; i < 400; i++) {
        if (predicate()) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    // Rollback to v1.
    await tester.tap(find.text('回滚'));
    await pumpUntil(
      () => registry.getPlugin('org.test.alpha')?.manifest.version == '1.0.0',
    );
    expect(registry.getPlugin('org.test.alpha')!.manifest.version, '1.0.0');

    // Debug logs dialog.
    runtime.log('org.test.alpha', 'sample debug line');
    await tester.tap(find.text('调试日志'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sample debug line'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    // Install beta and reorder priority.
    nextPath = beta.path;
    await tapImportAndWait();
    await confirmInstallAndWait();
    expect(registry.plugins.map((e) => e.id).toList(), [
      'org.test.alpha',
      'org.test.beta',
    ]);
    await tester.tap(find.byTooltip('上移优先级').last);
    await pumpUntil(
      () =>
          registry.plugins.map((e) => e.id).toList().first == 'org.test.beta',
    );
    expect(registry.plugins.map((e) => e.id).toList(), [
      'org.test.beta',
      'org.test.alpha',
    ]);

    // Safe-mode banner check.
    await tester.runAsync(() => registry.recordCrash('org.test.beta', 'boom'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hime-safe-mode-banner')), findsOneWidget);

    // Uninstall alpha.
    await tester.tap(find.text('卸载').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '卸载'));
    await pumpUntil(() => registry.getPlugin('org.test.alpha') == null);
    expect(registry.getPlugin('org.test.alpha'), isNull);
  });
}
