import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

class _FakeHost extends ExtensionHost {
  _FakeHost(super.home);

  int closeCalls = 0;

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async =>
      null;

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

Uint8List _makeAvifHeader() => Uint8List.fromList([
      0x00, 0x00, 0x00, 0x18, // box size = 24
      0x66, 0x74, 0x79, 0x70, // "ftyp"
      0x61, 0x76, 0x69, 0x66, // "avif"
      0x00, 0x00, 0x00, 0x00, // minor version
      0x61, 0x76, 0x69, 0x66, // compatible "avif"
      0x6D, 0x69, 0x66, 0x31, // compatible "mif1"
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _FakeHost host;
  late Library lib;

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_tier4_');
    host = _FakeHost(root);
    lib = Library(root, host: host);
  });

  tearDown(() async {
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('parseCookieHeader', () {
    test('strips Cookie prefix, control chars, skips empty entries, preserves =',
        () {
      final parsed = lib.parseCookieHeader(
        '  cOoKiE: session=abc==; \r\n theme=dark\x00; empty=; =novalue; invalid; a=1  ',
      );
      expect(parsed, [
        {'name': 'session', 'value': 'abc==', 'path': '/'},
        {'name': 'theme', 'value': 'dark', 'path': '/'},
        {'name': 'a', 'value': '1', 'path': '/'},
      ]);
    });

    test('returns empty list for blank header', () {
      expect(lib.parseCookieHeader('   \r\n\t  '), isEmpty);
      expect(lib.parseCookieHeader('Cookie: '), isEmpty);
    });
  });

  group('exportPluginJar', () {
    test('sanitizes filename, avoids overwrite with suffixes, preserves bytes',
        () async {
      final src = File(p.join(root.path, 'orig.jar'));
      final payload = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]);
      await src.writeAsBytes(payload, flush: true);

      final outDir = p.join(root.path, 'exported_jars');
      final first =
          await lib.exportPluginJar(src.path, outDir, label: '  a<b>:c/d.jar  ');
      expect(p.basename(first.path), 'a_b__c_d.jar');
      expect(await first.readAsBytes(), payload);

      final second =
          await lib.exportPluginJar(src.path, outDir, label: 'a<b>:c/d');
      expect(p.basename(second.path), 'a_b__c_d-1.jar');
      expect(await second.readAsBytes(), payload);

      final third =
          await lib.exportPluginJar(src.path, outDir, label: 'a<b>:c/d.JAR');
      expect(p.basename(third.path), 'a_b__c_d-2.jar');

      final fallback =
          await lib.exportPluginJar(src.path, outDir, label: '  ...  ');
      expect(p.basename(fallback.path), 'extension.jar');
    });

    test('throws FileSystemException when source does not exist', () async {
      await expectLater(
        lib.exportPluginJar(
          p.join(root.path, 'missing.jar'),
          p.join(root.path, 'out'),
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('cleanupUnusedPluginJars', () {
    test('closes host and removes only unreferenced jar files', () async {
      final extDir = Directory(p.join(root.path, 'extensions'))
        ..createSync(recursive: true);
      final keepFile = File(p.join(extDir.path, 'keep.jar'))
        ..writeAsBytesSync([1, 2, 3]);
      final orphan1 = File(p.join(extDir.path, 'orphan1.jar'))
        ..writeAsBytesSync([4, 5, 6]);
      final orphan2 = File(p.join(extDir.path, 'orphan2.JAR'))
        ..writeAsBytesSync([7, 8, 9]);
      final nonJar = File(p.join(extDir.path, 'notes.txt'))
        ..writeAsStringSync('keep me');

      final registeredPath =
          Platform.isWindows ? keepFile.path.toUpperCase() : keepFile.path;
      lib.db.execute(
        'INSERT INTO plugins(jar, label, runtime) VALUES(?,?,0)',
        [registeredPath, 'keep.jar'],
      );

      final prevCloseCalls = host.closeCalls;
      final deleted = await lib.cleanupUnusedPluginJars();
      expect(deleted, 2);
      expect(host.closeCalls, prevCloseCalls + 1);
      expect(keepFile.existsSync(), isTrue);
      expect(orphan1.existsSync(), isFalse);
      expect(orphan2.existsSync(), isFalse);
      expect(nonJar.existsSync(), isTrue);
    });

    test('returns 0 when extensions directory is missing', () async {
      expect(await lib.cleanupUnusedPluginJars(), 0);
    });
  });

  group('updateAllRepos', () {
    test('isolates repo and entry errors and filters by repoUrl', () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));

      final badEntryPayload = jsonEncode([
        {
          'pkg': 'com.example.fail',
          'code': 2,
          'name': 'Fail Entry',
          'jarUrl': 'http://127.0.0.1:${srv.port}/bad.jar',
          'sha256': '0' * 64,
        },
      ]);

      srv.listen((req) async {
        if (req.uri.path == '/failing/index.min.json') {
          req.response.statusCode = HttpStatus.internalServerError;
        } else if (req.uri.path == '/ok/index.min.json') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(badEntryPayload);
        } else if (req.uri.path == '/bad.jar') {
          req.response.add([1, 2, 3, 4]);
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        final repoFail = lib.addRepo('http://127.0.0.1:${srv.port}/failing');
        final repoOk = lib.addRepo('http://127.0.0.1:${srv.port}/ok');

        final jarPath = p.join(root.path, 'installed.jar');
        lib.db.execute(
          'INSERT INTO plugins(jar, label, runtime) VALUES(?,?,0)',
          [jarPath, 'installed.jar'],
        );
        lib.db.execute(
          'INSERT INTO packages(repo, pkg, code, jar) VALUES(?,?,?,?)',
          [repoOk, 'com.example.fail', 1, jarPath],
        );

        final allResult = await lib.updateAllRepos();
        expect(allResult.checked, 2);
        expect(allResult.updated, 0);
        expect(allResult.errors, hasLength(2));
        expect(allResult.errors.any((e) => e.contains(repoFail)), isTrue);
        expect(
          allResult.errors.any((e) => e.contains('com.example.fail')),
          isTrue,
        );

        final filteredResult = await lib.updateAllRepos(repoUrl: repoFail);
        expect(filteredResult.checked, 1);
        expect(filteredResult.updated, 0);
        expect(filteredResult.errors, hasLength(1));
      } finally {
        HttpOverrides.global = prevOverrides;
      }
    });
  });

  group('exportChapterCbz', () {
    test('sniffs magic bytes and creates valid CBZ zip archive', () async {
      final offlineDir = Directory(p.join(root.path, 'offline', 'chapter-1'))
        ..createSync(recursive: true);
      final pages = <Uint8List>[
        Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]),
        _makeAvifHeader(),
        Uint8List.fromList([
          0x52, 0x49, 0x46, 0x46, 0x10, 0x00, 0x00, 0x00,
          0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
        ]),
        Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]),
        Uint8List.fromList([0x42, 0x4D, 0x00, 0x00, 0x00, 0x00]),
      ];
      for (var i = 0; i < pages.length; i++) {
        File(p.join(offlineDir.path, '$i.img')).writeAsBytesSync(pages[i]);
      }
      File(p.join(offlineDir.path, 'index.json'))
          .writeAsStringSync('${pages.length}');

      final cbz = await lib.exportChapterCbz(
        {'title': 'My:Book?'},
        {'name': 'Ch 1/2', 'offline': offlineDir.path},
      );
      expect(p.dirname(cbz.path), p.join(root.path, 'exports'));
      expect(p.basename(cbz.path), 'My_Book_ - Ch 1_2.cbz');
      expect(File('${cbz.path}.tmp').existsSync(), isFalse);

      final archive = ZipDecoder().decodeBytes(await cbz.readAsBytes());
      expect(archive.files.map((f) => f.name).toList(), [
        '0001.png',
        '0002.jpg',
        '0003.avif',
        '0004.webp',
        '0005.gif',
        '0006.bmp',
        'ComicInfo.xml',
      ]);
      for (var i = 0; i < pages.length; i++) {
        expect(archive.files[i].content as List<int>, pages[i]);
      }
      final comicInfo = utf8.decode(archive.files.last.content as List<int>);
      expect(comicInfo, contains('<ComicInfo'));
      expect(comicInfo, contains('<PageCount>${pages.length}</PageCount>'));
    });

    test('throws FormatException when an offline image format is unrecognized',
        () async {
      final offlineDir = Directory(p.join(root.path, 'offline', 'chapter-bad'))
        ..createSync(recursive: true);
      File(p.join(offlineDir.path, '0.img'))
          .writeAsBytesSync(Uint8List.fromList([0x01, 0x02, 0x03, 0x04]));
      File(p.join(offlineDir.path, 'index.json')).writeAsStringSync('1');

      await expectLater(
        lib.exportChapterCbz(
          {'title': 'BadBook'},
          {'name': 'Ch 1', 'offline': offlineDir.path},
        ),
        throwsFormatException,
      );
    });

    test('throws StateError when offline chapter is missing or incomplete',
        () async {
      await expectLater(
        lib.exportChapterCbz({'title': 'T'}, {'name': 'C1', 'offline': null}),
        throwsStateError,
      );
    });
  });

  group('exportLibraryCsv & exportLibraryJson (B07 / B06 / A05)', () {
    test('classic 8-field CSV writes UTF-8 BOM, RFC 4180 escapes, and exports dir',
        () async {
      lib.db.execute(
        'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
        ['src-1', '/book/1', 'Comic, "Special"\nEdition', ''],
      );
      final bookId = lib.db.lastInsertRowId;
      lib.db.execute(
        'INSERT INTO book_meta(book, author, status, note) VALUES(?,?,?,?)',
        [bookId, '作者, "A"', 2, 'Line1\r\nHe said "hi", ok'],
      );
      lib.createCategory('Sci-Fi');
      lib.createCategory('Favorites');
      lib.assign(bookId, 'Sci-Fi', true);
      lib.assign(bookId, 'Favorites', true);
      lib.db.execute(
        '''INSERT INTO chapters(book, url, name, ordinal, added, active, finished)
           VALUES(?,?,?,0,1,1,1)''',
        [bookId, '/c/1', 'Ch 1'],
      );
      lib.db.execute(
        '''INSERT INTO chapters(book, url, name, ordinal, added, active, finished, offline)
           VALUES(?,?,?,1,2,1,0,?)''',
        [bookId, '/c/2', 'Ch 2', p.join(root.path, 'offline', 'ch-2')],
      );

      final csv = await lib.exportLibraryCsv();
      expect(p.dirname(csv.path), p.join(root.path, 'exports'));
      expect(
        RegExp(r'^yomihime_library_\d+\.csv$').hasMatch(p.basename(csv.path)),
        isTrue,
      );

      final rawBytes = await csv.readAsBytes();
      expect(rawBytes.take(3).toList(), [0xEF, 0xBB, 0xBF]);
      final text = utf8.decode(rawBytes.sublist(3));
      expect(
        text,
        'id,title,author,status,sourceName,unreadCount,downloadCount,categories\r\n'
        '$bookId,"Comic, ""Special""\nEdition","作者, ""A""",COMPLETED,src-1,1,1,Favorites|Sci-Fi\r\n',
      );

      // Extended 7-field embedded sheet remains available via classicFormat: false.
      final extCsv = await lib.exportLibraryCsv(classicFormat: false);
      final extText = utf8.decode((await extCsv.readAsBytes()).sublist(3));
      expect(
        extText,
        '书名,来源,网址,分类,总章数,已读章数,备注\r\n'
        '"Comic, ""Special""\nEdition",src-1,/book/1,Favorites | Sci-Fi,2,1,"Line1\r\nHe said ""hi"", ok"\r\n',
      );
    });

    test('B07 excludes locked hidden-category and dual-category books from CSV/JSON while full backup stays intact',
        () async {
      lib.createCategory('Normal');
      lib.createCategory('Secret');
      lib.setCategoryMeta('Secret', isHidden: true);

      lib.db.execute(
        'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
        ['src-1', '/book/pub', 'Public Manga', ''],
      );
      final pubId = lib.db.lastInsertRowId;
      lib.assign(pubId, 'Normal', true);

      lib.db.execute(
        'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
        ['src-1', '/book/hid', 'Hidden Only Manga', ''],
      );
      final hidId = lib.db.lastInsertRowId;
      lib.assign(hidId, 'Secret', true);

      lib.db.execute(
        'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
        ['src-1', '/book/dual', 'Dual Category Manga', ''],
      );
      final dualId = lib.db.lastInsertRowId;
      lib.assign(dualId, 'Normal', true);
      lib.assign(dualId, 'Secret', true);

      // Locked: ONLY Public Manga is exported in both CSV and JSON.
      lib.setHiddenCategoriesUnlocked(false);
      final csv = await lib.exportLibraryCsv();
      final csvText = utf8.decode((await csv.readAsBytes()).sublist(3));
      expect(csvText, contains('Public Manga'));
      expect(csvText, isNot(contains('Hidden Only Manga')));
      expect(csvText, isNot(contains('Dual Category Manga')));
      expect(csvText, isNot(contains('Secret')));

      final jsonFile = await lib.exportLibraryJson();
      expect(p.dirname(jsonFile.path), p.join(root.path, 'exports'));
      final records = (jsonDecode(await jsonFile.readAsString()) as List)
          .cast<Map<String, dynamic>>();
      expect(records.map((r) => r['title']).toList(), ['Public Manga']);
      expect(records.single['categories'], ['Normal']);

      // Full backup snapshot still preserves ALL favorite books.
      final snapBooks = (lib.snapshot()['books'] as List).cast<Map>();
      expect(snapBooks.map((b) => b['title']).toSet(), containsAll([
        'Public Manga',
        'Hidden Only Manga',
        'Dual Category Manga',
      ]));

      // Unlocked: exports all 3 visible books.
      lib.setHiddenCategoriesUnlocked(true);
      final unlockedJson = await lib.exportLibraryJson();
      final unlockedRecords =
          (jsonDecode(await unlockedJson.readAsString()) as List)
              .cast<Map<String, dynamic>>();
      expect(unlockedRecords, hasLength(3));

      // Relock guard: stillAuthorized returning false aborts without writing.
      final cancelTarget = File(p.join(root.path, 'exports', 'aborted.json'));
      await expectLater(
        lib.exportLibraryJson(
          targetFile: cancelTarget.path,
          stillAuthorized: () => false,
        ),
        throwsStateError,
      );
      expect(cancelTarget.existsSync(), isFalse);
    });
  });
}
