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

class _FakeP1Host extends ExtensionHost {
  _FakeP1Host(
    super.home, {
    Future<dynamic> Function(String sourceId, JsonMap cmd)? onRequest,
    Future<JsonMap> Function(String path)? onReadBackup,
  })  : _onRequest = onRequest,
        _onReadBackup = onReadBackup;

  final Future<dynamic> Function(String sourceId, JsonMap cmd)? _onRequest;
  final Future<JsonMap> Function(String path)? _onReadBackup;
  final calls = <(String, String)>[];

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    calls.add((id, (command['op'] as String?) ?? ''));
    if (_onRequest != null) return _onRequest(id, command);
    if (command['op'] == 'chapters') return <JsonMap>[];
    return <String, dynamic>{'items': <JsonMap>[]};
  }

  @override
  Future<JsonMap> readBackup(String path) async {
    if (_onReadBackup != null) return _onReadBackup(path);
    return {'total': 0, 'books': <JsonMap>[]};
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prevOverrides = HttpOverrides.current;
  setUpAll(() => HttpOverrides.global = null);
  tearDownAll(() => HttpOverrides.global = prevOverrides);
  late Directory root;
  late _FakeP1Host host;
  late Library lib;

  void registerSource(String id, String name) {
    lib.db.execute(
      'INSERT OR IGNORE INTO plugins(jar,label,runtime) VALUES(?,?,0)',
      ['fake-$id.jar', '$name Plugin'],
    );
    lib.db.execute(
      'INSERT OR IGNORE INTO sources(id,name,lang,jar) VALUES(?,?,?,?)',
      [id, name, 'zh', 'fake-$id.jar'],
    );
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_p1_');
    host = _FakeP1Host(root);
    lib = Library(root, host: host);
  });

  tearDown(() async {
    await host.close();
    lib.dispose();
    if (root.existsSync()) {
      for (var i = 0; i < 8; i++) {
        try {
          await root.delete(recursive: true);
          break;
        } on FileSystemException {
          if (i == 7) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
  });

  group('M1 granular cross-source migration & scanlator matching', () {
    test('respects granular migration toggles and migrates all 7 trackers',
        () async {
      final localHost = _FakeP1Host(root, onRequest: (sid, cmd) async {
        if (cmd['op'] == 'chapters') {
          return [
            {
              'url': '/new/ch1-a',
              'name': '第 1 话',
              'number': 1.0,
              'scanlator': '汉化组A',
            },
            {
              'url': '/new/ch1-b',
              'name': '第 1 话',
              'number': 1.0,
              'scanlator': '汉化组B',
            },
          ];
        }
        return <String, dynamic>{'items': <JsonMap>[]};
      });
      lib.dispose();
      lib = Library(root, host: localHost);
      registerSource('1', '源A');
      registerSource('2', '源B');

      lib.createCategory('科幻');
      final oldId = await lib.add({
        'source': '1',
        'url': '/old/book',
        'title': '旧书',
        'chapters': [
          {
            'url': '/old/ch1-a',
            'name': '第 1 话',
            'number': 1.0,
            'scanlator': '汉化组A',
          },
          {
            'url': '/old/ch1-b',
            'name': '第 1 话',
            'number': 1.0,
            'scanlator': '汉化组B',
          },
        ],
      });
      lib.assign(oldId, '科幻', true);
      lib.setBookNote(oldId, '旧笔记');
      final oldChs = lib.chapters(oldId);
      final oldA = oldChs.firstWhere((c) => c['scanlator'] == '汉化组A')['id'] as int;
      final oldB = oldChs.firstWhere((c) => c['scanlator'] == '汉化组B')['id'] as int;
      lib.db.execute(
        'UPDATE chapters SET page=9,total=10,visited=500,finished=1,bookmark=1 WHERE id=?',
        [oldA],
      );
      lib.db.execute(
        'UPDATE chapters SET page=2,total=10,visited=200,finished=0,bookmark=0 WHERE id=?',
        [oldB],
      );
      for (var i = 0; i < kTrackerServices.length; i++) {
        lib.bindServiceTrack(oldId, kTrackerServices[i], 100 + i,
            title: 'T-${kTrackerServices[i]}');
      }

      // Migrate everything except removing original.
      final newId = await lib.migrateBook(
        oldId,
        {'source': '2', 'url': '/new/book', 'title': '新书'},
        migrateCategories: true,
        migrateProgress: true,
        migrateBookmarks: true,
        migrateNotes: true,
        migrateTrackers: true,
        removeOriginal: false,
        keepTargetProgressOnConflict: true,
      );

      expect(lib.book(oldId)['favorite'], 1);
      expect(lib.book(newId)['favorite'], 1);
      expect(lib.labels(newId), contains('科幻'));
      expect(lib.bookMeta(newId)['note'], '旧笔记');

      // Scanlator-specific matching must NOT cross-merge max(page).
      final newChs = lib.chapters(newId);
      final newA = newChs.firstWhere((c) => c['scanlator'] == '汉化组A');
      final newB = newChs.firstWhere((c) => c['scanlator'] == '汉化组B');
      expect(newA['page'], 9);
      expect(newA['bookmark'], 1);
      expect(newB['page'], 2);
      expect(newB['bookmark'], 0);

      for (var i = 0; i < kTrackerServices.length; i++) {
        final svc = kTrackerServices[i];
        expect(lib.serviceTrack(newId, svc)?['media'], 100 + i);
        expect(lib.serviceTrack(oldId, svc)?['media'], 100 + i);
      }
      await localHost.close();
    });

    test('migrateBook skips disabled flags and keeps target conflicts',
        () async {
      final localHost = _FakeP1Host(root, onRequest: (sid, cmd) async {
        if (cmd['op'] == 'chapters') {
          return [
            {'url': '/t/ch1', 'name': '第 1 话', 'number': 1.0},
          ];
        }
        return <String, dynamic>{'items': <JsonMap>[]};
      });
      lib.dispose();
      lib = Library(root, host: localHost);
      registerSource('1', '源A');
      registerSource('2', '源B');
      lib.createCategory('旧分类');

      final oldId = await lib.add({
        'source': '1',
        'url': '/o',
        'title': 'Old',
        'chapters': [
          {'url': '/o/ch1', 'name': '第 1 话', 'number': 1.0},
        ],
      });
      lib.assign(oldId, '旧分类', true);
      lib.setBookNote(oldId, 'old note');
      lib.bindServiceTrack(oldId, 'anilist', 111);
      lib.db.execute(
        'UPDATE chapters SET page=5,total=10,visited=300,finished=1,bookmark=1 WHERE book=?',
        [oldId],
      );

      final targetId = await lib.add({
        'source': '2',
        'url': '/t',
        'title': 'Target',
        'chapters': [
          {'url': '/t/ch1', 'name': '第 1 话', 'number': 1.0},
        ],
      });
      lib.setBookNote(targetId, 'target note');
      lib.bindServiceTrack(targetId, 'anilist', 222);

      await lib.migrateBook(
        oldId,
        {'source': '2', 'url': '/t', 'title': 'Target'},
        migrateCategories: false,
        migrateProgress: false,
        migrateBookmarks: false,
        migrateNotes: true,
        migrateTrackers: true,
        removeOriginal: true,
        keepTargetProgressOnConflict: true,
      );

      expect(lib.book(oldId)['favorite'], 0);
      expect(lib.labels(targetId), isEmpty);
      expect(lib.chapters(targetId).single['page'], 1);
      expect(lib.chapters(targetId).single['bookmark'], 0);
      expect(lib.bookMeta(targetId)['note'], 'target note');
      expect(lib.serviceTrack(targetId, 'anilist')?['media'], 222);
      await localHost.close();
    });
  });

  group('M3 globalSearchStream streaming, timeout, cancel & priority', () {
    test('streams in priority order, isolates timeout, and honors cancel',
        () async {
      final slowStarted = Completer<void>();
      final localHost = _FakeP1Host(root, onRequest: (sid, cmd) async {
        if (sid == 'slow') {
          if (!slowStarted.isCompleted) slowStarted.complete();
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        return {
          'items': [
            {'title': 'Hit-$sid', 'url': '/$sid', 'cover': ''},
          ],
        };
      });
      lib.dispose();
      lib = Library(root, host: localHost);
      registerSource('fast', 'Fast');
      registerSource('slow', 'Slow');
      registerSource('last', 'Last');
      lib.setSearchSourceConfig(['fast', 'slow', 'last']);

      final emitted = <String>[];
      final errors = <String, String?>{};
      await for (final ev in lib.globalSearchStream(
        'hero',
        perSourceTimeout: const Duration(milliseconds: 80),
      )) {
        final sid = ev.source['id'] as String;
        emitted.add(sid);
        errors[sid] = ev.error;
      }
      expect(emitted, ['fast', 'slow', 'last']);
      expect(errors['fast'], isNull);
      expect(errors['slow'], isNotNull);
      expect(errors['last'], isNull);

      localHost.calls.clear();
      var stop = false;
      final cancelledEmitted = <String>[];
      await for (final ev in lib.globalSearchStream(
        'hero',
        isCancelled: () => stop,
      )) {
        cancelledEmitted.add(ev.source['id'] as String);
        stop = true;
      }
      expect(cancelledEmitted, ['fast']);
      expect(localHost.calls.length, 1);
      await localHost.close();
    });
  });

  group('M4 separate chapter concurrency & image download threads', () {
    test('clamps downloadImageThreads independently and preserves page order',
        () async {
      var active = 0;
      var peak = 0;
      final localHost = _FakeP1Host(root, onRequest: (sid, cmd) async {
        if (cmd['op'] == 'chapters') {
          return [
            {'url': '/m/c1', 'name': 'Ch1'},
          ];
        }
        if (cmd['op'] == 'pages') {
          return List.generate(12, (i) => {'url': '/p/$i'});
        }
        if (cmd['op'] == 'image') {
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 15));
          active--;
          return base64Encode(_validPngBytes);
        }
        return <String, dynamic>{};
      });
      lib.dispose();
      lib = Library(root, host: localHost);
      registerSource('1', 'Src');

      lib.setDownloadConcurrency(2);
      lib.setDownloadImageThreads(99);
      expect(lib.downloadConcurrency, 2);
      expect(lib.downloadImageThreads, 8);
      lib.setDownloadImageThreads(0);
      expect(lib.downloadImageThreads, 1);
      lib.setDownloadImageThreads(4);
      expect(lib.downloadImageThreads, 4);

      final bId = await lib.add({
        'source': '1',
        'url': '/m',
        'title': 'M',
        'chapters': [
          {'url': '/m/c1', 'name': 'Ch1'},
        ],
      });
      final book = lib.book(bId);
      final ch = lib.chapters(bId).single;
      await lib.download(book, ch);
      final outPath = lib.chapters(bId).single['offline'] as String;
      expect(peak, lessThanOrEqualTo(4));
      expect(peak, greaterThanOrEqualTo(1));
      expect(File(p.join(outPath, 'index.json')).readAsStringSync(), '12');
      for (var i = 0; i < 12; i++) {
        expect(File(p.join(outPath, '$i.img')).readAsBytesSync(), _validPngBytes);
      }

      // Conservative mode clamps effective image threads to 1.
      peak = 0;
      await lib.deleteOffline(ch['id'] as int);
      lib.setConservativeRequests(true);
      await lib.download(book, lib.chapters(bId).single);
      expect(peak, 1);
      await localHost.close();
    });
  });

  group('M5 legacy WebDAV yomihime_sync.tachibk migration', () {
    test('detect, preview, require confirmation, auto-backup, no remote write',
        () async {
      final methods = <String>[];
      var serveLegacy = false;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        methods.add('${req.method} ${req.uri.path}');
        if (req.uri.path == '/dav/yomihime_sync.tachibk' && serveLegacy) {
          req.response.statusCode = 200;
          req.response.headers.set('etag', '"legacy-etag"');
          req.response.add([1, 2, 3, 4]);
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final localHost = _FakeP1Host(
        root,
        onReadBackup: (_) async => {
          'total': 1,
          'books': [
            {
              'source': '42',
              'url': '/legacy/1',
              'title': 'Legacy Book',
              'cover': '',
              'labels': <String>['收藏'],
              'chapters': [
                {
                  'url': '/legacy/1/c1',
                  'name': 'Ch 1',
                  'ordinal': 0,
                  'added': 10,
                  'page': 3,
                  'total': 10,
                  'visited': 100,
                  'finished': 0,
                  'bookmark': 0,
                  'marked': 0,
                },
              ],
            },
          ],
        },
      );
      lib.dispose();
      lib = Library(root, host: localHost);
      lib.setOption('dav', 'http://127.0.0.1:${server.port}/dav');

      expect(await lib.detectLegacyDavSync(), isNull);
      serveLegacy = true;
      final detected = await lib.detectLegacyDavSync();
      expect(detected, isNotNull);
      expect(detected!['etag'], '"legacy-etag"');

      final preview = await lib.previewLegacyDavMigration();
      expect(preview['newBooks'], 1);
      expect(lib.books, isEmpty);

      await expectLater(
        lib.migrateLegacyDavSync(confirmed: false),
        throwsStateError,
      );

      final result = await lib.migrateLegacyDavSync(confirmed: true);
      expect(File(result['backupPath'] as String).existsSync(), isTrue);
      expect(result['added'], 1);
      expect(lib.books, hasLength(1));
      expect(
        methods.any((m) => m.startsWith('PUT ') || m.startsWith('DELETE ')),
        isFalse,
      );
      await localHost.close();
    });
  });

  group('M6 snapshot/mergeDetailed round-trip & conflict skip report', () {
    test('preserves note, 7 trackers, categories, active flag & reports conflicts',
        () async {
      final localHost = _FakeP1Host(root, onRequest: (sid, cmd) async {
        if (cmd['op'] == 'chapters') {
          return [
            {'url': '/b1/c1', 'name': 'Ch 1'},
            {'url': '/b1/c2', 'name': 'Ch 2'},
          ];
        }
        return <String, dynamic>{'items': <JsonMap>[]};
      });
      lib.dispose();
      lib = Library(root, host: localHost);
      registerSource('10', '源');
      lib.createCategory('最爱');
      final bId = await lib.add({
        'source': '10',
        'url': '/b1',
        'title': 'Book 1',
      });
      lib.assign(bId, '最爱', true);
      lib.setBookNote(bId, '源笔记');
      for (var i = 0; i < kTrackerServices.length; i++) {
        lib.bindServiceTrack(bId, kTrackerServices[i], 500 + i,
            title: 'Track $i');
      }
      lib.db.execute("UPDATE chapters SET active=0 WHERE url='/b1/c2'");

      final snap = lib.snapshot();
      final peerDir = Directory.systemTemp.createTempSync('yomihime_p1_peer_');
      final peer = Library(peerDir, host: _FakeP1Host(peerDir));
      try {
        final r1 = peer.mergeDetailed(snap);
        expect(r1.added, 1);
        expect(r1.restoredFields, contains('notes'));
        expect(r1.restoredFields, contains('tracks'));
        final peerId = peer.books.single['id'] as int;
        expect(peer.bookMeta(peerId)['note'], '源笔记');
        expect(peer.labels(peerId), contains('最爱'));
        for (var i = 0; i < kTrackerServices.length; i++) {
          expect(peer.serviceTrack(peerId, kTrackerServices[i])?['media'], 500 + i);
        }
        expect(peer.chapters(peerId), hasLength(1));

        // Double-import idempotency.
        final r2 = peer.mergeDetailed(snap);
        expect(r2.added, 0);

        // Conflicting note & tracker media recorded in skippedReasons without clobbering.
        peer.setBookNote(peerId, '本地不同笔记');
        peer.bindServiceTrack(peerId, 'anilist', 999);
        final r3 = peer.mergeDetailed(snap);
        expect(r3.skippedReasons, isNotEmpty);
        expect(peer.bookMeta(peerId)['note'], '本地不同笔记');
        expect(peer.serviceTrack(peerId, 'anilist')?['media'], 999);
      } finally {
        peer.dispose();
        await peerDir.delete(recursive: true);
      }
    });
  });
}
