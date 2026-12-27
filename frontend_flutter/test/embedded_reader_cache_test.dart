import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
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
    root = Directory.systemTemp.createTempSync('yomihime_reader_cache_');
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

  group('Library imageWithPath, cache & offline management', () {
    test('imageWithPath returns original path for local directory without copy',
        () async {
      final comicDir = Directory(p.join(root.path, 'local_dir_comic'))
        ..createSync(recursive: true);
      final pageFile = File(p.join(comicDir.path, '01.png'))
        ..writeAsBytesSync(png1x1);

      final bookId = await lib.importLocal(comicDir.path);
      final book = lib.book(bookId);
      final chapters = lib.chapters(bookId);
      final pages = await lib.pages(book, chapters.single);

      final result =
          await lib.imageWithPath(book, chapters.single, pages.single, 0);
      expect(result.bytes, equals(png1x1));
      expect(p.equals(result.filePath, pageFile.path), isTrue);
      expect(File(result.filePath).existsSync(), isTrue);
      expect(
        Directory(p.join(root.path, 'cache', 'images')).existsSync(),
        isFalse,
      );
    });

    test('imageWithPath extracts CBZ archive page to real cache file path',
        () async {
      final cbzPath = p.join(root.path, 'sample.cbz');
      final archive = Archive()
        ..addFile(ArchiveFile('01.png', png1x1.length, png1x1));
      File(cbzPath).writeAsBytesSync(ZipEncoder().encode(archive)!);

      final bookId = await lib.importLocal(cbzPath);
      final book = lib.book(bookId);
      final chapters = lib.chapters(bookId);
      final pages = await lib.pages(book, chapters.single);

      final result =
          await lib.imageWithPath(book, chapters.single, pages.single, 0);
      expect(result.bytes, equals(png1x1));
      expect(result.filePath, isNotEmpty);
      final extracted = File(result.filePath);
      expect(extracted.existsSync(), isTrue);
      expect(p.basename(result.filePath), startsWith('local-'));
      expect(extracted.readAsBytesSync(), equals(png1x1));
    });

    test('clearImageCache deletes cache/images and cache/covers cleanly',
        () async {
      final imgCache = Directory(p.join(root.path, 'cache', 'images'))
        ..createSync(recursive: true);
      final coverCache = Directory(p.join(root.path, 'cache', 'covers'))
        ..createSync(recursive: true);
      final offlineDir = Directory(p.join(root.path, 'offline', 'chapter-9'))
        ..createSync(recursive: true);

      File(p.join(imgCache.path, 'a.img')).writeAsBytesSync(png1x1);
      File(p.join(imgCache.path, 'b.img')).writeAsBytesSync(png1x1);
      File(p.join(coverCache.path, 'c.img')).writeAsBytesSync(png1x1);
      final offlinePage = File(p.join(offlineDir.path, '0.img'))
        ..writeAsBytesSync(png1x1);

      var notified = 0;
      lib.addListener(() => notified++);

      final deleted = await lib.clearImageCache();
      expect(deleted, equals(3));
      expect(imgCache.existsSync(), isFalse);
      expect(coverCache.existsSync(), isFalse);
      expect(offlinePage.existsSync(), isTrue);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('A06 clearChapterImageCache keeps covers/offline and skips locked files',
        () async {
      final imgCache = Directory(p.join(root.path, 'cache', 'images'))
        ..createSync(recursive: true);
      final coverCache = Directory(p.join(root.path, 'cache', 'covers'))
        ..createSync(recursive: true);
      final offlineDir = Directory(p.join(root.path, 'offline', 'chapter-10'))
        ..createSync(recursive: true);

      File(p.join(imgCache.path, 'page1.img')).writeAsBytesSync(png1x1);
      final coverFile = File(p.join(coverCache.path, 'cover1.img'))
        ..writeAsBytesSync(png1x1);
      final offlinePage = File(p.join(offlineDir.path, '0.img'))
        ..writeAsBytesSync(png1x1);

      final deleted = await lib.clearChapterImageCache();
      expect(deleted, equals(1));
      expect(imgCache.existsSync(), isFalse);
      expect(coverFile.existsSync(), isTrue);
      expect(offlinePage.existsSync(), isTrue);
    });

    test('A07 clearCoverCache keeps chapter page caches and offline downloads',
        () async {
      final imgCache = Directory(p.join(root.path, 'cache', 'images'))
        ..createSync(recursive: true);
      final coverCache = Directory(p.join(root.path, 'cache', 'covers'))
        ..createSync(recursive: true);
      final offlineDir = Directory(p.join(root.path, 'offline', 'chapter-11'))
        ..createSync(recursive: true);

      final pageFile = File(p.join(imgCache.path, 'page1.img'))
        ..writeAsBytesSync(png1x1);
      File(p.join(coverCache.path, 'cover1.img')).writeAsBytesSync(png1x1);
      final offlinePage = File(p.join(offlineDir.path, '0.img'))
        ..writeAsBytesSync(png1x1);

      final deleted = await lib.clearCoverCache();
      expect(deleted, equals(1));
      expect(coverCache.existsSync(), isFalse);
      expect(pageFile.existsSync(), isTrue);
      expect(offlinePage.existsSync(), isTrue);
    });

    test('deleteOffline removes folder, clears offline column, keeps metadata',
        () async {
      lib.db.execute(
        'INSERT INTO books(source,url,title,cover,favorite) VALUES(?,?,?,?,1)',
        ['src1', '/manga/1', '测试漫画', ''],
      );
      final bookId = lib.db.lastInsertRowId;

      final offlineDir = Directory(p.join(root.path, 'offline', 'chapter-1'))
        ..createSync(recursive: true);
      File(p.join(offlineDir.path, '0.img')).writeAsBytesSync(png1x1);
      File(p.join(offlineDir.path, 'index.json')).writeAsStringSync('1');

      lib.db.execute(
        '''INSERT INTO chapters(book,url,name,ordinal,added,active,page,total,visited,finished,bookmark,offline)
           VALUES(?,?,?,?,?,1,?,?,?,?,?,?)''',
        [bookId, '/ch/1', '第 1 话', 0, 100, 3, 10, 123456, 1, 1, offlineDir.path],
      );
      final chapterId = lib.db.lastInsertRowId;

      await lib.deleteOffline(chapterId);

      expect(offlineDir.existsSync(), isFalse);
      expect(lib.book(bookId)['title'], equals('测试漫画'));

      final ch = lib
          .rows('SELECT * FROM chapters WHERE id=?', [chapterId]).single;
      expect(ch['offline'], isNull);
      expect(ch['page'], equals(3));
      expect(ch['total'], equals(10));
      expect(ch['visited'], equals(123456));
      expect(ch['finished'], equals(1));
      expect(ch['bookmark'], equals(1));
    });
  });

  group('EmbeddedReadingData cache stability, share path & incognito latch',
      () {
    test('loadEpNetwork returns stable keys across reader sessions', () async {
      final comicDir = Directory(p.join(root.path, 'stable_keys_comic'))
        ..createSync(recursive: true);
      File(p.join(comicDir.path, '01.png')).writeAsBytesSync(png1x1);
      File(p.join(comicDir.path, '02.png')).writeAsBytesSync(png1x1);

      final bookId = await lib.importLocal(comicDir.path);
      final book = lib.book(bookId);
      final chapters = lib.chapters(bookId);
      final chId = chapters.single['id'];

      final session1 = EmbeddedReadingData(lib, book, chapters);
      final session2 = EmbeddedReadingData(lib, book, chapters);

      final res1 = await session1.loadEpNetwork(1);
      final res2 = await session2.loadEpNetwork(1);

      expect(res1.error, isFalse);
      expect(res2.error, isFalse);
      expect(res1.data, equals(['embedded://$bookId/$chId/0', 'embedded://$bookId/$chId/1']));
      expect(res2.data, equals(res1.data));

      final progress =
          await session1.loadImageNetwork(1, 0, res1.data[0]).last;
      expect(progress.savePath, isNotEmpty);
      expect(progress.getFile().existsSync(), isTrue);
      expect(progress.data, equals(png1x1));
    });

    test('downloaded stays false while downloadedEps lists offline chapters',
        () {
      final book = {'id': 1, 'source': 'src1', 'title': '离线测试'};
      final chapters = [
        {'id': 10, 'name': 'Ch 1', 'offline': null},
        {'id': 11, 'name': 'Ch 2', 'offline': '/tmp/ch2'},
        {'id': 12, 'name': 'Ch 3', 'offline': '/tmp/ch3'},
      ];
      final data = EmbeddedReadingData(lib, book, chapters);
      expect(data.downloaded, isFalse);
      expect(data.downloadedEps, equals([1, 2]));
    });

    test('incognito mode latches dynamically and never unlatches mid-session',
        () async {
      final comicDir = Directory(p.join(root.path, 'incognito_comic'))
        ..createSync(recursive: true);
      File(p.join(comicDir.path, '01.png')).writeAsBytesSync(png1x1);

      final bookId = await lib.importLocal(comicDir.path);
      final book = lib.book(bookId);
      final chapters = lib.chapters(bookId);
      final chapterId = chapters.single['id'] as int;

      final data = EmbeddedReadingData(lib, book, chapters, private: false);
      expect(data.recordHistory, isTrue);

      // Normal reading writes progress.
      data.onReadingProgress(1, 2, 5);
      expect(
        lib.rows('SELECT page FROM chapters WHERE id=?', [chapterId]).single['page'],
        equals(2),
      );

      // Turning incognito ON mid-session latches private = true.
      SuwayomiService.instance.incognitoMode = true;
      data.onReadingProgress(1, 3, 5);
      expect(data.private, isTrue);
      expect(data.recordHistory, isFalse);
      expect(
        lib.rows('SELECT page FROM chapters WHERE id=?', [chapterId]).single['page'],
        equals(2),
      );

      // Turning incognito OFF mid-session must NOT unlatch private.
      SuwayomiService.instance.incognitoMode = false;
      expect(data.private, isTrue);
      expect(data.recordHistory, isFalse);
      data.onReadingProgress(1, 4, 5);
      expect(
        lib.rows('SELECT page FROM chapters WHERE id=?', [chapterId]).single['page'],
        equals(2),
      );
    });
  });
}
