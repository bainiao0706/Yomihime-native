import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

final _validPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeHost extends ExtensionHost {
  _FakeHost(super.home, this.handler);

  final Future<dynamic> Function(String sourceId, JsonMap command) handler;
  final calls = <(String sourceId, JsonMap command)>[];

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
    return handler(id, command);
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

int _insertBook(
  Library lib, {
  String source = '10',
  String url = '/m/1',
  String title = '测试漫画',
  int favorite = 1,
}) {
  lib.db.execute(
    'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,?)',
    [source, url, title, '', favorite],
  );
  return lib.db.lastInsertRowId;
}

int _insertChapter(
  Library lib,
  int bookId, {
  required String url,
  required String name,
  required int ordinal,
  int active = 1,
  int page = 1,
  int total = 10,
  int visited = 0,
  int finished = 0,
  int bookmark = 0,
  String? offline,
  num? number,
}) {
  lib.db.execute(
    '''INSERT INTO chapters(book, url, name, ordinal, added, active, page, total, visited, finished, bookmark, offline)
       VALUES(?,?,?,?,?,?,?,?,?,?,?,?)''',
    [
      bookId,
      url,
      name,
      ordinal,
      ordinal + 1,
      active,
      page,
      total,
      visited,
      finished,
      bookmark,
      offline,
    ],
  );
  final chId = lib.db.lastInsertRowId;
  if (number != null) {
    lib.db.execute(
      'INSERT INTO chapter_meta(chapter, number) VALUES(?,?)',
      [chId, number],
    );
  }
  return chId;
}

String _createOfflineDir(Directory root, String name) {
  final dir = Directory(p.join(root.path, 'offline', name))
    ..createSync(recursive: true);
  File(p.join(dir.path, '0.img')).writeAsBytesSync(_validPngBytes, flush: true);
  File(p.join(dir.path, 'index.json')).writeAsStringSync('1', flush: true);
  return dir.path;
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > timeout) {
      throw TimeoutException('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _FakeHost fakeHost;
  late Library lib;
  late Future<dynamic> Function(String sourceId, JsonMap command) handler;

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_tier5_');
    handler = (sourceId, command) async {
      throw UnimplementedError('Unexpected request: $sourceId $command');
    };
    fakeHost = _FakeHost(root, (s, c) => handler(s, c));
    lib = Library(root, host: fakeHost);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  test('conservativeRequests persists across reopen', () async {
    expect(lib.conservativeRequests, isFalse);
    lib.setConservativeRequests(true);
    expect(lib.conservativeRequests, isTrue);
    expect(lib.option('net.conservative'), '1');

    lib.dispose();
    lib = Library(root, host: _FakeHost(root, (s, c) => handler(s, c)));
    expect(lib.conservativeRequests, isTrue);

    lib.setConservativeRequests(false);
    expect(lib.conservativeRequests, isFalse);
    expect(lib.option('net.conservative'), '0');
  });

  test('autoDeleteReadOffline deletes offline dir only when finished', () async {
    final offlineDir = _createOfflineDir(root, 'chapter-1-auto');
    final bookId = _insertBook(lib);
    final chId = _insertChapter(
      lib,
      bookId,
      url: '/c/1',
      name: '第1话',
      ordinal: 0,
      offline: offlineDir,
    );

    expect(lib.autoDeleteReadOffline, isFalse);
    lib.progress(chId, 10, 10, finished: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(Directory(offlineDir).existsSync(), isTrue);
    expect(
      lib.rows('SELECT offline FROM chapters WHERE id=?', [chId]).single['offline'],
      offlineDir,
    );

    lib.setAutoDeleteReadOffline(true);
    expect(lib.autoDeleteReadOffline, isTrue);

    // Not finished -> must keep offline dir
    lib.progress(chId, 5, 10, finished: false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(Directory(offlineDir).existsSync(), isTrue);

    // Finished -> deletes offline dir & clears DB column
    lib.progress(chId, 10, 10, finished: true);
    await _waitUntil(() => !Directory(offlineDir).existsSync());
    expect(
      lib.rows('SELECT offline FROM chapters WHERE id=?', [chId]).single['offline'],
      isNull,
    );
  });

  test('readAheadCount clamps 0..10 and triggerReadAhead queues next unread',
      () {
    lib.setReadAheadCount(-5);
    expect(lib.readAheadCount, 0);
    lib.setReadAheadCount(99);
    expect(lib.readAheadCount, 10);

    _registerSource(lib, '10', '测试源');
    final bookId = _insertBook(lib, source: '10', url: '/m/ra', title: '预载');
    final book = lib.book(bookId);
    final c1 = _insertChapter(lib, bookId, url: '/c/1', name: '1', ordinal: 0);
    _insertChapter(lib, bookId,
        url: '/c/2', name: '2', ordinal: 1, finished: 1);
    _insertChapter(lib, bookId,
        url: '/c/3', name: '3', ordinal: 2, active: 0, offline: null);
    final c4 = _insertChapter(lib, bookId, url: '/c/4', name: '4', ordinal: 3);
    final c5 = _insertChapter(lib, bookId, url: '/c/5', name: '5', ordinal: 4);
    _insertChapter(lib, bookId, url: '/c/6', name: '6', ordinal: 5);

    lib.pauseDownloads();
    lib.setReadAheadCount(0);
    lib.triggerReadAhead(book, c1);
    expect(lib.downloadQueue, isEmpty);

    lib.setReadAheadCount(2);
    lib.triggerReadAhead(book, c1);
    expect(lib.downloadQueue.map((t) => t.chapterId).toList(), [c4, c5]);

    // Local books are ignored
    final localId =
        _insertBook(lib, source: 'local', url: r'C:\books\local', title: '本地');
    final l1 = _insertChapter(lib, localId, url: '/l/1', name: '1', ordinal: 0);
    _insertChapter(lib, localId, url: '/l/2', name: '2', ordinal: 1);
    lib.triggerReadAhead(lib.book(localId), l1);
    expect(lib.downloadQueue.map((t) => t.chapterId).toList(), [c4, c5]);
  });

  test('downloadedOnly filters bookshelf and pickRandomBook', () {
    expect(lib.downloadedOnly, isFalse);
    expect(lib.pickRandomBook(), isNull);

    final b1 = _insertBook(lib, url: '/m/1', title: '在线未下载');
    _insertChapter(lib, b1, url: '/c/1', name: '1', ordinal: 0);

    final b2 = _insertBook(lib, url: '/m/2', title: '有离线章节');
    final offDir = _createOfflineDir(root, 'chapter-b2-1');
    _insertChapter(lib, b2, url: '/c/2', name: '1', ordinal: 0, offline: offDir);

    lib.setDownloadedOnly(true);
    expect(lib.downloadedOnly, isTrue);
    expect(lib.filtered().map((b) => b['id']).toList(), [b2]);
    expect(lib.pickRandomBook()?['id'], b2);

    lib.setDownloadedOnly(false);
    expect(lib.filtered().map((b) => b['id']).toSet(), {b1, b2});
    expect(lib.pickRandomBook(), isNotNull);
  });

  test('pinnedSources and hiddenSources toggle and persist', () {
    expect(lib.pinnedSources, isEmpty);
    expect(lib.hiddenSources, isEmpty);

    lib.togglePinSource('src-a');
    lib.togglePinSource('src-b');
    expect(lib.pinnedSources, {'src-a', 'src-b'});
    lib.togglePinSource('src-a');
    expect(lib.pinnedSources, {'src-b'});

    lib.toggleHideSource('src-c');
    expect(lib.hiddenSources, {'src-c'});
    lib.toggleHideSource('src-c');
    expect(lib.hiddenSources, isEmpty);
  });

  test('defaultCategory auto-assigns only new favorited books', () async {
    _registerSource(lib, '10', '源');
    handler = (sourceId, command) async {
      if (command['op'] == 'chapters') {
        return [
          {'url': '/c/1', 'name': '第1话', 'number': 1},
        ];
      }
      throw UnimplementedError();
    };

    lib.createCategory('追更');
    lib.setDefaultCategory('追更');
    expect(lib.defaultCategory, '追更');

    final b1 = await lib.add({'source': '10', 'url': '/m/1', 'title': '新书'});
    expect(lib.labels(b1), ['追更']);

    // Removing the label and re-adding the existing book should NOT re-assign
    lib.assign(b1, '追更', false);
    final b1Again =
        await lib.add({'source': '10', 'url': '/m/1', 'title': '新书'});
    expect(b1Again, b1);
    expect(lib.labels(b1Again), isEmpty);

    // Non-favorite add should NOT assign
    final b2 = await lib.add(
      {'source': '10', 'url': '/m/2', 'title': '未收藏'},
      favorite: false,
    );
    expect(lib.labels(b2), isEmpty);
  });

  test('orderedCategories and reorderCategory preserve order and handle edits',
      () {
    lib.createCategory('Alpha');
    lib.createCategory('Beta');
    lib.createCategory('Gamma');
    expect(lib.orderedCategories, ['Alpha', 'Beta', 'Gamma']);

    lib.reorderCategory('Gamma', -2);
    expect(lib.orderedCategories, ['Gamma', 'Alpha', 'Beta']);

    lib.reorderCategory('Gamma', 1);
    expect(lib.orderedCategories, ['Alpha', 'Gamma', 'Beta']);

    // New category appended alphabetically
    lib.createCategory('Delta');
    lib.createCategory('AA');
    expect(lib.orderedCategories, ['Alpha', 'Gamma', 'Beta', 'AA', 'Delta']);

    // Rename & remove keep defaultCategory and order consistent
    lib.setDefaultCategory('Gamma');
    lib.renameCategory('Gamma', 'Zeta');
    expect(lib.defaultCategory, 'Zeta');
    expect(lib.orderedCategories, ['Alpha', 'Zeta', 'Beta', 'AA', 'Delta']);

    lib.removeCategory('Zeta');
    expect(lib.defaultCategory, '');
    expect(lib.orderedCategories, ['Alpha', 'Beta', 'AA', 'Delta']);
  });

  test('readingStats computes counts and 14-day dailyReads window', () {
    final fixedNow = DateTime(2026, 12, 26, 15, 30);
    lib.setClockForTesting(() => fixedNow);
    _registerSource(lib, '10', '源A');
    _registerSource(lib, '20', '源B');
    lib.createCategory('分类1');

    final bLocal = _insertBook(lib, source: 'local', url: r'C:\m\1', title: 'L');
    final bOnline = _insertBook(lib, source: '10', url: '/m/2', title: 'O');
    _insertBook(lib, source: '10', url: '/m/3', title: 'Hidden', favorite: 0);

    final today = DateTime(2026, 12, 26, 8, 0).microsecondsSinceEpoch;
    final yesterday = DateTime(2026, 12, 25, 22, 0).microsecondsSinceEpoch;
    final day13Ago = DateTime(2026, 12, 13, 0, 0).microsecondsSinceEpoch;
    final day14Ago = DateTime(2026, 12, 12, 23, 59).microsecondsSinceEpoch;

    _insertChapter(lib, bLocal,
        url: '/l/1', name: '1', ordinal: 0, finished: 1, visited: today);
    _insertChapter(lib, bOnline,
        url: '/o/1',
        name: '1',
        ordinal: 0,
        finished: 1,
        bookmark: 1,
        visited: today);
    _insertChapter(lib, bOnline,
        url: '/o/2',
        name: '2',
        ordinal: 1,
        offline: _createOfflineDir(root, 'stat-ch'),
        visited: yesterday);
    _insertChapter(lib, bOnline,
        url: '/o/3', name: '3', ordinal: 2, visited: day13Ago);
    _insertChapter(lib, bOnline,
        url: '/o/4', name: '4', ordinal: 3, visited: day14Ago);

    final stats = lib.readingStats();
    expect(stats['totalBooks'], 2);
    expect(stats['localBooks'], 1);
    expect(stats['onlineBooks'], 1);
    expect(stats['totalChapters'], 5);
    expect(stats['readChapters'], 2);
    expect(stats['bookmarkedChapters'], 1);
    expect(stats['offlineChapters'], 1);
    expect(stats['categoriesCount'], 1);
    expect(stats['sourcesCount'], 2);

    final daily = stats['dailyReads'] as Map<String, int>;
    expect(daily.length, 14);
    expect(daily['2026-12-26'], 2);
    expect(daily['2026-12-25'], 1);
    expect(daily['2026-12-13'], 1);
    expect(daily.containsKey('2026-12-12'), isFalse);
  });

  test('findDuplicateBooks normalizes titles and ignores non-favorites', () {
    _insertBook(lib, source: '10', url: '/a', title: 'My Hero: Academia!');
    _insertBook(lib, source: '20', url: '/b', title: 'my hero academia');
    _insertBook(lib, source: '10', url: '/c', title: '唯一漫画');
    _insertBook(
        lib, source: '20', url: '/d', title: '唯一漫画', favorite: 0);
    _insertBook(lib, source: '10', url: '/e', title: '   !!!   ');
    _insertBook(lib, source: '20', url: '/f', title: '---');

    final groups = lib.findDuplicateBooks();
    expect(groups, hasLength(1));
    expect(groups.single, hasLength(2));
    expect(groups.single.map((b) => b['url']).toSet(), {'/a', '/b'});
  });

  test('migrateBook transfers categories, note, and chapter progress', () async {
    _registerSource(lib, '10', '旧源');
    _registerSource(lib, '20', '新源');
    lib.createCategory('科幻');
    lib.createCategory('完结');

    final oldId = _insertBook(lib, source: '10', url: '/old/1', title: '星际');
    lib.assign(oldId, '科幻', true);
    lib.assign(oldId, '完结', true);
    lib.setBookNote(oldId, '很好看');

    _insertChapter(lib, oldId,
        url: '/o/1',
        name: 'Ch.1 Old',
        ordinal: 0,
        number: 1.0,
        finished: 1,
        bookmark: 1,
        page: 12,
        visited: 500);
    _insertChapter(lib, oldId,
        url: '/o/sp',
        name: '  Special Episode ',
        ordinal: 1,
        number: 0,
        finished: 0,
        bookmark: 1,
        page: 7,
        visited: 300);

    // Failed add leaves old book untouched
    handler = (sourceId, command) async {
      throw StateError('网络故障');
    };
    await expectLater(
      () => lib.migrateBook(oldId, {'source': '20', 'url': '/new/1', 'title': '星际'}),
      throwsStateError,
    );
    expect(lib.book(oldId)['favorite'], 1);

    // Succeeding migration
    handler = (sourceId, command) async {
      if (command['op'] == 'chapters') {
        return [
          {'url': '/n/1', 'name': '第一话', 'number': 1},
          {'url': '/n/sp', 'name': 'special episode'},
          {'url': '/n/2', 'name': '第二话', 'number': 2},
        ];
      }
      throw UnimplementedError();
    };

    final newId = await lib.migrateBook(
      oldId,
      {'source': '20', 'url': '/new/1', 'title': '星际'},
    );
    expect(newId, isNot(oldId));
    expect(lib.book(oldId)['favorite'], 0);
    expect(lib.book(newId)['favorite'], 1);
    expect(lib.labels(newId).toSet(), {'科幻', '完结'});
    expect(lib.bookMeta(newId)['note'], '很好看');

    final newChs = lib.chapters(newId);
    expect(newChs, hasLength(3));
    expect(newChs[0]['finished'], 1);
    expect(newChs[0]['bookmark'], 1);
    expect(newChs[0]['page'], 12);
    expect(newChs[0]['visited'], 500);
    expect(newChs[1]['finished'], 0);
    expect(newChs[1]['bookmark'], 1);
    expect(newChs[1]['page'], 7);
    expect(newChs[1]['visited'], 300);
    expect(newChs[2]['finished'], 0);
    expect(newChs[2]['visited'], 0);
  });
}
