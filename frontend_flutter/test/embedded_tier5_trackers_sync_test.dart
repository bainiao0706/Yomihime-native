import 'dart:convert';
import 'dart:io';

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
  int poolSize = 24,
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
    dir = Directory.systemTemp.createTempSync('tier5_trackers_sync_');
    lib = Library(dir);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    await dir.delete(recursive: true);
  });

  int addBook() {
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '测试漫画',
          'url': '/manga/1',
          'cover': '',
          'labels': <String>[],
          'chapters': [
            {
              'name': '第 1 话',
              'url': '/manga/1/ch1',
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
    return lib.books.single['id'] as int;
  }

  test('tracker constants and labels expose all 7 services', () {
    expect(
      kTrackerServices,
      [
        'anilist',
        'bangumi',
        'mal',
        'kitsu',
        'mangaupdates',
        'shikimori',
        'mangabaka',
      ],
    );
    expect(trackerLabel('anilist'), 'AniList');
    expect(trackerLabel('bangumi'), 'Bangumi');
    expect(trackerLabel('mal'), 'MyAnimeList');
    expect(trackerLabel('kitsu'), 'Kitsu');
    expect(trackerLabel('mangaupdates'), 'MangaUpdates');
    expect(trackerLabel('shikimori'), 'Shikimori');
    expect(trackerLabel('mangabaka'), 'MangaBaka');
    expect(trackerLabel('custom'), 'custom');
  });

  test(
      'tracker callback saves only the access token and never treats codes as tokens',
      () {
    expect(
        trackerTokenFromInput('app://auth#access_token=tok%2Ben&expires_in=1'),
        'tok+en');
    expect(trackerTokenFromInput('https://example.org/auth?access_token=abc'),
        'abc');
    expect(() => trackerTokenFromInput('app://auth?code=123'),
        throwsFormatException);
    expect(trackerTokenFromInput(' plain '), 'plain');
    expect(trackerTokenFromInput(''), '');
  });

  test(
      'remote unbind checks authorization, preserves failed bindings and deletes the correct entry',
      () async {
    final id = addBook();
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final target = Uri.parse('http://127.0.0.1:${srv.port}');
    final writes = <String>[];
    var fail = true;
    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.method == 'DELETE') {
        writes.add(req.uri.path);
        req.response.statusCode = fail ? 403 : 204;
      } else if (req.method == 'POST' &&
          req.uri.path == '/v1/lists/series/delete') {
        writes.add(req.uri.path);
        req.response.statusCode = fail ? 403 : 200;
      } else if (req.method == 'POST') {
        final data = jsonDecode(body);
        if (data['query'].contains('DeleteMediaListEntry')) {
          writes.add('ani/${data["variables"]["id"]}');
          req.response
              .write('{"data":{"DeleteMediaListEntry":{"deleted":true}}}');
        } else {
          req.response.write('{"data":{"Media":{"mediaListEntry":{"id":91}}}}');
        }
      } else {
        req.response.write(switch (req.uri.path) {
          '/api/edge/users' => '{"data":[{"id":"21"}]}',
          '/api/edge/library-entries' => '{"data":[{"id":"93"}]}',
          '/api/users/whoami' => '{"id":21}',
          '/api/v2/user_rates' => '[{"id":94}]',
          _ => '{}'
        });
      }
      await req.response.close();
    });
    await _withRedirect({
      for (final host in [
        'api.myanimelist.net',
        'graphql.anilist.co',
        'kitsu.io',
        'api.mangaupdates.com',
        'shikimori.one',
        'api.mangabaka.org'
      ])
        host: target,
    }, () async {
      for (final svc in remoteTrackDeletionServices) {
        lib.setSecret(svc == 'anilist' ? 'ani' : 'tracker.$svc', 'test');
        lib.bindServiceTrack(id, svc, 42);
      }
      Future<void> remove(String svc, {bool unlocked = true, int media = 42}) =>
          lib.deleteRemoteTrackAndUnbind(id, svc,
              expectedMedia: media, authorized: () => unlocked);
      await expectLater(remove('mal', unlocked: false), throwsStateError);
      await expectLater(remove('mal', media: 43), throwsStateError);
      expect(writes, isEmpty);
      await expectLater(remove('mal'), throwsStateError);
      expect(lib.serviceTrack(id, 'mal')?['media'], 42);
      fail = false;
      writes.clear();
      for (final svc in remoteTrackDeletionServices) {
        await remove(svc);
        expect(lib.serviceTrack(id, svc), isNull);
      }
      expect(
          writes,
          unorderedEquals([
            'ani/91',
            '/v2/manga/42/my_list_status',
            '/api/edge/library-entries/93',
            '/v1/lists/series/delete',
            '/api/v2/user_rates/94',
            '/v1/my/library/42'
          ]));
    });
  });

  test(
      'bindServiceTrack / serviceTrack / unbindServiceTrack persistence and AniList delegation',
      () {
    final id = addBook();

    // AniList delegates to tracks table.
    lib.bindServiceTrack(id, 'anilist', 777, title: 'Ignored For Table');
    expect(lib.track(id)?['media'], 777);
    expect(lib.serviceTrack(id, 'anilist'), {
      'media': 777,
      'synced': 0,
      'title': 'Ignored For Table',
      'status': 'reading',
      'score': 0.0,
      'startDate': '',
      'finishDate': '',
      'private': false,
    });
    lib.db.execute('UPDATE tracks SET synced=5 WHERE book=?', [id]);
    expect(lib.serviceTrack(id, 'anilist')?['synced'], 5);
    lib.unbindServiceTrack(id, 'anilist');
    expect(lib.track(id), isNull);
    expect(lib.serviceTrack(id, 'anilist'), isNull);

    // Non-AniList trackers store JSON in options under track.<service>.<bookId>.
    for (final (idx, service) in kTrackerServices
        .where((s) => s != 'anilist')
        .indexed) {
      final mediaId = 1000 + idx;
      lib.bindServiceTrack(id, service, mediaId, title: 'Title $service');
      expect(lib.serviceTrack(id, service), {
        'media': mediaId,
        'synced': 0,
        'title': 'Title $service',
        'status': 'reading',
        'score': 0.0,
        'startDate': '',
        'finishDate': '',
        'private': false,
      });
      final raw = lib.option('track.$service.$id');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['media'], mediaId);
      expect(decoded['synced'], 0);
      expect(decoded['title'], 'Title $service');
      // Rebinding same mediaId preserves synced and updates/preserves title.
      lib.setOption(
        'track.$service.$id',
        jsonEncode({'media': mediaId, 'synced': 3, 'title': 'Title $service'}),
      );
      lib.bindServiceTrack(id, service, mediaId);
      expect(lib.serviceTrack(id, service), {
        'media': mediaId,
        'synced': 3,
        'title': 'Title $service',
        'status': 'reading',
        'score': 0.0,
        'startDate': '',
        'finishDate': '',
        'private': false,
      });
      // Changing mediaId resets synced to 0.
      lib.bindServiceTrack(id, service, mediaId + 100, title: 'New $service');
      expect(lib.serviceTrack(id, service), {
        'media': mediaId + 100,
        'synced': 0,
        'title': 'New $service',
        'status': 'reading',
        'score': 0.0,
        'startDate': '',
        'finishDate': '',
        'private': false,
      });
      lib.unbindServiceTrack(id, service);
      expect(lib.serviceTrack(id, service), isNull);
      expect(lib.option('track.$service.$id'), isEmpty);
    }

    expect(
      () => lib.bindServiceTrack(id, 'unknown', 1),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => lib.serviceTrack(id, 'unknown'),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => lib.unbindServiceTrack(id, 'unknown'),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => lib.bindServiceTrack(id, 'bangumi', 0),
      throwsFormatException,
    );
  });

  test('koPolicy validates and persists values with safe fallback', () {
    expect(lib.koPolicy, 'ask');
    lib.setKoPolicy('keep_local');
    expect(lib.koPolicy, 'keep_local');
    expect(lib.option('ko.policy'), 'keep_local');
    lib.setKoPolicy('use_remote');
    expect(lib.koPolicy, 'use_remote');
    lib.setKoPolicy('ask');
    expect(lib.koPolicy, 'ask');
    expect(() => lib.setKoPolicy('invalid'), throwsA(isA<ArgumentError>()));
    lib.setOption('ko.policy', 'corrupted');
    expect(lib.koPolicy, 'ask');
  });

  test('testDavConnection handles 207, 404->MKCOL 201, and sanitized 401/403', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));

    final methods = <String>[];
    var propfindStatus = 207;
    var mkcolStatus = 201;
    const secretPassword = 'super-secret-dav-password-xyz';

    srv.listen((req) async {
      methods.add(req.method);
      if (req.method == 'PROPFIND') {
        expect(req.headers.value('depth'), '0');
        expect(req.uri.path, '/dav/');
        expect(req.headers.value('authorization'), startsWith('Basic '));
        req.response.statusCode = propfindStatus;
      } else if (req.method == 'MKCOL') {
        expect(req.uri.path, '/dav/');
        req.response.statusCode = mkcolStatus;
      }
      await req.response.close();
    });

    lib.configure(
      'dav',
      'http://127.0.0.1:${srv.port}/dav',
      'reader',
      secretPassword,
    );

    expect(await lib.testDavConnection(), 'WebDAV 连接正常（HTTP 207）');
    expect(methods, ['PROPFIND']);

    methods.clear();
    propfindStatus = 404;
    expect(await lib.testDavConnection(), '已创建 WebDAV 目录并验证连接');
    expect(methods, ['PROPFIND', 'MKCOL']);

    methods.clear();
    propfindStatus = 404;
    await expectLater(
      lib.testDavConnection(createMissingDir: false),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('404'), isNot(contains(secretPassword))),
        ),
      ),
    );
    expect(methods, ['PROPFIND']);

    propfindStatus = 401;
    await expectLater(
      lib.testDavConnection(),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('401'), isNot(contains(secretPassword))),
        ),
      ),
    );

    propfindStatus = 404;
    mkcolStatus = 403;
    await expectLater(
      lib.testDavConnection(),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('403'), isNot(contains(secretPassword))),
        ),
      ),
    );
  });

  test('Bangumi search and push handle POST/PATCH and never regress', () async {
    final id = addBook();
    const secretToken = 'bgm-secret-token-123';
    lib.setSecret('tracker.bangumi', secretToken);
    lib.bindServiceTrack(id, 'bangumi', 101, title: 'BGM');

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final writes = <(String, String)>[];
    var remoteStatus = 404;
    var remoteEp = 0;

    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.uri.path == '/v0/search/subjects' && req.method == 'POST') {
        final json = jsonDecode(body) as Map;
        expect(json['keyword'], 'Yotsuba');
        expect((json['filter'] as Map)['type'], [1]);
        expect(req.headers.value('authorization'), 'Bearer $secretToken');
        req.response.write(jsonEncode({
          'data': [
            {
              'id': 101,
              'name': 'Yotsuba&!',
              'name_cn': '四叶妹妹！',
              'total_episodes': 110,
            }
          ]
        }));
      } else if (req.uri.path == '/v0/users/-/collections/101') {
        expect(req.headers.value('authorization'), 'Bearer $secretToken');
        if (req.method == 'GET') {
          req.response.statusCode = remoteStatus;
          if (remoteStatus == 200) {
            req.response.write(jsonEncode({'ep_status': remoteEp}));
          }
        } else {
          writes.add((req.method, body));
          req.response.statusCode = 204;
        }
      }
      await req.response.close();
    });

    await _withRedirect(
      {'api.bgm.tv': Uri.parse('http://127.0.0.1:${srv.port}')},
      () async {
        expect(await lib.searchTracker('bangumi', '   '), isEmpty);
        final results = await lib.searchTracker('bangumi', 'Yotsuba');
        expect(results, [
          {'id': 101, 'title': '四叶妹妹！', 'chapters': 110}
        ]);

        // Create collection when 404.
        expect(await lib.pushServiceTrack(id, 'bangumi', progress: 3), 3);
        expect(lib.serviceTrack(id, 'bangumi')?['synced'], 3);
        expect(writes.single.$1, 'POST');
        expect(jsonDecode(writes.single.$2), {'type': 3, 'ep_status': 3});

        // Never regress when remote >= target.
        remoteStatus = 200;
        remoteEp = 8;
        expect(await lib.pushServiceTrack(id, 'bangumi', progress: 5), 8);
        expect(lib.serviceTrack(id, 'bangumi')?['synced'], 8);
        expect(writes, hasLength(1));

        // Update existing collection with PATCH.
        expect(await lib.pushServiceTrack(id, 'bangumi', progress: 12), 12);
        expect(lib.serviceTrack(id, 'bangumi')?['synced'], 12);
        expect(writes.last.$1, 'PATCH');
        expect(jsonDecode(writes.last.$2), {'ep_status': 12});
      },
    );
  });

  test('MAL search supports Bearer and X-MAL-CLIENT-ID fallback, push never regresses', () async {
    final id = addBook();
    const secretToken = 'mal-secret-token-456';
    const clientId = 'mal-client-id-789';
    lib.bindServiceTrack(id, 'mal', 202, title: 'MAL');

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    var sawClientId = false;
    var sawBearer = false;
    var remoteRead = 6;
    var patchCount = 0;

    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.uri.path == '/v2/manga' && req.method == 'GET') {
        expect(req.uri.queryParameters['q'], 'Berserk');
        expect(req.uri.queryParameters['limit'], '10');
        expect(req.uri.queryParameters['fields'], 'num_chapters');
        if (req.headers.value('x-mal-client-id') == clientId) {
          sawClientId = true;
        }
        if (req.headers.value('authorization') == 'Bearer $secretToken') {
          sawBearer = true;
        }
        req.response.write(jsonEncode({
          'data': [
            {
              'node': {'id': 202, 'title': 'Berserk', 'num_chapters': 375}
            }
          ]
        }));
      } else if (req.uri.path == '/v2/manga/202' && req.method == 'GET') {
        expect(req.headers.value('authorization'), 'Bearer $secretToken');
        req.response.write(jsonEncode({
          'my_list_status': {'num_chapters_read': remoteRead}
        }));
      } else if (req.uri.path == '/v2/manga/202/my_list_status' &&
          req.method == 'PATCH') {
        patchCount++;
        expect(req.headers.value('authorization'), 'Bearer $secretToken');
        expect(body, 'num_chapters_read=9');
        req.response.write(jsonEncode({'num_chapters_read': 9}));
      }
      await req.response.close();
    });

    await _withRedirect(
      {'api.myanimelist.net': Uri.parse('http://127.0.0.1:${srv.port}')},
      () async {
        // Fallback to X-MAL-CLIENT-ID when token empty.
        lib.setSecret('tracker.mal.client_id', clientId);
        final r1 = await lib.searchTracker('mal', 'Berserk');
        expect(r1, [
          {'id': 202, 'title': 'Berserk', 'chapters': 375}
        ]);
        expect(sawClientId, isTrue);

        // Switch to Bearer token.
        lib.setSecret('tracker.mal', secretToken);
        await lib.searchTracker('mal', 'Berserk');
        expect(sawBearer, isTrue);

        expect(await lib.pushServiceTrack(id, 'mal', progress: 3), 6);
        expect(patchCount, 0);
        expect(lib.serviceTrack(id, 'mal')?['synced'], 6);

        expect(await lib.pushServiceTrack(id, 'mal', progress: 9), 9);
        expect(patchCount, 1);
        expect(lib.serviceTrack(id, 'mal')?['synced'], 9);
      },
    );
  });

  test('Kitsu, MangaUpdates, and Shikimori search and push forward only', () async {
    final id = addBook();
    lib.setSecret('tracker.kitsu', 'kitsu-tok');
    lib.setSecret('tracker.mangaupdates', 'mu-tok');
    lib.setSecret('tracker.shikimori', 'shiki-tok');
    lib.bindServiceTrack(id, 'kitsu', 303, title: 'K');
    lib.bindServiceTrack(id, 'mangaupdates', 404, title: 'MU');
    lib.bindServiceTrack(id, 'shikimori', 505, title: 'SH');

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final events = <String>[];

    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      final path = req.uri.path;
      if (path == '/api/edge/manga') {
        expect(req.uri.queryParameters['filter[text]'], 'Monster');
        req.response.write(jsonEncode({
          'data': [
            {
              'id': '303',
              'attributes': {'canonicalTitle': 'Monster', 'chapterCount': 162}
            }
          ]
        }));
      } else if (path == '/api/edge/users') {
        req.response.write(jsonEncode({
          'data': [
            {'id': '99'}
          ]
        }));
      } else if (path == '/api/edge/library-entries' && req.method == 'GET') {
        req.response.write(jsonEncode({
          'data': [
            {
              'id': '88',
              'attributes': {'progress': 4}
            }
          ]
        }));
      } else if (path == '/api/edge/library-entries/88' &&
          req.method == 'PATCH') {
        events.add('kitsu:PATCH:$body');
        req.response.write(jsonEncode({
          'data': {
            'id': '88',
            'attributes': {'progress': 7}
          }
        }));
      } else if (path == '/v1/series/search' && req.method == 'POST') {
        expect(jsonDecode(body)['search'], 'Pluto');
        req.response.write(jsonEncode({
          'results': [
            {
              'record': {
                'series_id': 404,
                'title': 'Pluto',
                'latest_chapter': 65,
              }
            }
          ]
        }));
      } else if (path == '/v1/lists/series/404' && req.method == 'GET') {
        req.response.write(jsonEncode({
          'status': {'chapter': 2}
        }));
      } else if (path == '/v1/lists/series/update' && req.method == 'POST') {
        events.add('mu:UPDATE:$body');
        req.response.write(jsonEncode({'status': 'success'}));
      } else if (path == '/api/mangas' && req.method == 'GET') {
        expect(req.headers.value('user-agent'), 'Yomihime');
        expect(req.uri.queryParameters['search'], 'Akira');
        req.response.write(jsonEncode([
          {'id': 505, 'name': 'Akira', 'chapters': 120}
        ]));
      } else if (path == '/api/users/whoami' && req.method == 'GET') {
        expect(req.headers.value('user-agent'), 'Yomihime');
        req.response.write(jsonEncode({'id': 77}));
      } else if (path == '/api/v2/user_rates' && req.method == 'GET') {
        req.response.write(jsonEncode([]));
      } else if (path == '/api/v2/user_rates' && req.method == 'POST') {
        events.add('shiki:POST:$body');
        req.response.write(jsonEncode({'id': 1, 'chapters': 5}));
      }
      await req.response.close();
    });

    final local = Uri.parse('http://127.0.0.1:${srv.port}');
    await _withRedirect(
      {
        'kitsu.io': local,
        'api.mangaupdates.com': local,
        'shikimori.one': local,
      },
      () async {
        expect(await lib.searchTracker('kitsu', 'Monster'), [
          {'id': 303, 'title': 'Monster', 'chapters': 162}
        ]);
        expect(await lib.pushServiceTrack(id, 'kitsu', progress: 2), 4);
        expect(events, isEmpty);
        expect(await lib.pushServiceTrack(id, 'kitsu', progress: 7), 7);
        expect(lib.serviceTrack(id, 'kitsu')?['synced'], 7);

        expect(await lib.searchTracker('mangaupdates', 'Pluto'), [
          {'id': 404, 'title': 'Pluto', 'chapters': 65}
        ]);
        expect(await lib.pushServiceTrack(id, 'mangaupdates', progress: 1), 2);
        expect(await lib.pushServiceTrack(id, 'mangaupdates', progress: 6), 6);
        expect(lib.serviceTrack(id, 'mangaupdates')?['synced'], 6);

        expect(await lib.searchTracker('shikimori', 'Akira'), [
          {'id': 505, 'title': 'Akira', 'chapters': 120}
        ]);
        expect(await lib.pushServiceTrack(id, 'shikimori', progress: 5), 5);
        expect(lib.serviceTrack(id, 'shikimori')?['synced'], 5);
      },
    );

    expect(events, hasLength(3));
    expect(events[0], startsWith('kitsu:PATCH:'));
    expect(events[1], startsWith('mu:UPDATE:'));
    expect(events[2], startsWith('shiki:POST:'));
  });

  test('tracker 401/429/404 errors are sanitized without leaking tokens or updating synced', () async {
    final id = addBook();
    const secretToken = 'very-sensitive-tracker-secret-999';
    lib.setSecret('tracker.bangumi', secretToken);
    lib.bindServiceTrack(id, 'bangumi', 606, title: 'Err');

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    var statusCode = 401;

    srv.listen((req) async {
      req.response.statusCode = statusCode;
      if (statusCode == 429) {
        req.response.headers.set('retry-after', '30');
      }
      req.response.write('echo $secretToken');
      await req.response.close();
    });

    await _withRedirect(
      {'api.bgm.tv': Uri.parse('http://127.0.0.1:${srv.port}')},
      () async {
        statusCode = 401;
        await expectLater(
          lib.pushServiceTrack(id, 'bangumi', progress: 4),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('401'), isNot(contains(secretToken))),
            ),
          ),
        );
        expect(lib.serviceTrack(id, 'bangumi')?['synced'], 0);

        statusCode = 429;
        await expectLater(
          lib.searchTracker('bangumi', 'test'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('429'),
                contains('30'),
                isNot(contains(secretToken)),
              ),
            ),
          ),
        );

        statusCode = 404;
        await expectLater(
          lib.searchTracker('bangumi', 'test'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('404'), isNot(contains(secretToken))),
            ),
          ),
        );
      },
    );
  });
}
