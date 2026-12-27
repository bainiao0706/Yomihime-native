import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/reader.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/sqlite_connection.dart';
import 'package:pica_comic/pages/reader/comic_reading_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';

class _StubHost extends ExtensionHost {
  _StubHost(super.home);
  final calls = <String>[];
  List<JsonMap> chaptersResult = <JsonMap>[
    {'url': '/new', 'name': 'ch', 'number': 1.0},
  ];
  List<JsonMap> pagesResult = <JsonMap>[
    {'url': '/p0.jpg'},
    {'url': '/p1.jpg'},
  ];

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    calls.add(id);
    if (command['op'] == 'chapters') {
      return chaptersResult;
    }
    if (command['op'] == 'pages') {
      return pagesResult;
    }
    return <String, dynamic>{'items': <JsonMap>[]};
  }
}

Future<void> _deleteDirSafe(Directory dir) async {
  for (var i = 0; i < 5; i++) {
    try {
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
      return;
    } on FileSystemException {
      await Future<void>.delayed(Duration(milliseconds: 50 * (i + 1)));
    }
  }
}

Future<void> _waitPast(int timestamp) async {
  if (timestamp <= 0) return;
  if (timestamp > 100000000000000) {
    while (DateTime.now().microsecondsSinceEpoch <= timestamp) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  } else {
    while (DateTime.now().millisecondsSinceEpoch <= timestamp) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }
}

JsonMap _cloneJsonMap(JsonMap map) =>
    jsonDecode(jsonEncode(map)) as JsonMap;

void _seedBaseFixture(Library lib) {
  lib.db.execute("INSERT INTO plugins VALUES('stub','stub',0)");
  lib.db.execute("INSERT INTO sources VALUES('10','test','zh','stub')");
  lib.db.execute(
    "INSERT INTO books(id,source,url,title,cover) VALUES(1,'10','/book','test','')",
  );
  lib.db.execute(
    "INSERT INTO chapters(id,book,url,name,ordinal,added,page,total,visited,finished) "
    "VALUES(1,1,'/c','ch',0,1,8,8,123,1)",
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory rootDir;
  late _StubHost host;
  late Library lib;
  late List<Directory> extraDirs;
  late List<Library> extraLibs;

  Library createPeer({String prefix = 'audit-peer-'}) {
    final peerDir = Directory.systemTemp.createTempSync(prefix);
    extraDirs.add(peerDir);
    final peer = Library(peerDir, host: _StubHost(peerDir));
    extraLibs.add(peer);
    return peer;
  }

  setUp(() {
    extraDirs = <Directory>[];
    extraLibs = <Library>[];
    rootDir = Directory.systemTemp.createTempSync('audit-yomi-');
    host = _StubHost(rootDir);
    lib = Library(rootDir, host: host);
    _seedBaseFixture(lib);
  });

  tearDown(() async {
    for (final peer in extraLibs) {
      await peer.host.close();
      peer.dispose();
    }
    await lib.host.close();
    lib.dispose();
    await _deleteDirSafe(rootDir);
    for (final dir in extraDirs) {
      await _deleteDirSafe(dir);
    }
  });

  group('A1 clear history tombstone & sync', () {
    test('cleared single-book history does not come back on merge', () {
      final old = lib.snapshot();
      lib.clearHistory(bookId: 1);
      expect(lib.recent(history: true), isEmpty);
      final clearedAt = int.tryParse(lib.option('history.cleared.10::/book'));
      expect(clearedAt, isNotNull);
      expect(clearedAt!, greaterThanOrEqualTo(123));

      lib.merge(old);
      expect(lib.recent(history: true), isEmpty);
    });

    test('global clearHistory sets history.clearedAt and blocks stale merge', () {
      final old = lib.snapshot();
      lib.clearHistory();
      expect(lib.recent(history: true), isEmpty);
      final clearedAt = int.tryParse(lib.option('history.clearedAt'));
      expect(clearedAt, isNotNull);
      expect(clearedAt!, greaterThanOrEqualTo(123));

      lib.merge(old);
      expect(lib.recent(history: true), isEmpty);
    });

    test('manualRestore: true restores cleared history', () {
      final old = lib.snapshot();
      lib.clearHistory(bookId: 1);
      expect(lib.recent(history: true), isEmpty);

      lib.merge(old, manualRestore: true);
      final history = lib.recent(history: true);
      expect(history, hasLength(1));
      expect(history.single['visited'], 123);
    });

    test('re-reading after clear propagates cleanly', () async {
      lib.clearHistory(bookId: 1);
      final clearedAt = int.parse(lib.option('history.cleared.10::/book'));
      await _waitPast(clearedAt);

      lib.progress(1, 5, 8);
      final reread = lib.recent(history: true);
      expect(reread, hasLength(1));
      expect(reread.single['page'], 5);
      final newVisited = reread.single['visited'] as int;
      expect(newVisited, greaterThan(clearedAt));

      final peer = createPeer();
      peer.merge(lib.snapshot());
      final peerHistory = peer.recent(history: true);
      expect(peerHistory, hasLength(1));
      expect(peerHistory.single['visited'], newVisited);
      expect(peerHistory.single['page'], 5);
    });

    test('two-device offline clear, sync, and subsequent re-read', () async {
      final deviceB = createPeer(prefix: 'audit-devb-');
      deviceB.merge(lib.snapshot());
      expect(deviceB.recent(history: true), hasLength(1));

      // Device B captures a stale snapshot while offline before receiving clear.
      final deviceBStale = deviceB.snapshot();

      // Device A clears history while offline.
      lib.clearHistory(bookId: 1);
      final clearedAtA = int.parse(lib.option('history.cleared.10::/book'));
      expect(lib.recent(history: true), isEmpty);

      // Sync A -> B: B's older history (visited <= clearedAtA) is cleared.
      deviceB.merge(lib.snapshot());
      expect(deviceB.recent(history: true), isEmpty);

      // Sync stale B -> A: A does NOT resurrect the cleared history.
      lib.merge(deviceBStale);
      expect(lib.recent(history: true), isEmpty);

      // Device B re-reads strictly after clearedAtA.
      await _waitPast(clearedAtA);
      final bChapterId = deviceB
          .rows("SELECT id FROM chapters WHERE url='/c'")
          .single['id'] as int;
      deviceB.progress(bChapterId, 4, 8);
      final newVisited = deviceB.recent(history: true).single['visited'] as int;
      expect(newVisited, greaterThan(clearedAtA));

      // Sync B -> A: newer read (visited > clearedAtA) propagates cleanly.
      lib.merge(deviceB.snapshot());
      final mergedHistory = lib.recent(history: true);
      expect(mergedHistory, hasLength(1));
      expect(mergedHistory.single['visited'], newVisited);
      expect(mergedHistory.single['page'], 4);
    });
  });

  group('A2 chapter read/unread status sync', () {
    test('unread change propagates to peer without disturbing visited order',
        () async {
      lib.db.execute(
        "INSERT INTO chapters(id,book,url,name,ordinal,added,page,total,visited,finished) "
        "VALUES(2,1,'/c2','ch2',1,2,10,10,200,1)",
      );
      final peer = createPeer();
      peer.merge(lib.snapshot());
      final peerCh1Before = peer
          .rows("SELECT visited, finished FROM chapters WHERE url='/c'")
          .single;
      expect(peerCh1Before['finished'], 1);
      expect(peerCh1Before['visited'], 123);

      await Future<void>.delayed(const Duration(milliseconds: 5));
      lib.markChaptersRead([1], false);
      final localMeta = lib
          .rows('SELECT status_updated FROM chapter_meta WHERE chapter=1')
          .single;
      expect(localMeta['status_updated'] as int, greaterThan(0));
      expect(
        lib.rows('SELECT visited FROM chapters WHERE id=1').single['visited'],
        123,
      );

      final change = lib.snapshot();
      peer.merge(change);
      final peerCh1 = peer
          .rows("SELECT visited, finished FROM chapters WHERE url='/c'")
          .single;
      expect(peerCh1['finished'], 0);
      expect(peerCh1['visited'], 123);

      // History order remains ch2 (200) before ch1 (123).
      final order =
          peer.recent(history: true).map((c) => c['url'] as String).toList();
      expect(order, ['/c2', '/c']);
    });

    test('unread to read change propagates cleanly via status_updated',
        () async {
      lib.db.execute('UPDATE chapters SET finished=0 WHERE id=1');
      final peer = createPeer();
      peer.merge(lib.snapshot());
      expect(
        peer.rows("SELECT finished FROM chapters WHERE url='/c'")
            .single['finished'],
        0,
      );

      await Future<void>.delayed(const Duration(milliseconds: 5));
      lib.markChaptersRead([1], true);
      final localMeta = lib
          .rows('SELECT status_updated FROM chapter_meta WHERE chapter=1')
          .single;
      expect(localMeta['status_updated'] as int, greaterThan(0));

      peer.merge(lib.snapshot());
      expect(
        peer.rows("SELECT finished FROM chapters WHERE url='/c'")
            .single['finished'],
        1,
      );
    });
  });

  group('A3 favorite vs unfavorited merge semantics', () {
    test('explicit unfavorite sets unfavorited=1 and stays out on merge', () {
      final saved = lib.snapshot();
      lib.favorite(1, false);
      final afterUnfav = lib
          .rows('SELECT favorite, unfavorited FROM books WHERE id=1')
          .single;
      expect(afterUnfav['favorite'], 0);
      expect(afterUnfav['unfavorited'], 1);

      lib.merge(saved);
      final afterMerge = lib
          .rows('SELECT favorite, unfavorited FROM books WHERE id=1')
          .single;
      expect(afterMerge['favorite'], 0);
      expect(afterMerge['unfavorited'], 1);

      lib.merge(saved, restoreFavorites: true);
      final afterRestore = lib
          .rows('SELECT favorite, unfavorited FROM books WHERE id=1')
          .single;
      expect(afterRestore['favorite'], 1);
      expect(afterRestore['unfavorited'], 0);
    });

    test('preview-only book (favorite=0, unfavorited=0) is restored on merge',
        () async {
      // Case 1: direct DB preview row
      final saved = lib.snapshot();
      lib.db.execute('UPDATE books SET favorite=0, unfavorited=0 WHERE id=1');
      lib.merge(saved);
      expect(
        lib.rows('SELECT favorite FROM books WHERE id=1').single['favorite'],
        1,
      );

      // Case 2: preview book added via add(..., favorite: false)
      final previewId = await lib.add(
        {'source': '10', 'url': '/preview', 'title': 'preview'},
        favorite: false,
      );
      final previewRow = lib
          .rows('SELECT favorite, unfavorited FROM books WHERE id=?',
              [previewId])
          .single;
      expect(previewRow['favorite'], 0);
      expect(previewRow['unfavorited'], 0);

      final peer = createPeer();
      peer.db.execute(
        "INSERT INTO books(id,source,url,title,cover,favorite) "
        "VALUES(1,'10','/preview','preview','',1)",
      );
      peer.db.execute(
        "INSERT INTO chapters(id,book,url,name,ordinal,added,page,total,visited,finished) "
        "VALUES(1,1,'/new','ch',0,1,1,1,10,0)",
      );
      lib.merge(peer.snapshot());
      expect(
        lib
            .rows('SELECT favorite FROM books WHERE id=?', [previewId])
            .single['favorite'],
        1,
      );
    });

    test('mergeDetailed returns MergeReport with counts and reasons', () {
      final saved = lib.snapshot();
      final cleanPeer = createPeer();
      final addedReport = cleanPeer.mergeDetailed(saved);
      expect(addedReport, isA<MergeReport>());
      expect(addedReport.added, 1);
      expect(addedReport.updated, 0);
      expect(addedReport.skipped, 0);
      expect(addedReport.restoredFavorites, 0);
      expect(addedReport.skippedReasons, isEmpty);

      // Explicit unfavorite skips restoring favorite and records reason.
      lib.favorite(1, false);
      final skippedReport = lib.mergeDetailed(saved);
      expect(skippedReport.restoredFavorites, 0);
      expect(skippedReport.skippedReasons, isNotEmpty);

      // restoreFavorites: true restores favorite and records restoredFields.
      final restoredReport = lib.mergeDetailed(saved, restoreFavorites: true);
      expect(restoredReport.restoredFavorites, 1);
      expect(restoredReport.restoredFields, isNotEmpty);

      // Preview-only book is restored automatically.
      lib.db.execute('UPDATE books SET favorite=0, unfavorited=0 WHERE id=1');
      final previewReport = lib.mergeDetailed(saved);
      expect(previewReport.restoredFavorites, 1);
      expect(previewReport.added, 0);
      expect(previewReport.updated, 0);
      expect(previewReport.total, 1);
      expect(previewReport.restoredFields, isNotEmpty);
    });
  });

  group('A4 recent offline list without silent 1000 cap', () {
    test('offline list returns all 1001 chapters including id=1', () {
      lib.db.execute("UPDATE chapters SET offline='sample'");
      lib.db.execute(
        'WITH RECURSIVE n(i) AS (VALUES(2) UNION ALL SELECT i+1 FROM n WHERE i<1001) '
        "INSERT INTO chapters(id,book,url,name,ordinal,added,offline) "
        "SELECT i,1,'/ch'||i,'c',i,i,'d'||i FROM n",
      );
      final offline = lib.recent(offline: true);
      expect(offline, hasLength(1001));
      expect(offline.any((c) => c['id'] == 1), isTrue);
    });

    test('5000 rows with identical timestamps paginate deterministically', () {
      lib.db.execute("UPDATE chapters SET offline='sample', added=1000 WHERE id=1");
      lib.db.execute(
        'WITH RECURSIVE n(i) AS (VALUES(2) UNION ALL SELECT i+1 FROM n WHERE i<5000) '
        "INSERT INTO chapters(id,book,url,name,ordinal,added,offline) "
        "SELECT i,1,'/ch'||i,'c'||i,i,1000,'d'||i FROM n",
      );
      expect(lib.recent(offline: true), hasLength(5000));

      final collected = <int>{};
      final firstPageSnapshot =
          lib.recent(offline: true, limit: 500, offset: 0)
              .map((c) => c['id'] as int)
              .toList();
      for (var offset = 0; offset < 5000; offset += 500) {
        final page = lib.recent(offline: true, limit: 500, offset: offset);
        expect(page, hasLength(500));
        collected.addAll(page.map((c) => c['id'] as int));
      }
      expect(collected, hasLength(5000));
      expect(collected.contains(1), isTrue);
      expect(collected.contains(5000), isTrue);
      expect(lib.recent(offline: true, limit: 500, offset: 5000), isEmpty);

      // Same query returns identical tie-broken ordering.
      final firstPageAgain =
          lib.recent(offline: true, limit: 500, offset: 0)
              .map((c) => c['id'] as int)
              .toList();
      expect(firstPageAgain, firstPageSnapshot);
    });

    test('recent supports query, unfinishedOnly, notInLibraryOnly, unreadOnly',
        () {
      lib.db.execute('DELETE FROM chapters');
      lib.db.execute(
        "UPDATE books SET title='Alpha Manga', favorite=1 WHERE id=1",
      );
      lib.db.execute(
        "INSERT INTO books(id,source,url,title,cover,favorite) "
        "VALUES(2,'10','/beta','Beta Comic','',0)",
      );
      lib.db.execute(
        "INSERT INTO chapters(id,book,url,name,ordinal,added,page,total,visited,finished,offline) VALUES "
        "(1,1,'/a1','Intro',0,10,8,8,500,1,'d1'),"
        "(2,1,'/a2','Boss Fight',1,20,3,10,400,0,'d2'),"
        "(3,1,'/a3','Epilogue',2,30,1,10,0,0,'d3'),"
        "(4,2,'/b1','Preview One',0,40,2,10,600,0,'d4')",
      );

      expect(
        lib.recent(history: true, query: 'Boss').map((c) => c['id']).toList(),
        [2],
      );
      expect(
        lib.recent(history: true, query: 'Beta').map((c) => c['id']).toList(),
        [4],
      );
      expect(
        lib.recent(history: true, unfinishedOnly: true)
            .map((c) => c['id'])
            .toList(),
        [4, 2],
      );
      expect(
        lib.recent(history: true, notInLibraryOnly: true)
            .map((c) => c['id'])
            .toList(),
        [4],
      );
      expect(
        lib.recent(offline: true, unreadOnly: true)
            .map((c) => c['id'])
            .toSet(),
        {2, 3, 4},
      );
    });
  });

  group('A5 hidden source filtering in configured search', () {
    test('hidden source does not receive a configured search', () async {
      lib.setSearchSourceConfig(['10']);
      lib.toggleHideSource('10');
      expect(lib.hiddenSources, contains('10'));
      await lib.globalSearch('test');
      expect(host.calls, isEmpty);
    });

    test('configured search preserves order of remaining visible sources',
        () async {
      lib.db.execute("INSERT INTO sources VALUES('20','s20','zh','stub')");
      lib.db.execute("INSERT INTO sources VALUES('30','s30','zh','stub')");
      lib.setSearchSourceConfig(['20', '10', '30']);
      lib.toggleHideSource('10');

      await lib.globalSearch('test');
      expect(host.calls, ['20', '30']);

      host.calls.clear();
      lib.toggleHideSource('10');
      await lib.globalSearch('test');
      expect(host.calls, ['20', '10', '30']);
    });
  });

  group('A6 deferred auto-delete of active offline chapter', () {
    Directory createOfflineChapter(int chapterId) {
      final dir = Directory('${lib.home.path}/offline/chapter-$chapterId-auto')
        ..createSync(recursive: true);
      File('${dir.path}/index.json').writeAsStringSync('2');
      for (var i = 0; i < 2; i++) {
        File('${dir.path}/$i.img').writeAsBytesSync([1, 2]);
      }
      return dir;
    }

    test('active reader retains offline files until dispose', () async {
      final dir = createOfflineChapter(1);
      lib.db.execute(
        'UPDATE chapters SET offline=?, finished=0 WHERE id=1',
        [dir.path],
      );
      lib.setOption('dl.autoDeleteRead', '1');

      final reader = EmbeddedReadingData(lib, lib.book(1), lib.chapters(1));
      final urls = (await reader.loadEpNetwork(1)).data;
      await reader.loadImageNetwork(1, 0, urls.first).first;
      reader.onReadingProgress(1, 2, 2);

      // Give any erroneous immediate delete a chance to run.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(dir.existsSync(), isTrue);
      final reread = await reader.loadImageNetwork(1, 0, urls.first).first;
      expect(reread.expectedBytes, 2);

      reader.dispose();
      for (var i = 0; i < 100 && dir.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(dir.existsSync(), isFalse);
    });

    test('switching away to another chapter triggers deferred delete', () async {
      final dir = createOfflineChapter(1);
      lib.db.execute(
        'UPDATE chapters SET offline=?, finished=0 WHERE id=1',
        [dir.path],
      );
      lib.db.execute(
        "INSERT INTO chapters(id,book,url,name,ordinal,added,page,total,visited,finished) "
        "VALUES(2,1,'/c2','ch2',1,2,1,2,0,0)",
      );
      lib.setOption('dl.autoDeleteRead', '1');

      final reader = EmbeddedReadingData(lib, lib.book(1), lib.chapters(1));
      addTearDown(reader.dispose);
      final urls = (await reader.loadEpNetwork(1)).data;
      await reader.loadImageNetwork(1, 0, urls.first).first;
      reader.onReadingProgress(1, 2, 2);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(dir.existsSync(), isTrue);

      // Switching reader to chapter 2 releases chapter 1.
      await reader.loadEpNetwork(2);
      for (var i = 0; i < 100 && dir.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(dir.existsSync(), isFalse);
    });

    test('bookmarked chapter is not deleted even after leaving reader',
        () async {
      final dir = createOfflineChapter(1);
      lib.db.execute(
        'UPDATE chapters SET offline=?, finished=0, bookmark=1 WHERE id=1',
        [dir.path],
      );
      lib.setOption('dl.autoDeleteRead', '1');

      final reader = EmbeddedReadingData(lib, lib.book(1), lib.chapters(1));
      final urls = (await reader.loadEpNetwork(1)).data;
      await reader.loadImageNetwork(1, 0, urls.first).first;
      reader.onReadingProgress(1, 2, 2);
      reader.dispose();

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(dir.existsSync(), isTrue);
    });
  });

  group('A7 tracker migration', () {
    test('migration moves AniList and non-AniList trackers to new book',
        () async {
      lib.bindServiceTrack(1, 'anilist', 77);
      lib.bindServiceTrack(1, 'bangumi', 88, title: 'BGM');
      lib.bindServiceTrack(1, 'mangabaka', 99, title: 'MB');

      final newId = await lib.migrateBook(1, {
        'source': '10',
        'url': '/new',
        'title': 'new',
      });

      expect(lib.book(1)['favorite'], 0);
      expect(lib.serviceTrack(1, 'anilist'), isNull);
      expect(lib.serviceTrack(1, 'bangumi'), isNull);
      expect(lib.serviceTrack(1, 'mangabaka'), isNull);
      expect(lib.serviceTrack(newId, 'anilist')?['media'], 77);
      expect(lib.serviceTrack(newId, 'bangumi')?['media'], 88);
      expect(lib.serviceTrack(newId, 'mangabaka')?['media'], 99);
    });

    test('removeOriginal: false keeps old book favorited', () async {
      lib.bindServiceTrack(1, 'anilist', 77);

      final newId = await lib.migrateBook(
        1,
        {'source': '10', 'url': '/new-keep', 'title': 'new'},
        removeOriginal: false,
      );

      expect(lib.book(1)['favorite'], 1);
      expect(lib.book(newId)['favorite'], 1);
      expect(lib.serviceTrack(newId, 'anilist')?['media'], 77);
    });

    test('migrateTrackers: false skips tracker migration', () async {
      lib.bindServiceTrack(1, 'anilist', 77);
      lib.bindServiceTrack(1, 'bangumi', 88);

      final newId = await lib.migrateBook(
        1,
        {'source': '10', 'url': '/new-no-track', 'title': 'new'},
        migrateTrackers: false,
      );

      expect(lib.book(1)['favorite'], 0);
      expect(lib.serviceTrack(1, 'anilist')?['media'], 77);
      expect(lib.serviceTrack(1, 'bangumi')?['media'], 88);
      expect(lib.serviceTrack(newId, 'anilist'), isNull);
      expect(lib.serviceTrack(newId, 'bangumi'), isNull);
    });
  });

  group('A8 chapter active flag preserved across snapshot/merge', () {
    test('inactive chapter stays inactive after clean JSON restore', () {
      lib.db.execute('UPDATE chapters SET active=0');
      expect(lib.chapters(1), isEmpty);

      final peer = createPeer();
      peer.merge(lib.snapshot());
      expect(peer.chapters(1), isEmpty);
      expect(
        peer.rows('SELECT active FROM chapters WHERE book=1').single['active'],
        0,
      );
    });

    test('legacy snapshot without active key defaults to active=1', () {
      final legacy = _cloneJsonMap(lib.snapshot());
      final books = (legacy['books'] as List).cast<JsonMap>();
      final chapters = (books.single['chapters'] as List).cast<JsonMap>();
      chapters.single.remove('active');

      final peer = createPeer();
      peer.merge(legacy);
      expect(peer.chapters(1), hasLength(1));
      expect(peer.chapters(1).single['active'], 1);
    });
  });

  group('A9 native history clearing mirrors into history.db', () {
    late Directory histDir;

    setUpAll(() async {
      histDir = Directory.systemTemp.createTempSync('audit-history-');
      App.dataPath = histDir.path;
      HistoryManager.cache = null;
      await HistoryManager().init();
    });

    tearDownAll(() async {
      await DatabaseGateway.instance.guardedRead(() async {});
      await _deleteDirSafe(histDir);
    });

    setUp(() async {
      SuwayomiService.instance.incognitoMode = false;
      final db = openSqliteDatabase('${App.dataPath}/history.db');
      try {
        db.execute('DELETE FROM history');
      } finally {
        db.dispose();
      }
      await HistoryManager().updateCache();
    });

    tearDown(() {
      SuwayomiService.instance.incognitoMode = false;
    });

    int countTarget(dynamic db, String target) =>
        db.select('SELECT * FROM history WHERE target=?', [target]).length
            as int;

    test('clearing native history deletes native-1 and preserves other-99',
        () async {
      final data = EmbeddedReadingData(lib, lib.book(1), lib.chapters(1));
      final reader = ComicReadingPage(data, 1, 1);
      expect(reader.history.target, 'native-1');
      final logic = StateController.find<ComicReadingPageLogic>();
      addTearDown(() {
        logic.disposeResources();
        StateController.remove<ComicReadingPageLogic>();
      });

      await DatabaseGateway.instance.guardedRead(() async {});
      final db = openSqliteDatabase('${App.dataPath}/history.db');
      addTearDown(db.dispose);

      db.execute(
        "INSERT INTO history VALUES ('other-99','Other','','',123456,1,3,4,'3',10)",
      );
      await HistoryManager().updateCache();
      expect(countTarget(db, 'native-1'), 1);
      expect(countTarget(db, 'other-99'), 1);

      lib.clearHistory();
      expect(lib.recent(history: true), isEmpty);

      await DatabaseGateway.instance.guardedRead(() async {});
      for (var i = 0; i < 100 && countTarget(db, 'native-1') != 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(countTarget(db, 'native-1'), 0);
      expect(countTarget(db, 'other-99'), 1);
    });

    test('single-book clearHistory(bookId: 1) removes only native-1', () async {
      lib.db.execute(
        "INSERT INTO books(id,source,url,title,cover) VALUES(2,'10','/book2','test2','')",
      );
      lib.db.execute(
        "INSERT INTO chapters(id,book,url,name,ordinal,added,page,total,visited,finished) "
        "VALUES(2,2,'/c2','ch2',0,2,5,8,200,0)",
      );

      final page1 = ComicReadingPage(
        EmbeddedReadingData(lib, lib.book(1), lib.chapters(1)),
        1,
        1,
      );
      expect(page1.history.target, 'native-1');
      StateController.find<ComicReadingPageLogic>().disposeResources();
      StateController.remove<ComicReadingPageLogic>();

      final page2 = ComicReadingPage(
        EmbeddedReadingData(lib, lib.book(2), lib.chapters(2)),
        1,
        1,
      );
      expect(page2.history.target, 'native-2');
      StateController.find<ComicReadingPageLogic>().disposeResources();
      StateController.remove<ComicReadingPageLogic>();

      await DatabaseGateway.instance.guardedRead(() async {});
      final db = openSqliteDatabase('${App.dataPath}/history.db');
      addTearDown(db.dispose);
      db.execute(
        "INSERT INTO history VALUES ('other-99','Other','','',123456,1,3,4,'3',10)",
      );
      await HistoryManager().updateCache();
      expect(countTarget(db, 'native-1'), 1);
      expect(countTarget(db, 'native-2'), 1);
      expect(countTarget(db, 'other-99'), 1);

      lib.clearHistory(bookId: 1);
      await DatabaseGateway.instance.guardedRead(() async {});
      for (var i = 0; i < 100 && countTarget(db, 'native-1') != 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(countTarget(db, 'native-1'), 0);
      expect(countTarget(db, 'native-2'), 1);
      expect(countTarget(db, 'other-99'), 1);
      expect(
        lib.recent(history: true).map((c) => c['book']).toList(),
        [2],
      );
    });

    test('incognito mode never writes native history to history.db', () async {
      SuwayomiService.instance.incognitoMode = true;
      final data = EmbeddedReadingData(lib, lib.book(1), lib.chapters(1));
      expect(data.recordHistory, isFalse);
      ComicReadingPage(data, 1, 1);
      final logic = StateController.find<ComicReadingPageLogic>();
      addTearDown(() {
        logic.disposeResources();
        StateController.remove<ComicReadingPageLogic>();
      });
      logic
        ..urls = List.filled(4, '')
        ..index = 2;
      logic.reportReadingProgress(immediate: true);
      data.dispose();

      await DatabaseGateway.instance.guardedRead(() async {});
      final db = openSqliteDatabase('${App.dataPath}/history.db');
      addTearDown(db.dispose);
      expect(countTarget(db, 'native-1'), 0);
      expect(HistoryManager().findSync('native-1'), isNull);
    });
  });
}
