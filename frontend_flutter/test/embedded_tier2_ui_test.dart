import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/reader.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Library lib;
  late bool savedIncognito;

  setUp(() {
    savedIncognito = SuwayomiService.instance.incognitoMode;
    SuwayomiService.instance.incognitoMode = false;
    root = Directory.systemTemp.createTempSync('yomihime_tier2_reader_');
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

  JsonMap sampleBook() => {
        'id': 1,
        'source': 'test-source',
        'url': '/manga/1',
        'title': 'Test Manga',
        'cover': '',
      };

  EmbeddedReadingData createData(List<JsonMap> chapters) =>
      EmbeddedReadingData(lib, sampleBook(), chapters);

  group('EmbeddedReadingData.isEpDuplicate', () {
    test('returns true for subsequent chapters with the same positive number',
        () {
      final data = createData([
        {'id': 1, 'name': 'Ch 1', 'number': 1},
        {'id': 2, 'name': 'Ch 2 (Group A)', 'number': 2},
        {'id': 3, 'name': 'Ch 2 (Group B)', 'number': 2.0},
        {'id': 4, 'name': 'Ch 2 (String)', 'number': ' 2 '},
        {'id': 5, 'name': 'Ch 3', 'number': 3.5},
        {'id': 6, 'name': 'Ch 2 (Later)', 'number': '2.0'},
      ]);

      expect(data.isEpDuplicate(1), isFalse);
      expect(data.isEpDuplicate(2), isFalse);
      expect(data.isEpDuplicate(3), isTrue);
      expect(data.isEpDuplicate(4), isTrue);
      expect(data.isEpDuplicate(5), isFalse);
      expect(data.isEpDuplicate(6), isTrue);
    });

    test('returns false for distinct positive chapter numbers', () {
      final data = createData([
        {'id': 1, 'name': 'Ch 1', 'number': 1},
        {'id': 2, 'name': 'Ch 1.5', 'number': 1.5},
        {'id': 3, 'name': 'Ch 2', 'number': '2'},
        {'id': 4, 'name': 'Ch 3', 'number': 3.0},
      ]);

      expect(data.isEpDuplicate(1), isFalse);
      expect(data.isEpDuplicate(2), isFalse);
      expect(data.isEpDuplicate(3), isFalse);
      expect(data.isEpDuplicate(4), isFalse);
    });

    test('ignores null, zero, negative, non-finite, and non-numeric values',
        () {
      final data = createData([
        {'id': 1, 'name': 'Null A', 'number': null},
        {'id': 2, 'name': 'Null B', 'number': null},
        {'id': 3, 'name': 'Missing'},
        {'id': 4, 'name': 'Zero A', 'number': 0},
        {'id': 5, 'name': 'Zero B', 'number': 0.0},
        {'id': 6, 'name': 'Zero Str', 'number': '0'},
        {'id': 7, 'name': 'Neg A', 'number': -1},
        {'id': 8, 'name': 'Neg B', 'number': '-1'},
        {'id': 9, 'name': 'NaN A', 'number': double.nan},
        {'id': 10, 'name': 'NaN B', 'number': double.nan},
        {'id': 11, 'name': 'Inf A', 'number': double.infinity},
        {'id': 12, 'name': 'Inf B', 'number': double.infinity},
        {'id': 13, 'name': 'Text A', 'number': 'extra'},
        {'id': 14, 'name': 'Text B', 'number': 'extra'},
      ]);

      for (var ep = 1; ep <= 14; ep++) {
        expect(data.isEpDuplicate(ep), isFalse, reason: 'ep=$ep');
      }
    });

    test('returns false for out-of-range ep values', () {
      final data = createData([
        {'id': 1, 'name': 'Ch 1', 'number': 1},
        {'id': 2, 'name': 'Ch 1 dup', 'number': 1},
      ]);

      expect(data.isEpDuplicate(-5), isFalse);
      expect(data.isEpDuplicate(0), isFalse);
      expect(data.isEpDuplicate(3), isFalse);
      expect(data.isEpDuplicate(100), isFalse);
    });
  });

  group('EmbeddedReadingData.isEpRead', () {
    test('returns true when finished == 1 and false when 0 or out of range',
        () {
      final data = createData([
        {'id': 1, 'name': 'Ch 1', 'finished': 1},
        {'id': 2, 'name': 'Ch 2', 'finished': 0},
        {'id': 3, 'name': 'Ch 3'},
      ]);

      expect(data.isEpRead(1), isTrue);
      expect(data.isEpRead(2), isFalse);
      expect(data.isEpRead(3), isFalse);
      expect(data.isEpRead(0), isFalse);
      expect(data.isEpRead(-1), isFalse);
      expect(data.isEpRead(4), isFalse);
    });
  });
}
