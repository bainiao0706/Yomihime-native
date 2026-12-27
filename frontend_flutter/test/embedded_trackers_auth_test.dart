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
    return inner.openUrl(
      method,
      url.replace(scheme: target.scheme, host: target.host, port: target.port),
    );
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
      createHttpClient: (_) => _RedirectClient(targets, pool[index++]),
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
    dir = Directory.systemTemp.createTempSync('embedded_trackers_auth_');
    lib = Library(dir);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });

  int addBook() {
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': 'Auth Test Manga',
          'url': '/auth/1',
          'cover': '',
          'labels': <String>[],
          'chapters': [
            {
              'name': 'Ch 1',
              'url': '/auth/1/ch1',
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

  test('B12/B05 capability matrix matches all 7 platforms accurately', () {
    for (final svc in kTrackerServices) {
      final caps = trackerCapabilities(svc);
      expect(caps.service, svc);
      expect(caps.scoreOptions().first.value, 0.0);
    }
    expect(trackerCapabilities('bangumi').supportsRemoteDeletion, isFalse);
    expect(remoteTrackDeletionServices.contains('bangumi'), isFalse);
    expect(trackerCapabilities('mangaupdates').supportsRemoteDeletion, isTrue);
    expect(remoteTrackDeletionServices.contains('mangaupdates'), isTrue);
    expect(trackerCapabilities('mangabaka').supportsDecimalChapters, isTrue);
    expect(trackerCapabilities('anilist').supportsDecimalChapters, isFalse);
    expect(trackerCapabilities('mal').supportsPrivateTracking, isFalse);
    expect(trackerCapabilities('bangumi').supportsReadingDates, isFalse);
    expect(trackerCapabilities('mangaupdates').supportsScore, isFalse);
    expect(trackerCapabilities('kitsu').supportsPasswordLogin, isTrue);
    expect(trackerCapabilities('mangaupdates').supportsPasswordLogin, isTrue);
    expect(trackerCapabilities('anilist').supportsPasswordLogin, isFalse);
    expect(trackerCapabilities('bangumi').supportsPasswordLogin, isFalse);

    // Kitsu 0-5 star scale maps cleanly to/from internal 0-10.
    final kitsu = trackerCapabilities('kitsu');
    expect(kitsu.scoreOptions().length, 11); // unscored + 0.5..5.0
    expect(kitsu.formatScore(0), '未评分');
    expect(kitsu.formatScore(9.0), '4.5 ★');
    expect(kitsu.formatScore(10.0), '5 ★');
  });

  test('B03 parseTrackerChapterProgress accepts 0, decimals on MangaBaka, rejects fractions on int-only', () {
    expect(parseTrackerChapterProgress('anilist', '0'), 0.0);
    expect(parseTrackerChapterProgress('anilist', '12'), 12.0);
    expect(parseTrackerChapterProgress('mangabaka', '0'), 0.0);
    expect(parseTrackerChapterProgress('mangabaka', '12.5'), 12.5);
    expect(() => parseTrackerChapterProgress('anilist', '12.5'),
        throwsFormatException);
    expect(() => parseTrackerChapterProgress('bangumi', '3.2'),
        throwsFormatException);
    expect(() => parseTrackerChapterProgress('mal', '-1'),
        throwsFormatException);
    expect(() => parseTrackerChapterProgress('mangabaka', 'abc'),
        throwsFormatException);
  });

  test('A02/A03 OAuth state validation, PKCE, and auth code exchange without leaking secrets', () async {
    final redirect = Uri.parse('http://127.0.0.1:43821/oauth/mal/callback');
    final state = generateOAuthState();
    final pkce = generatePkcePair();
    expect(state.length, greaterThanOrEqualTo(24));
    expect(pkce.verifier, isNotEmpty);
    expect(pkce.challenge, isNot(pkce.verifier));

    expect(
      isTrackerOAuthCallback(
          'http://127.0.0.1:43821/oauth/mal/callback?code=abc&state=$state',
          redirect),
      isTrue,
    );
    expect(
      isTrackerOAuthCallback(
          'https://evil.example/oauth/mal/callback?code=abc&state=$state',
          redirect),
      isFalse,
    );

    final ok = parseOAuthCallback(
      'http://127.0.0.1:43821/oauth/mal/callback?code=secret_code_1&state=$state',
      expectedRedirect: redirect,
      expectedState: state,
    );
    expect(ok.code, 'secret_code_1');
    expect(ok.error, isNull);

    // State mismatch must reject and NEVER echo code/token/url.
    Object? stateErr;
    try {
      parseOAuthCallback(
        'http://127.0.0.1:43821/oauth/mal/callback?code=LEAK_CODE_99&state=wrong',
        expectedRedirect: redirect,
        expectedState: state,
      );
    } catch (e) {
      stateErr = e;
    }
    expect(stateErr, isA<FormatException>());
    expect(stateErr.toString(), isNot(contains('LEAK_CODE_99')));

    // Error param with stripped characters (e.g. spaces) must NOT throw RangeError.
    final errCb = parseOAuthCallback(
      'http://127.0.0.1:43821/oauth/mal/callback?error=access%20denied%21&state=$state',
      expectedRedirect: redirect,
      expectedState: state,
    );
    expect(errCb.error, 'accessdenied');

    // Auth code exchange: success & 400 expired/rejected.
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final target = Uri.parse('http://127.0.0.1:${srv.port}');
    var fail = false;
    String? seenBody;
    srv.listen((req) async {
      seenBody = await utf8.decoder.bind(req).join();
      if (fail) {
        req.response.statusCode = 400;
        req.response.write('{"error":"invalid_grant"}');
      } else {
        req.response.statusCode = 200;
        req.response.write('{"access_token":"mal_tok_123"}');
      }
      await req.response.close();
    });

    await _withRedirect({'myanimelist.net': target}, () async {
      final token = await lib.exchangeTrackerAuthCode(
        'mal',
        code: 'code_ok',
        clientId: 'my_client_id',
        redirectUri: redirect,
        codeVerifier: pkce.verifier,
      );
      expect(token, 'mal_tok_123');
      expect(seenBody, contains('code_verifier=${pkce.verifier}'));
      expect(lib.secret('tracker.mal'), 'mal_tok_123');

      lib.setSecret('tracker.mal', 'previous');
      await expectLater(
          lib.exchangeTrackerAuthCode('mal',
              code: 'locked',
              clientId: 'my_client_id',
              redirectUri: redirect,
              codeVerifier: pkce.verifier,
              stillAuthorized: () => false),
          throwsStateError);
      expect(lib.secret('tracker.mal'), 'previous');
      lib.setSecret('tracker.mal', token);

      fail = true;
      Object? err;
      try {
        await lib.exchangeTrackerAuthCode(
          'mal',
          code: 'SUPER_SECRET_CODE',
          clientId: 'my_client_id',
          redirectUri: redirect,
          codeVerifier: pkce.verifier,
        );
      } catch (e) {
        err = e;
      }
      expect(err, isA<StateError>());
      expect(err.toString(), isNot(contains('SUPER_SECRET_CODE')));
    });
  }, skip: !Platform.isWindows);

  test('A04 password login supported ONLY on Kitsu and MangaUpdates without storing plaintext password', () async {
    await expectLater(
      lib.loginTrackerWithPassword('anilist', username: 'u', password: 'p'),
      throwsUnsupportedError,
    );
    await expectLater(
      lib.loginTrackerWithPassword('bangumi', username: 'u', password: 'p'),
      throwsUnsupportedError,
    );

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final target = Uri.parse('http://127.0.0.1:${srv.port}');
    srv.listen((req) async {
      await utf8.decoder.bind(req).join();
      if (req.uri.path == '/api/oauth/token') {
        req.response.write('{"access_token":"kitsu_access_abc"}');
      } else if (req.uri.path == '/v1/account/login') {
        req.response.write(
            '{"context":{"session_token":"mu_sess_xyz","username":"mu_reader"}}');
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });

    await _withRedirect({
      'kitsu.io': target,
      'api.mangaupdates.com': target,
    }, () async {
      const secretPw = 'MyPlaintextPass!999';
      expect(
        await lib.loginTrackerWithPassword('kitsu',
            username: 'kuser', password: secretPw),
        'kuser',
      );
      expect(lib.secret('tracker.kitsu'), 'kitsu_access_abc');
      expect(lib.option('secret.tracker.kitsu'), isNot(contains(secretPw)));
      expect(lib.option('tracker.account.kitsu'), isNot(contains(secretPw)));

      expect(
        await lib.loginTrackerWithPassword('mangaupdates',
            username: 'muser', password: secretPw),
        'mu_reader',
      );
      expect(lib.secret('tracker.mangaupdates'), 'mu_sess_xyz');
      expect(
          lib.option('secret.tracker.mangaupdates'), isNot(contains(secretPw)));
      expect(lib.trackerAccountStatus('mangaupdates')['state'], 'loggedIn');
      expect(lib.trackerAccountStatus('mangaupdates')['username'], 'mu_reader');
    });
  }, skip: !Platform.isWindows);

  test('B01 verifyTrackerAccount distinguishes loggedIn/expired/unconfigured and logout preserves bindings', () async {
    final id = addBook();
    lib.bindServiceTrack(id, 'bangumi', 101, title: 'BGM Work');
    expect(lib.trackerAccountStatus('bangumi')['state'], 'unconfigured');

    lib.setSecret('tracker.bangumi', 'bgm_tok');
    expect(lib.trackerAccountStatus('bangumi')['state'], 'unverified');

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final target = Uri.parse('http://127.0.0.1:${srv.port}');
    var status = 200;
    srv.listen((req) async {
      req.response.statusCode = status;
      if (status == 200) {
        req.response.write('{"username":"bainiao_bgm"}');
      }
      await req.response.close();
    });

    await _withRedirect({'api.bgm.tv': target}, () async {
      final ok = await lib.verifyTrackerAccount('bangumi');
      expect(ok['state'], 'loggedIn');
      expect(ok['username'], 'bainiao_bgm');

      status = 401;
      final expired = await lib.verifyTrackerAccount('bangumi');
      expect(expired['state'], 'expired');

      lib.logoutTracker('bangumi');
      expect(lib.trackerAccountStatus('bangumi')['state'], 'unconfigured');
      expect(lib.secret('tracker.bangumi'), '');
      // Book binding MUST be preserved!
      expect(lib.serviceTrack(id, 'bangumi')?['media'], 101);
    });
  }, skip: !Platform.isWindows);

  test('B03/B04 editServiceTrack supports decimal MangaBaka, independent meta edit, rollback guard, and failure safety', () async {
    final id = addBook();
    lib.setSecret('tracker.mangabaka', 'mb_tok');
    lib.bindServiceTrack(id, 'mangabaka', 777, title: 'Dec Manga');

    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final target = Uri.parse('http://127.0.0.1:${srv.port}');
    var remoteCh = 12.5;
    var failWrite = false;
    Map<String, dynamic>? lastWrite;
    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.method == 'GET') {
        req.response.write(jsonEncode({
          'data': {'progress_chapter': remoteCh, 'state': 'reading'}
        }));
      } else {
        if (failWrite) {
          req.response.statusCode = 500;
        } else {
          lastWrite = jsonDecode(body) as Map<String, dynamic>;
          remoteCh = (lastWrite!['progress_chapter'] as num).toDouble();
          req.response.write(jsonEncode({
            'data': {'progress_chapter': remoteCh, 'state': lastWrite!['state']}
          }));
        }
      }
      await req.response.close();
    });

    await _withRedirect({'api.mangabaka.org': target}, () async {
      // Pull preserves decimal 12.5 without truncating.
      await lib.pullServiceTrack(id, 'mangabaka');
      expect(lib.serviceTrackProgress(id, 'mangabaka'), 12.5);
      expect(lib.serviceTrack(id, 'mangabaka')?['synced'], 12);

      // Local metadata save & same-media rebind MUST preserve decimal 12.5.
      lib.updateServiceTrackMeta(id, 'mangabaka', status: 'reading');
      expect(lib.serviceTrackProgress(id, 'mangabaka'), 12.5);
      lib.bindServiceTrack(id, 'mangabaka', 777, title: 'Dec Manga Updated');
      expect(lib.serviceTrackProgress(id, 'mangabaka'), 12.5);

      // Rollback without explicit confirmation must throw and NOT write.
      await expectLater(
        lib.editServiceTrack(id, 'mangabaka', progress: 5.0),
        throwsStateError,
      );
      expect(lastWrite, isNull);

      // Independent metadata update without changing progress.
      final kept = await lib.editServiceTrack(
        id,
        'mangabaka',
        status: 'on_hold',
        score: 8.5,
      );
      expect(kept, 12.5);
      expect(lastWrite!['progress_chapter'], 12.5);
      expect(lastWrite!['state'], 'paused');
      expect(lastWrite!['rating'], 8.5);

      // Failure does NOT update local state.
      failWrite = true;
      await expectLater(
        lib.editServiceTrack(id, 'mangabaka',
            progress: 14.5, status: 'completed'),
        throwsStateError,
      );
      expect(lib.serviceTrackProgress(id, 'mangabaka'), 12.5);
      expect(lib.serviceTrack(id, 'mangabaka')?['status'], 'on_hold');

      // Confirmed rollback succeeds and persists 0.
      failWrite = false;
      final rolled = await lib.editServiceTrack(
        id,
        'mangabaka',
        progress: 0,
        allowRollback: true,
      );
      expect(rolled, 0.0);
      expect(lib.serviceTrackProgress(id, 'mangabaka'), 0.0);
    });
  }, skip: !Platform.isWindows);
}
