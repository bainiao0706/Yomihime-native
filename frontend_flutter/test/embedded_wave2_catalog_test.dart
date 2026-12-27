import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

final _validPngBytes1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final _validPngBytes2 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeHost extends ExtensionHost {
  _FakeHost(
    super.home, {
    Future<dynamic> Function(String sourceId, JsonMap command)? onRequest,
    Future<List<JsonMap>> Function(String path)? onReadProtoRepo,
  })  : _onRequest = onRequest,
        _onReadProtoRepo = onReadProtoRepo;

  final Future<dynamic> Function(String sourceId, JsonMap command)? _onRequest;
  final Future<List<JsonMap>> Function(String path)? _onReadProtoRepo;
  final protoCalls = <String>[];
  final protoExistedDuringCall = <bool>[];
  final protoByteLengths = <int>[];
  final requestCalls = <(String, JsonMap)>[];

  @override
  Future<List<JsonMap>> readProtoRepo(String path) async {
    protoCalls.add(path);
    final file = File(path);
    final exists = file.existsSync();
    protoExistedDuringCall.add(exists);
    protoByteLengths.add(exists ? file.lengthSync() : -1);
    if (_onReadProtoRepo != null) {
      return _onReadProtoRepo(path);
    }
    return const [];
  }

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    requestCalls.add((id, JsonMap.from(command)));
    if (_onRequest != null) {
      return _onRequest(id, command);
    }
    return const [];
  }

  @override
  Future<void> close() async {}
}

void _registerSource(Library lib, String id, String name, {String lang = 'zh'}) {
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
  String title = 'Test Comic',
  String cover = '',
  int favorite = 1,
}) {
  lib.db.execute(
    'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,?)',
    [source, url, title, cover, favorite],
  );
  return lib.db.lastInsertRowId;
}

int _insertChapter(
  Library lib,
  int bookId, {
  required String url,
  required String name,
  required int ordinal,
  required int added,
  int active = 1,
  int visited = 0,
  int finished = 0,
  int bookmark = 0,
  String? offline,
}) {
  lib.db.execute(
    '''INSERT INTO chapters(book, url, name, ordinal, added, active, page, total, visited, finished, bookmark, offline)
       VALUES(?,?,?,?,?,?,1,10,?,?,?,?)''',
    [bookId, url, name, ordinal, added, active, visited, finished, bookmark, offline],
  );
  return lib.db.lastInsertRowId;
}

String _createOfflineChapter(
  Directory root,
  String name,
  List<Uint8List> pages,
) {
  final dir = Directory(p.join(root.path, 'offline', name))
    ..createSync(recursive: true);
  for (var i = 0; i < pages.length; i++) {
    File(p.join(dir.path, '$i.img')).writeAsBytesSync(pages[i], flush: true);
  }
  File(p.join(dir.path, 'index.json'))
      .writeAsStringSync('${pages.length}', flush: true);
  return dir.path;
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('yomihime-wave2-catalog-');
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('ProtoBuf repo fallback, iconUrl, nsfw & showNsfw', () {
    test('falls back to readProtoRepo for .pb, binary content-type, and non-JSON',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));

      final fakeProto = Uint8List.fromList([0x0A, 0x05, 0x68, 0x65, 0x6C, 0x6C, 0x6F]);
      srv.listen((req) async {
        final path = req.uri.path;
        if (path == '/index.pb') {
          req.response.headers.contentType =
              ContentType('application', 'octet-stream');
          req.response.add(fakeProto);
        } else if (path == '/repo-bin') {
          req.response.headers.contentType =
              ContentType('application', 'x-protobuf');
          req.response.add(fakeProto);
        } else if (path == '/broken.json') {
          req.response.headers.contentType = ContentType.json;
          req.response.add(fakeProto);
        } else if (path == '/index.min.json') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode([
            {
              'pkg': 'com.example.safe',
              'code': 3,
              'name': 'Safe Ext',
              'apk': 'safe.apk',
              'iconUrl': 'icons/safe.png',
              'nsfw': 0,
            },
            {
              'pkg': 'com.example.nsfw',
              'code': 5,
              'name': 'NSFW Ext',
              'jarUrl': 'https://cdn.example.com/nsfw.jar',
              'resources': {'iconUrl': 'https://cdn.example.com/nsfw.png'},
              'nsfw': true,
            },
          ]));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final fakeHost = _FakeHost(
        root,
        onReadProtoRepo: (_) async => [
          {
            'pkg': 'com.proto.one',
            'code': 7,
            'name': 'Proto One',
            'url': 'https://cdn.example.com/proto1.jar',
            'iconUrl': 'https://cdn.example.com/proto1.png',
            'lang': 'zh',
            'version': '1.0.7',
            'nsfw': true,
          },
          {
            'pkg': 'com.proto.minimal',
            'code': 1,
            'url': 'apk/min.apk',
          },
        ],
      );
      final lib = Library(root, host: fakeHost);
      try {
        final pbRepo = lib.addRepo('http://127.0.0.1:${srv.port}/index.pb');
        expect(pbRepo, 'http://127.0.0.1:${srv.port}/index.pb');

        final pbEntries = await lib.catalog(pbRepo);
        expect(pbEntries.length, 2);
        expect(pbEntries[0]['iconUrl'], 'https://cdn.example.com/proto1.png');
        expect(pbEntries[0]['nsfw'], isTrue);
        expect(pbEntries[1]['iconUrl'], '');
        expect(pbEntries[1]['nsfw'], isFalse);
        expect(fakeHost.protoCalls.length, 1);
        expect(fakeHost.protoExistedDuringCall.single, isTrue);
        expect(fakeHost.protoByteLengths.single, fakeProto.length);
        // Temp file must be deleted in finally.
        expect(File(fakeHost.protoCalls.single).existsSync(), isFalse);

        final ctEntries =
            await lib.catalog('http://127.0.0.1:${srv.port}/repo-bin');
        expect(ctEntries.length, 2);
        expect(fakeHost.protoCalls.length, 2);
        expect(File(fakeHost.protoCalls.last).existsSync(), isFalse);

        final fallbackEntries =
            await lib.catalog('http://127.0.0.1:${srv.port}/broken.json');
        expect(fallbackEntries.length, 2);
        expect(fakeHost.protoCalls.length, 3);
        expect(File(fakeHost.protoCalls.last).existsSync(), isFalse);

        final jsonEntries =
            await lib.catalog('http://127.0.0.1:${srv.port}/index.min.json');
        expect(jsonEntries.length, 2);
        final byPkg = {for (final e in jsonEntries) e['pkg'] as String: e};
        expect(
          byPkg['com.example.safe']!['iconUrl'],
          'http://127.0.0.1:${srv.port}/icons/safe.png',
        );
        expect(byPkg['com.example.safe']!['nsfw'], isFalse);
        expect(
          byPkg['com.example.nsfw']!['iconUrl'],
          'https://cdn.example.com/nsfw.png',
        );
        expect(byPkg['com.example.nsfw']!['nsfw'], isTrue);
      } finally {
        HttpOverrides.global = prevOverrides;
        lib.dispose();
      }
    });

    test('showNsfw defaults to true and persists toggle', () {
      final lib = Library(root, host: _FakeHost(root));
      try {
        expect(lib.showNsfw, isTrue);
        var notified = 0;
        lib.addListener(() => notified++);
        lib.setShowNsfw(false);
        expect(lib.showNsfw, isFalse);
        expect(notified, 1);
      } finally {
        lib.dispose();
      }

      final reopened = Library(root, host: _FakeHost(root));
      try {
        expect(reopened.showNsfw, isFalse);
        reopened.setShowNsfw(true);
        expect(reopened.showNsfw, isTrue);
      } finally {
        reopened.dispose();
      }
    });
  });

  group('filterAndSortBooks, categorySort & groupBooks', () {
    test('supports tri-state categories, extended flags, and all sort orders',
        () {
      final lib = Library(root, host: _FakeHost(root));
      try {
        _registerSource(lib, 's1', 'Source One');
        lib.createCategory('Action');
        lib.createCategory('Drama');
        lib.createCategory('Hidden');

        final b1 = _insertBook(lib, source: 's1', url: '/1', title: 'Beta');
        final b2 = _insertBook(lib, source: 's1', url: '/2', title: 'Alpha');
        final b3 = _insertBook(lib, source: 'local', url: '/3', title: 'Gamma');

        lib.assign(b1, 'Action', true);
        lib.assign(b1, 'Hidden', true);
        lib.assign(b2, 'Action', true);
        lib.assign(b2, 'Drama', true);

        final offDir = _createOfflineChapter(root, 'ch-b2', [_validPngBytes1]);
        // b1: 2 chapters, 1 unread, 1 bookmarked, visited=200, updated=300
        _insertChapter(lib, b1,
            url: 'c1', name: 'C1', ordinal: 0, added: 100, finished: 1, visited: 200);
        _insertChapter(lib, b1,
            url: 'c2', name: 'C2', ordinal: 1, added: 300, finished: 0, bookmark: 1);

        // b2: 1 chapter, 0 unread (completed), downloaded, visited=500, updated=150
        _insertChapter(lib, b2,
            url: 'c1',
            name: 'C1',
            ordinal: 0,
            added: 150,
            finished: 1,
            visited: 500,
            offline: offDir);

        // b3: 3 chapters, 3 unread, no history, updated=400, marked nsfw via book_meta
        _insertChapter(lib, b3, url: 'c1', name: 'C1', ordinal: 0, added: 100);
        _insertChapter(lib, b3, url: 'c2', name: 'C2', ordinal: 1, added: 200);
        _insertChapter(lib, b3, url: 'c3', name: 'C3', ordinal: 2, added: 400);
        lib.db.execute(
          "INSERT INTO book_meta(book, genres) VALUES(?, ?)",
          [b3, jsonEncode(['NSFW'])],
        );

        final all = lib.books;
        // Tri-state include/exclude
        expect(
          lib
              .filterAndSortBooks(
            all,
            includeCategories: {'Action'},
            excludeCategories: {'Hidden'},
              )
              .map((b) => b['id']),
          [b2],
        );
        expect(
          lib.filterAndSortBooks(all, includeCategories: {''}).map((b) => b['id']),
          [b3],
        );
        expect(
          lib
              .filterAndSortBooks(all, excludeCategories: {'Action'})
              .map((b) => b['id']),
          [b3],
        );

        // Flags (English & Chinese)
        expect(
          lib.filterAndSortBooks(all, flags: {'unread'}).map((b) => b['id']).toSet(),
          {b1, b3},
        );
        expect(
          lib.filterAndSortBooks(all, flags: {'已下载'}).map((b) => b['id']),
          [b2],
        );
        expect(
          lib.filterAndSortBooks(all, flags: {'已书签'}).map((b) => b['id']),
          [b1],
        );
        expect(
          lib.filterAndSortBooks(all, flags: {'completed'}).map((b) => b['id']),
          [b2],
        );
        expect(
          lib
              .filterAndSortBooks(all, flags: {'有历史'})
              .map((b) => b['id'])
              .toSet(),
          {b1, b2},
        );
        expect(
          lib.filterAndSortBooks(all, flags: {'nsfw'}).map((b) => b['id']),
          [b3],
        );

        // showNsfw=false filters NSFW books when nsfw flag is not explicitly requested
        lib.setShowNsfw(false);
        expect(
          lib.filterAndSortBooks(all).map((b) => b['id']).toSet(),
          {b1, b2},
        );
        lib.setShowNsfw(true);

        // Orders & ascending
        expect(
          lib
              .filterAndSortBooks(all, order: 'title', ascending: true)
              .map((b) => b['title']),
          ['Alpha', 'Beta', 'Gamma'],
        );
        expect(
          lib
              .filterAndSortBooks(all, order: '标题', ascending: false)
              .map((b) => b['title']),
          ['Gamma', 'Beta', 'Alpha'],
        );
        expect(
          lib
              .filterAndSortBooks(all, order: '最近阅读', ascending: false)
              .map((b) => b['id']),
          [b2, b1, b3],
        );
        expect(
          lib
              .filterAndSortBooks(all, order: 'chapterCount', ascending: false)
              .map((b) => b['id']),
          [b3, b1, b2],
        );
        expect(
          lib
              .filterAndSortBooks(all, order: '未读数', ascending: true)
              .map((b) => b['id']),
          [b2, b1, b3],
        );
        expect(
          lib
              .filterAndSortBooks(all, order: '更新时间', ascending: false)
              .map((b) => b['id']),
          [b3, b1, b2],
        );
        expect(
          lib
              .filterAndSortBooks(all, order: 'added', ascending: true)
              .map((b) => b['id']),
          [b1, b2, b3],
        );
        expect(
          lib.filterAndSortBooks(all, order: 'random').map((b) => b['id']).toSet(),
          {b1, b2, b3},
        );

        // Per-category remembered sort
        expect(lib.categorySort('Action'), isNull);
        lib.setCategorySort('Action', 'title', true);
        expect(lib.categorySort('Action'), (order: 'title', ascending: true));

        // Grouping
        expect(lib.groupBooks(const [], 'category'), isEmpty);
        final byNone = lib.groupBooks(all, 'none');
        expect(byNone.length, 1);
        expect(byNone.first.key, '');
        expect(byNone.first.value.length, 3);

        final byCat = {for (final e in lib.groupBooks(all, 'category')) e.key: e.value};
        expect(byCat['未分类']!.map((b) => b['id']), [b3]);

        final bySrc = {for (final e in lib.groupBooks(all, 'source')) e.key: e.value};
        expect(bySrc['本地']!.map((b) => b['id']), [b3]);
        expect(bySrc['Source One']!.map((b) => b['id']).toSet(), {b1, b2});

        final byStatus = {for (final e in lib.groupBooks(all, 'status')) e.key: e.value};
        expect(byStatus['已读完']!.map((b) => b['id']), [b2]);
        expect(byStatus['阅读中']!.map((b) => b['id']), [b1]);
        expect(byStatus['未开始']!.map((b) => b['id']), [b3]);
      } finally {
        lib.dispose();
      }
    });
  });

  group('updateCalendar', () {
    test('groups chapters by YYYY-MM-DD and book sorted newest first', () {
      final lib = Library(root, host: _FakeHost(root));
      try {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day, 12);
        final yesterday = DateTime(now.year, now.month, now.day - 1, 10);
        final old = DateTime(now.year, now.month, now.day - 20, 10);

        final b1 = _insertBook(lib, source: 's1', url: '/1', title: 'Daily A');
        final b2 = _insertBook(lib, source: 's1', url: '/2', title: 'Daily B');
        // Unfavorited online book should still appear; old chapter excluded.
        final b3 = _insertBook(
            lib, source: 's1', url: '/3', title: 'Online C', favorite: 0);

        _insertChapter(lib, b1,
            url: 'a1', name: 'A1', ordinal: 0, added: today.microsecondsSinceEpoch);
        _insertChapter(lib, b1,
            url: 'a2',
            name: 'A2',
            ordinal: 1,
            added: today.add(const Duration(minutes: 5)).microsecondsSinceEpoch);
        // Milliseconds epoch format
        _insertChapter(lib, b2,
            url: 'b1',
            name: 'B1',
            ordinal: 0,
            added: yesterday.millisecondsSinceEpoch);
        // Seconds epoch format
        _insertChapter(lib, b3,
            url: 'c1',
            name: 'C1',
            ordinal: 0,
            added: today.millisecondsSinceEpoch ~/ 1000);
        _insertChapter(lib, b2,
            url: 'old', name: 'Old', ordinal: 1, added: old.microsecondsSinceEpoch);

        final cal = lib.updateCalendar(days: 14);
        String fmt(DateTime d) =>
            '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

        expect(cal.length, 3);
        expect(cal[0]['date'], fmt(today));
        expect(cal[0]['bookId'], b1);
        expect(cal[0]['chapters'], 2);
        expect((cal[0]['book'] as JsonMap)['title'], 'Daily A');

        expect(cal[1]['date'], fmt(today));
        expect(cal[1]['bookId'], b3);
        expect(cal[1]['chapters'], 1);

        expect(cal[2]['date'], fmt(yesterday));
        expect(cal[2]['bookId'], b2);
        expect(cal[2]['chapters'], 1);
      } finally {
        lib.dispose();
      }
    });
  });

  group('recommendations', () {
    test('scores by source, shared categories, title overlap, and author/artist',
        () async {
      final lib = Library(root, host: _FakeHost(root));
      try {
        lib.createCategory('Fantasy');
        lib.createCategory('Adventure');

        final target =
            _insertBook(lib, source: 's1', url: '/t', title: 'Dragon Knight');
        final best =
            _insertBook(lib, source: 's1', url: '/b', title: 'Dragon Quest');
        final catOnly =
            _insertBook(lib, source: 's2', url: '/c', title: 'Ocean Tale');
        final unrelated =
            _insertBook(lib, source: 's3', url: '/u', title: 'Cooking Diary');

        lib.assign(target, 'Fantasy', true);
        lib.assign(target, 'Adventure', true);
        lib.assign(best, 'Fantasy', true);
        lib.assign(catOnly, 'Fantasy', true);

        lib.db.execute(
          'INSERT INTO book_meta(book, author, artist) VALUES(?,?,?)',
          [target, 'Alice', 'Bob'],
        );
        lib.db.execute(
          'INSERT INTO book_meta(book, author, artist) VALUES(?,?,?)',
          [best, 'Alice', 'Other'],
        );

        final recs = await lib.recommendations(lib.book(target), limit: 12);
        expect(recs.any((r) => r['id'] == target), isFalse);
        expect(recs.any((r) => r['id'] == unrelated), isFalse);
        expect(recs.length, 2);
        expect(recs[0]['id'], best);
        expect((recs[0]['score'] as num), greaterThan(recs[1]['score'] as num));
        expect(recs[0]['reason'], contains('同图源'));
        expect(recs[0]['reason'], contains('同分类'));
        expect(recs[0]['reason'], contains('标题相似'));
        expect(recs[0]['reason'], contains('同作者/画师'));
        expect(recs[1]['id'], catOnly);
      } finally {
        lib.dispose();
      }
    });
  });

  group('exportChapterPdf & exportChapterCbz ComicInfo.xml', () {
    test('exportChapterPdf creates valid %PDF- file from offline images',
        () async {
      final lib = Library(root, host: _FakeHost(root));
      try {
        final offDir = _createOfflineChapter(
          root,
          'chapter-pdf-ch',
          [_validPngBytes1, _validPngBytes2],
        );
        final pdfFile = await lib.exportChapterPdf(
          {'title': 'Hero: Story'},
          {'name': 'Chapter 1/2', 'offline': offDir},
        );
        expect(p.dirname(pdfFile.path), p.join(root.path, 'exports'));
        expect(p.basename(pdfFile.path), 'Hero_ Story-Chapter 1_2.pdf');
        expect(File('${pdfFile.path}.tmp').existsSync(), isFalse);
        final bytes = await pdfFile.readAsBytes();
        expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
        expect(bytes.length, greaterThan(100));
      } finally {
        lib.dispose();
      }
    });

    test('a broken second page cannot silently replace a complete PDF',
        () async {
      final lib = Library(root, host: _FakeHost(root));
      addTearDown(lib.dispose);
      final off = _createOfflineChapter(root, 'chapter-pdf-mixed', [
        _validPngBytes1,
        Uint8List.fromList([1, 2, 3, 4])
      ]);
      await expectLater(
          lib.exportChapterPdf(
              {'title': 'Mixed'}, {'name': 'Bad', 'offline': off}),
          throwsStateError);
      expect(Directory(p.join(root.path, 'exports')).existsSync(), isFalse);
    });

    test('exportChapterPdf throws when chapter has no valid images', () async {
      final lib = Library(root, host: _FakeHost(root));
      try {
        final badDir = _createOfflineChapter(
          root,
          'chapter-pdf-bad',
          [Uint8List.fromList([1, 2, 3, 4])],
        );
        await expectLater(
          lib.exportChapterPdf(
            {'title': 'Bad'},
            {'name': 'Ch 1', 'offline': badDir},
          ),
          throwsStateError,
        );
      } finally {
        lib.dispose();
      }
    });

    test('exportChapterCbz embeds ComicInfo.xml when enabled and omits when disabled',
        () async {
      final lib = Library(root, host: _FakeHost(root));
      try {
        final bId = _insertBook(lib, source: 's1', url: '/1', title: 'My Series');
        lib.db.execute(
          'INSERT INTO book_meta(book, author, description) VALUES(?,?,?)',
          [bId, 'Author A', 'Summary text'],
        );
        final offDir = _createOfflineChapter(
          root,
          'chapter-cbz-ci',
          [_validPngBytes1, _validPngBytes2],
        );
        final chId = _insertChapter(
          lib,
          bId,
          url: 'c1',
          name: 'Ep 1',
          ordinal: 0,
          added: 1,
          offline: offDir,
        );
        final ch = lib.chapters(bId).singleWhere((c) => c['id'] == chId);
        final book = lib.book(bId);

        // Default embedComicInfo == true
        expect(lib.embedComicInfo, isTrue);
        final cbzWith = await lib.exportChapterCbz(book, ch);
        final archWith = ZipDecoder().decodeBytes(await cbzWith.readAsBytes());
        final namesWith = archWith.files.map((f) => f.name).toList();
        expect(namesWith, ['0001.png', '0002.png', 'ComicInfo.xml']);
        final xml = utf8.decode(
          archWith.findFile('ComicInfo.xml')!.content as List<int>,
        );
        expect(xml, contains('<Series>My Series</Series>'));
        expect(xml, contains('<Title>Ep 1</Title>'));
        expect(xml, contains('<Writer>Author A</Writer>'));
        expect(xml, contains('<PageCount>2</PageCount>'));

        // Disabled embedComicInfo == false
        lib.setEmbedComicInfo(false);
        final original = await cbzWith.readAsBytes();
        final copies = await Future.wait([
          lib.exportChapterCbz(book, ch),
          lib.exportChapterCbz(book, ch),
        ]);
        expect({cbzWith.path, ...copies.map((f) => f.path)}, hasLength(3));
        expect(await cbzWith.readAsBytes(), original);
        final cbzWithout = copies.first;
        final archWithout =
            ZipDecoder().decodeBytes(await cbzWithout.readAsBytes());
        expect(
          archWithout.files.map((f) => f.name).toList(),
          ['0001.png', '0002.png'],
        );
      } finally {
        lib.dispose();
      }
    });
  });

  group('searchSourceIds / setSearchSourceConfig', () {
    test('deduplicates preserving order, drops blanks, and persists', () {
      final lib = Library(root, host: _FakeHost(root));
      try {
        expect(lib.searchSourceIds, isEmpty);
        var notified = 0;
        lib.addListener(() => notified++);
        lib.setSearchSourceConfig(['s2', ' ', '', 's1', 's2', ' s3 ', 's1']);
        expect(lib.searchSourceIds, ['s2', 's1', 's3']);
        expect(notified, 1);
      } finally {
        lib.dispose();
      }

      final reopened = Library(root, host: _FakeHost(root));
      try {
        expect(reopened.searchSourceIds, ['s2', 's1', 's3']);
        reopened.setSearchSourceConfig(['', '   ']);
        expect(reopened.searchSourceIds, isEmpty);
      } finally {
        reopened.dispose();
      }
    });
  });
}
