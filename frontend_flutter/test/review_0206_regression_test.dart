import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/labs_config.dart';

import 'package:pica_comic/hime/hime_manifest.dart';
import 'package:pica_comic/hime/hime_permissions.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/hime/hime_runtime.dart';

import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:pica_comic/hime/hime_hooks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('load reports preserve skipped reasons and support legacy workers', () {
    final sources = <JsonMap>[
      {'id': '1'}
    ];
    final skipped = <JsonMap>[
      {'className': 'Other', 'reason': 'unsupported'}
    ];
    final report = ExtensionHost.parseLoadReport(
        {'accepted': sources, 'skipped': skipped});
    expect(report['accepted'], sources);
    expect(report['skipped'], skipped);
    expect(ExtensionHost.parseLoadReport(sources)['skipped'], isEmpty);
  });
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
    registry.dispose();
    HimeEventBus.instance.clear();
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

  test('shared root synthetic files in a temporary directory', () async {
    final home = Directory(p.join(root.path, 'db'));
    final shared = Directory(p.join(root.path, 'custom'));
    final first = Library(home);
    first.setCustomDownloadDir(shared.path);
    first.dispose();
    final external = Directory(p.join(shared.path, 'other', 'chapter-personal'))
      ..createSync(recursive: true);
    final payload = File(p.join(external.path, 'chapter.cbz'))
      ..writeAsStringSync('sample from another library');
    final second = Library(home);
    expect(payload.readAsStringSync(), 'sample from another library');
    second.dispose();
  });
  test('two libraries using same custom folder', () async {
    final shared = Directory(p.join(root.path, 'custom'));
    final home = Directory(p.join(root.path, 'db'));
    final other = Directory(p.join(root.path, 'otherDb'));
    final first = Library(home);
    final second = Library(other);
    first.setCustomDownloadDir(shared.path);
    second.setCustomDownloadDir(shared.path);
    second.dispose();
    final dir = Directory(p.join(shared.path, 'chapter-1-sample'))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'index.json')).writeAsStringSync('1');
    File(p.join(dir.path, '0.img')).writeAsBytesSync([1, 2, 3]);
    first.db.execute(
        "INSERT INTO books(source,url,title,cover,favorite) VALUES('src','/1','sample','',1)");
    first.db.execute(
        "INSERT INTO chapters(book,url,name,ordinal,added,active,offline) VALUES(1,'/ch1','sample',1,1,1,?)",
        [dir.path]);
    expect(first.offlineDirectory(1), isNotNull);
    final reopen = Library(other);
    expect(first.offlineDirectory(1)?.existsSync(), isTrue);
    reopen.dispose();
    first.dispose();
  });
  test('disabled plugin callbacks', () async {
    const id = 'org.review.sample';
    await registerFakePlugin(
        id: id, permissions: const [HimePermissions.storageLocal]);
    await registry.setEnabled(id, false);
    await expectLater(
        runtime
            .invokeRpc(registry, id, 'storage.set', {'key': 'n', 'value': 42}),
        throwsA(isA<HimePermissionDeniedException>()));
    expect(registry.readStorage(id), isEmpty);
  });
  test('partial metadata backup through bundled JVM', () async {
    final bundle = Platform.environment['YOMIHIME_PLUGIN_BUNDLE']!;
    final a = Library(Directory(p.join(root.path, 'a')), bundle: bundle);
    final b = Library(Directory(p.join(root.path, 'b')), bundle: bundle);
    try {
      a.db.execute(
          "INSERT INTO books(source,url,title,cover,favorite) VALUES('12345','/1','sample','',1)");
      a.db.execute("INSERT INTO tracks(book,media,synced) VALUES(1,234,4)");
      a.setOption('track.anilist.meta.1', jsonEncode({'status': 'reading'}));
      final file = p.join(root.path, 'sample.tachibk');

      await a.exportTachibk(file);
      await b.importBackupDetailed(file);
      expect(b.snapshot()['books'][0]['tracks'],
          a.snapshot()['books'][0]['tracks']);
    } finally {
      await a.host.close();
      await b.host.close();
      a.dispose();
      b.dispose();
    }
  }, skip: Platform.environment['YOMIHIME_PLUGIN_BUNDLE'] == null);
  test('script-specific locale', () {
    const code = 'sr-Latn';
    AppTranslation.setPluginLocales({
      code: const PluginLocaleBundle(
          code: code,
          name: 'Serbian',
          strings: {'probe_key': 'translated'},
          fontFamily: 'DemoFont')
    });
    final selected = AppTranslation.parseLocaleCode(code);
    AppTranslation.debugLocaleOverride = selected;
    expect('probe_key'.tl, 'translated');
    expect(AppTranslation.pluginFontFamily(selected), 'DemoFont');
    AppTranslation.debugLocaleOverride = null;
    AppTranslation.setPluginLocales({});
  });
  test('RPC without injected UI callbacks', () async {
    const id = 'org.review.nav';
    await registerFakePlugin(id: id, permissions: const [
      HimePermissions.navOpen,
      HimePermissions.eventsRead
    ]);
    HimeEventBus.instance.emit('shelf.opened');
    await expectLater(
        runtime.invokeRpc(registry, id, 'nav.open', {'route': 'settings'}),
        throwsStateError);
    final ev = await runtime.invokeRpc(registry, id, 'events.recent', {});
    expect(ev.last['type'], 'shelf.opened');
  });
  test('rollback failed validation keeps current files?', () async {
    const id = 'org.review.rollback';
    final plugin = await registerFakePlugin(id: id, permissions: const []);
    final marker = File(p.join(plugin.installDir, 'current.txt'))
      ..writeAsStringSync('v2');
    final previous = Directory(p.join(root.path, id, 'previous'))..createSync();
    File(p.join(previous.path, 'manifest.json')).writeAsStringSync('broken');
    await registry
        .registerInstalled(plugin.copyWith(previousDir: previous.path));
    await expectLater(registry.rollback(id), throwsA(isA<FormatException>()));
    expect(marker.readAsStringSync(), 'v2');
    expect(File(p.join(previous.path, 'manifest.json')).readAsStringSync(),
        'broken');
  });
}
