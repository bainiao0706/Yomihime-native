import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

final _validPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final _validPngBytes2 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeHost extends ExtensionHost {
  _FakeHost(super.home, this.handler);

  final Future<dynamic> Function(String sourceId, JsonMap command) handler;
  final calls = <(String sourceId, JsonMap command)>[];
  int closeCount = 0;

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
  Future<void> close() async {
    closeCount++;
  }
}

class _UpdateHost extends ExtensionHost {
  _UpdateHost(super.home);
  final verifying = Completer<void>();
  final resume = Completer<void>();
  bool inspected = false;

  @override
  Future<JsonMap> signature(String path) async {
    verifying.complete();
    await resume.future;
    return {
      'signatureVerified': true,
      'scheme': 'v1',
      'signers': ['a' * 64]
    };
  }

  @override
  Future<JsonMap> inspect(String jar,
      {String? apk, String? runtime, JsonMap? entry}) async {
    inspected = true;
    return {
      'skipped': <JsonMap>[],
      'accepted': <JsonMap>[
        {'id': '10', 'name': 'Test', 'lang': 'zh'}
      ]
    };
  }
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
  int active = 1,
  int page = 1,
  int total = 10,
  int visited = 0,
  int finished = 0,
  int bookmark = 0,
  String? offline,
  num? number,
  String? scanlator,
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
  if (number != null || scanlator != null) {
    lib.db.execute(
      'INSERT INTO chapter_meta(chapter, number, scanlator) VALUES(?,?,?)',
      [chId, number, scanlator ?? ''],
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
    root = Directory.systemTemp.createTempSync('yomihime_wave1_lib_');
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

  test('categoryMeta defaults, upsert, rename/delete cascade, and unlock flag',
      () {
    // Safe defaults for non-existent category
    expect(lib.categoryMeta('不存在'), {
      'isHidden': false,
      'includeInUpdate': true,
      'sortKey': '',
      'sortAsc': false,
    });

    // setCategoryMeta ignores non-existent category
    var notified = 0;
    lib.addListener(() => notified++);
    lib.setCategoryMeta('不存在', isHidden: true, includeInUpdate: false);
    expect(notified, 0);
    expect(
      lib.rows('SELECT * FROM category_meta WHERE category=?', ['不存在']),
      isEmpty,
    );

    // Create category and upsert meta partially
    lib.createCategory('里番');
    notified = 0;
    lib.setCategoryMeta('里番', isHidden: true, sortKey: '书名');
    expect(notified, 1);
    expect(lib.categoryMeta('里番'), {
      'isHidden': true,
      'includeInUpdate': true,
      'sortKey': '书名',
      'sortAsc': false,
    });

    // Partial update preserves previously set fields
    lib.setCategoryMeta('里番', includeInUpdate: false, sortAsc: true);
    expect(lib.categoryMeta('里番'), {
      'isHidden': true,
      'includeInUpdate': false,
      'sortKey': '书名',
      'sortAsc': true,
    });

    // Rename cascades to category_meta
    lib.renameCategory('里番', '私密');
    expect(lib.categoryMeta('私密'), {
      'isHidden': true,
      'includeInUpdate': false,
      'sortKey': '书名',
      'sortAsc': true,
    });

    // In-memory hiddenCategoriesUnlocked flag
    expect(lib.hiddenCategoriesUnlocked, isFalse);
    lib.setHiddenCategoriesUnlocked(true);
    expect(lib.hiddenCategoriesUnlocked, isTrue);

    // Persists category_meta across reopen, but unlock flag resets to false
    lib.dispose();
    lib = Library(root, host: _FakeHost(root, (s, c) => handler(s, c)));
    expect(lib.hiddenCategoriesUnlocked, isFalse);
    expect(lib.categoryMeta('私密'), {
      'isHidden': true,
      'includeInUpdate': false,
      'sortKey': '书名',
      'sortAsc': true,
    });

    // Remove cascades delete
    lib.removeCategory('私密');
    expect(
      lib.rows('SELECT * FROM category_meta WHERE category=?', ['私密']),
      isEmpty,
    );
  });

  test('download storage preferences persist across reopen', () {
    expect(lib.customDownloadDir, '');
    expect(lib.downloadAsCbz, isFalse);
    expect(lib.embedComicInfo, isTrue);

    lib.setCustomDownloadDir('  C:\\Comics\\Offline  ');
    lib.setDownloadAsCbz(true);
    lib.setEmbedComicInfo(false);

    expect(lib.customDownloadDir, r'C:\Comics\Offline');
    expect(lib.downloadAsCbz, isTrue);
    expect(lib.embedComicInfo, isFalse);

    lib.dispose();
    lib = Library(root, host: _FakeHost(root, (s, c) => handler(s, c)));
    expect(lib.customDownloadDir, r'C:\Comics\Offline');
    expect(lib.downloadAsCbz, isTrue);
    expect(lib.embedComicInfo, isFalse);
  });

  test('buildComicInfoXml escapes XML entities and populates all fields', () {
    final bookId = _insertBook(
      lib,
      source: '10',
      url: '/m/xml',
      title: 'A & B <Series> "1"',
    );
    lib.db.execute(
      '''INSERT INTO book_meta(book, author, artist, description, genres)
         VALUES(?,?,?,?,?)''',
      [
        bookId,
        'Writer & Co.',
        'Artist <X>',
        'Line 1 & "quoted" \'story\' > all',
        jsonEncode(['Action & Sci-Fi', 'Drama']),
      ],
    );
    final chId = _insertChapter(
      lib,
      bookId,
      url: '/c/1',
      name: 'Ch.1 <Intro> & "Start"',
      ordinal: 0,
      number: 1.5,
      scanlator: 'Team <A> & \'B\'',
    );
    final book = lib.book(bookId);
    final ch = lib.chapters(bookId).singleWhere((c) => c['id'] == chId);

    final xml = lib.buildComicInfoXml(book, ch, 24);
    expect(xml, startsWith('<?xml version="1.0" encoding="utf-8"?>'));
    expect(xml, contains('<ComicInfo '));
    expect(
      xml,
      contains('<Title>Ch.1 &lt;Intro&gt; &amp; &quot;Start&quot;</Title>'),
    );
    expect(
      xml,
      contains('<Series>A &amp; B &lt;Series&gt; &quot;1&quot;</Series>'),
    );
    expect(xml, contains('<Number>1.5</Number>'));
    expect(xml, contains('<Writer>Writer &amp; Co.</Writer>'));
    expect(xml, contains('<Penciller>Artist &lt;X&gt;</Penciller>'));
    expect(
      xml,
      contains(
          '<Summary>Line 1 &amp; &quot;quoted&quot; &apos;story&apos; &gt; all</Summary>'),
    );
    expect(xml, contains('<Genre>Action &amp; Sci-Fi, Drama</Genre>'));
    expect(
      xml,
      contains('<Translator>Team &lt;A&gt; &amp; &apos;B&apos;</Translator>'),
    );
    expect(xml, contains('<PageCount>24</PageCount>'));
    expect(xml, contains('</ComicInfo>'));
  });

  test('automatic update rechecks consent after verification before loading',
      () async {
    lib.dispose();
    final originalOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = originalOverrides);
    final host = _UpdateHost(root);
    lib = Library(root, host: host);
    _registerSource(lib, '10', '源');
    final oldJar = lib.plugins.single['jar'];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('fixture');
      await request.response.close();
    });
    final repo = 'http://127.0.0.1:${server.port}';
    lib.db.execute('INSERT INTO repositories VALUES(?,1)', [repo]);
    lib.db.execute(
        'INSERT INTO packages VALUES(?,?,1,?)', [repo, 'demo', oldJar]);
    lib.pinRepoSigners(repo, ['a' * 64]);
    lib.pinPackageSigners(repo, 'demo', ['a' * 64]);
    final pending = lib.installEntry(
        {'repo': repo, 'pkg': 'demo', 'code': 2, 'url': '$repo/demo.jar'},
        automatic: true);
    await host.verifying.future.timeout(const Duration(seconds: 5));
    lib.autoUpdate(repo, false);
    host.resume.complete();
    await expectLater(
        pending,
        throwsA(isA<StateError>()
            .having((e) => e.message, 'reason', contains('自动更新已停用'))));
    expect(host.inspected, isFalse);
    expect(lib.plugins.single['jar'], oldJar);
  });

  test('automatic update rejects changed publisher without repository pins',
      () async {
    lib.dispose();
    final originalOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = originalOverrides);
    final host = _UpdateHost(root);
    lib = Library(root, host: host);
    _registerSource(lib, '10', '源');
    final oldJar = lib.plugins.single['jar'];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('fixture');
      await request.response.close();
    });
    final repo = 'http://127.0.0.1:${server.port}';
    lib.db.execute('INSERT INTO repositories VALUES(?,1)', [repo]);
    lib.db.execute(
        'INSERT INTO packages VALUES(?,?,1,?)', [repo, 'demo', oldJar]);
    lib.pinPackageSigners(repo, 'demo', ['b' * 64]);
    final pending = lib.installEntry(
        {'repo': repo, 'pkg': 'demo', 'code': 2, 'url': '$repo/demo.jar'},
        automatic: true);
    await host.verifying.future.timeout(const Duration(seconds: 5));
    host.resume.complete();
    await expectLater(
        pending,
        throwsA(isA<StateError>()
            .having((e) => e.message, 'reason', contains('签名与已安装版本不一致'))));
    expect(host.inspected, isFalse);
    expect(lib.plugins.single['jar'], oldJar);
  });

  test('startup preserves unrelated chapter folders in the download root', () {
    final custom = Directory(p.join(root.path, 'shared'));
    lib.setCustomDownloadDir(custom.path);
    final personal = Directory(p.join(custom.path, 'chapter-notes'))
      ..createSync();
    final note = File(p.join(personal.path, 'draft.txt'))
      ..writeAsStringSync('keep');
    lib.dispose();
    lib = Library(root, host: fakeHost);
    expect(note.readAsStringSync(), 'keep');
  });

  test(
      'template names remain inside root and bookmark survives automatic cleanup',
      () async {
    lib.dispose();
    final notified = <String>[];
    lib = Library(root,
        host: fakeHost,
        downloadTemplate: () => '../{source}/{manga}/{chapter}',
        onDownloaded: (title, chapter) => notified.add(chapter));
    _registerSource(lib, '10', 'CON');
    final id = _insertBook(lib, source: '10', url: '/p', title: 'A/B');
    final cid =
        _insertChapter(lib, id, url: '/1', name: '1', ordinal: 0, bookmark: 1);
    handler = (_, cmd) async => cmd['op'] == 'pages'
        ? [
            {'url': '/a'}
          ]
        : base64Encode(_validPngBytes);
    final book = lib.book(id);
    await lib.download(book, lib.chapters(id).single);
    final ch = lib.chapters(id).single;
    final dir = ch['offline'] as String;
    expect(p.dirname(dir), p.join(root.path, 'offline', '_CON', 'A_B', '1'));
    expect(notified, ['1']);
    lib.setAutoDeleteReadOffline(true);
    lib.progress(cid, 1, 1, finished: true);
    expect(lib.chapters(id).single['offline'], dir);
    expect(await lib.pages(book, ch), hasLength(1));
    final note = File(p.join(dir, 'notes.txt'))..writeAsStringSync('keep');
    await lib.deleteOffline(cid);
    expect(note.readAsStringSync(), 'keep');
  });

  test('shelf distinguishes finished titles, trackers and update exclusions',
      () {
    final id = _insertBook(lib, source: '10', url: '/tracked', title: '已完结');
    _insertBook(lib, source: '10', url: '/other', title: '连载');
    lib.createCategory('手动');
    lib.assign(id, '手动', true);
    lib.setCategoryMeta('手动', includeInUpdate: false);
    lib.db.execute(
        'INSERT OR REPLACE INTO book_meta(book,status) VALUES(?,2)', [id]);
    lib.bindTrack(id, 123);
    for (final flag in ['已完结', '已追踪', '自定义更新频率']) {
      expect(lib.filterAndSortBooks(lib.books, flags: {flag}).single['id'], id);
    }
  });

  test(
      'CBZ downloads reopen offline, support export and repair after corruption',
      () async {
    _registerSource(lib, '10', '源');
    final bookId = _insertBook(lib, source: '10', url: '/book', title: '漫画');
    _insertChapter(lib, bookId, url: '/ch', name: '1', ordinal: 0);
    final book = lib.book(bookId);
    handler = (_, cmd) async => cmd['op'] == 'pages'
        ? [
            {'url': '/a'},
            {'url': '/b'}
          ]
        : base64Encode(_validPngBytes);
    lib.setCustomDownloadDir(p.join(root.path, 'first'));
    lib.setDownloadAsCbz(true);
    await lib.download(book, lib.chapters(bookId).single);
    final ch = lib.chapters(bookId).single;
    final dir = Directory(ch['offline']);
    final file = dir.listSync().whereType<File>().single;
    expect(file.path, endsWith('.cbz'));
    final zip = ZipDecoder().decodeBytes(file.readAsBytesSync());
    expect(zip.files.map((f) => f.name),
        ['0001.png', '0002.png', 'ComicInfo.xml']);
    lib.setCustomDownloadDir('');
    lib.dispose();
    lib = Library(root, host: _FakeHost(root, (s, c) => handler(s, c)));
    final pages = await lib.pages(book, ch);
    expect(pages, hasLength(2));
    expect((await lib.imageWithPath(book, ch, pages.last, 1)).bytes,
        _validPngBytes);
    expect(await lib.image(book, ch, pages.first, 0), _validPngBytes);
    expect((await lib.exportChapterCbz(book, ch)).existsSync(), isTrue);
    file.writeAsBytesSync([1, 2]);
    expect(lib.pages(book, ch), throwsStateError);
    lib.setDownloadAsCbz(false);
    await lib.download(book, ch);
    expect(await lib.pages(book, lib.chapters(bookId).single), hasLength(2));
  });

  test('locked categories excluded from history, updates, downloads and stats',
      () {
    final id = _insertBook(lib, source: '10', url: '/hidden', title: '隐藏');
    _insertChapter(lib, id,
        url: '/ch',
        name: '1',
        ordinal: 0,
        visited: 1,
        offline: _createOfflineDir(root, 'chapter-example'));
    lib.db.execute("INSERT INTO categories VALUES('private')");
    lib.db.execute("INSERT INTO membership VALUES(?, 'private')", [id]);
    lib.db.execute(
        "INSERT INTO category_meta(category,is_hidden) VALUES('private',1)");
    expect(lib.recent(), isEmpty);
    expect(lib.recent(history: true), isEmpty);
    expect(lib.recent(history: true, deduplicateBooks: true), isEmpty);
    expect(lib.recent(offline: true), isEmpty);
    expect(lib.readingStats()['totalBooks'], 0);
    lib.setHiddenCategoriesUnlocked(true);
    expect(lib.recent(offline: true), hasLength(1));
    expect(lib.readingStats()['totalBooks'], 1);
  });

  test('download uses customDownloadDir and writes ComicInfo.xml when enabled',
      () async {
    _registerSource(lib, '10', '源');
    handler = (sourceId, command) async {
      if (command['op'] == 'pages') {
        return [
          {'url': '/img/0.png'},
        ];
      }
      if (command['op'] == 'image') {
        return base64Encode(_validPngBytes);
      }
      throw UnimplementedError();
    };

    final customDir = Directory(p.join(root.path, 'custom_dl'));
    lib.setCustomDownloadDir(customDir.path);
    lib.setEmbedComicInfo(true);

    final bookId = _insertBook(lib, source: '10', url: '/m/dl', title: '自定义目录');
    final ch1 = _insertChapter(lib, bookId,
        url: '/c/1', name: '第1话', ordinal: 0, number: 1, scanlator: '汉化组');
    final ch2 = _insertChapter(lib, bookId,
        url: '/c/2', name: '第2话', ordinal: 1, number: 2);

    final book = lib.book(bookId);
    await lib.download(
      book,
      lib.chapters(bookId).singleWhere((c) => c['id'] == ch1),
    );
    final off1 = lib.rows(
            'SELECT offline FROM chapters WHERE id=?', [ch1]).single['offline']
        as String;
    expect(p.isWithin(customDir.path, off1), isTrue);
    final comicInfo1 = File(p.join(off1, 'ComicInfo.xml'));
    expect(comicInfo1.existsSync(), isTrue);
    final xml1 = comicInfo1.readAsStringSync();
    expect(xml1, contains('<Series>自定义目录</Series>'));
    expect(xml1, contains('<Title>第1话</Title>'));
    expect(xml1, contains('<PageCount>1</PageCount>'));

    // Disable embedComicInfo -> no ComicInfo.xml written
    lib.setEmbedComicInfo(false);
    await lib.download(
      book,
      lib.chapters(bookId).singleWhere((c) => c['id'] == ch2),
    );
    final off2 = lib.rows(
            'SELECT offline FROM chapters WHERE id=?', [ch2]).single['offline']
        as String;
    expect(File(p.join(off2, 'ComicInfo.xml')).existsSync(), isFalse);
  });

  test('queue limits parallel chapters and respects pause while draining',
      () async {
    _registerSource(lib, '10', '源');
    final id = _insertBook(lib, source: '10', url: '/parallel', title: '并发');
    for (int i = 0; i < 4; i++) {
      _insertChapter(lib, id, url: '/$i', name: '$i', ordinal: i);
    }
    final barrier = Completer<void>();
    handler = (_, cmd) async {
      if (cmd['op'] == 'pages') {
        await barrier.future;
        return [
          {'url': '/a'}
        ];
      }
      return base64Encode(_validPngBytes);
    };
    lib.setDownloadConcurrency(2);
    expect(lib.enqueueUnreadDownloads(id), 4);
    await _waitUntil(() => lib.downloads.length == 2);
    lib.pauseDownloads();
    barrier.complete();
    await _waitUntil(() => lib.downloads.isEmpty);
    expect(lib.downloadQueue.map((t) => t.status), ['paused', 'paused']);
    lib.resumeDownloads();
    await _waitUntil(() => lib.downloadQueue.isEmpty);
    expect(lib.recent(offline: true), hasLength(4));
  });

  test('reorderDownload moves tasks within bounds without displacing index 0',
      () async {
    _registerSource(lib, '10', '源');
    final bookId = _insertBook(lib, source: '10', url: '/m/q', title: '队列');
    final book = lib.book(bookId);
    final c1 = _insertChapter(lib, bookId, url: '/c/1', name: '1', ordinal: 0);
    final c2 = _insertChapter(lib, bookId, url: '/c/2', name: '2', ordinal: 1);
    final c3 = _insertChapter(lib, bookId, url: '/c/3', name: '3', ordinal: 2);
    final c4 = _insertChapter(lib, bookId, url: '/c/4', name: '4', ordinal: 3);

    // Paused queue (no active download): index 0 can be reordered
    lib.pauseDownloads();
    for (final ch in lib.chapters(bookId)) {
      lib.enqueueDownload(book, ch);
    }
    expect(
        lib.downloadQueue.map((t) => t.chapterId).toList(), [c1, c2, c3, c4]);

    lib.reorderDownload(c4, -10);
    expect(
        lib.downloadQueue.map((t) => t.chapterId).toList(), [c4, c1, c2, c3]);

    lib.reorderDownload(c4, 2);
    expect(
        lib.downloadQueue.map((t) => t.chapterId).toList(), [c1, c2, c4, c3]);

    // Now test with an actively downloading task at index 0
    final blockFirst = Completer<void>();
    handler = (sourceId, command) async {
      if (command['op'] == 'pages') {
        await blockFirst.future;
        return [
          {'url': '/img/0.png'},
        ];
      }
      if (command['op'] == 'image') {
        return base64Encode(_validPngBytes);
      }
      throw UnimplementedError();
    };

    lib.resumeDownloads();
    await _waitUntil(() =>
        lib.downloadQueue.isNotEmpty &&
        lib.downloadQueue.first.status == 'downloading');

    expect(lib.downloadQueue.first.chapterId, c1);
    // Attempting to move c3 above index 0 clamps to index 1
    lib.reorderDownload(c3, -10);
    expect(
        lib.downloadQueue.map((t) => t.chapterId).toList(), [c1, c3, c2, c4]);

    // Attempting to move the currently downloading task is a no-op
    lib.reorderDownload(c1, 2);
    expect(lib.downloadQueue.first.chapterId, c1);

    // Clean up background drain
    lib.pauseDownloads();
    lib.cancelDownload(c1);
    blockFirst.complete();
    await _waitUntil(() => !lib.downloads.containsKey(c1));
  });

  test('rebuildDownloadAll honors category_meta.include_in_update and filters',
      () {
    lib.createCategory('追更');
    lib.createCategory('暂停');
    lib.setCategoryMeta('追更', includeInUpdate: true);
    lib.setCategoryMeta('暂停', includeInUpdate: false);

    // Book 1: in '追更' (included)
    final b1 = _insertBook(lib, source: '10', url: '/m/1', title: 'B1');
    lib.assign(b1, '追更', true);
    final b1c1 = _insertChapter(lib, b1, url: '/b1/1', name: '1', ordinal: 0);
    _insertChapter(lib, b1,
        url: '/b1/2', name: '2', ordinal: 1, finished: 1); // finished -> skip
    _insertChapter(lib, b1,
        url: '/b1/3', name: '3', ordinal: 2, active: 0); // inactive -> skip
    _insertChapter(lib, b1,
        url: '/b1/4',
        name: '4',
        ordinal: 3,
        offline: _createOfflineDir(root, 'chapter-b1-4')); // offline -> skip

    // Book 2: only in '暂停' (excluded)
    final b2 = _insertBook(lib, source: '10', url: '/m/2', title: 'B2');
    lib.assign(b2, '暂停', true);
    _insertChapter(lib, b2, url: '/b2/1', name: '1', ordinal: 0);

    // Book 3: NO categories (included!)
    final b3 = _insertBook(lib, source: '10', url: '/m/3', title: 'B3');
    final b3c1 = _insertChapter(lib, b3, url: '/b3/1', name: '1', ordinal: 0);

    // Book 4: in BOTH '暂停' and '追更' (included because one category includes update)
    final b4 = _insertBook(lib, source: '10', url: '/m/4', title: 'B4');
    lib.assign(b4, '暂停', true);
    lib.assign(b4, '追更', true);
    final b4c1 = _insertChapter(lib, b4, url: '/b4/1', name: '1', ordinal: 0);

    // Book 5: local book (excluded)
    final b5 = _insertBook(lib, source: 'local', url: r'C:\l', title: 'Local');
    _insertChapter(lib, b5, url: '/b5/1', name: '1', ordinal: 0);

    // Book 6: non-favorite (excluded)
    final b6 = _insertBook(lib,
        source: '10', url: '/m/6', title: 'Unfav', favorite: 0);
    _insertChapter(lib, b6, url: '/b6/1', name: '1', ordinal: 0);

    lib.pauseDownloads();
    final queued = lib.rebuildDownloadAll();
    expect(queued, 3);
    expect(
      lib.downloadQueue.map((t) => t.chapterId).toSet(),
      {b1c1, b3c1, b4c1},
    );

    // Second call returns 0 (already queued)
    expect(lib.rebuildDownloadAll(), 0);
  });

  test('batchDeleteOffline deletes folders and preserves progress/bookmarks',
      () async {
    final b1 = _insertBook(lib, source: '10', url: '/m/1', title: '离线书');
    final d1 = _createOfflineDir(root, 'chapter-batch-1');
    final d2 = _createOfflineDir(root, 'chapter-batch-2');
    final d3 = _createOfflineDir(root, 'chapter-batch-3');

    final c1 = _insertChapter(lib, b1,
        url: '/c/1',
        name: '1',
        ordinal: 0,
        page: 7,
        total: 20,
        visited: 12345,
        finished: 1,
        bookmark: 1,
        offline: d1);
    final c2 = _insertChapter(lib, b1,
        url: '/c/2',
        name: '2',
        ordinal: 1,
        page: 3,
        total: 15,
        visited: 23456,
        offline: d2);
    final c3 = _insertChapter(lib, b1,
        url: '/c/3', name: '3', ordinal: 2, offline: d3);

    await lib.batchDeleteOffline([c1, c2]);

    expect(Directory(d1).existsSync(), isFalse);
    expect(Directory(d2).existsSync(), isFalse);
    expect(Directory(d3).existsSync(), isTrue);

    final row1 = lib.rows('SELECT * FROM chapters WHERE id=?', [c1]).single;
    expect(row1['offline'], isNull);
    expect(row1['page'], 7);
    expect(row1['total'], 20);
    expect(row1['visited'], 12345);
    expect(row1['finished'], 1);
    expect(row1['bookmark'], 1);

    final row2 = lib.rows('SELECT * FROM chapters WHERE id=?', [c2]).single;
    expect(row2['offline'], isNull);
    expect(row2['page'], 3);
    expect(row2['visited'], 23456);

    final row3 = lib.rows('SELECT * FROM chapters WHERE id=?', [c3]).single;
    expect(row3['offline'], d3);
  });

  test('refreshCover invalidates memory and disk cover cache and refetches',
      () async {
    _registerSource(lib, '10', '源');
    var fetchCount = 0;
    handler = (sourceId, command) async {
      if (command['op'] == 'image') {
        fetchCount++;
        return base64Encode(fetchCount == 1 ? _validPngBytes : _validPngBytes2);
      }
      throw UnimplementedError();
    };

    final book = {
      'source': '10',
      'cover': 'https://example.com/cover.png',
    };
    final first = await lib.cover(book);
    expect(first, base64Encode(_validPngBytes));
    expect(fetchCount, 1);

    // Cached hit does not call host
    final cached = await lib.cover(book);
    expect(cached, first);
    expect(fetchCount, 1);

    final key = sha256
        .convert(
            utf8.encode(jsonEncode(['10', 'https://example.com/cover.png'])))
        .toString();
    final diskFile = File(p.join(root.path, 'cache', 'covers', '$key.img'));
    expect(diskFile.existsSync(), isTrue);

    // refreshCover clears mem+disk and fetches fresh bytes
    final refreshed = await lib.refreshCover(book);
    expect(fetchCount, 2);
    expect(refreshed, base64Encode(_validPngBytes2));
  });

  test(
      'clearAllSessions clears secret.session.*, rotates profile.*, closes host',
      () async {
    lib.setSecret('session.10', jsonEncode({'cookies': []}));
    lib.setSecret('session.20', jsonEncode({'cookies': []}));
    lib.setOption('profile.10', '2');
    lib.setOption('profile.30', '5');
    lib.setSecret('dav', 'keep-me');

    final beforeClose = fakeHost.closeCount;
    final cleared = await lib.clearAllSessions();

    expect(cleared, 2);
    expect(fakeHost.closeCount, beforeClose + 1);
    expect(
      lib.rows("SELECT key FROM options WHERE key LIKE 'secret.session.%'"),
      isEmpty,
    );
    expect(lib.option('profile.10'), '3');
    expect(lib.option('profile.20'), '1');
    expect(lib.option('profile.30'), '6');
    // Non-session secrets remain untouched
    expect(lib.secret('dav'), 'keep-me');

    // Second call clears 0 sessions
    final clearedAgain = await lib.clearAllSessions();
    expect(clearedAgain, 0);
  });

  test('filteredScanlators trims, drops empty, sorts, and persists', () {
    expect(lib.filteredScanlators, isEmpty);

    var notified = 0;
    lib.addListener(() => notified++);
    lib.setFilteredScanlators(['  Group B ', '', '   ', 'Group A', 'Group B']);
    expect(notified, 1);
    expect(lib.filteredScanlators, {'Group A', 'Group B'});
    expect(
      jsonDecode(lib.option('reader.filteredScanlators')),
      ['Group A', 'Group B'],
    );

    lib.dispose();
    lib = Library(root, host: _FakeHost(root, (s, c) => handler(s, c)));
    expect(lib.filteredScanlators, {'Group A', 'Group B'});

    lib.setFilteredScanlators(const []);
    expect(lib.filteredScanlators, isEmpty);
  });

  test('updateErrors prepends, caps at 100, persists, and clears', () {
    expect(lib.updateErrors, isEmpty);

    for (var i = 1; i <= 105; i++) {
      lib.recordUpdateError('Book $i', 'Error $i');
    }
    final errors = lib.updateErrors;
    expect(errors.length, 100);
    expect(errors.first['book'], 'Book 105');
    expect(errors.first['message'], 'Error 105');
    expect(errors.first['time'], isA<String>());
    expect(errors.last['book'], 'Book 6');

    lib.dispose();
    lib = Library(root, host: _FakeHost(root, (s, c) => handler(s, c)));
    expect(lib.updateErrors.length, 100);
    expect(lib.updateErrors.first['book'], 'Book 105');

    lib.clearUpdateErrors();
    expect(lib.updateErrors, isEmpty);
    expect(lib.option('updates.errors'), '[]');
  });

  test('notifyEnabled defaults true and persists toggle', () {
    expect(lib.notifyEnabled, isTrue);

    var notified = 0;
    lib.addListener(() => notified++);
    lib.setNotifyEnabled(false);
    expect(notified, 1);
    expect(lib.notifyEnabled, isFalse);
    expect(lib.option('ui.winNotify'), '0');

    lib.dispose();
    lib = Library(root, host: _FakeHost(root, (s, c) => handler(s, c)));
    expect(lib.notifyEnabled, isFalse);

    lib.setNotifyEnabled(true);
    expect(lib.notifyEnabled, isTrue);
    expect(lib.option('ui.winNotify'), '1');
  });
}
