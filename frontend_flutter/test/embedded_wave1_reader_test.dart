import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Library lib;

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_wave1_reader_');
    lib = Library(root);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('EmbeddedReadingData wave 1', () {
    test('isEpFiltered matches trimmed case-insensitive scanlators', () {
      lib.setOption(
        'reader.filteredScanlators',
        jsonEncode(['  Bad Group  ', 'spam scans', '', '   ', 123]),
      );
      final book = <String, dynamic>{
        'id': 1,
        'source': 'src',
        'title': 'Filter Test',
      };
      final chapters = <Map<String, dynamic>>[
        {'id': 1, 'name': 'Ch 1', 'scanlator': 'bad group'},
        {'id': 2, 'name': 'Ch 2', 'scanlator': '  SPAM SCANS '},
        {'id': 3, 'name': 'Ch 3', 'scanlator': 'Good Group'},
        {'id': 4, 'name': 'Ch 4', 'scanlator': ''},
        {'id': 5, 'name': 'Ch 5', 'scanlator': '   '},
        {'id': 6, 'name': 'Ch 6', 'scanlator': null},
      ];

      final data = EmbeddedReadingData(lib, book, chapters);
      expect(data.isEpFiltered(0), isFalse);
      expect(data.isEpFiltered(-1), isFalse);
      expect(data.isEpFiltered(1), isTrue);
      expect(data.isEpFiltered(2), isTrue);
      expect(data.isEpFiltered(3), isFalse);
      expect(data.isEpFiltered(4), isFalse);
      expect(data.isEpFiltered(5), isFalse);
      expect(data.isEpFiltered(6), isFalse);
      expect(data.isEpFiltered(7), isFalse);
    });

    test('isEpFiltered handles unset and malformed option values gracefully',
        () {
      final book = <String, dynamic>{
        'id': 2,
        'source': 'src',
        'title': 'Malformed Option Test',
      };
      final chapters = <Map<String, dynamic>>[
        {'id': 1, 'name': 'Ch 1', 'scanlator': 'Group A'},
      ];
      final data = EmbeddedReadingData(lib, book, chapters);

      expect(data.isEpFiltered(1), isFalse);

      for (final badValue in ['', '   ', '{not json', '{"a":1}', '"Group A"']) {
        lib.setOption('reader.filteredScanlators', badValue);
        expect(data.isEpFiltered(1), isFalse, reason: 'value: $badValue');
      }
    });

    test('historyCover returns book cover or empty string', () {
      final chapters = <Map<String, dynamic>>[];

      final withCover = EmbeddedReadingData(
        lib,
        {'id': 1, 'source': 'src', 'title': 'A', 'cover': 'https://example.com/c.jpg'},
        chapters,
      );
      expect(withCover.historyCover, equals('https://example.com/c.jpg'));

      final nullCover = EmbeddedReadingData(
        lib,
        {'id': 2, 'source': 'src', 'title': 'B', 'cover': null},
        chapters,
      );
      expect(nullCover.historyCover, equals(''));

      final missingCover = EmbeddedReadingData(
        lib,
        {'id': 3, 'source': 'src', 'title': 'C'},
        chapters,
      );
      expect(missingCover.historyCover, equals(''));
    });
  });
}
