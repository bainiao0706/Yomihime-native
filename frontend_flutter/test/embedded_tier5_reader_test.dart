import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/reader.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final png1x1 = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  late Directory root;
  late Library lib;
  late bool savedIncognito;

  setUp(() {
    savedIncognito = SuwayomiService.instance.incognitoMode;
    SuwayomiService.instance.incognitoMode = false;
    root = Directory.systemTemp.createTempSync('yomihime_tier5_reader_');
    lib = Library(root);
  });

  tearDown(() async {
    SuwayomiService.instance.incognitoMode = savedIncognito;
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('EmbeddedReadingData metadata helpers', () {
    test('exposes sourceKey, id, title, eps, and downloadedEps accurately', () {
      final book = <String, dynamic>{
        'id': 42,
        'source': 'komga-ext',
        'title': 'Tier 5 Test Manga',
      };
      final chapters = <Map<String, dynamic>>[
        {'id': 101, 'name': 'Ch 1', 'offline': null},
        {'id': 102, 'name': 'Ch 2', 'offline': '/offline/102'},
        {'id': 103, 'name': 'Ch 3', 'offline': '/offline/103'},
      ];

      final data = EmbeddedReadingData(lib, book, chapters);
      expect(data.sourceKey, equals('embedded-komga-ext'));
      expect(data.id, equals('native-42'));
      expect(data.title, equals('Tier 5 Test Manga'));
      expect(
        data.eps,
        equals({'101': 'Ch 1', '102': 'Ch 2', '103': 'Ch 3'}),
      );
      expect(data.downloaded, isFalse);
      expect(data.downloadedEps, equals([1, 2]));
    });

    test('isEpRead checks 1-based chapter finished flag and bounds', () {
      final book = <String, dynamic>{
        'id': 7,
        'source': 'src',
        'title': 'Read Status',
      };
      final chapters = <Map<String, dynamic>>[
        {'id': 1, 'name': 'Ch 1', 'finished': 1},
        {'id': 2, 'name': 'Ch 2', 'finished': 0},
        {'id': 3, 'name': 'Ch 3', 'finished': null},
      ];

      final data = EmbeddedReadingData(lib, book, chapters);
      expect(data.isEpRead(0), isFalse);
      expect(data.isEpRead(1), isTrue);
      expect(data.isEpRead(2), isFalse);
      expect(data.isEpRead(3), isFalse);
      expect(data.isEpRead(4), isFalse);
    });

    test('isEpDuplicate detects duplicate positive numeric chapter numbers',
        () {
      final book = <String, dynamic>{
        'id': 8,
        'source': 'src',
        'title': 'Duplicate Chapters',
      };
      final chapters = <Map<String, dynamic>>[
        {'id': 1, 'name': 'Ch 1 (A)', 'number': 1},
        {'id': 2, 'name': 'Ch 1 (B)', 'number': '1.0'},
        {'id': 3, 'name': 'Ch 2 (A)', 'number': 2.5},
        {'id': 4, 'name': 'Extra 0', 'number': 0},
        {'id': 5, 'name': 'Extra 0 dup', 'number': 0},
        {'id': 6, 'name': 'Unnumbered', 'number': null},
        {'id': 7, 'name': 'Invalid', 'number': 'abc'},
        {'id': 8, 'name': 'Ch 2 (B)', 'number': ' 2.5 '},
      ];

      final data = EmbeddedReadingData(lib, book, chapters);
      expect(data.isEpDuplicate(0), isFalse);
      expect(data.isEpDuplicate(1), isFalse);
      expect(data.isEpDuplicate(2), isTrue);
      expect(data.isEpDuplicate(3), isFalse);
      expect(data.isEpDuplicate(4), isFalse);
      expect(data.isEpDuplicate(5), isFalse);
      expect(data.isEpDuplicate(6), isFalse);
      expect(data.isEpDuplicate(7), isFalse);
      expect(data.isEpDuplicate(8), isTrue);
      expect(data.isEpDuplicate(9), isFalse);
    });

    test('resumePage returns stored page or null when absent/out of range', () {
      final book = <String, dynamic>{
        'id': 9,
        'source': 'src',
        'title': 'Resume Test',
      };
      final chapters = <Map<String, dynamic>>[
        {'id': 1, 'name': 'Ch 1', 'page': 5},
        {'id': 2, 'name': 'Ch 2', 'page': null},
      ];

      final data = EmbeddedReadingData(lib, book, chapters);
      expect(data.resumePage(1), equals(5));
      expect(data.resumePage(2), isNull);
      expect(data.resumePage(3), isNull);
    });

    test('loadEpNetwork succeeds without TranslationStore init', () async {
      final comicDir = Directory(p.join(root.path, 'headless_comic'))
        ..createSync(recursive: true);
      File(p.join(comicDir.path, '01.png')).writeAsBytesSync(png1x1);
      File(p.join(comicDir.path, '02.png')).writeAsBytesSync(png1x1);

      final bookId = await lib.importLocal(comicDir.path);
      final book = lib.book(bookId);
      final chapters = lib.chapters(bookId);
      final chId = chapters.single['id'];

      final data = EmbeddedReadingData(lib, book, chapters);
      final res = await data.loadEpNetwork(1);

      expect(res.error, isFalse);
      expect(
        res.data,
        equals(['embedded://$bookId/$chId/0', 'embedded://$bookId/$chId/1']),
      );
    });
  });
}
