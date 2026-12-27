import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

final _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
final _pngB64 = base64Encode(_pngBytes);

class _FakePerfHost extends ExtensionHost {
  _FakePerfHost(super.home, {required this.onRequest});

  final Future<dynamic> Function(String sourceId, JsonMap cmd) onRequest;
  int imageCalls = 0;

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    if (command['op'] == 'image' || command['op'] == 'images') {
      imageCalls++;
    }
    return onRequest(id, command);
  }

  @override
  Future<void> close() async {}
}

void _registerSource(Library lib, String id, String name) {
  final jar = p.join(lib.home.path, 'ext-$id.jar');
  lib.db.execute(
    'INSERT OR IGNORE INTO plugins(jar, label, runtime) VALUES(?,?,0)',
    [jar, '$name.jar'],
  );
  lib.db.execute(
    'INSERT OR REPLACE INTO sources(id, name, lang, jar) VALUES(?,?,?,?)',
    [id, name, 'zh', jar],
  );
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('yomihime-perf-fixes-');
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  test('SQLite performance indexes exist', () {
    final lib = Library(root);
    try {
      final indexNames = lib
          .rows("SELECT name FROM sqlite_master WHERE type='index'")
          .map((r) => r['name'] as String)
          .toSet();
      expect(indexNames, contains('books_fav_id'));
      expect(indexNames, contains('chapters_book_active_ord'));
      expect(indexNames, contains('membership_category'));
      expect(indexNames, contains('sources_jar'));
    } finally {
      lib.dispose();
    }
  });

  test('shelfCountsMap and bookLabelsMap match per-book queries', () {
    final lib = Library(root);
    try {
      _registerSource(lib, '10', 'SrcA');
      lib.createCategory('Favorite');
      lib.createCategory('Action');
      lib.db.execute(
        "INSERT INTO books(source, url, title, cover, favorite) VALUES('10','/a','Book A','',1)",
      );
      final idA = lib.db.lastInsertRowId;
      lib.db.execute(
        "INSERT INTO books(source, url, title, cover, favorite) VALUES('10','/b','Book B','',1)",
      );
      final idB = lib.db.lastInsertRowId;
      lib.db.execute(
        "INSERT INTO chapters(book,url,name,ordinal,added,active,finished,offline) VALUES(?, '/1','Ch1',0,1,1,1,'/tmp/1')",
        [idA],
      );
      lib.db.execute(
        "INSERT INTO chapters(book,url,name,ordinal,added,active,finished,offline) VALUES(?, '/2','Ch2',1,2,1,0,NULL)",
        [idA],
      );
      lib.db.execute(
        "INSERT INTO membership(book, category) VALUES(?, 'Favorite'), (?, 'Action')",
        [idA, idA],
      );

      final countsMap = lib.shelfCountsMap();
      final labelsMap = lib.bookLabelsMap();
      expect(countsMap[idA], equals(lib.shelfCounts(idA)));
      expect(countsMap[idA], equals((total: 2, unread: 1, downloaded: 1)));
      expect(countsMap[idB], isNull);
      expect(labelsMap[idA], unorderedEquals(['Favorite', 'Action']));
      expect(labelsMap[idB], isNull);
    } finally {
      lib.dispose();
    }
  });

  test('reader page LRU cache avoids duplicate fetches and clears on clearChapterImageCache',
      () async {
    final host = _FakePerfHost(
      root,
      onRequest: (_, __) async => _pngB64,
    );
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '20', 'PageSrc');
      final book = {'id': 1, 'source': '20', 'url': '/b/1', 'title': 'T'};
      final ch = {'id': 1, 'url': '/c/1', 'name': 'Ch 1'};
      final page = {'url': 'https://img.example/p1.png'};

      final first = await lib.image(book, ch, page, 0);
      final second = await lib.image(book, ch, page, 0);
      expect(first, equals(_pngBytes));
      expect(second, equals(_pngBytes));
      expect(host.imageCalls, 1);

      await lib.clearChapterImageCache();
      await lib.image(book, ch, page, 0);
      expect(host.imageCalls, 2);
    } finally {
      lib.dispose();
    }
  });

  test('clearCoverCache invalidates in-flight cover without refilling cache',
      () async {
    final gate = Completer<String>();
    final host = _FakePerfHost(
      root,
      onRequest: (_, __) => gate.future,
    );
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '30', 'CoverSrc');
      final book = {'source': '30', 'cover': 'https://img.example/c.png'};

      final coverFuture = lib.coverBytes(book);
      await Future<void>.delayed(Duration.zero);
      await lib.clearCoverCache();
      gate.complete(_pngB64);

      final result = await coverFuture;
      expect(result, equals(_pngBytes));
      expect(lib.cachedCoverBytes(book), isNull);
    } finally {
      lib.dispose();
    }
  });

  testWidgets('migration center dialog opens, filters, and closes without disposed controller error',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final host = _FakePerfHost(root, onRequest: (_, __) async => const []);
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '40', 'MigSrc');
      lib.db.execute(
        "INSERT INTO books(source, url, title, cover, favorite) VALUES('40','/m/1','Migration Comic','',1)",
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Bookshelf(library: lib, tab: 3),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('迁移'));
      await tester.pumpAndSettle();

      final openCenter = find.textContaining('迁移中心');
      if (openCenter.evaluate().isNotEmpty) {
        await tester.tap(openCenter.first);
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        if (field.evaluate().isNotEmpty) {
          await tester.enterText(field.last, 'Migration');
          await tester.pump();
        }
        await tester.tap(find.byTooltip('关闭').last);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });
}
