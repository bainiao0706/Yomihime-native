import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/library.dart';

class _RedirectClient implements HttpClient {
  _RedirectClient(this.targets, this.inner);
  final Map<String, Uri> targets;
  final HttpClient inner;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    final target = targets[url.host];
    if (target == null) {
      throw StateError('Unexpected remote host in test: ${url.host}');
    }
    final redirected = url.replace(
      scheme: target.scheme,
      host: target.host,
      port: target.port,
    );
    return inner.openUrl(method, redirected);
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

Future<T> _withRedirect<T>(
  Map<String, Uri> targets,
  Future<T> Function() action, {
  int poolSize = 48,
}) async {
  final pool = List<HttpClient>.generate(poolSize, (_) => HttpClient());
  var index = 0;
  try {
    return await HttpOverrides.runZoned(
      action,
      createHttpClient: (_) {
        if (index >= pool.length) {
          throw StateError('Redirect client pool exhausted');
        }
        return _RedirectClient(targets, pool[index++]);
      },
    );
  } finally {
    for (var i = index; i < pool.length; i++) {
      pool[i].close(force: true);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prevOverrides = HttpOverrides.current;

  setUpAll(() {
    HttpOverrides.global = null;
  });

  tearDownAll(() {
    HttpOverrides.global = prevOverrides;
  });

  late Directory dir;
  late Library lib;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wave1_sync_');
    lib = Library(dir);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    await dir.delete(recursive: true);
  });

  int addOnlineBook({String url = '/manga/1', String title = '测试漫画'}) {
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': title,
          'url': url,
          'cover': '',
          'labels': <String>[],
          'chapters': [
            {
              'name': '第 1 话',
              'url': '$url/ch1',
              'ordinal': 0,
              'added': 1,
              'page': 10,
              'total': 10,
              'visited': 100,
              'finished': 1,
              'bookmark': 0,
              'marked': 0,
              'number': 1,
            }
          ],
        }
      ],
    });
    return lib.rows('SELECT id FROM books WHERE url=?', [url]).single['id']
        as int;
  }

  Future<File> makeCbz(String path, int pageCount, {int seed = 0}) async {
    final a = Archive();
    for (var i = 0; i < pageCount; i++) {
      a.addFile(ArchiveFile('$i.png', 2, [seed, i]));
    }
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsBytes(ZipEncoder().encode(a)!);
  }

  test('kTrackerServices, labels, and OAuth URLs cover all 7 services including MangaBaka', () {
    expect(kTrackerServices, [
      'anilist',
      'bangumi',
      'mal',
      'kitsu',
      'mangaupdates',
      'shikimori',
      'mangabaka',
    ]);
    expect(trackerLabel('mangabaka'), 'MangaBaka');
    for (final s in kTrackerServices) {
      final url = trackerOAuthUrl(s);
      expect(url, startsWith('https://'));
      expect(lib.trackerOAuthUrl(s), url);
    }
    expect(() => trackerOAuthUrl('unknown'), throwsA(isA<ArgumentError>()));
  });

  test('updateServiceTrackMeta persists metadata for AniList and non-AniList without altering tracks table', () {
    final id = addOnlineBook();
    var notifications = 0;
    lib.addListener(() => notifications++);

    // AniList
    lib.bindServiceTrack(id, 'anilist', 1001, title: 'Ani Title');
    expect(lib.track(id)?['media'], 1001);
    expect(lib.serviceTrack(id, 'anilist'), {
      'media': 1001,
      'synced': 0,
      'title': 'Ani Title',
      'status': 'reading',
      'score': 0.0,
      'startDate': '',
      'finishDate': '',
      'private': false,
    });

    final beforeAni = notifications;
    lib.updateServiceTrackMeta(
      id,
      'anilist',
      status: 'completed',
      score: 9.5,
      startDate: '2025-01-10',
      finishDate: '2025-06-20',
      private: true,
    );
    expect(notifications, beforeAni + 1);
    expect(lib.option('track.anilist.meta.$id'), isNotEmpty);
    expect(lib.serviceTrack(id, 'anilist'), {
      'media': 1001,
      'synced': 0,
      'title': 'Ani Title',
      'status': 'completed',
      'score': 9.5,
      'startDate': '2025-01-10',
      'finishDate': '2025-06-20',
      'private': true,
    });

    // Unbinding AniList clears track.anilist.meta.<bookId>
    lib.unbindServiceTrack(id, 'anilist');
    expect(lib.serviceTrack(id, 'anilist'), isNull);
    expect(lib.option('track.anilist.meta.$id'), isEmpty);

    // Non-AniList (MangaBaka)
    lib.bindServiceTrack(id, 'mangabaka', 2002, title: 'Baka Title');
    final beforeBaka = notifications;
    lib.updateServiceTrackMeta(
      id,
      'mangabaka',
      status: 'on_hold',
      score: 8.0,
      startDate: '2026-02-01',
      finishDate: '',
      private: true,
    );
    expect(notifications, beforeBaka + 1);
    expect(lib.serviceTrack(id, 'mangabaka'), {
      'media': 2002,
      'synced': 0,
      'title': 'Baka Title',
      'status': 'on_hold',
      'score': 8.0,
      'startDate': '2026-02-01',
      'finishDate': '',
      'private': true,
    });

    // Validation checks
    expect(
      () => lib.updateServiceTrackMeta(id, 'mangabaka', status: 'bogus'),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => lib.updateServiceTrackMeta(id, 'mangabaka', score: -1.0),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => lib.updateServiceTrackMeta(id, 'mangabaka', startDate: '2026/02/01'),
      throwsFormatException,
    );
    expect(
      () => lib.updateServiceTrackMeta(id, 'bangumi', status: 'reading'),
      throwsStateError,
    );
  });

  test('MangaBaka search, push (forward-only + meta), pull (non-regression), and sanitized errors', () async {
    final id = addOnlineBook();
    const secretToken = 'mb-super-secret-token-777';
    lib.setSecret('tracker.mangabaka', secretToken);
    lib.bindServiceTrack(id, 'mangabaka', 555, title: 'Frieren');

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));

    final patchBodies = <Map<String, dynamic>>[];
    var remoteProgress = 4;
    var remoteStatus = 'reading';
    var remoteRating = 8.5;
    var forceStatusCode = 0;

    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (forceStatusCode != 0) {
        req.response.statusCode = forceStatusCode;
        req.response.write('leak $secretToken');
        await req.response.close();
        return;
      }
      if (req.uri.path == '/v1/series/search' && req.method == 'GET') {
        expect(req.uri.queryParameters['q'], 'Frieren');
        expect(req.headers.value('authorization'), 'Bearer $secretToken');
        req.response.write(jsonEncode({
          'data': [
            {'id': 555, 'title': 'Frieren', 'total_chapters': 130}
          ]
        }));
      } else if (req.uri.path == '/v1/my/library/555' && req.method == 'GET') {
        expect(req.headers.value('authorization'), 'Bearer $secretToken');
        req.response.write(jsonEncode({
          'data': {
            'progress_chapter': remoteProgress,
            'state': remoteStatus,
            'rating': remoteRating,
            'is_private': true,
            'start_date': '2025-03-01',
          }
        }));
      } else if (req.uri.path == '/v1/my/library/555' && req.method == 'PATCH') {
        expect(req.headers.value('authorization'), 'Bearer $secretToken');
        final decoded = Map<String, dynamic>.from(jsonDecode(body) as Map);
        patchBodies.add(decoded);
        remoteProgress = decoded['progress_chapter'] as int;
        req.response.write(jsonEncode({
          'data': {'progress_chapter': remoteProgress}
        }));
      }
      await req.response.close();
    });

    await _withRedirect(
      {'api.mangabaka.org': Uri.parse('http://127.0.0.1:${srv.port}')},
      () async {
        final search = await lib.searchTracker('mangabaka', 'Frieren');
        expect(search, [
          {'id': 555, 'title': 'Frieren', 'chapters': 130}
        ]);

        // Push forward-only: remote=4, target=2 -> no PATCH, local synced becomes 4
        expect(await lib.pushServiceTrack(id, 'mangabaka', progress: 2), 4);
        expect(patchBodies, isEmpty);
        expect(lib.serviceTrack(id, 'mangabaka')?['synced'], 4);

        // Update meta & push forward to 10
        lib.updateServiceTrackMeta(
          id,
          'mangabaka',
          status: 'on_hold',
          score: 9.0,
          private: true,
        );
        expect(await lib.pushServiceTrack(id, 'mangabaka', progress: 10), 10);
        expect(patchBodies, hasLength(1));
        expect(patchBodies.single['progress_chapter'], 10);
        expect(patchBodies.single['state'], 'paused');
        expect(patchBodies.single['rating'], 9.0);
        expect(patchBodies.single['is_private'], true);

        // Pull non-regression: remote=6 < local=10 -> synced stays 10, status/score updated
        remoteProgress = 6;
        remoteStatus = 'completed';
        remoteRating = 9.5;
        var notified = 0;
        lib.addListener(() => notified++);
        final pulled = await lib.pullServiceTrack(id, 'mangabaka');
        expect(notified, 1);
        expect(pulled?['synced'], 10);
        expect(pulled?['status'], 'completed');
        expect(pulled?['score'], 9.5);
        expect(pulled?['startDate'], '2025-03-01');

        // Pull advance: remote=15 > local=10 -> synced becomes 15
        remoteProgress = 15;
        final pulled2 = await lib.pullServiceTrack(id, 'mangabaka');
        expect(pulled2?['synced'], 15);

        // Sanitized 401 error never leaks token
        forceStatusCode = 401;
        await expectLater(
          lib.pullServiceTrack(id, 'mangabaka'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('401'), isNot(contains(secretToken))),
            ),
          ),
        );
      },
    );
  });

  test('pullServiceTrack merges non-regressively for AniList and Bangumi', () async {
    final id = addOnlineBook();
    lib.setSecret('ani', 'ani-tok');
    lib.setSecret('tracker.bangumi', 'bgm-tok');
    lib.bindServiceTrack(id, 'anilist', 111);
    lib.bindServiceTrack(id, 'bangumi', 222);

    // Seed local synced higher than remote on AniList to test non-regression.
    lib.db.execute('UPDATE tracks SET synced=12 WHERE book=?', [id]);

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));

    srv.listen((req) async {
      await utf8.decoder.bind(req).join();
      if (req.uri.path == '/') {
        // AniList GraphQL
        req.response.write(jsonEncode({
          'data': {
            'Media': {
              'title': {'native': '进击的巨人'},
              'mediaListEntry': {
                'progress': 7,
                'status': 'PAUSED',
                'score': 8.5,
                'private': true,
                'startedAt': {'year': 2024, 'month': 5, 'day': 3},
                'completedAt': null,
              }
            }
          }
        }));
      } else if (req.uri.path == '/v0/users/-/collections/222') {
        req.response.write(jsonEncode({
          'ep_status': 9,
          'type': 2,
          'rate': 8,
          'private': true,
        }));
      }
      await req.response.close();
    });

    final local = Uri.parse('http://127.0.0.1:${srv.port}');
    await _withRedirect(
      {'graphql.anilist.co': local, 'api.bgm.tv': local},
      () async {
        final ani = await lib.pullServiceTrack(id, 'anilist');
        expect(ani?['synced'], 12); // max(12, 7)
        expect(ani?['status'], 'on_hold');
        expect(ani?['score'], 8.5);
        expect(ani?['private'], true);
        expect(ani?['startDate'], '2024-05-03');
        expect(ani?['title'], '进击的巨人');

        final bgm = await lib.pullServiceTrack(id, 'bangumi');
        expect(bgm?['synced'], 9); // max(0, 9)
        expect(bgm?['status'], 'completed');
        expect(bgm?['score'], 8.0);
        expect(bgm?['private'], true);
      },
    );
  });

  test('KOReader content checksum mode skips basename collision and tolerance skips small advances', () async {
    expect(lib.koChecksumMode, 'filename');
    expect(lib.koTolerance, 0);

    lib.setKoChecksumMode('content');
    expect(lib.koChecksumMode, 'content');
    expect(lib.option('ko.checksum'), 'content');
    expect(() => lib.setKoChecksumMode('invalid'), throwsA(isA<ArgumentError>()));
    lib.setOption('ko.checksum', 'corrupt');
    expect(lib.koChecksumMode, 'filename');

    lib.setKoTolerance(99);
    expect(lib.koTolerance, 50);
    lib.setKoTolerance(-5);
    expect(lib.koTolerance, 0);
    lib.setKoTolerance(3);
    expect(lib.koTolerance, 3);

    // Create two local CBZs with identical basename in different folders (collision in filename mode).
    final fileA = await makeCbz('${dir.path}/folderA/same.cbz', 20, seed: 1);
    final fileB = await makeCbz('${dir.path}/folderB/same.cbz', 20, seed: 2);
    final idA = await lib.importLocal(fileA.path);
    await lib.importLocal(fileB.path);

    final expectedContentMd5 =
        (await md5.bind(fileA.openRead()).first).toString();
    final filenameMd5 = md5.convert(utf8.encode('same.cbz')).toString();
    expect(expectedContentMd5, isNot(filenameMd5));

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));

    final seenPaths = <String>[];
    var remotePage = 4;
    srv.listen((req) async {
      seenPaths.add('${req.method} ${req.uri.path}');
      await utf8.decoder.bind(req).join();
      if (req.method == 'GET') {
        req.response.write(jsonEncode({'progress': '$remotePage'}));
      } else {
        req.response.statusCode = 200;
      }
      await req.response.close();
    });

    lib.configure('ko', 'http://127.0.0.1:${srv.port}', 'reader', 'pass');

    // In filename mode, collision throws.
    lib.setKoChecksumMode('filename');
    await expectLater(
      lib.koSync(lib.chapters(idA).single, push: false),
      throwsStateError,
    );

    // In content mode, skips collision check and uses file content MD5.
    lib.setKoChecksumMode('content');
    // Local page=1, remote=4, diff=3 <= tolerance(3) -> skipped!
    final msgSkipped = await lib.koSync(lib.chapters(idA).single, push: false);
    expect(msgSkipped, '进度差异在容差范围内，已跳过');
    expect(lib.chapters(idA).single['page'], 1);
    expect(seenPaths.last, 'GET /syncs/progress/$expectedContentMd5');

    // Remote=5, diff=4 > tolerance(3): default policy 'ask' refuses without callback,
    // 'keep_local' preserves local, and 'use_remote' (or confirmed 'ask') applies!
    remotePage = 5;
    final msgAskDenied =
        await lib.koSync(lib.chapters(idA).single, push: false);
    expect(msgAskDenied, '已取消同步，保留本机进度');
    expect(lib.chapters(idA).single['page'], 1);

    lib.setKoPolicy('keep_local');
    final msgKeepLocal =
        await lib.koSync(lib.chapters(idA).single, push: false);
    expect(msgKeepLocal, '已按策略保留本机进度');
    expect(lib.chapters(idA).single['page'], 1);

    lib.setKoPolicy('use_remote');
    final msgApplied = await lib.koSync(lib.chapters(idA).single, push: false);
    expect(msgApplied, '已同步到第 5 页');
    expect(lib.chapters(idA).single['page'], 5);

    remotePage = 1;
    await lib.koSync(lib.chapters(idA).single, push: false);
    expect(lib.chapters(idA).single['page'], 5);
    lib.setKoBackwardPolicy('use_remote');
    lib.setKoPercentageTolerance(0.2);
    await lib.koSync(lib.chapters(idA).single, push: false);
    expect(lib.chapters(idA).single['page'], 5);
    lib.setKoPercentageTolerance(0.15);
    await lib.koSync(lib.chapters(idA).single, push: false);
    expect(lib.chapters(idA).single['page'], 1);
    expect(() => lib.setKoPercentageTolerance(double.nan), throwsArgumentError);
    lib.setKoPolicy('disabled');
    remotePage = 10;
    await lib.koSync(lib.chapters(idA).single, push: false);
    expect(lib.chapters(idA).single['page'], 1);
    lib.setKoPercentageTolerance(null);
    expect(lib.koTolerance, 3);
  });

  test('WebDAV syncDav reports progress stages and forceOverwrite skips remote merge while keeping backup & If-Match', () async {
    addOnlineBook(url: '/local/only', title: 'Local Only');

    final remoteSnapshot = {
      'format': 'yomihime/1',
      'books': [
        {
          'source': '99',
          'title': 'Remote Book',
          'url': '/remote/book',
          'cover': '',
          'labels': <String>[],
          'chapters': <Map<String, dynamic>>[],
        }
      ],
    };

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));

    String? putIfMatch;
    Map<String, dynamic>? putPayload;

    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.method == 'GET') {
        req.response.headers.set('etag', '"strong-v1"');
        req.response.write(jsonEncode(remoteSnapshot));
      } else if (req.method == 'PUT') {
        putIfMatch = req.headers.value('if-match');
        putPayload = Map<String, dynamic>.from(jsonDecode(body) as Map);
        req.response.statusCode = 204;
      }
      await req.response.close();
    });

    lib.configure('dav', 'http://127.0.0.1:${srv.port}/dav', 'u', 'p');

    final stages = <(double, String)>[];
    final merged = await lib.syncDav(
      forceOverwrite: true,
      onProgress: (p, stage) => stages.add((p, stage)),
    );

    expect(merged, 0);
    expect(stages.map((e) => e.$1).toList(), [0.1, 0.3, 0.6, 0.85, 1.0]);
    expect(putIfMatch, '"strong-v1"');
    // Remote book was NOT merged into local DB.
    expect(lib.books.map((b) => b['url']).toList(), ['/local/only']);
    // Uploaded payload contains only local book (not remote book).
    expect((putPayload?['books'] as List).map((b) => b['url']).toList(),
        ['/local/only']);
    // Local backup was still created before overwriting.
    final backupDir = Directory('${dir.path}/backups');
    expect(backupDir.existsSync(), isTrue);
    expect(backupDir.listSync().whereType<File>(), isNotEmpty);
  });
}
