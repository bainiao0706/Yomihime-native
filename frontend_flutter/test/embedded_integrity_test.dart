import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter_avif_platform_interface/flutter_avif_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';
import 'package:pica_comic/foundation/image_loader/windows_avif.dart';
import 'package:pica_comic/foundation/sqlite_connection.dart';

String? _findFlutterAvifDll() {
  final releaseDll = File(p.join(
    'build',
    'windows',
    'x64',
    'runner',
    'Release',
    'flutter_avif.dll',
  ));
  if (releaseDll.existsSync()) return releaseDll.path;

  final localAppData = Platform.environment['LOCALAPPDATA'];
  if (localAppData != null && localAppData.isNotEmpty) {
    final hostedDir = Directory(p.join(
      localAppData,
      'Pub',
      'Cache',
      'hosted',
      'pub.dev',
    ));
    if (hostedDir.existsSync()) {
      for (final entity in hostedDir.listSync()) {
        if (entity is Directory &&
            entity.path.contains('flutter_avif_windows-')) {
          final dll = File(p.join(entity.path, 'windows', 'flutter_avif.dll'));
          if (dll.existsSync()) return dll.path;
        }
      }
    }
  }
  return null;
}

List<int> _varint64(int value) {
  final out = <int>[];
  var v = value;
  for (var i = 0; i < 10; i++) {
    final byte = v & 0x7F;
    v = (v >> 7) & 0x01FFFFFFFFFFFFFF;
    if (v == 0) {
      out.add(byte);
      return out;
    }
    out.add(byte | 0x80);
  }
  return out;
}

List<int> _protoBytes(int fieldNumber, List<int> value) => [
      ..._varint64((fieldNumber << 3) | 2),
      ..._varint64(value.length),
      ...value,
    ];

List<int> _protoVarint(int fieldNumber, int value) => [
      ..._varint64(fieldNumber << 3),
      ..._varint64(value),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final png1x1 = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  final bundle = Platform.environment['YOMIHIME_PLUGIN_BUNDLE'];
  late Directory root;
  late Library lib;

  setUpAll(() {
    final dllPath = _findFlutterAvifDll();
    if (Platform.isWindows && dllPath != null) {
      try {
        FlutterAvifPlatform.api = FlutterAvifImpl(DynamicLibrary.open(dllPath));
      } catch (_) {
        // Already initialized or unavailable in this environment.
      }
    }
  });

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_integrity_');
    lib = Library(root, bundle: bundle);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('P0-03 migration, crash safety & data integrity', () {
    test('same-title different-URL online and local books coexist independently',
        () async {
      lib.merge({
        'format': 'yomihime/1',
        'books': [
          {
            'source': '42',
            'title': '同名漫画',
            'url': '/manga/alpha',
            'cover': '',
            'labels': ['甲'],
            'chapters': [
              {
                'url': '/manga/alpha/1',
                'name': '第1话',
                'ordinal': 0,
                'added': 1,
                'page': 3,
                'total': 10,
                'visited': 100,
                'finished': 0,
                'bookmark': 1,
                'marked': 10,
                'number': 1,
              }
            ],
          },
          {
            'source': '42',
            'title': '同名漫画',
            'url': '/manga/beta',
            'cover': '',
            'labels': ['乙'],
            'chapters': [
              {
                'url': '/manga/beta/1',
                'name': '第1话',
                'ordinal': 0,
                'added': 1,
                'page': 7,
                'total': 12,
                'visited': 200,
                'finished': 1,
                'bookmark': 0,
                'marked': 20,
                'number': 1,
              }
            ],
          },
        ],
      });

      expect(lib.books, hasLength(2));
      final alpha = lib.books.firstWhere((b) => b['url'] == '/manga/alpha');
      final beta = lib.books.firstWhere((b) => b['url'] == '/manga/beta');
      expect(alpha['id'], isNot(equals(beta['id'])));
      expect(lib.labels(alpha['id']), ['甲']);
      expect(lib.labels(beta['id']), ['乙']);

      final alphaCh = lib.chapters(alpha['id']).single;
      final betaCh = lib.chapters(beta['id']).single;
      expect(alphaCh['page'], 3);
      expect(alphaCh['bookmark'], 1);
      expect(betaCh['page'], 7);
      expect(betaCh['bookmark'], 0);

      lib.progress(alphaCh['id'], 9, 10);
      lib.favorite(alpha['id'], false);
      expect(lib.chapters(beta['id']).single['page'], 7);
      expect(lib.books.single['id'], beta['id']);

      // Same-title local directories at distinct paths also coexist independently.
      final dirA = Directory(p.join(root.path, 'shelfA', '同名'))
        ..createSync(recursive: true);
      final dirB = Directory(p.join(root.path, 'shelfB', '同名'))
        ..createSync(recursive: true);
      File(p.join(dirA.path, '1.png')).writeAsBytesSync(png1x1);
      File(p.join(dirB.path, '1.png')).writeAsBytesSync(png1x1);
      File(p.join(dirB.path, '2.png')).writeAsBytesSync(png1x1);

      final localA = await lib.importLocal(dirA.path);
      final localB = await lib.importLocal(dirB.path);
      expect(localA, isNot(equals(localB)));
      lib.bookmark(lib.chapters(localA).single['id'], true);
      expect(lib.chapters(localB).single['bookmark'], 0);
    });

    test('duplicate backup import is idempotent and merges duplicate chapters',
        () async {
      final chUrl = utf8.encode('/dup/ch1');
      final olderCh = [
        ..._protoBytes(1, chUrl),
        ..._protoBytes(2, utf8.encode('第一话旧')),
        ..._protoVarint(4, 1), // read = true
        ..._protoVarint(5, 0),
        ..._protoVarint(6, -5), // negative page must clamp to 0 -> 1
        ..._protoVarint(10, 1),
      ];
      final newerCh = [
        ..._protoBytes(1, chUrl),
        ..._protoBytes(2, utf8.encode('第一话')),
        ..._protoVarint(4, 0),
        ..._protoVarint(5, 1), // bookmark = true
        ..._protoVarint(6, 4), // page 4 -> 5
        ..._protoVarint(10, 2),
      ];
      final manga = [
        ..._protoVarint(1, 99), // source
        ..._protoBytes(2, utf8.encode('/dup')),
        ..._protoBytes(3, utf8.encode('重复导入测试')),
        ..._protoBytes(16, olderCh),
        ..._protoBytes(16, newerCh),
        ..._protoVarint(17, 3),
        ..._protoVarint(17, 3), // duplicate category reference
        ..._protoBytes(104, [
          ..._protoBytes(1, chUrl),
          ..._protoVarint(2, 500),
        ]),
        ..._protoBytes(104, [
          ..._protoBytes(1, chUrl),
          ..._protoVarint(2, 100), // older timestamp must not overwrite 500
        ]),
      ];
      final category = [
        ..._protoBytes(1, utf8.encode('收藏')),
        ..._protoVarint(2, 3),
      ];
      final backupFile = File(p.join(root.path, 'dup.tachibk'));
      await backupFile.writeAsBytes(gzip.encode([
        ..._protoBytes(1, manga),
        ..._protoBytes(2, category),
      ]));

      final first = await lib.importBackup(backupFile.path);
      expect(first.added, 1);
      expect(first.skipped, 0);

      final book = lib.books.single;
      expect(lib.labels(book['id']), ['收藏']);
      final ch = lib.chapters(book['id']).single;
      expect(ch['name'], '第一话');
      expect(ch['page'], 5);
      expect(ch['finished'], 1);
      expect(ch['bookmark'], 1);
      expect(ch['visited'], 500000);

      lib.progress(ch['id'], 2, 10);
      lib.bookmark(ch['id'], false);

      final second = await lib.importBackup(backupFile.path);
      expect(second.added, 0);
      expect(second.skipped, 1);
      final after = lib.chapters(book['id']).single;
      expect(after['page'], 2);
      expect(after['bookmark'], 0);
    }, skip: bundle == null);

    test(
        'truncated or corrupt gzip and protobuf backups leave existing DB untouched',
        () async {
      lib.merge({
        'format': 'yomihime/1',
        'books': [
          {
            'source': '7',
            'title': '保留书',
            'url': '/keep',
            'cover': '',
            'labels': ['原分类'],
            'chapters': [
              {
                'url': '/keep/1',
                'name': '第1话',
                'ordinal': 0,
                'added': 1,
                'page': 4,
                'total': 10,
                'visited': 50,
                'finished': 0,
                'bookmark': 1,
                'marked': 5,
                'number': 1,
              }
            ],
          }
        ],
      });

      final validGz = gzip.encode([
        ..._protoBytes(1, [
          ..._protoVarint(1, 7),
          ..._protoBytes(2, utf8.encode('/bad')),
          ..._protoBytes(3, utf8.encode('坏备份')),
        ]),
      ]);
      final cases = <String, List<int>>{
        'empty.tachibk': const [],
        'truncated.tachibk': validGz.sublist(0, validGz.length ~/ 2),
        'corrupt_gz.tachibk': [0x1F, 0x8B, 0x08, 0x00, 0xDE, 0xAD, 0xBE, 0xEF],
        'corrupt_proto.tachibk': [0xFF, 0xFF, 0xFF, 0xFF, 0x0A, 0x10, 0x01],
      };

      for (final entry in cases.entries) {
        final f = File(p.join(root.path, entry.key))
          ..writeAsBytesSync(entry.value);
        await expectLater(lib.importBackup(f.path), throwsA(anything),
            reason: 'Expected rejection for ${entry.key}');
      }
      await expectLater(
        lib.importBackup(p.join(root.path, 'does_not_exist.tachibk')),
        throwsA(anything),
      );

      expect(lib.books, hasLength(1));
      expect(lib.books.single['url'], '/keep');
      final ch = lib.chapters(lib.books.single['id']).single;
      expect(ch['page'], 4);
      expect(ch['bookmark'], 1);
      expect(ch['visited'], 50);
    }, skip: bundle == null);

    test(
        'missing or moved local archive and directory preserve DB row, progress, bookmarks and history',
        () async {
      final cbz = File(p.join(root.path, 'vol1.cbz'));
      final archive = Archive()
        ..addFile(ArchiveFile('1.png', png1x1.length, png1x1))
        ..addFile(ArchiveFile('2.png', png1x1.length, png1x1))
        ..addFile(ArchiveFile('3.png', png1x1.length, png1x1));
      await cbz.writeAsBytes(ZipEncoder().encode(archive)!);

      final cbzId = await lib.importLocal(cbz.path);
      final cbzCh = lib.chapters(cbzId).single;
      lib.progress(cbzCh['id'], 2, 3);
      lib.bookmark(cbzCh['id'], true);
      final cbzVisited = lib.chapters(cbzId).single['visited'];

      await cbz.rename(p.join(root.path, 'relocated.cbz'));
      await expectLater(lib.add(lib.book(cbzId)), throwsA(anything));

      final preservedCbz = lib.chapters(cbzId).single;
      expect(lib.book(cbzId)['favorite'], 1);
      expect(preservedCbz['page'], 2);
      expect(preservedCbz['bookmark'], 1);
      expect(preservedCbz['visited'], cbzVisited);

      final dirBook = Directory(p.join(root.path, 'local_dir'))..createSync();
      File(p.join(dirBook.path, '1.png')).writeAsBytesSync(png1x1);
      final dirId = await lib.importLocal(dirBook.path);
      final dirCh = lib.chapters(dirId).single;
      lib.progress(dirCh['id'], 1, 1, finished: true);
      lib.bookmark(dirCh['id'], true);
      final dirVisited = lib.chapters(dirId).single['visited'];

      await dirBook.delete(recursive: true);
      await expectLater(lib.add(lib.book(dirId)), throwsA(anything));

      final preservedDir = lib.chapters(dirId).single;
      expect(lib.book(dirId)['favorite'], 1);
      expect(preservedDir['page'], 1);
      expect(preservedDir['finished'], 1);
      expect(preservedDir['bookmark'], 1);
      expect(preservedDir['visited'], dirVisited);
    });

    test('SQLite WAL, busy_timeout and transaction rollback resilience',
        () async {
      final journalMode =
          lib.db.select('PRAGMA journal_mode').single.values.first as String;
      final busyTimeout =
          lib.db.select('PRAGMA busy_timeout').single.values.first as int;
      final foreignKeys =
          lib.db.select('PRAGMA foreign_keys').single.values.first as int;
      expect(journalMode.toLowerCase(), 'wal');
      expect(busyTimeout, greaterThanOrEqualTo(5000));
      expect(foreignKeys, 1);

      // Batch merge must roll back completely when a later book is invalid.
      expect(
        () => lib.merge({
          'format': 'yomihime/1',
          'books': [
            {
              'source': '42',
              'title': '有效但应回滚',
              'url': '/rollback-me',
              'cover': '',
              'labels': ['临时'],
              'chapters': const [],
            },
            {
              'source': 'local',
              'title': '非法',
              'url': 'C:/nope',
              'cover': '',
              'labels': const [],
              'chapters': const [],
            },
          ],
        }),
        throwsFormatException,
      );
      expect(lib.books, isEmpty);

      // Second OS thread holding a brief write lock must not fail our write
      // thanks to PRAGMA busy_timeout = 5000.
      final dbPath = p.join(root.path, 'library.sqlite3');
      final locked = ReceivePort();
      final done = ReceivePort();
      await Isolate.spawn((List<Object> args) {
        final path = args[0] as String;
        final lockedPort = args[1] as SendPort;
        final donePort = args[2] as SendPort;
        final other = openSqliteDatabase(path);
        try {
          other.execute('BEGIN IMMEDIATE');
          lockedPort.send(true);
          sleep(const Duration(milliseconds: 250));
          other.execute('COMMIT');
        } finally {
          other.dispose();
          donePort.send(true);
        }
      }, [dbPath, locked.sendPort, done.sendPort]);
      await locked.first;
      locked.close();
      lib.setOption('lockTest', 'ok');
      await done.first;
      done.close();
      expect(lib.option('lockTest'), 'ok');
    });

    test('interrupted download temp directory is not exposed as completed',
        () async {
      lib.merge({
        'format': 'yomihime/1',
        'books': [
          {
            'source': '42',
            'title': '中断下载测试',
            'url': '/interrupted',
            'cover': '',
            'labels': const [],
            'chapters': [
              {
                'url': '/interrupted/1',
                'name': '第1话',
                'ordinal': 0,
                'added': 1,
                'page': 1,
                'total': 2,
                'visited': 0,
                'finished': 0,
                'bookmark': 0,
                'marked': 0,
                'number': 1,
              }
            ],
          }
        ],
      });

      final chId = lib.chapters(lib.books.single['id']).single['id'] as int;
      final stale = Directory(p.join(root.path, 'offline', 'chapter-$chId-tmp'))
        ..createSync(recursive: true);
      File(p.join(stale.path, '0.img')).writeAsBytesSync(png1x1);
      File(p.join(stale.path, 'index.json')).writeAsStringSync('2');

      lib.dispose();
      lib = Library(root, bundle: bundle);
      expect(lib.chapters(lib.books.single['id']).single['offline'], isNull);
      expect(lib.recent(offline: true), isEmpty);
    });
  });

  group('P1-06 AVIF fallback, corrupt input, missing offline & stability', () {
    test('isAvifBytes edge cases reject empty, short and malformed boxes', () {
      expect(isAvifBytes(Uint8List(0)), isFalse);
      for (var len = 1; len < 12; len++) {
        expect(isAvifBytes(Uint8List(len)), isFalse);
      }

      // boxSize == 1 (extended 64-bit size) must not treat bytes 8..11 as brand.
      final extSize = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01,
        0x66, 0x74, 0x79, 0x70, // ftyp
        0x61, 0x76, 0x69, 0x66, // avif (not major brand when boxSize == 1)
        0x00, 0x00, 0x00, 0x00,
      ]);
      expect(isAvifBytes(extSize), isFalse);

      // boxSize < 12 (non-zero) is malformed.
      final tinyBox = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x08,
        0x66, 0x74, 0x79, 0x70,
        0x61, 0x76, 0x69, 0x66,
      ]);
      expect(isAvifBytes(tinyBox), isFalse);

      // boxSize == 0 with "avif" buried past the 256-byte ftyp scan cap must be ignored.
      final farBrand = Uint8List(512);
      farBrand.setRange(4, 8, utf8.encode('ftyp'));
      farBrand.setRange(8, 12, utf8.encode('mp42'));
      farBrand.setRange(300, 304, utf8.encode('avif'));
      expect(isAvifBytes(farBrand), isFalse);

      // Valid major brand avio and compatible brand avif.
      final avio = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x10,
        0x66, 0x74, 0x79, 0x70,
        0x61, 0x76, 0x69, 0x6F, // avio
        0x00, 0x00, 0x00, 0x00,
      ]);
      expect(isAvifBytes(avio), isTrue);
    });

    test('corrupt AVIF headers and payloads fail cleanly without crashing',
        () async {
      final corruptInputs = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList([
          0x00, 0x00, 0x00, 0x10,
          0x66, 0x74, 0x79, 0x70,
          0x61, 0x76, 0x69, 0x66, // truncated (12B)
        ]),
        Uint8List.fromList([
          0x00, 0x00, 0x00, 0x18,
          0x66, 0x74, 0x79, 0x70,
          0x61, 0x76, 0x69, 0x66,
          0x00, 0x00, 0x00, 0x00,
          0x6D, 0x69, 0x66, 0x31,
          0x61, 0x76, 0x69, 0x66,
          0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01, 0x02, 0x03, // garbage payload
        ]),
        Uint8List.fromList(utf8.encode('<html>not an image</html>')),
      ];

      for (final bytes in corruptInputs) {
        final wic = await decodeWindowsAvif(bytes);
        expect(wic, isNull);
        await expectLater(
          decodeAvifToCodec(bytes),
          throwsA(anyOf(isA<FormatException>(), isA<StateError>())),
        );
      }
    });

    test('missing offline page throws cleanly without deleting source or DB',
        () async {
      lib.merge({
        'format': 'yomihime/1',
        'books': [
          {
            'source': '42',
            'title': '缺失离线页',
            'url': '/missing-offline',
            'cover': '',
            'labels': const [],
            'chapters': [
              {
                'url': '/missing-offline/1',
                'name': '第1话',
                'ordinal': 0,
                'added': 1,
                'page': 1,
                'total': 2,
                'visited': 10,
                'finished': 0,
                'bookmark': 1,
                'marked': 1,
                'number': 1,
              }
            ],
          }
        ],
      });
      final book = lib.books.single;
      final chId = lib.chapters(book['id']).single['id'] as int;
      final offlineDir = Directory(p.join(root.path, 'offline', 'ch-$chId'))
        ..createSync(recursive: true);
      final page0 = File(p.join(offlineDir.path, '0.img'))
        ..writeAsBytesSync(png1x1);
      File(p.join(offlineDir.path, 'index.json')).writeAsStringSync('2');
      lib.db.execute(
        'UPDATE chapters SET offline=? WHERE id=?',
        [offlineDir.path, chId],
      );

      final ch = lib.chapters(book['id']).single;
      // Current library.dart surfaces missing 1.img on image(); after the
      // proposed library.dart patch, pages() itself detects the missing page.
      Object? caught;
      try {
        final list = await lib.pages(book, ch);
        await lib.image(book, ch, list[1], 1);
      } catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(page0.existsSync(), isTrue);
      expect(lib.chapters(book['id']).single['bookmark'], 1);
      expect(lib.chapters(book['id']).single['visited'], 10);
    });

    test('long-sequence decode stability disposes codecs cleanly', () async {
      // Synthetic 60-frame decode stability loop via Flutter engine codec.
      for (var i = 0; i < 60; i++) {
        final codec = await ui.instantiateImageCodec(png1x1);
        try {
          final frame = await codec.getNextFrame();
          expect(frame.image.width, 1);
          expect(frame.image.height, 1);
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      }

      final avifPath = Platform.environment['YOMIHIME_TEST_AVIF'];
      if (avifPath != null &&
          File(avifPath).existsSync() &&
          Platform.isWindows &&
          _findFlutterAvifDll() != null) {
        final avifBytes = await File(avifPath).readAsBytes();
        for (var i = 0; i < 60; i++) {
          final codec = await decodeAvifToCodec(avifBytes);
          try {
            final frame = await codec.getNextFrame();
            expect(frame.image.width, greaterThan(0));
            expect(frame.image.height, greaterThan(0));
            frame.image.dispose();
          } finally {
            codec.dispose();
          }
        }
      }
    });
  });
}
