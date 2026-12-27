import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/sqlite_connection.dart';

class _FakeHost extends ExtensionHost {
  _FakeHost(super.home, this.handler);

  final Future<dynamic> Function(String sourceId, JsonMap command) handler;
  final calls = <(String sourceId, JsonMap command)>[];
  int _active = 0;
  int maxConcurrent = 0;

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    calls.add((id, Map<String, dynamic>.from(command)));
    _active++;
    if (_active > maxConcurrent) maxConcurrent = _active;
    try {
      return await handler(id, command);
    } finally {
      _active--;
    }
  }

  @override
  Future<void> close() async {}
}

void _registerSource(Library lib, String id, String name,
    {String lang = 'zh'}) {
  final jar = p.join(lib.home.path, 'ext-$id.jar');
  lib.db.execute(
    'INSERT OR IGNORE INTO plugins(jar, label, runtime) VALUES(?,?,0)',
    [jar, '$name.jar'],
  );
  lib.db.execute(
    'INSERT OR REPLACE INTO sources(id, name, lang, jar) VALUES(?,?,?,?)',
    [id, name, lang, jar],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _FakeHost fakeHost;
  late Library lib;

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_tier2_');
    fakeHost = _FakeHost(root, (sourceId, command) async {
      throw UnimplementedError('Unexpected request: $sourceId $command');
    });
    lib = Library(root, host: fakeHost);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('Additive schema migration & backwards compatibility', () {
    test('upgrades pre-Tier-2 database without losing existing rows', () async {
      final legacyDir =
          Directory.systemTemp.createTempSync('yomihime_legacy_');
      try {
        final legacyDb =
            openSqliteDatabase(p.join(legacyDir.path, 'library.sqlite3'));
        legacyDb.execute('''
          CREATE TABLE plugins(jar TEXT PRIMARY KEY, label TEXT NOT NULL, runtime INTEGER NOT NULL);
          CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT NOT NULL, lang TEXT NOT NULL,
            jar TEXT NOT NULL REFERENCES plugins(jar) ON DELETE CASCADE);
          CREATE TABLE books(id INTEGER PRIMARY KEY, source TEXT NOT NULL, url TEXT NOT NULL,
            title TEXT NOT NULL, cover TEXT NOT NULL, favorite INTEGER NOT NULL DEFAULT 1, UNIQUE(source,url));
          CREATE TABLE chapters(id INTEGER PRIMARY KEY, book INTEGER NOT NULL REFERENCES books(id),
            url TEXT NOT NULL, name TEXT NOT NULL, ordinal INTEGER NOT NULL, added INTEGER NOT NULL,
            active INTEGER NOT NULL DEFAULT 1, page INTEGER NOT NULL DEFAULT 1, total INTEGER NOT NULL DEFAULT 0,
            visited INTEGER NOT NULL DEFAULT 0, finished INTEGER NOT NULL DEFAULT 0, bookmark INTEGER NOT NULL DEFAULT 0,
            offline TEXT, UNIQUE(book,url));
          CREATE TABLE chapter_meta(chapter INTEGER PRIMARY KEY REFERENCES chapters(id), number REAL, marked INTEGER NOT NULL DEFAULT 0);
        ''');
        legacyDb.execute(
          "INSERT INTO books(id,source,url,title,cover,favorite) VALUES(1,'10','/m/1','旧书','https://ex/c.jpg',1)",
        );
        legacyDb.execute(
          "INSERT INTO chapters(id,book,url,name,ordinal,added,page,total,visited,finished,bookmark) VALUES(1,1,'/c/1','第1话',0,100,3,10,200,0,1)",
        );
        legacyDb.execute(
          'INSERT INTO chapter_meta(chapter,number,marked) VALUES(1,1.5,999)',
        );
        legacyDb.dispose();

        final upgraded = Library(legacyDir, host: _FakeHost(legacyDir, (_, __) async => []));
        try {
          expect(upgraded.books, hasLength(1));
          expect(upgraded.books.single['title'], '旧书');

          final chs = upgraded.chapters(1);
          expect(chs, hasLength(1));
          expect(chs.single['number'], 1.5);
          expect(chs.single['scanlator'], '');
          expect(chs.single['uploaded'], 0);
          expect(chs.single['bookmark'], 1);
          expect(chs.single['page'], 3);

          expect(upgraded.bookMeta(1), {
            'author': '',
            'artist': '',
            'description': '',
            'genres': <String>[],
            'status': 0,
            'note': '',
          });
        } finally {
          upgraded.dispose();
        }
      } finally {
        if (legacyDir.existsSync()) {
          await legacyDir.delete(recursive: true);
        }
      }
    });
  });

  group('1. Browse-before-favorite add()', () {
    test('supports favorite=false on insert and preserves existing favorite on conflict', () async {
      _registerSource(lib, '101', '测试源');
      final host = _FakeHost(root, (sourceId, command) async {
        if (command['op'] == 'chapters') {
          return [
            {'name': '第1话', 'url': '/ch/1', 'number': 1},
          ];
        }
        return [];
      });
      lib.dispose();
      lib = Library(root, host: host);
      _registerSource(lib, '101', '测试源');

      final info = {
        'source': '101',
        'url': '/manga/abc',
        'title': '预览漫画',
        'cover': 'https://example.com/1.jpg',
      };

      final id = await lib.add(info, favorite: false);
      expect(lib.book(id)['favorite'], 0);
      expect(lib.books, isEmpty);

      // Default add() marks as favorite=true.
      await lib.add(info);
      expect(lib.book(id)['favorite'], 1);
      expect(lib.books, hasLength(1));

      // Subsequent browse with favorite=false must NOT un-favorite.
      await lib.add({...info, 'title': '预览漫画（新）'}, favorite: false);
      expect(lib.book(id)['favorite'], 1);
      expect(lib.book(id)['title'], '预览漫画（新）');
    });
  });

  group('2. Book metadata & note', () {
    test('bookMeta defaults, setBookNote, and fetchDetails preserve note and update non-empty fields', () async {
      final calls = <JsonMap>[];
      final host = _FakeHost(root, (sourceId, command) async {
        calls.add(command);
        if (command['op'] == 'chapters') {
          return [
            {'name': '第1话', 'url': '/ch/1'},
          ];
        }
        if (command['op'] == 'details') {
          return {
            'title': '更新标题',
            'cover': '',
            'author': '作者A',
            'artist': '画师B',
            'description': '简介文本',
            'genres': ['奇幻', '  冒险 ', '', '热血'],
            'status': 2,
          };
        }
        return [];
      });
      lib.dispose();
      lib = Library(root, host: host);
      _registerSource(lib, '202', '详情源');

      final id = await lib.add({
        'source': '202',
        'url': '/manga/detail',
        'title': '原标题',
        'cover': 'https://example.com/old.jpg',
      });

      expect(lib.bookMeta(id), {
        'author': '',
        'artist': '',
        'description': '',
        'genres': <String>[],
        'status': 0,
        'note': '',
      });

      var notified = 0;
      lib.addListener(() => notified++);

      lib.setBookNote(id, '我的备注');
      expect(notified, 1);
      expect(lib.bookMeta(id)['note'], '我的备注');

      final updated = await lib.fetchDetails(lib.book(id));
      expect(notified, 2);
      expect(updated, {
        'author': '作者A',
        'artist': '画师B',
        'description': '简介文本',
        'genres': ['奇幻', '冒险', '热血'],
        'status': 2,
        'note': '我的备注',
      });
      // Non-empty title updated; empty cover preserved.
      expect(lib.book(id)['title'], '更新标题');
      expect(lib.book(id)['cover'], 'https://example.com/old.jpg');

      // Local book short-circuits without calling host.
      lib.db.execute(
        "INSERT INTO books(source,url,title,cover,favorite) VALUES('local','C:/local/book','本地书','',1)",
      );
      final localId = lib.db.lastInsertRowId;
      lib.setBookNote(localId, '本地备注');
      final beforeCalls = calls.length;
      final localMeta = await lib.fetchDetails(lib.book(localId));
      expect(calls.length, beforeCalls);
      expect(localMeta['note'], '本地备注');
    });
  });

  group('3. Enriched chapters', () {
    test('chapters() joins number, scanlator, and uploaded from chapter_meta', () async {
      var round = 0;
      final host = _FakeHost(root, (sourceId, command) async {
        if (command['op'] == 'chapters') {
          round++;
          if (round == 1) {
            return [
              {
                'name': '第1话',
                'url': '/c/1',
                'number': 1.0,
                'scanlator': '汉化组A',
                'uploaded': 1700000100000,
              },
              {
                'name': '第2话',
                'url': '/c/2',
              },
            ];
          }
          // Second refresh omits scanlator/uploaded on ch1 -> must preserve existing metadata.
          return [
            {'name': '第1话 修订', 'url': '/c/1', 'number': 1.0},
            {
              'name': '第2话',
              'url': '/c/2',
              'scanlator': '汉化组B',
              'uploaded': 1700000200000,
            },
          ];
        }
        return [];
      });
      lib.dispose();
      lib = Library(root, host: host);
      _registerSource(lib, '303', '章节源');

      final id = await lib.add({
        'source': '303',
        'url': '/manga/ch',
        'title': '章节测试',
        'cover': '',
      });

      var chs = lib.chapters(id);
      expect(chs, hasLength(2));
      expect(chs[0]['number'], 1.0);
      expect(chs[0]['scanlator'], '汉化组A');
      expect(chs[0]['uploaded'], 1700000100000);
      expect(chs[1]['number'], isNull);
      expect(chs[1]['scanlator'], '');
      expect(chs[1]['uploaded'], 0);

      // Bookmark ch1 to verify refresh preserves marked timestamp too.
      lib.bookmark(chs[0]['id'] as int, true);
      final markedBefore = lib.rows(
        'SELECT marked FROM chapter_meta WHERE chapter=?',
        [chs[0]['id']],
      ).single['marked'];

      await lib.add({
        'source': '303',
        'url': '/manga/ch',
        'title': '章节测试',
        'cover': '',
      });
      chs = lib.chapters(id);
      expect(chs[0]['name'], '第1话 修订');
      expect(chs[0]['scanlator'], '汉化组A');
      expect(chs[0]['uploaded'], 1700000100000);
      final markedAfter = lib.rows(
        'SELECT marked FROM chapter_meta WHERE chapter=?',
        [chs[0]['id']],
      ).single['marked'];
      expect(markedAfter, markedBefore);

      expect(chs[1]['scanlator'], '汉化组B');
      expect(chs[1]['uploaded'], 1700000200000);
    });
  });

  group('4. Chapter batch read/unread & mark-below', () {
    test('markChaptersRead and markChaptersBelow update cleanly without losing bookmark/offline/page', () {
      lib.db.execute(
        "INSERT INTO books(source,url,title,cover,favorite) VALUES('local','/b1','书1','',1)",
      );
      final bookId = lib.db.lastInsertRowId;
      for (var i = 0; i < 4; i++) {
        lib.db.execute(
          'INSERT INTO chapters(book,url,name,ordinal,added,page,total,visited,finished,bookmark,offline) VALUES(?,?,?,?,?,?,?,?,?,?,?)',
          [
            bookId,
            '/c/$i',
            '第${i + 1}话',
            i,
            100 + i,
            i + 2,
            20,
            i == 0 ? 500 : 0,
            0,
            i == 1 ? 1 : 0,
            i == 2 ? 'C:/offline/2' : null,
          ],
        );
      }
      final chs = lib.chapters(bookId);
      final ids = chs.map((c) => c['id'] as int).toList();

      // Mark below chapter index 2 -> marks 0, 1, 2; leaves 3 unread.
      lib.markChaptersBelow(bookId, ids[2], true);
      final afterRead = lib.chapters(bookId);
      expect(afterRead[0]['finished'], 1);
      expect(afterRead[1]['finished'], 1);
      expect(afterRead[2]['finished'], 1);
      expect(afterRead[3]['finished'], 0);
      expect(afterRead[0]['visited'], 500);
      expect(afterRead[1]['visited'], 0);
      expect(
        lib.rows('SELECT status_updated FROM chapter_meta WHERE chapter=?',
            [ids[1]]).single['status_updated'],
        greaterThan(0),
      );
      expect(afterRead[1]['bookmark'], 1);
      expect(afterRead[2]['offline'], 'C:/offline/2');
      expect(afterRead[2]['page'], 4);

      final visitedBeforeUnread = afterRead[1]['visited'];
      lib.markChaptersBelow(bookId, ids[1], false);
      final afterUnread = lib.chapters(bookId);
      expect(afterUnread[0]['finished'], 0);
      expect(afterUnread[1]['finished'], 0);
      expect(afterUnread[2]['finished'], 1);
      expect(afterUnread[1]['visited'], visitedBeforeUnread);
      expect(afterUnread[1]['bookmark'], 1);
      expect(afterUnread[1]['page'], 3);

      // Safe no-ops
      lib.markChaptersRead(const [], true);
      lib.markChaptersBelow(bookId, 999999, true);
    });
  });

  group('5. History deduplication & clearing', () {
    test('recent(history: true, deduplicateBooks: true) returns latest per book and clearHistory preserves data', () {
      lib.db.execute(
        "INSERT INTO books(source,url,title,cover,favorite) VALUES('local','/h1','书A','',1)",
      );
      final bookA = lib.db.lastInsertRowId;
      lib.db.execute(
        "INSERT INTO books(source,url,title,cover,favorite) VALUES('local','/h2','书B','',1)",
      );
      final bookB = lib.db.lastInsertRowId;

      lib.db.execute(
        "INSERT INTO chapters(book,url,name,ordinal,added,visited,bookmark,offline) VALUES(?, '/a1', 'A1', 0, 1, 100, 1, 'C:/off/a1')",
        [bookA],
      );
      final a1 = lib.db.lastInsertRowId;
      lib.db.execute(
        "INSERT INTO chapters(book,url,name,ordinal,added,visited) VALUES(?, '/a2', 'A2', 1, 2, 300)",
        [bookA],
      );
      final a2 = lib.db.lastInsertRowId;
      // Tie on visited=200 for book B -> higher id should win.
      lib.db.execute(
        "INSERT INTO chapters(book,url,name,ordinal,added,visited) VALUES(?, '/b1', 'B1', 0, 1, 200)",
        [bookB],
      );
      lib.db.execute(
        "INSERT INTO chapters(book,url,name,ordinal,added,visited) VALUES(?, '/b2', 'B2', 1, 2, 200)",
        [bookB],
      );
      final b2 = lib.db.lastInsertRowId;

      expect(lib.recent(history: true), hasLength(4));
      final dedup = lib.recent(history: true, deduplicateBooks: true);
      expect(dedup.map((r) => r['id']).toList(), [a2, b2]);
      expect(dedup.first['title'], '书A');
      expect(dedup.first.containsKey('_rn'), isFalse);

      // Clear single chapter
      lib.clearHistory(chapterId: a2);
      expect(lib.recent(history: true, deduplicateBooks: true).map((r) => r['id']).toList(), [b2, a1]);

      // Clear single book
      lib.clearHistory(bookId: bookB);
      expect(lib.recent(history: true).map((r) => r['id']).toList(), [a1]);

      // Clear all
      lib.clearHistory();
      expect(lib.recent(history: true), isEmpty);

      // Books, chapters, bookmarks, and offline paths are preserved.
      expect(lib.books, hasLength(2));
      final chA1 = lib.chapters(bookA).first;
      expect(chA1['bookmark'], 1);
      expect(chA1['offline'], 'C:/off/a1');
    });
  });

  group('6. Bookshelf batch operations', () {
    test('batchFavorite and batchAssignCategory operate transactionally', () {
      lib.db.execute(
        "INSERT INTO books(source,url,title,cover,favorite) VALUES('local','/x1','X1','',1)",
      );
      final id1 = lib.db.lastInsertRowId;
      lib.db.execute(
        "INSERT INTO books(source,url,title,cover,favorite) VALUES('local','/x2','X2','',1)",
      );
      final id2 = lib.db.lastInsertRowId;

      var notified = 0;
      lib.addListener(() => notified++);

      lib.batchFavorite([id1, id2], false);
      expect(notified, 1);
      expect(lib.books, isEmpty);

      lib.batchFavorite([id1, id2], true);
      expect(notified, 2);
      expect(lib.books, hasLength(2));

      // Auto-creates category on assign
      lib.batchAssignCategory([id1, id2], ' 精选 ', true);
      expect(notified, 3);
      expect(lib.categories, contains('精选'));
      expect(lib.labels(id1), ['精选']);
      expect(lib.labels(id2), ['精选']);

      // Unassign preserves category row
      lib.batchAssignCategory([id1], '精选', false);
      expect(notified, 4);
      expect(lib.categories, contains('精选'));
      expect(lib.labels(id1), isEmpty);
      expect(lib.labels(id2), ['精选']);

      // Empty inputs are safe no-ops
      lib.batchAssignCategory([id1], '   ', true);
      lib.batchAssignCategory(const [], '空', true);
      lib.batchFavorite(const [], false);
      expect(notified, 4);
    });
  });

  group('7. Global multi-source search', () {
    test('runs sequentially, filters by sourceIds, handles empty query and partial errors', () async {
      final host = _FakeHost(root, (sourceId, command) async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (sourceId == '2') {
          throw StateError('源2超时');
        }
        return {
          'more': false,
          'items': [
            {'title': '来自$sourceId:${command['query']}', 'url': '/$sourceId', 'cover': ''},
          ],
        };
      });
      lib.dispose();
      lib = Library(root, host: host);
      _registerSource(lib, '1', '源A');
      _registerSource(lib, '2', '源B');
      _registerSource(lib, '3', '源C');

      expect(await lib.globalSearch('   '), isEmpty);
      expect(host.calls, isEmpty);

      expect(await lib.globalSearch('测试', sourceIds: const []), isEmpty);

      final all = await lib.globalSearch(' 龙 ');
      expect(host.maxConcurrent, 1);
      expect(all, hasLength(3));
      expect(all[0].source['id'], '1');
      expect(all[0].error, isNull);
      expect(all[0].items.single['title'], '来自1:龙');
      expect(all[1].source['id'], '2');
      expect(all[1].error, contains('源2超时'));
      expect(all[1].items, isEmpty);
      expect(all[2].source['id'], '3');
      expect(all[2].error, isNull);
      expect(all[2].items.single['title'], '来自3:龙');

      final subset = await lib.globalSearch('猫', sourceIds: const ['3']);
      expect(subset, hasLength(1));
      expect(subset.single.source['id'], '3');
      expect(subset.single.items.single['title'], '来自3:猫');
    });
  });
}
