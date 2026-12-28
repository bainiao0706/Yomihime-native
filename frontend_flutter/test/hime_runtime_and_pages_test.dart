import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/hime/hime_declarative_page.dart';
import 'package:pica_comic/hime/hime_manifest.dart';
import 'package:pica_comic/hime/hime_permissions.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/hime/hime_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late HimeRegistry registry;
  late HimeRestrictedRuntime runtime;

  setUp(() async {
    LabsConfig.instance.resetForTesting(unlocked: true);
    root = Directory.systemTemp.createTempSync('hime_runtime_test_');
    registry = HimeRegistry.forTesting(root);
    runtime = HimeRestrictedRuntime(
      maxSteps: 1000,
      timeout: const Duration(milliseconds: 200),
    );
    await registry.load();
  });

  tearDown(() {
    LabsConfig.instance.resetForTesting(unlocked: false);
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Future<HimeInstalledPlugin> registerFakePlugin({
    required String id,
    required List<String> permissions,
    Map<String, dynamic>? pageJson,
  }) async {
    final installDir = Directory(p.join(root.path, id, 'current'))
      ..createSync(recursive: true);
    if (pageJson != null) {
      final pageFile = File(p.join(installDir.path, 'pages', 'main.json'));
      pageFile.parent.createSync(recursive: true);
      pageFile.writeAsStringSync(jsonEncode(pageJson));
    }
    final manifest = HimeManifest.fromJson({
      'apiVersion': 1,
      'id': id,
      'name': id,
      'publisher': 'Test',
      'version': '1.0.0',
      'permissions': permissions,
      if (pageJson != null)
        'pages': [
          {'id': 'main', 'title': '测试页', 'file': 'pages/main.json'}
        ],
    });
    final plugin = HimeInstalledPlugin(
      manifest: manifest,
      enabled: true,
      priority: 0,
      grantedPermissions: permissions.toSet(),
      installDir: installDir.path,
      installedAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    );
    await registry.registerInstalled(plugin);
    return plugin;
  }

  group('HimeRestrictedRuntime expressions & scripts', () {
    test('evaluates arithmetic, logic, ternary, built-ins, and interpolation',
        () {
      final state = <String, dynamic>{
        'elapsedSeconds': 125,
        'goalMinutes': '2',
        'sessions': ['a', 'b'],
        'meta': {'name': 'Yomi'},
      };
      expect(runtime.evaluateExpression('1 + 2 * 3', state), 7);
      expect(
        runtime.evaluateExpression(
          'elapsedSeconds >= toNumber(goalMinutes) * 60 && len(sessions) == 2',
          state,
        ),
        isTrue,
      );
      expect(
        runtime.evaluateExpression('elapsedSeconds > 100 ? "ok" : "wait"', state),
        'ok',
      );
      expect(runtime.evaluateExpression('formatDuration(125)', state), '02:05');
      expect(runtime.evaluateExpression('formatDuration(3661)', state), '01:01:01');
      expect(runtime.evaluateExpression('floor(3.9) + ceil(1.1)', state), 5);
      expect(runtime.evaluateExpression('round(2.6)', state), 3);
      expect(runtime.evaluateExpression('min(5, 2, 8)', state), 2);
      expect(runtime.evaluateExpression('max(5, 2, 8)', state), 8);
      expect(runtime.evaluateExpression('coalesce("", null, "fb")', state), 'fb');
      expect(
        runtime.interpolate('{{meta.name}} - {{formatDuration(elapsedSeconds)}}', state),
        'Yomi - 02:05',
      );
    });

    test('terminates infinite while loop via step budget', () async {
      await registerFakePlugin(
        id: 'org.test.loop',
        permissions: const [HimePermissions.scriptRun],
      );
      final script = <String, dynamic>{
        'schema': 'hime-script/1',
        'statements': [
          {
            'type': 'while',
            'when': 'true',
            'body': [
              {'type': 'compute', 'key': 'x', 'expr': 'x + 1'},
            ],
          },
        ],
      };
      await expectLater(
        runtime.runScript(
          registry,
          'org.test.loop',
          script,
          state: {'x': 0},
        ),
        throwsA(isA<HimeStepLimitException>()),
      );
    });

    test('enforces per-call host RPC permissions and blocks forbidden RPCs',
        () async {
      await registerFakePlugin(
        id: 'org.test.minimal',
        permissions: const [HimePermissions.pageRegister],
      );
      for (final forbidden in const [
        'storage.get',
        'storage.set',
        'storage.clear',
        'nav.open',
        'events.recent',
        'network.fetch',
        'fs.read',
        'db.query',
        'token.get',
        'process.exec',
        'dll.load',
        'downloader.setExecutable',
      ]) {
        await expectLater(
          runtime.invokeRpc(registry, 'org.test.minimal', forbidden, {}),
          throwsA(isA<HimePermissionDeniedException>()),
          reason: 'Expected denial for $forbidden',
        );
      }

      await registerFakePlugin(
        id: 'org.test.nav',
        permissions: const [HimePermissions.navOpen],
      );
      String? navigated;
      await runtime.invokeRpc(
        registry,
        'org.test.nav',
        'nav.open',
        {'route': 'settings'},
        onNavigate: (r) async => navigated = r,
      );
      expect(navigated, 'settings');
      await expectLater(
        runtime.invokeRpc(registry, 'org.test.nav', 'nav.open', {'route': 'secret'}),
        throwsA(isA<HimePermissionDeniedException>()),
      );
    });
  });

  group('HimeDeclarativePage', () {
    testWidgets(
        'renders nodes, handles persistent timer restart recovery, and resets cleanly',
        (tester) async {
      final pageDef = <String, dynamic>{
        'schemaVersion': 1,
        'title': '测试计时器',
        'initialState': {
          'elapsedSeconds': 0,
          'goalMinutes': '1',
          'sessions': <String>[],
        },
        'persistKeys': ['elapsedSeconds', 'goalMinutes', 'sessions'],
        'autoRestoreStorage': true,
        'body': [
          {'type': 'text', 'text': '{{formatDuration(elapsedSeconds)}}', 'style': 'mono'},
          {'type': 'input', 'key': 'goalMinutes', 'label': '目标分钟', 'keyboardType': 'number'},
          {
            'type': 'condition',
            'when': 'elapsedSeconds >= 2',
            'then': [
              {'type': 'text', 'text': '已达到2秒'},
            ],
            'else': [
              {'type': 'text', 'text': '计时未满'},
            ],
          },
          {
            'type': 'row',
            'children': [
              {
                'type': 'button',
                'label': '开始',
                'actions': [
                  {'type': 'timer.start', 'key': 'elapsedSeconds'}
                ],
              },
              {
                'type': 'button',
                'label': '暂停保存',
                'actions': [
                  {'type': 'timer.pause'},
                  {'type': 'storage.save'}
                ],
              },
              {
                'type': 'button',
                'label': '清零',
                'actions': [
                  {'type': 'timer.reset', 'key': 'elapsedSeconds'},
                  {'type': 'storage.save'}
                ],
              },
              {
                'type': 'button',
                'label': '记录',
                'actions': [
                  {'type': 'list.append', 'key': 'sessions', 'value': '记录:{{elapsedSeconds}}s'},
                  {'type': 'storage.save'}
                ],
              },
              {
                'type': 'button',
                'label': '去设置',
                'actions': [
                  {'type': 'nav.open', 'route': 'settings'}
                ],
              },
            ],
          },
          {'type': 'list', 'itemsKey': 'sessions', 'emptyText': '无记录'},
        ],
      };

      final plugin = (await tester.runAsync(
        () => registerFakePlugin(
          id: 'org.test.timer',
          permissions: const [
            HimePermissions.pageRegister,
            HimePermissions.storageLocal,
            HimePermissions.navOpen,
          ],
          pageJson: pageDef,
        ),
      ))!;
      String? navigated;
      final page = registry.registeredPages.single;

      await tester.pumpWidget(
        MaterialApp(
          home: HimeDeclarativePage.fromRegistered(
            page,
            registry: registry,
            runtime: runtime,
            onNavigate: (r) async => navigated = r,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('计时未满'), findsOneWidget);
      expect(find.text('无记录'), findsOneWidget);

      await tester.tap(find.text('开始'));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('00:03'), findsOneWidget);
      expect(find.text('已达到2秒'), findsOneWidget);

      await tester.tap(find.text('记录'));
      await tester.pumpAndSettle();
      expect(find.text('记录:3s'), findsOneWidget);

      await tester.tap(find.text('暂停保存'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('去设置'));
      await tester.pumpAndSettle();
      expect(navigated, 'settings');

      // Unmount & recreate simulating restart.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final freshRegistry = HimeRegistry.forTesting(root);
      await tester.runAsync(() => freshRegistry.load());
      expect(freshRegistry.getPlugin(plugin.id), isNotNull);
      final freshPage = freshRegistry.registeredPages.single;

      await tester.pumpWidget(
        MaterialApp(
          home: HimeDeclarativePage.fromRegistered(
            freshPage,
            registry: freshRegistry,
            runtime: runtime,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('00:03'), findsOneWidget);
      expect(find.text('记录:3s'), findsOneWidget);

      await tester.tap(find.text('清零'));
      await tester.pumpAndSettle();
      expect(find.text('00:00'), findsOneWidget);
      expect(freshRegistry.readStorage(plugin.id)['elapsedSeconds'], 0);
    });
  });
}
