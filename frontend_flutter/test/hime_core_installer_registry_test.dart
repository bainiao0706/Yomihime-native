import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/hime/hime_installer.dart';
import 'package:pica_comic/hime/hime_manifest.dart';
import 'package:pica_comic/hime/hime_permissions.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Builds a minimal valid PNG header with the requested [width] and [height].
Uint8List _fakePngBytes(int width, int height) {
  final bytes = Uint8List(33);
  bytes.setRange(0, 8, const <int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  ]);
  final bd = ByteData.sublistView(bytes);
  bd.setUint32(8, 13, Endian.big); // IHDR length
  bytes.setRange(12, 16, const <int>[0x49, 0x48, 0x44, 0x52]); // 'IHDR'
  bd.setUint32(16, width, Endian.big);
  bd.setUint32(20, height, Endian.big);
  bytes[24] = 8; // bit depth
  bytes[25] = 6; // RGBA
  return bytes;
}

/// Builds a minimal valid GIF89a header with [width] and [height].
Uint8List _fakeGifBytes(int width, int height) {
  final bytes = Uint8List(13);
  bytes.setRange(0, 6, ascii.encode('GIF89a'));
  final bd = ByteData.sublistView(bytes);
  bd.setUint16(6, width, Endian.little);
  bd.setUint16(8, height, Endian.little);
  return bytes;
}

/// Builds a minimal valid JPEG header containing an SOF0 marker.
Uint8List _fakeJpegBytes(int width, int height) {
  final bytes = Uint8List(20);
  bytes[0] = 0xFF;
  bytes[1] = 0xD8; // SOI
  bytes[2] = 0xFF;
  bytes[3] = 0xC0; // SOF0
  final bd = ByteData.sublistView(bytes);
  bd.setUint16(4, 11, Endian.big); // segment length
  bytes[6] = 8; // precision
  bd.setUint16(7, height, Endian.big);
  bd.setUint16(9, width, Endian.big);
  bytes[15] = 0xFF;
  bytes[16] = 0xD9; // EOI
  return bytes;
}

/// Builds a minimal valid WebP VP8X header.
Uint8List _fakeWebpVp8xBytes(int width, int height) {
  final bytes = Uint8List(30);
  bytes.setRange(0, 4, ascii.encode('RIFF'));
  bytes.setRange(8, 12, ascii.encode('WEBP'));
  bytes.setRange(12, 16, ascii.encode('VP8X'));
  final wMinus1 = width - 1;
  final hMinus1 = height - 1;
  bytes[24] = wMinus1 & 0xFF;
  bytes[25] = (wMinus1 >> 8) & 0xFF;
  bytes[26] = (wMinus1 >> 16) & 0xFF;
  bytes[27] = hMinus1 & 0xFF;
  bytes[28] = (hMinus1 >> 8) & 0xFF;
  bytes[29] = (hMinus1 >> 16) & 0xFF;
  return bytes;
}

/// Writes a `.hime` ZIP file from [entries] into [dir]/[fileName].
Future<File> _writeHimeZip(
  Directory dir,
  String fileName,
  Map<String, List<int>> entries, {
  Map<String, int>? unixModes,
}) async {
  final archive = Archive();
  entries.forEach((name, data) {
    final af = ArchiveFile(name, data.length, data);
    if (unixModes != null && unixModes.containsKey(name)) {
      af.mode = unixModes[name]!;
    }
    archive.addFile(af);
  });
  final zipBytes = ZipEncoder().encode(archive)!;
  final outFile = File(p.join(dir.path, fileName));
  await outFile.writeAsBytes(zipBytes, flush: true);
  return outFile;
}

/// Writes a raw ZIP file containing a UNIX symlink entry (externalFileAttributes
/// upper 16 bits = 0120777 / 0xA1FF, versionMadeBy = UNIX 3).
Future<File> _writeSymlinkZip(Directory dir, String fileName) async {
  final manifestData = utf8.encode(jsonEncode(<String, dynamic>{
    'id': 'com.test.symlink',
    'name': 'Symlink Test',
    'version': '1.0.0',
    'apiVersion': 1,
    'permissions': <String>[],
  }));

  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifestData.length, manifestData));
  final target = utf8.encode('/etc/passwd');
  final linkEntry = ArchiveFile('evil_link', target.length, target)
    ..isSymbolicLink = true
    ..mode = 0xA1FF; // S_IFLNK (0120000) | 0777
  archive.addFile(linkEntry);

  final encoded = Uint8List.fromList(ZipEncoder().encode(archive)!);

  // Patch the Central Directory header for 'evil_link' so versionMadeBy has
  // UNIX creator (3 << 8) and externalFileAttributes has 0xA1FF << 16.
  final linkNameBytes = ascii.encode('evil_link');
  for (var i = 0; i <= encoded.length - 46 - linkNameBytes.length; i++) {
    if (encoded[i] == 0x50 &&
        encoded[i + 1] == 0x4B &&
        encoded[i + 2] == 0x01 &&
        encoded[i + 3] == 0x02) {
      final nameLen = encoded[i + 28] | (encoded[i + 29] << 8);
      if (nameLen == linkNameBytes.length) {
        var matches = true;
        for (var j = 0; j < linkNameBytes.length; j++) {
          if (encoded[i + 46 + j] != linkNameBytes[j]) {
            matches = false;
            break;
          }
        }
        if (matches) {
          final bd = ByteData.sublistView(encoded);
          bd.setUint16(i + 4, (3 << 8) | 20, Endian.little); // UNIX
          bd.setUint32(i + 38, 0xA1FF << 16, Endian.little);
        }
      }
    }
  }

  final outFile = File(p.join(dir.path, fileName));
  await outFile.writeAsBytes(encoded, flush: true);
  return outFile;
}

Map<String, dynamic> _baseManifest({
  String id = 'com.example.alpha',
  String name = 'Alpha Plugin',
  String version = '1.0.0',
  int apiVersion = 1,
  List<String> permissions = const <String>[
    'theme.write',
    'i18n.extend',
    'page.register',
    'storage.local',
  ],
  Map<String, dynamic>? theme,
  Map<String, dynamic>? locales,
  List<Map<String, dynamic>>? pages,
  List<Map<String, dynamic>>? scripts,
}) {
  return <String, dynamic>{
    'id': id,
    'name': name,
    'publisher': 'Yomihime QA',
    'version': version,
    'apiVersion': apiVersion,
    'description': 'Test plugin',
    'permissions': permissions,
    if (theme != null) 'theme': theme,
    if (locales != null) 'locales': locales,
    if (pages != null) 'pages': pages,
    if (scripts != null) 'scripts': scripts,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory archivesDir;
  late Directory registryRoot;
  late HimeRegistry registry;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LabsConfig.instance.resetForTesting(unlocked: true, loaded: true);
    tempDir = await Directory.systemTemp.createTemp('hime_core_test_');
    archivesDir = await Directory(p.join(tempDir.path, 'archives')).create();
    registryRoot = await Directory(p.join(tempDir.path, 'plugins')).create();
    registry = HimeRegistry.forTesting(registryRoot);
    await registry.load();
  });

  tearDown(() async {
    registry.dispose();
    LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('HimePermissions', () {
    test('knows all 7 allowed permissions and rejects forbidden capabilities',
        () {
      expect(HimePermissions.known.length, 7);
      for (final id in HimePermissions.known) {
        expect(HimePermissions.isKnown(id), isTrue);
        expect(HimePermissions.isForbidden(id), isFalse);
        expect(HimePermissions.catalog.containsKey(id), isTrue);
      }

      for (final forbidden in <String>[
        'network.fetch',
        'network.*',
        'fs.read',
        'db.write',
        'auth.token',
        'process.exec',
        'downloader.executable',
        'ffi.load',
        'dll.inject',
        'lockscreen.override',
      ]) {
        expect(HimePermissions.isKnown(forbidden), isFalse);
        expect(HimePermissions.isForbidden(forbidden), isTrue);
      }

      final diff = HimePermissions.diff(
        existing: <String>{'theme.write', 'storage.local'},
        requested: <String>{'theme.write', 'script.run'},
      );
      expect(diff.added, <String>{'script.run'});
      expect(diff.removed, <String>{'storage.local'});
      expect(diff.unchanged, <String>{'theme.write'});
      expect(diff.requiresReauth, isTrue);
    });
  });

  group('HimeManifest validation', () {
    test('supports both shorthand string and object locale entries', () {
      final manifest = HimeManifest.fromJson(_baseManifest(
        locales: <String, dynamic>{
          'zh-HK': 'locales/zh-HK.json',
          'ar-SA': <String, dynamic>{
            'file': 'locales/ar-SA.json',
            'name': 'العربية',
            'fallback': 'en_US',
            'rtl': true,
            'fontFamily': 'NotoSansArabic',
          },
        },
        theme: <String, dynamic>{
          'background': 'assets/bg.png',
          'opacity': 2.5, // clamped to 1.0
          'accentColor': '#FF66AA',
        },
        scripts: <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'main',
            'file': 'scripts/main.js',
          },
        ],
      ));

      expect(manifest.locales['zh-HK']!.file, 'locales/zh-HK.json');
      expect(manifest.locales['zh-HK']!.name, 'zh-HK');
      expect(manifest.locales['zh-HK']!.rtl, isFalse);

      expect(manifest.locales['ar-SA']!.name, 'العربية');
      expect(manifest.locales['ar-SA']!.fallback, 'en_US');
      expect(manifest.locales['ar-SA']!.rtl, isTrue);
      expect(manifest.locales['ar-SA']!.fontFamily, 'NotoSansArabic');

      expect(manifest.theme!.opacity, 1.0);
      expect(manifest.scripts.single.entry, 'hime-script/1');
    });

    test('rejects unknown/forbidden permissions and unsupported apiVersion', () {
      expect(
        () => HimeManifest.fromJson(_baseManifest(
          permissions: <String>['network.fetch'],
        )),
        throwsA(isA<HimeManifestException>()),
      );
      expect(
        () => HimeManifest.fromJson(_baseManifest(
          permissions: <String>['unknown.capability'],
        )),
        throwsA(isA<HimeManifestException>()),
      );
      expect(
        () => HimeManifest.fromJson(_baseManifest(apiVersion: 2)),
        throwsA(isA<HimeManifestException>()),
      );
      expect(
        () => HimeManifest.fromJson(_baseManifest(id: 'BadId')),
        throwsA(isA<HimeManifestException>()),
      );
      expect(
        () => HimeManifest.fromJson(_baseManifest(version: '1.0')),
        throwsA(isA<HimeManifestException>()),
      );
    });
  });

  group('parseImageDimensions', () {
    test('parses PNG, GIF, JPEG, WebP and rejects corrupted bytes', () {
      expect(parseImageDimensions(_fakePngBytes(1920, 1080)),
          (width: 1920, height: 1080));
      expect(parseImageDimensions(_fakeGifBytes(640, 480)),
          (width: 640, height: 480));
      expect(parseImageDimensions(_fakeJpegBytes(1280, 720)),
          (width: 1280, height: 720));
      expect(parseImageDimensions(_fakeWebpVp8xBytes(2048, 1536)),
          (width: 2048, height: 1536));
      expect(parseImageDimensions(Uint8List.fromList(<int>[1, 2, 3, 4])),
          isNull);
    });
  });

  group('HimeInstaller & HimeRegistry lifecycle', () {
    test('valid install, preview conflicts, permission diff, upgrade & rollback',
        () async {
      final v1Zip = await _writeHimeZip(archivesDir, 'alpha_v1.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.alpha',
          name: 'Alpha',
          version: '1.0.0',
          permissions: <String>['theme.write', 'i18n.extend', 'page.register'],
          theme: <String, dynamic>{
            'background': 'assets/bg.png',
            'opacity': 0.25,
            'accentColor': '#112233',
          },
          locales: <String, dynamic>{'zh-HK': 'locales/zh-HK.json'},
          pages: <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'home',
              'title': 'Alpha Home',
              'file': 'pages/home.html',
            },
          ],
        ))),
        'assets/bg.png': _fakePngBytes(1024, 768),
        'locales/zh-HK.json': utf8.encode(jsonEncode({'hello': '你好 v1'})),
        'pages/home.html': utf8.encode('<h1>Alpha v1</h1>'),
      });

      final preview1 = await HimeInstaller.previewArchive(v1Zip, registry);
      expect(preview1.isUpgrade, isFalse);
      expect(preview1.conflicts, isEmpty);
      expect(preview1.permissionDiff.added,
          <String>{'theme.write', 'i18n.extend', 'page.register'});

      // Must reject if confirmed == false.
      await expectLater(
        () => _install(
          v1Zip,
          registry,
          confirmed: false,
        ),
        throwsA(isA<HimeInstallException>()),
      );

      final installed1 = await _install(
        v1Zip,
        registry,
        confirmed: true,
      );
      expect(installed1.manifest.version, '1.0.0');
      expect(installed1.hasPreviousVersion, isFalse);
      expect(registry.activeTheme?.pluginId, 'com.example.alpha');
      expect(registry.activeLocales['zh-HK']?.strings['hello'], '你好 v1');
      expect(registry.registeredPages.single.page.id, 'home');

      // Preview a second plugin that conflicts on theme, locale, and page.
      final betaZip = await _writeHimeZip(archivesDir, 'beta.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.beta',
          name: 'Beta',
          version: '1.0.0',
          permissions: <String>['theme.write', 'i18n.extend', 'page.register'],
          theme: <String, dynamic>{'accentColor': '#445566'},
          locales: <String, dynamic>{'zh-HK': 'locales/zh-HK.json'},
          pages: <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'home',
              'title': 'Beta Home',
              'file': 'pages/home.html',
            },
          ],
        ))),
        'locales/zh-HK.json': utf8.encode(jsonEncode({'hello': '哈囉 Beta'})),
        'pages/home.html': utf8.encode('<h1>Beta</h1>'),
      });
      final betaPreview = await HimeInstaller.previewArchive(betaZip, registry);
      expect(betaPreview.conflicts.length, 3);

      // Upgrade Alpha to v2.0.0 requesting an additional permission.
      final v2Zip = await _writeHimeZip(archivesDir, 'alpha_v2.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.alpha',
          name: 'Alpha',
          version: '2.0.0',
          permissions: <String>[
            'theme.write',
            'i18n.extend',
            'page.register',
            'script.run',
          ],
          theme: <String, dynamic>{
            'background': 'assets/bg.png',
            'opacity': 0.5,
            'accentColor': '#AABBCC',
          },
          locales: <String, dynamic>{'zh-HK': 'locales/zh-HK.json'},
          pages: <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'home',
              'title': 'Alpha Home v2',
              'file': 'pages/home.html',
            },
          ],
        ))),
        'assets/bg.png': _fakePngBytes(1024, 768),
        'locales/zh-HK.json': utf8.encode(jsonEncode({'hello': '你好 v2'})),
        'pages/home.html': utf8.encode('<h1>Alpha v2</h1>'),
      });

      final upgradePreview =
          await HimeInstaller.previewArchive(v2Zip, registry);
      expect(upgradePreview.isUpgrade, isTrue);
      expect(upgradePreview.existingVersion, '1.0.0');
      expect(upgradePreview.permissionDiff.requiresReauth, isTrue);
      expect(upgradePreview.permissionDiff.added, <String>{'script.run'});

      await expectLater(
          HimeInstaller.installFromArchive(v2Zip, registry,
              confirmed: true,
              expectedSha256:
                  (await HimeInstaller.previewArchive(v1Zip, registry))
                      .archiveSha256),
          throwsA(isA<HimeInstallException>()
              .having((e) => e.code, 'code', 'archive_changed')));
      final installed2 = await _install(
        v2Zip,
        registry,
        confirmed: true,
      );
      expect(installed2.manifest.version, '2.0.0');
      expect(installed2.hasPreviousVersion, isTrue);
      expect(registry.hasPermission('com.example.alpha', 'script.run'), isTrue);
      expect(registry.activeLocales['zh-HK']?.strings['hello'], '你好 v2');

      // Roll back to v1.0.0.
      final rolledBack = await registry.rollback('com.example.alpha');
      expect(rolledBack, isTrue);
      final afterRollback = registry.getPlugin('com.example.alpha')!;
      expect(afterRollback.manifest.version, '1.0.0');
      expect(
          registry.hasPermission('com.example.alpha', 'script.run'), isFalse);
      expect(registry.activeLocales['zh-HK']?.strings['hello'], '你好 v1');
    });

    test('priority ordering, locale merge, and instant restore on disable',
        () async {
      final p1Zip = await _writeHimeZip(archivesDir, 'p1.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.first',
          name: 'First',
          permissions: <String>['theme.write', 'i18n.extend'],
          theme: <String, dynamic>{'accentColor': '#111111'},
          locales: <String, dynamic>{'zh-HK': 'locales/zh-HK.json'},
        ))),
        'locales/zh-HK.json': utf8.encode(jsonEncode({
          'shared': 'From First',
          'onlyFirst': 'First Only',
        })),
      });
      final p2Zip = await _writeHimeZip(archivesDir, 'p2.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.second',
          name: 'Second',
          permissions: <String>['theme.write', 'i18n.extend'],
          theme: <String, dynamic>{'accentColor': '#222222'},
          locales: <String, dynamic>{'zh-HK': 'locales/zh-HK.json'},
        ))),
        'locales/zh-HK.json': utf8.encode(jsonEncode({
          'shared': 'From Second',
          'onlySecond': 'Second Only',
        })),
      });

      await _install(p1Zip, registry, confirmed: true);
      await _install(p2Zip, registry, confirmed: true);

      expect(registry.activeTheme?.pluginId, 'com.example.first');
      expect(registry.activeLocales['zh-HK']?.strings['shared'], 'From First');
      expect(
          registry.activeLocales['zh-HK']?.strings['onlySecond'], 'Second Only');

      // Move Second above First.
      await registry.moveUp('com.example.second');
      expect(registry.activeTheme?.pluginId, 'com.example.second');
      expect(registry.activeLocales['zh-HK']?.strings['shared'], 'From Second');

      // Disable Second -> instantly restores First.
      await registry.setEnabled('com.example.second', false);
      expect(registry.activeTheme?.pluginId, 'com.example.first');
      expect(registry.activeLocales['zh-HK']?.strings['shared'], 'From First');

      // Disable First -> instantly restores system default (null).
      await registry.setEnabled('com.example.first', false);
      expect(registry.activeTheme, isNull);
      expect(registry.activeLocales, isEmpty);
    });

    test('uninstall keeps data by default and deletes data when requested',
        () async {
      final zip = await _writeHimeZip(archivesDir, 'store.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.store',
          permissions: <String>['storage.local'],
        ))),
      });
      await _install(zip, registry, confirmed: true);
      await registry.writeStorage('com.example.store', {'count': 42});
      expect(registry.readStorage('com.example.store')['count'], 42);

      // Uninstall keeping data.
      await registry.uninstall('com.example.store', deleteData: false);
      expect(registry.getPlugin('com.example.store'), isNull);
      expect(registry.readStorage('com.example.store')['count'], 42);

      // Reinstall and uninstall with deleteData: true.
      await _install(zip, registry, confirmed: true);
      await registry.uninstall('com.example.store', deleteData: true);
      expect(registry.readStorage('com.example.store'), isEmpty);
    });

    test('enforces isolated storage 1 MiB cap', () async {
      final hugeValue = 'a' * (HimeRegistry.maxStorageBytes + 1024);
      await expectLater(
        () => registry.writeStorage('com.example.cap', {'blob': hugeValue}),
        throwsA(isA<HimeStorageException>()),
      );
    });

    test('safe-mode auto-disables plugin after unfinished boot marker on reload',
        () async {
      final zip = await _writeHimeZip(archivesDir, 'crash.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.crash',
          permissions: <String>['theme.write'],
          theme: <String, dynamic>{'accentColor': '#FF0000'},
        ))),
      });
      await _install(zip, registry, confirmed: true);
      expect(registry.activeTheme?.pluginId, 'com.example.crash');

      // Simulate a crash mid-boot (markBootStart without markBootComplete).
      await registry.markBootStart('com.example.crash');

      // Reload a fresh registry instance against the same rootDir.
      final reloaded = HimeRegistry.forTesting(registryRoot);
      addTearDown(reloaded.dispose);
      await reloaded.load();

      final plugin = reloaded.getPlugin('com.example.crash')!;
      expect(plugin.safeModeDisabled, isTrue);
      expect(plugin.enabled, isFalse);
      expect(plugin.crashCount, 1);
      expect(reloaded.safeModeDisabledPlugins.map((e) => e.id),
          <String>['com.example.crash']);
      expect(reloaded.activeTheme, isNull);

      // Re-enabling clears safeModeDisabled.
      await reloaded.setEnabled('com.example.crash', true);
      expect(reloaded.getPlugin('com.example.crash')!.safeModeDisabled, isFalse);
      expect(reloaded.activeTheme?.pluginId, 'com.example.crash');
    });

    test('Labs reset hook disables plugins while preserving files & user data',
        () async {
      final zip = await _writeHimeZip(archivesDir, 'labs.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          id: 'com.example.labs',
          permissions: <String>['theme.write', 'storage.local'],
          theme: <String, dynamic>{'accentColor': '#00FF00'},
        ))),
      });
      final installed = await _install(zip, registry, confirmed: true);
      await registry.writeStorage('com.example.labs', {'note': 'keep me'});
      expect(registry.activeTheme?.pluginId, 'com.example.labs');

      await LabsConfig.instance.lockAndResetDefaults();

      expect(registry.getPlugin('com.example.labs')!.enabled, isFalse);
      expect(registry.activeTheme, isNull);
      expect(await Directory(installed.installDir).exists(), isTrue);
      expect(registry.readStorage('com.example.labs')['note'], 'keep me');
    });
  });

  group('HimeInstaller security rejections', () {
    test('rejects corrupted ZIP and empty archive', () async {
      final corrupt = File(p.join(archivesDir.path, 'corrupt.hime'));
      await corrupt.writeAsBytes(utf8.encode('not a valid zip file'));
      await expectLater(
        () => HimeInstaller.previewArchive(corrupt, registry),
        throwsA(isA<HimeInstallException>()),
      );

      final empty = File(p.join(archivesDir.path, 'empty.hime'));
      await empty.writeAsBytes(const <int>[]);
      await expectLater(
        () => HimeInstaller.previewArchive(empty, registry),
        throwsA(isA<HimeInstallException>()),
      );
    });

    test('emits clear hint when manifest.json is inside an outer directory',
        () async {
      final nestedZip = await _writeHimeZip(archivesDir, 'nested.hime', {
        'my-plugin/manifest.json': utf8.encode(jsonEncode(_baseManifest())),
      });
      await expectLater(
        () => HimeInstaller.previewArchive(nestedZip, registry),
        throwsA(
          isA<HimeInstallException>().having(
            (e) => e.message,
            'message',
            contains('manifest.json 必须位于 .hime 压缩包根目录，请勿多套一层外层目录'),
          ),
        ),
      );
    });

    test('rejects path traversal entries', () async {
      final traversalZip = await _writeHimeZip(archivesDir, 'traversal.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          permissions: const <String>[],
        ))),
        '../escape.txt': utf8.encode('nope'),
      });
      await expectLater(
        () => HimeInstaller.previewArchive(traversalZip, registry),
        throwsA(isA<HimeInstallException>()),
      );
    });

    test('rejects symlink entries', () async {
      final symlinkZip = await _writeSymlinkZip(archivesDir, 'symlink.hime');
      await expectLater(
        () => HimeInstaller.previewArchive(symlinkZip, registry),
        throwsA(
          isA<HimeInstallException>()
              .having((e) => e.code, 'code', 'symlink_not_allowed'),
        ),
      );
    });

    test('rejects case-insensitive duplicate filenames', () async {
      final dupZip = await _writeHimeZip(archivesDir, 'dup.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          permissions: const <String>[],
        ))),
        'assets/Note.txt': utf8.encode('A'),
        'assets/note.txt': utf8.encode('B'),
      });
      await expectLater(
        () => HimeInstaller.previewArchive(dupZip, registry),
        throwsA(
          isA<HimeInstallException>()
              .having((e) => e.code, 'code', 'duplicate_entry'),
        ),
      );
    });

    test('rejects oversized background image (> 4096px)', () async {
      final bigImgZip = await _writeHimeZip(archivesDir, 'big_img.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          permissions: <String>['theme.write'],
          theme: <String, dynamic>{'background': 'assets/huge.png'},
        ))),
        'assets/huge.png': _fakePngBytes(5000, 1200),
      });
      await expectLater(
        () => HimeInstaller.previewArchive(bigImgZip, registry),
        throwsA(
          isA<HimeInstallException>()
              .having((e) => e.code, 'code', 'image_too_large'),
        ),
      );
    });

    test('rejects oversized archive (> 20 MiB)', () async {
      final hugeFile = File(p.join(archivesDir.path, 'huge.hime'));
      final raf = await hugeFile.open(mode: FileMode.write);
      try {
        await raf.truncate(HimeInstaller.maxArchiveBytes + 1);
      } finally {
        await raf.close();
      }
      await expectLater(
        () => HimeInstaller.previewArchive(hugeFile, registry),
        throwsA(
          isA<HimeInstallException>()
              .having((e) => e.code, 'code', 'archive_too_large'),
        ),
      );
    });

    test('rejects zip bomb exceeding single-file uncompressed limit (10 MiB)',
        () async {
      // 11 MiB of zeros compresses to ~11 KiB in DEFLATE, testing incremental
      // uncompressed byte enforcement.
      final bombData = Uint8List(HimeInstaller.maxSingleFileBytes + 1024 * 1024);
      final bombZip = await _writeHimeZip(archivesDir, 'bomb.hime', {
        'manifest.json': utf8.encode(jsonEncode(_baseManifest(
          permissions: const <String>[],
        ))),
        'assets/bomb.bin': bombData,
      });
      await expectLater(
        () => HimeInstaller.previewArchive(bombZip, registry),
        throwsA(
          isA<HimeInstallException>()
              .having((e) => e.code, 'code', 'file_too_large'),
        ),
      );
    });
  });
}

Future<HimeInstalledPlugin> _install(File file, HimeRegistry registry,
    {required bool confirmed}) async {
  final preview = await HimeInstaller.previewArchive(file, registry);
  return HimeInstaller.installFromArchive(file, registry,
      confirmed: confirmed, expectedSha256: preview.archiveSha256);
}
