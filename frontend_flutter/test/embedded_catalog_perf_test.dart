import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/library.dart';

void main() {
  test('catalog workload: visibility, tracking and export', () async {
    final root = Directory.systemTemp.createTempSync('yomi-catalog-');
    final lib = Library(root);
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
      await root.delete(recursive: true);
    });
    const size = int.fromEnvironment('BOOKS', defaultValue: 40);
    lib.db.execute('''
 WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<$size)
 INSERT INTO books(id,source,url,title,cover) SELECT i,'test','/'||i,'title'||i,'' FROM n;
 WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<60)
 INSERT INTO chapters(book,url,name,ordinal,added,finished) SELECT b.id,'/'||i,'chapter',i,i,i%2 FROM books b CROSS JOIN n;
 INSERT INTO tracks(book,media) SELECT id,id FROM books WHERE id%4=0;
 INSERT INTO categories(name) VALUES('hidden');
 INSERT INTO membership(book,category) SELECT id,'hidden' FROM books WHERE id%5=0;
 ''');
    lib.setCategoryMeta('hidden', isHidden: true);
    final books = lib.books;
    void measure(String name, int Function() run, int expected) {
      final times = <int>[];
      for (var i = 0; i < (size > 100 ? 7 : 1); i++) {
        final watch = Stopwatch()..start();
        final count = run();
        watch.stop();
        expect(count, expected);
        if (i > 0) times.add(watch.elapsedMicroseconds);
      }
      times.sort();
      if (times.isNotEmpty) {
        stdout.writeln(
            '$name median_us=${(times[2] + times[3]) ~/ 2} samples=$times');
      }
    }

    measure('shelf', () => lib.filtered(visibleOnly: true).length,
        size - size ~/ 5);
    measure('tracked',
        () => lib.filterAndSortBooks(books, flags: {'已追踪'}).length, size ~/ 4);
    measure(
        'export',
        () => lib
            .visibleLibraryExportRecords()
            .where((b) => b['unreadCount'] == 30)
            .length,
        size - size ~/ 5);
    lib.bindServiceTrack(1, 'bangumi', 100);
    lib.setOption('track.mal.2', 'invalid');
    expect(lib.filterAndSortBooks(books, flags: {'已追踪'}).length, size ~/ 4 + 1);
    expect(lib.shelfCounts(1), (total: 60, unread: 30, downloaded: 0));
    lib.db.execute(
        "INSERT INTO book_meta(book,genres,status) VALUES(1,?,2)", ['["成人向"]']);
    expect(lib.filterAndSortBooks(books, flags: {'NSFW'}), hasLength(1));
    lib.setOption('source.nsfw.test', '1');
    lib.setShowNsfw(false);
    expect(lib.filterAndSortBooks(books), isEmpty);
    lib.setShowNsfw(true);
    expect(lib.filterAndSortBooks(books, flags: {'已完结'}), hasLength(1));
  });
}
