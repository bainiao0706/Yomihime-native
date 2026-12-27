import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/secrets.dart';

class _RedirectClient implements HttpClient {
  _RedirectClient(this.target, this.inner,
      {this.expectedHost, this.failMethod});
  final Uri target;
  final HttpClient inner;
  final String? expectedHost;
  final String? failMethod;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (expectedHost != null) {
      expect(url.host, expectedHost);
    }
    if (failMethod != null && method == failMethod) {
      throw TimeoutException('simulated timeout');
    }
    return inner.openUrl(method, target.replace(path: url.path));
  }

  @override
  set connectionTimeout(Duration? timeout) {
    inner.connectionTimeout = timeout;
  }

  @override
  void close({bool force = false}) => inner.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _sampleSnapshot({
  String source = '42',
  String url = '/book',
  String title = 'RemoteBook',
  List<String> labels = const ['RemoteCat'],
  String chapterUrl = '/1',
  int page = 3,
  int total = 10,
  int visited = 100,
  int finished = 0,
  int bookmark = 1,
  int marked = 100,
  num? number = 1,
}) =>
    {
      'format': 'yomihime/1',
      'books': [
        {
          'source': source,
          'title': title,
          'url': url,
          'cover': '',
          'labels': labels,
          'chapters': [
            {
              'name': 'Ch 1',
              'url': chapterUrl,
              'ordinal': 0,
              'added': 1,
              'page': page,
              'total': total,
              'visited': visited,
              'finished': finished,
              'bookmark': bookmark,
              'marked': marked,
              'number': number,
            }
          ],
        }
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final origOverrides = HttpOverrides.current;
  setUpAll(() {
    HttpOverrides.global = null;
  });
  tearDownAll(() {
    HttpOverrides.global = origOverrides;
  });

  late Directory dir;
  late Library lib;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('yomihime_sync_test_');
    lib = Library(dir);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });

  group('P1-04 WebDAV dual-device & conflict rollback', () {
    test('404 first upload sends If-None-Match * and records timestamps',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      final fakeNow = DateTime.utc(2026, 5, 1, 12, 0, 0);
      lib.setClockForTesting(() => fakeNow);

      String? seenIfNoneMatch;
      srv.listen((r) async {
        if (r.method == 'GET') {
          r.response.statusCode = 404;
        } else if (r.method == 'PUT') {
          seenIfNoneMatch = r.headers.value('if-none-match');
          r.response.statusCode = 201;
        }
        await r.response.close();
      });

      lib.configure(
          'dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'secret-pass');
      expect(await lib.syncDav(), 0);
      expect(seenIfNoneMatch, '*');
      expect(lib.option('lastDavAttempt'), fakeNow.toString());
      expect(lib.option('lastDav'), fakeNow.toString());
      expect(lib.option('lastDavError'), '');
    }, skip: !Platform.isWindows);

    test('missing, empty, and weak ETags stop without mutating DB', () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      final etags = <String?>[
        null,
        '',
        '   ',
        'W/"v1"',
        'w/"v1"',
        '*',
        'unquoted'
      ];
      var idx = 0;
      var puts = 0;

      srv.listen((r) async {
        if (r.method == 'GET') {
          final tag = etags[idx++];
          if (tag != null) r.response.headers.set('etag', tag);
          r.response.write(jsonEncode(_sampleSnapshot()));
        } else {
          puts++;
          r.response.statusCode = 204;
        }
        await r.response.close();
      });

      lib.configure(
          'dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'secret-pass');
      for (var i = 0; i < etags.length; i++) {
        await expectLater(lib.syncDav(), throwsStateError);
      }
      expect(puts, 0);
      expect(lib.books, isEmpty);
      expect(lib.option('lastDav'), '');
      expect(lib.option('lastDavAttempt'), isNotEmpty);
      expect(lib.option('lastDavError'), contains('ETag'));
    }, skip: !Platform.isWindows);

    test('412 conflict rolls back local merge completely, then re-sync succeeds',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var t = DateTime.utc(2026, 5, 1, 12, 0, 0);
      lib.setClockForTesting(() => t);

      // Seed an existing online book with offline download path and older read state.
      lib.merge(_sampleSnapshot(
          source: '10',
          url: '/existing',
          title: 'Existing',
          labels: ['LocalCat'],
          chapterUrl: '/c1',
          page: 2,
          visited: 50,
          finished: 0,
          bookmark: 0,
          marked: 10,
          number: 1));
      final existingBook = lib.books.single['id'] as int;
      final existingCh = lib.chapters(existingBook).single['id'] as int;
      lib.db.execute(
          "UPDATE chapters SET offline='C:/offline/ch1' WHERE id=?",
          [existingCh]);

      var phase = 1;
      srv.listen((r) async {
        if (r.method == 'GET') {
          r.response.headers.set('etag', phase == 1 ? '"v1"' : '"v2"');
          final body = {
            'format': 'yomihime/1',
            'books': [
              ...(_sampleSnapshot(
                  source: '10',
                  url: '/existing',
                  title: 'Existing',
                  labels: ['NewCat'],
                  chapterUrl: '/c1',
                  page: 9,
                  visited: 200,
                  finished: 1,
                  bookmark: 1,
                  marked: 200,
                  number: 1)['books'] as List),
              ...(_sampleSnapshot(
                  source: '99',
                  url: '/remote-only',
                  title: 'AddedByRemote',
                  labels: ['OtherCat'],
                  chapterUrl: '/r1',
                  page: 4,
                  visited: 150)['books'] as List),
            ]
          };
          r.response.write(jsonEncode(body));
        } else {
          if (phase == 1) {
            // This local edit occurs while the remote PUT is outstanding.
            lib.db.execute('UPDATE chapters SET page=3,visited=100 WHERE id=?',
                [existingCh]);
            lib.db.execute(
                "UPDATE chapter_meta SET scanlator='Team A',uploaded=123 WHERE chapter=?",
                [existingCh]);
          }
          r.response.statusCode = phase == 1 ? 412 : 204;
        }
        await r.response.close();
      });

      lib.configure(
          'dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'secret-pass');

      // First sync returns 412 -> must roll back ALL merged mutations.
      await expectLater(lib.syncDav(), throwsStateError);
      expect(lib.books, hasLength(1));
      expect(lib.categories, ['LocalCat']);
      expect(lib.labels(existingBook), ['LocalCat']);
      final chAfterRollback = lib.chapters(existingBook).single;
      expect(chAfterRollback['page'], 3);
      expect(chAfterRollback['visited'], 100);
      expect(chAfterRollback['scanlator'], 'Team A');
      expect(chAfterRollback['uploaded'], 123);
      expect(chAfterRollback['finished'], 0);
      expect(chAfterRollback['bookmark'], 0);
      expect(chAfterRollback['offline'], 'C:/offline/ch1');
      final metaAfterRollback = lib
          .rows('SELECT * FROM chapter_meta WHERE chapter=?', [existingCh]).single;
      expect(metaAfterRollback['marked'], 10);
      expect(lib.option('lastDav'), '');
      expect(lib.option('lastDavAttempt'), t.toString());
      expect(lib.option('lastDavError'), contains('412'));

      // Second sync succeeds cleanly after conflict clears.
      phase = 2;
      t = t.add(const Duration(minutes: 1));
      expect(await lib.syncDav(), 2);
      expect(lib.books, hasLength(2));
      expect(lib.chapters(existingBook).single['page'], 9);
      expect(lib.chapters(existingBook).single['offline'], 'C:/offline/ch1');
      expect(lib.option('lastDav'), t.toString());
      expect(lib.option('lastDavError'), '');
    }, skip: !Platform.isWindows);

    test('401 auth error, 403/405 read-only, and PUT timeout roll back cleanly',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var getStatus = 401;
      var putStatus = 403;
      const secretPw = 'super-secret-dav-pw';

      srv.listen((r) async {
        if (r.method == 'GET') {
          r.response.statusCode = getStatus;
          if (getStatus == 200) {
            r.response.headers.set('etag', '"v1"');
            r.response.write(jsonEncode(_sampleSnapshot()));
          }
        } else {
          r.response.statusCode = putStatus;
        }
        await r.response.close();
      });

      lib.configure(
          'dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', secretPw);

      // GET 401: never leaks password
      Object? err401;
      try {
        await lib.syncDav();
      } catch (e) {
        err401 = e;
      }
      expect(err401.toString(), contains('401'));
      expect(err401.toString(), isNot(contains(secretPw)));

      // PUT 403 / 405 / 401: roll back merged book
      getStatus = 200;
      for (final status in [403, 405, 401]) {
        putStatus = status;
        Object? err;
        try {
          await lib.syncDav();
        } catch (e) {
          err = e;
        }
        expect(err.toString(), contains('$status'));
        expect(err.toString(), isNot(contains(secretPw)));
        expect(lib.books, isEmpty);
        expect(lib.option('lastDav'), '');
      }

      // PUT TimeoutException: roll back merged book
      final outerClient = HttpClient();
      addTearDown(outerClient.close);
      await HttpOverrides.runZoned(() async {
        await expectLater(
            lib.syncDav(),
            throwsA(predicate(
                (e) => e is StateError && e.message.contains('超时'))));
      },
          createHttpClient: (_) => _RedirectClient(
                Uri.parse('http://127.0.0.1:${srv.port}'),
                outerClient,
                failMethod: 'PUT',
              ));
      expect(lib.books, isEmpty);
      expect(lib.option('lastDav'), '');
    }, skip: !Platform.isWindows);

    test('clock skew flag is recorded when remote timestamp is far in future',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      final fakeNow = DateTime.utc(2026, 5, 1, 12, 0, 0);
      lib.setClockForTesting(() => fakeNow);

      var skewed = true;
      srv.listen((r) async {
        if (r.method == 'GET') {
          r.response.headers.set('etag', skewed ? '"v1"' : '"v2"');
          final ts = skewed
              ? fakeNow.add(const Duration(hours: 2)).microsecondsSinceEpoch
              : fakeNow.microsecondsSinceEpoch;
          r.response.write(jsonEncode(_sampleSnapshot(visited: ts)));
        } else {
          r.response.statusCode = 204;
        }
        await r.response.close();
      });

      lib.configure(
          'dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'secret-pass');
      await lib.syncDav();
      expect(lib.option('lastDavSkew'), isNotEmpty);
      expect(lib.books, hasLength(1));

      skewed = false;
      await lib.syncDav();
      expect(lib.option('lastDavSkew'), '');
    }, skip: !Platform.isWindows);
  });

  group('P1-07 Scheduler retry/recovery & injectable clock', () {
    test('default intervals are 0 (disabled)', () async {
      await lib.runTasks();
      expect(lib.option('taskStatus'), '');
      expect(lib.option('run.backup'), '');
      expect(lib.option('attempt.backup'), '');
    });

    test(
        'failure uses bounded backoff without updating lastSuccess, recovers on success',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var failRemote = true;
      var requests = 0;

      srv.listen((r) async {
        requests++;
        if (failRemote) {
          r.response.statusCode = 500;
        } else if (r.method == 'GET') {
          r.response.statusCode = 404;
        } else {
          r.response.statusCode = 201;
        }
        await r.response.close();
      });

      lib.configure(
          'dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'secret-pass');
      lib.setOption('interval.dav', '1');

      var clock = DateTime.utc(2026, 6, 1, 10, 0, 0);
      lib.setClockForTesting(() => clock);

      // 1st attempt fails -> attempt updated, lastSuccess stays empty, fail=1
      await lib.runTasks();
      expect(requests, 1);
      expect(lib.option('run.dav'), '');
      expect(lib.option('attempt.dav'), '${clock.microsecondsSinceEpoch}');
      expect(lib.option('fail.dav'), '1');

      // +4 minutes: still inside 5-min backoff -> skipped
      clock = clock.add(const Duration(minutes: 4));
      await lib.runTasks();
      expect(requests, 1);

      // +5 minutes from 1st attempt: retries and fails again -> backoff now 10m
      clock = clock.add(const Duration(minutes: 1));
      await lib.runTasks();
      expect(requests, 2);
      expect(lib.option('run.dav'), '');
      expect(lib.option('fail.dav'), '2');

      // +9 minutes: inside 10-min backoff -> skipped
      clock = clock.add(const Duration(minutes: 9));
      await lib.runTasks();
      expect(requests, 2);

      // Network recovers at +10 minutes -> succeeds! lastSuccess updated, fail reset.
      failRemote = false;
      clock = clock.add(const Duration(minutes: 1));
      await lib.runTasks();
      expect(requests, 4); // GET 404 + PUT 201
      expect(lib.option('run.dav'), '${clock.microsecondsSinceEpoch}');
      expect(lib.option('fail.dav'), '0');

      // Within the 1-hour cycle -> skipped
      clock = clock.add(const Duration(minutes: 30));
      await lib.runTasks();
      expect(requests, 4);

      // Sleep/wake forward jump (+2h) -> runs once
      clock = clock.add(const Duration(hours: 2));
      await lib.runTasks();
      expect(requests, 6);
    }, skip: !Platform.isWindows);

    test('restart persistence, clock rollback guard, and duplicate trigger guard',
        () async {
      var clock = DateTime.utc(2026, 6, 1, 10, 0, 0);
      lib.setOption('interval.backup', '1');
      lib.setClockForTesting(() => clock);

      // Concurrent trigger guard
      await Future.wait([lib.runTasks(), lib.runTasks()]);
      expect(Directory('${dir.path}/backups').listSync(), hasLength(1));
      final savedSuccess = lib.option('run.backup');
      expect(savedSuccess, '${clock.microsecondsSinceEpoch}');

      // Simulate restart on same directory
      lib.dispose();
      lib = Library(dir);
      lib.setClockForTesting(() => clock.add(const Duration(minutes: 30)));
      await lib.runTasks();
      expect(lib.option('run.backup'), savedSuccess);

      // Simulate clock jumping backwards by 2 hours -> must not deadlock forever
      final earlier = clock.subtract(const Duration(hours: 2));
      lib.setClockForTesting(() => earlier);
      await lib.runTasks();
      expect(lib.option('run.backup'), '${earlier.microsecondsSinceEpoch}');
    });

    test('revoked repository authorization skips auto-update', () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var hits = 0;
      srv.listen((r) async {
        hits++;
        r.response.write(jsonEncode([]));
        await r.response.close();
      });

      final repo = lib.addRepo('http://127.0.0.1:${srv.port}');
      lib.autoUpdate(repo, false);
      lib.setOption('interval.plugins', '1');
      await lib.runTasks();
      expect(hits, 0);
    }, skip: !Platform.isWindows);
  });

  group('P1-05 AniList & KOReader edge cases', () {
    test('AniList handles 401 and 429 cleanly without leaking token', () async {
      lib.merge(_sampleSnapshot());
      final id = lib.books.single['id'] as int;
      const token = 'ani-secret-token-xyz';
      lib.setSecret('ani', token);
      lib.bindTrack(id, 555);

      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var status = 401;
      srv.listen((r) async {
        r.response.statusCode = status;
        await r.response.close();
      });

      for (final code in [401, 429]) {
        status = code;
        Object? err;
        final outerClient = HttpClient();
        try {
          await HttpOverrides.runZoned(() async {
            try {
              await lib.pushTrack(id, progress: 3);
            } catch (e) {
              err = e;
            }
          },
              createHttpClient: (_) => _RedirectClient(
                    Uri.parse('http://127.0.0.1:${srv.port}'),
                    outerClient,
                    expectedHost: 'graphql.anilist.co',
                  ));
        } finally {
          outerClient.close();
        }
        expect(err.toString(), contains('$code'));
        expect(err.toString(), isNot(contains(token)));
        expect(lib.track(id)!['synced'], 0);
      }
    }, skip: !Platform.isWindows);

    test('AniList missing chapter number, rebind reset, and non-regression',
        () async {
      lib.merge(_sampleSnapshot(number: null, finished: 1));
      final id = lib.books.single['id'] as int;
      lib.setSecret('ani', 'fixture-token');
      lib.bindTrack(id, 123);

      expect(lib.completed(id), 0);
      await expectLater(lib.pushTrack(id), throwsStateError);

      // Rebind to same media ID preserves synced value
      lib.db.execute('UPDATE tracks SET synced=4 WHERE book=?', [id]);
      lib.bindTrack(id, 123);
      expect(lib.track(id)!['synced'], 4);

      // Rebind to different media ID resets synced to 0
      lib.bindTrack(id, 456);
      expect(lib.track(id)!['media'], 456);
      expect(lib.track(id)!['synced'], 0);

      // Remote=5, local=2 -> never regresses (no mutation sent)
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var mutations = 0;
      srv.listen((r) async {
        final q = jsonDecode(await utf8.decoder.bind(r).join()) as Map;
        expect(q['variables']['id'], 456);
        if ((q['query'] as String).startsWith('mutation')) {
          mutations++;
        }
        r.response.write(jsonEncode({
          'data': {
            'Media': {
              'mediaListEntry': {'progress': 5}
            }
          }
        }));
        await r.response.close();
      });

      final outerClient = HttpClient();
      addTearDown(outerClient.close);
      await HttpOverrides.runZoned(() async {
        expect(await lib.pushTrack(id, progress: 2), 5);
      },
          createHttpClient: (_) => _RedirectClient(
                Uri.parse('http://127.0.0.1:${srv.port}'),
                outerClient,
                expectedHost: 'graphql.anilist.co',
              ));
      expect(mutations, 0);
      expect(lib.track(id)!['synced'], 5);
    }, skip: !Platform.isWindows);

    test('KOReader collision safety, non-regression, and auth/404 errors',
        () async {
      final dirA = Directory('${dir.path}/a')..createSync();
      final dirB = Directory('${dir.path}/b')..createSync();
      final arch = Archive()..addFile(ArchiveFile('0.png', 1, [0]));
      final bytes = ZipEncoder().encode(arch)!;
      final fileA =
          await File('${dirA.path}/vol1.cbz').writeAsBytes(bytes, flush: true);
      final fileB =
          await File('${dirB.path}/vol1.cbz').writeAsBytes(bytes, flush: true);

      final idA = await lib.importLocal(fileA.path);
      final chA = lib.chapters(idA).single;
      lib.progress(chA['id'], 1, 1);

      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var status = 401;
      srv.listen((r) async {
        r.response.statusCode = status;
        await r.response.close();
      });

      const koPass = 'ko-secret-password';
      lib.configure('ko', 'http://127.0.0.1:${srv.port}/', 'reader', koPass);

      // 401 error never leaks password
      Object? err401;
      try {
        await lib.koSync(lib.chapters(idA).single, push: false);
      } catch (e) {
        err401 = e;
      }
      expect(err401.toString(), contains('401'));
      expect(err401.toString(), isNot(contains(koPass)));

      // 404 on pull gives clear message
      status = 404;
      await expectLater(
          lib.koSync(lib.chapters(idA).single, push: false),
          throwsA(predicate(
              (e) => e is StateError && e.message.contains('暂无'))));

      // Adding a second CBZ with same basename triggers collision guard
      await lib.importLocal(fileB.path);
      await expectLater(
          lib.koSync(lib.chapters(idA).single, push: true),
          throwsA(predicate(
              (e) => e is StateError && e.message.contains('同名'))));
    }, skip: !Platform.isWindows);
  });

  group('P1-03 Secret & endpoint hygiene', () {
    test('openSecret does not leak corrupted input string in errors', () {
      const canary = 'CANARY-LEAK-TOKEN-999!!!';
      Object? err;
      try {
        openSecret(canary);
      } catch (e) {
        err = e;
      }
      expect(err, isA<StateError>());
      expect(err.toString(), isNot(contains(canary)));
    });

    test('protectSecret and openSecret round-trip cleanly on Windows', () {
      expect(openSecret(protectSecret('')), '');
      const secretVal = 'tok_test_value_12345';
      final enc = protectSecret(secretVal);
      expect(enc, isNot(contains(secretVal)));
      expect(openSecret(enc), secretVal);
      lib.setSecret('ani', secretVal);
      expect(lib.option('secret.ani'), isNot(contains(secretVal)));
      expect(lib.secret('ani'), secretVal);
    }, skip: !Platform.isWindows);

    test('configure rejects insecure endpoints and clears secret on host change',
        () {
      expect(() => lib.configure('dav', 'http://example.com/dav', 'u', 'p'),
          throwsFormatException);
      expect(() => lib.configure('dav', 'https://u:p@example.com/dav', '', ''),
          throwsFormatException);
      expect(() => lib.configure('dav', 'https://example.com/dav?x=1', 'u', 'p'),
          throwsFormatException);
      expect(() => lib.configure('dav', 'https://example.com/dav#f', 'u', 'p'),
          throwsFormatException);

      lib.configure('dav', 'https://a.example.com/dav', 'user1', 'pw1');
      expect(lib.secret('dav'), 'pw1');
      // Changing endpoint without new password must clear secret
      lib.configure('dav', 'https://b.example.com/dav', 'user1', '');
      expect(lib.secret('dav'), '');
    }, skip: !Platform.isWindows);
  });

  group('A08/A09/B08/B09 Weekly schedules, WebDAV folder & progress', () {
    test('B09 sanitizes dav.folder, rejects traversal, and resolves consistently',
        () async {
      expect(
        () => lib.setDavFolder('../escape'),
        throwsFormatException,
      );
      expect(
        () => lib.setDavFolder('a/../../b'),
        throwsFormatException,
      );
      expect(
        () => lib.setDavFolder('folder?x=1'),
        throwsFormatException,
      );
      expect(
        () => lib.setDavFolder('https://evil.example/dir'),
        throwsFormatException,
      );

      lib.configure('dav', 'https://dav.example.com/root', 'u', 'p',
          folder: '  /Yomihime\\nested/./  ');
      expect(lib.davFolder, 'Yomihime/nested');
      expect(
        lib.resolveDavFolderUri().toString(),
        'https://dav.example.com/root/Yomihime/nested/',
      );

      // Empty dav.folder preserves legacy full URL without duplicating segments.
      lib.configure('dav', 'https://dav.example.com/root/Yomihime', 'u', 'p',
          folder: '');
      expect(lib.davFolder, '');
      expect(
        lib.resolveDavFolderUri().toString(),
        'https://dav.example.com/root/Yomihime/',
      );

      // Clearing dav endpoint clears dav.folder as well.
      lib.setDavFolder('SubDir');
      lib.configure('dav', '', '', '');
      expect(lib.davFolder, '');
    }, skip: !Platform.isWindows);

    test('B09 testDavConnection, syncDav, and detectLegacyDavSync use dav.folder',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      final seen = <String>[];
      var propfindReturned404 = false;

      srv.listen((r) async {
        seen.add('${r.method} ${r.uri.path}');
        if (r.method == 'PROPFIND' && !propfindReturned404) {
          propfindReturned404 = true;
          r.response.statusCode = 404;
        } else if (r.method == 'MKCOL') {
          r.response.statusCode = 201;
        } else if (r.method == 'GET' &&
            r.uri.path.endsWith('/yomihime-embedded.json')) {
          r.response.headers.set('etag', '"v1"');
          r.response.write(jsonEncode(_sampleSnapshot()));
        } else if (r.method == 'PUT') {
          await r.drain<void>();
          r.response.statusCode = 204;
        } else if (r.method == 'HEAD' &&
            r.uri.path.endsWith('/yomihime_sync.tachibk')) {
          r.response.headers.set('etag', '"legacy-1"');
          r.response.statusCode = 200;
        } else {
          r.response.statusCode = 404;
        }
        await r.response.close();
      });

      lib.configure('dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'pw',
          folder: 'Yomihime/win');
      final testMsg = await lib.testDavConnection();
      expect(testMsg, contains('已创建'));
      expect(seen, contains('PROPFIND /dav/Yomihime/win/'));
      expect(seen, contains('MKCOL /dav/Yomihime/'));
      expect(seen, contains('MKCOL /dav/Yomihime/win/'));

      final legacy = await lib.detectLegacyDavSync();
      expect(legacy, isNotNull);
      expect(legacy!['url'],
          'http://127.0.0.1:${srv.port}/dav/Yomihime/win/yomihime_sync.tachibk');

      final stages = <String>[];
      await lib.syncDav(onProgress: (_, stage) => stages.add(stage));
      expect(seen, contains('GET /dav/Yomihime/win/yomihime-embedded.json'));
      expect(seen, contains('PUT /dav/Yomihime/win/yomihime-embedded.json'));
      expect(stages, ['backing up', 'downloading', 'merging', 'uploading', 'done']);
    }, skip: !Platform.isWindows);

    test('B08 dav.showProgress persists and restoreOnly reports progress with zero PUT',
        () async {
      expect(lib.showDavProgress, isTrue);
      lib.setShowDavProgress(false);
      expect(lib.showDavProgress, isFalse);
      expect(lib.option('dav.showProgress'), '0');

      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var puts = 0;
      srv.listen((r) async {
        if (r.method == 'PUT') puts++;
        if (r.method == 'GET') {
          r.response.write(jsonEncode(_sampleSnapshot(title: 'RestoreOnly')));
        } else {
          r.response.statusCode = 204;
        }
        await r.response.close();
      });

      lib.configure('dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'pw');
      final stages = <String>[];
      final count = await lib.syncDav(
        restoreOnly: true,
        onProgress: (_, stage) => stages.add(stage),
      );
      expect(count, 1);
      expect(puts, 0);
      expect(stages, ['backing up', 'downloading', 'merging', 'done']);
    }, skip: !Platform.isWindows);

    test('A08/A09 168h weekly backup and WebDAV run independently on simulated clock',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      var davHits = 0;
      srv.listen((r) async {
        davHits++;
        if (r.method == 'GET') {
          r.response.statusCode = 404;
        } else if (r.method == 'PUT') {
          await r.drain<void>();
          r.response.statusCode = 201;
        }
        await r.response.close();
      });

      var now = DateTime.utc(2026, 6, 1, 9, 0, 0);
      lib.configure('dav', 'http://127.0.0.1:${srv.port}/dav', 'u', 'p');
      lib.setOption('interval.backup', '168');
      lib.setOption('interval.dav', '0');

      // Run 1: backup due, dav disabled -> zero network requests.
      await lib.runTasks(now: () => now);
      expect(davHits, 0);
      final backupsDir = Directory('${dir.path}/backups');
      expect(backupsDir.listSync().whereType<File>().length, 1);
      final runBackup = lib.option('run.backup');
      expect(runBackup, isNotEmpty);

      // Simulate restart with fresh Library instance: not yet due (167h later).
      await lib.host.close();
      lib.dispose();
      lib = Library(dir);
      now = now.add(const Duration(hours: 167));
      await lib.runTasks(now: () => now);
      expect(backupsDir.listSync().whereType<File>().length, 1);
      expect(davHits, 0);

      // Enable dav weekly (168h); backup still not due (167h), dav never ran -> only dav runs.
      lib.setOption('interval.dav', '168');
      await lib.runTasks(now: () => now);
      expect(backupsDir.listSync().whereType<File>().length, 2); // syncDav pre-backup
      expect(davHits, 2); // GET + PUT

      // +1h later (168h since backup, 1h since dav) -> only backup runs, zero new dav hits.
      final hitsBefore = davHits;
      now = now.add(const Duration(hours: 1));
      await lib.runTasks(now: () => now);
      expect(davHits, hitsBefore);
      expect(backupsDir.listSync().whereType<File>().length, 3);
    }, skip: !Platform.isWindows);
  });
}
