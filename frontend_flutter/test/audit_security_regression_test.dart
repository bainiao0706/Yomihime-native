import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as archive;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/hime/hime_manifest.dart';
import 'package:pica_comic/hime/hime_permissions.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/hime/hime_runtime.dart';
import 'package:pica_comic/suwayomi/suwayomi_models.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/utils/zip_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingHost extends ExtensionHost {
  _RecordingHost(super.home);

  JsonMap? lastBackupSnapshot;

  @override
  Future<int> writeBackup(String path, JsonMap data) async {
    lastBackupSnapshot = data;
    return 1;
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('extractPortableZipFile zip-slip hardening', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('yomihime_zip_sec_');
    });

    tearDown(() async {
      if (root.existsSync()) {
        await root.delete(recursive: true);
      }
    });

    Future<String> writeZip(String entryName) async {
      final arch = archive.Archive();
      final bytes = utf8.encode('payload');
      arch.addFile(archive.ArchiveFile(entryName, bytes.length, bytes));
      final encoded = archive.ZipEncoder().encode(arch)!;
      final zipPath = p.join(root.path, 'malicious.zip');
      await File(zipPath).writeAsBytes(encoded, flush: true);
      return zipPath;
    }

    for (final bad in ['../escape.txt', r'..\escape.txt', '/abs.txt', r'C:\abs.txt']) {
      test('rejects unsafe zip entry "$bad"', () async {
        final zipPath = await writeZip(bad);
        final dst = p.join(root.path, 'extract');
        await expectLater(
          extractPortableZipFile(zipPath, dst),
          throwsA(isA<FormatException>()),
        );
      });
    }
  });

  group('.hime NTFS path validation', () {
    for (final bad in [
      'manifest.json.',
      'scripts/timer.json ',
      'CON',
      'NUL.txt',
      'pages/COM1.json',
      'assets/lpt9.png',
    ]) {
      test('validateRelativePath rejects "$bad"', () {
        expect(
          () => validateRelativePath(bad),
          throwsA(isA<HimeManifestException>()),
        );
      });
    }

    test('validateRelativePath accepts safe paths', () {
      expect(validateRelativePath('manifest.json'), 'manifest.json');
      expect(validateRelativePath('scripts/timer_logic.json'),
          'scripts/timer_logic.json');
    });
  });

  group('HimeRestrictedRuntime resource guards', () {
    final runtime = HimeRestrictedRuntime(
      maxSteps: 10000,
      timeout: const Duration(milliseconds: 500),
    );

    test('rejects exponential string concatenation beyond 64 KiB', () async {
      LabsConfig.instance.resetForTesting(unlocked: true);
      final himeRoot = Directory.systemTemp.createTempSync('yomihime_hime_sec_');
      addTearDown(() {
        LabsConfig.instance.resetForTesting(unlocked: false);
        if (himeRoot.existsSync()) himeRoot.deleteSync(recursive: true);
      });
      final registry = HimeRegistry.forTesting(himeRoot);
      await registry.load();
      final installDir = Directory(p.join(himeRoot.path, 'test.bomb', 'current'))
        ..createSync(recursive: true);
      await registry.registerInstalled(
        HimeInstalledPlugin(
          manifest: HimeManifest.fromJson({
            'apiVersion': 1,
            'id': 'test.bomb',
            'name': 'test.bomb',
            'publisher': 'Test',
            'version': '1.0.0',
            'permissions': const [HimePermissions.scriptRun],
          }),
          enabled: true,
          priority: 0,
          grantedPermissions: const {HimePermissions.scriptRun},
          installDir: installDir.path,
          installedAt: DateTime.now().toUtc(),
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      final script = <String, dynamic>{
        'schema': 'hime-script/1',
        'statements': [
          {'type': 'set', 'key': 's', 'value': 'a'},
          {
            'type': 'while',
            'when': 'i < 25',
            'body': [
              {'type': 'set', 'key': 's', 'expr': 's + s'},
              {'type': 'set', 'key': 'i', 'expr': 'i + 1'},
            ],
          },
        ],
      };
      await expectLater(
        runtime.runScript(
          registry,
          'test.bomb',
          script,
          state: <String, dynamic>{'s': '', 'i': 0},
        ),
        throwsA(isA<HimeScriptException>()),
      );
    });

    test('rejects excessive expression recursion depth', () {
      final expr = '${'(' * 60}1${')' * 60}';
      expect(
        () => runtime.evaluateExpression(expr, const <String, dynamic>{}),
        throwsA(isA<HimeScriptException>()),
      );
    });
  });

  group('SuwayomiService DPAPI secret storage', () {
    test('encrypts suwayomi_webdav_password and migrates legacy plaintext on init',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'suwayomi_webdav_password': 'legacy-plain-password',
      });
      final service = SuwayomiService.instance;
      final prevInitialized = service.initialized;
      final prevUrl = service.webdavUrl;
      final prevUser = service.webdavUsername;
      final prevPass = service.webdavPassword;
      final prevFolder = service.webdavFolder;
      addTearDown(() {
        service.initialized = prevInitialized;
        service.webdavUrl = prevUrl;
        service.webdavUsername = prevUser;
        service.webdavPassword = prevPass;
        service.webdavFolder = prevFolder;
      });

      service.initialized = false;
      service.webdavPassword = '';
      await service.init(preferencesOnly: true);
      expect(service.webdavPassword, 'legacy-plain-password');

      final prefs = await SharedPreferences.getInstance();
      if (Platform.isWindows) {
        final storedAfterInit = prefs.getString('suwayomi_webdav_password') ?? '';
        expect(storedAfterInit, startsWith('dpapi1:'));
        expect(storedAfterInit, isNot(contains('legacy-plain-password')));
      }

      await service.saveWebDavConfig(
        url: 'https://dav.example.com',
        username: 'user',
        password: 'new-secret-value',
        folder: 'Yomihime',
      );
      final storedAfterSave = prefs.getString('suwayomi_webdav_password') ?? '';
      expect(storedAfterSave, isNot(contains('new-secret-value')));
      if (Platform.isWindows) {
        expect(storedAfterSave, startsWith('dpapi1:'));
      }

      service.initialized = false;
      service.webdavPassword = '';
      await service.init(preferencesOnly: true);
      expect(service.webdavPassword, 'new-secret-value');
    });
  });

  group('exportTachibk & snapshot hidden-category privacy', () {
    late Directory rootA;
    late Directory rootB;
    late _RecordingHost hostA;
    late _RecordingHost hostB;
    late Library libA;
    late Library libB;

    setUp(() {
      rootA = Directory.systemTemp.createTempSync('yomihime_priv_a_');
      rootB = Directory.systemTemp.createTempSync('yomihime_priv_b_');
      hostA = _RecordingHost(rootA);
      hostB = _RecordingHost(rootB);
      libA = Library(rootA, host: hostA);
      libB = Library(rootB, host: hostB);
    });

    tearDown(() async {
      libA.dispose();
      libB.dispose();
      if (rootA.existsSync()) await rootA.delete(recursive: true);
      if (rootB.existsSync()) await rootB.delete(recursive: true);
    });

    test('exportTachibk hides locked secret books; snapshot preserves isHidden on merge',
        () async {
      libA.createCategory('Normal');
      libA.createCategory('Secret');
      libA.setCategoryMeta('Secret', isHidden: true);

      libA.db.execute(
        'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
        ['1001', '/book/pub', 'Public Title', ''],
      );
      libA.assign(libA.db.lastInsertRowId, 'Normal', true);

      libA.db.execute(
        'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
        ['1001', '/book/hid', 'Hidden Title', ''],
      );
      libA.assign(libA.db.lastInsertRowId, 'Secret', true);

      libA.setHiddenCategoriesUnlocked(false);
      await libA.exportTachibk(p.join(rootA.path, 'out.tachibk'));
      final exportedBooks =
          (hostA.lastBackupSnapshot!['books'] as List).cast<Map>();
      expect(exportedBooks.map((b) => b['title']).toList(), ['Public Title']);
      final exportedMeta =
          hostA.lastBackupSnapshot!['categoryMeta'] as Map<String, dynamic>;
      expect(exportedMeta.containsKey('Secret'), isFalse);

      // Full snapshot retains all favorite books AND preserves isHidden.
      final fullSnap = libA.snapshot();
      final fullMeta = fullSnap['categoryMeta'] as Map<String, dynamic>;
      expect((fullMeta['Secret'] as Map)['isHidden'], isTrue);

      libB.mergeDetailed(fullSnap, restoreFavorites: true, manualRestore: true);
      final restoredMeta = libB.rows(
        'SELECT is_hidden FROM category_meta WHERE category=?',
        ['Secret'],
      );
      expect(restoredMeta.single['is_hidden'], 1);
    });
  });

  group('source preference summary formatting', () {
    test('ListPreference formats %s, %1\$s, and %%', () {
      final pref = SuwayomiSourcePreference.fromJson(0, <String, dynamic>{
        '__typename': 'ListPreference',
        'key': 'api_host',
        'title': 'API 域名',
        'summary': '线路: %1\$s (100%%)',
        'entries': ['专线1', '专线2'],
        'entryValues': ['h1', 'h2'],
        'listValue': 'h2',
      });
      expect(pref.displaySubtitle, '线路: 专线2 (100%)');
    });

    test('MultiSelectListPreference formats %s with selected labels', () {
      final pref = SuwayomiSourcePreference.fromJson(1, <String, dynamic>{
        '__typename': 'MultiSelectListPreference',
        'key': 'tags',
        'title': '标签',
        'summary': '已选: %s',
        'entries': ['标签A', '标签B', '标签C'],
        'entryValues': ['a', 'b', 'c'],
        'multiSelectValue': ['a', 'b'],
      });
      expect(pref.displaySubtitle, '已选: 标签A、标签B');
    });

    test('sensitive EditTextPreference masks value in summary', () {
      final pref = SuwayomiSourcePreference.fromJson(2, <String, dynamic>{
        '__typename': 'EditTextPreference',
        'key': 'password',
        'title': '密码',
        'summary': '当前: %s',
        'editTextValue': 'top-secret',
      });
      expect(pref.displaySubtitle, '当前: ••••');
      expect(pref.displaySubtitle, isNot(contains('top-secret')));
    });
  });
}
