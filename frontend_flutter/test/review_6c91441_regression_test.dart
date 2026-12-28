import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

class _FakeBackupHost extends ExtensionHost {
  _FakeBackupHost(
    super.home, {
    required this.onReadBackup,
    this.onWriteBackup,
  });

  final Future<JsonMap> Function(String path) onReadBackup;
  final Future<int> Function(String path, JsonMap snapshot)? onWriteBackup;

  @override
  Future<JsonMap> readBackup(String path) => onReadBackup(path);

  @override
  Future<int> writeBackup(String path, JsonMap snapshot) async {
    final handler = onWriteBackup;
    if (handler != null) return handler(path, snapshot);
    return super.writeBackup(path, snapshot);
  }

  @override
  Future<void> close() async {}
}

class _RedirectHttpOverrides extends HttpOverrides {
  _RedirectHttpOverrides(this.portByHost);

  final Map<String, int> portByHost;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final inner = super.createHttpClient(context);
    return _RedirectHttpClient(inner, portByHost);
  }
}

class _RedirectHttpClient implements HttpClient {
  _RedirectHttpClient(this._inner, this._portByHost);

  final HttpClient _inner;
  final Map<String, int> _portByHost;

  Uri _rewrite(Uri uri) {
    final port = _portByHost[uri.host];
    if (port == null) return uri;
    return uri.replace(scheme: 'http', host: '127.0.0.1', port: port);
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _inner.openUrl(method, _rewrite(url));

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;

  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;

  @override
  Duration get idleTimeout => _inner.idleTimeout;

  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;

  @override
  bool get autoUncompress => _inner.autoUncompress;

  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;

  @override
  String? get userAgent => _inner.userAgent;

  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  void close({bool force = false}) => _inner.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected HttpClient call: ${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prevOverrides = HttpOverrides.current;

  setUpAll(() => HttpOverrides.global = null);
  tearDownAll(() => HttpOverrides.global = prevOverrides);

  late Directory root;
  late Library lib;

  setUp(() {
    root = Directory.systemTemp.createTempSync('review_6c91441_reg_');
    lib = Library(root);
  });

  tearDown(() async {
    HttpOverrides.global = null;
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('review_6c91441 regressions & A02/A03 invariants', () {
    test('binding without metadata must remain progress only', () async {
      final backupPayload = <String, dynamic>{
        'total': 1,
        'format': 'tachibk',
        'books': [
          {
            'source': '42',
            'url': '/manga/progress-only',
            'title': '仅进度绑定漫画',
            'cover': '',
            'labels': <String>[],
            'tracking': [
              {
                'syncId': 2,
                'service': 'anilist',
                'hasMeta': false,
                'mediaId': 2001,
                'title': '',
                'lastChapterRead': 0.5,
                'status': 0,
                'score': 0.0,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 11,
                'service': 'mangabaka',
                'hasMeta': false,
                'mediaId': 2002,
                'title': 'Progress Only MB',
                'lastChapterRead': 7.75,
                'status': 0,
                'score': 0.0,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 1,
                'service': 'mal',
                'hasMeta': false,
                'mediaId': 2003,
                'title': '',
                'lastChapterRead': 4.0,
                'status': 0,
              },
            ],
            'chapters': <JsonMap>[],
          },
        ],
      };

      lib.dispose();
      lib = Library(
        root,
        host: _FakeBackupHost(root, onReadBackup: (_) async => backupPayload),
      );

      final result = await lib.importBackupDetailed('dummy.tachibk');
      expect(result['added'], 1);
      expect(result['tracksRestored'], 3);

      final bookId = lib.books.single['id'] as int;
      expect(lib.serviceTrack(bookId, 'anilist')!['synced'], 0);
      expect(lib.serviceTrackProgress(bookId, 'anilist'), closeTo(0.5, 1e-6));
      expect(lib.serviceTrack(bookId, 'mangabaka')!['synced'], 7);
      expect(
          lib.serviceTrackProgress(bookId, 'mangabaka'), closeTo(7.75, 1e-6));
      expect(lib.serviceTrack(bookId, 'mal')!['synced'], 4);

      final rawAniMeta = lib.option('track.anilist.meta.$bookId');
      if (rawAniMeta.isNotEmpty) {
        final decoded = jsonDecode(rawAniMeta) as Map<String, dynamic>;
        expect(decoded.containsKey('status'), isFalse);
        expect(decoded.containsKey('score'), isFalse);
        expect(decoded.containsKey('private'), isFalse);
      }
      final rawMb =
          jsonDecode(lib.option('track.mangabaka.$bookId')) as Map<String, dynamic>;
      expect(rawMb.containsKey('status'), isFalse);
      expect(rawMb.containsKey('score'), isFalse);
      expect(rawMb.containsKey('private'), isFalse);

      final snap = lib.snapshot();
      final snapBook = (snap['books'] as List).single as Map<String, dynamic>;
      final snapTracks = snapBook['tracks'] as Map<String, dynamic>;
      for (final svc in const ['anilist', 'mangabaka', 'mal']) {
        final tr = snapTracks[svc] as Map<String, dynamic>;
        expect(tr['hasMeta'], isFalse);
        expect(tr.containsKey('status'), isFalse);
        expect(tr.containsKey('score'), isFalse);
        expect(tr.containsKey('private'), isFalse);
      }
      expect(snapTracks['anilist']['syncedProgress'], closeTo(0.5, 1e-6));
      expect(snapTracks['anilist']['synced'], 0);
      expect(snapTracks['mangabaka']['syncedProgress'], closeTo(7.75, 1e-6));
      expect(snapTracks['mangabaka']['synced'], 7);

      // Re-merge snapshot into a fresh library and verify hasMeta stays false.
      final root2 = Directory.systemTemp.createTempSync('review_6c91441_reg2_');
      final lib2 = Library(root2);
      addTearDown(() async {
        await lib2.host.close();
        lib2.dispose();
        if (root2.existsSync()) await root2.delete(recursive: true);
      });
      lib2.merge(snap);
      final bookId2 = lib2.books.single['id'] as int;
      expect(lib2.serviceTrackProgress(bookId2, 'anilist'), closeTo(0.5, 1e-6));
      expect(lib2.serviceTrack(bookId2, 'anilist')!['synced'], 0);
      expect(
          lib2.serviceTrackProgress(bookId2, 'mangabaka'), closeTo(7.75, 1e-6));
      expect(lib2.serviceTrack(bookId2, 'mangabaka')!['synced'], 7);
      final snap2 = lib2.snapshot();
      final snapTracks2 =
          ((snap2['books'] as List).single as Map<String, dynamic>)['tracks']
              as Map<String, dynamic>;
      expect(snapTracks2['anilist']['hasMeta'], isFalse);
      expect(snapTracks2['mangabaka']['hasMeta'], isFalse);
      expect(snapTracks2['mal']['hasMeta'], isFalse);
    });

    test('actual snapshot and production worker roundtrip', () async {
      final startedMs = DateTime.utc(2024, 5, 10).millisecondsSinceEpoch;
      final finishedMs = DateTime.utc(2024, 6, 20).millisecondsSinceEpoch;
      final incoming = <String, dynamic>{
        'total': 1,
        'format': 'tachibk',
        'books': [
          {
            'source': '42',
            'url': '/manga/all-seven-roundtrip',
            'title': '全七平台往返测试',
            'cover': 'https://example.com/c.jpg',
            'labels': ['主分类'],
            'note': '中文 test 🐈',
            'tracking': [
              {
                'syncId': 1,
                'service': 'mal',
                'hasMeta': true,
                'mediaId': 301,
                'title': 'MAL',
                'lastChapterRead': 5.0,
                'status': 1,
                'score': 8.0,
                'startedReadingDate': startedMs,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 2,
                'service': 'anilist',
                'hasMeta': true,
                'mediaId': 302,
                'title': 'AniList',
                'lastChapterRead': 10.0,
                'status': 2,
                'score': 9.5,
                'startedReadingDate': startedMs,
                'finishedReadingDate': finishedMs,
                'private': true,
              },
              {
                'syncId': 3,
                'service': 'kitsu',
                'hasMeta': true,
                'mediaId': 303,
                'title': 'Kitsu',
                'lastChapterRead': 4.0,
                'status': 3,
                'score': 7.0,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 4,
                'service': 'shikimori',
                'hasMeta': true,
                'mediaId': 304,
                'title': 'Shikimori',
                'lastChapterRead': 2.0,
                'status': 4,
                'score': 6.0,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 5,
                'service': 'bangumi',
                'hasMeta': true,
                'mediaId': 305,
                'title': 'Bangumi',
                'lastChapterRead': 1.0,
                'status': 5,
                'score': 8.5,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 7,
                'service': 'mangaupdates',
                'hasMeta': true,
                'mediaId': 306,
                'title': 'MangaUpdates',
                'lastChapterRead': 6.0,
                'status': 1,
                'score': 7.5,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 11,
                'service': 'mangabaka',
                'hasMeta': true,
                'mediaId': 307,
                'title': 'MangaBaka',
                'lastChapterRead': 7.75,
                'status': 1,
                'score': 9.0,
                'startedReadingDate': startedMs,
                'finishedReadingDate': 0,
                'private': true,
              },
            ],
            'chapters': [
              {
                'url': '/manga/all-seven-roundtrip/c1',
                'name': '第 1 话',
                'page': 3,
                'visited': 1000,
                'finished': 1,
                'bookmark': 1,
              },
            ],
          },
        ],
      };

      const svcToSyncId = {
        'mal': 1,
        'anilist': 2,
        'kitsu': 3,
        'shikimori': 4,
        'bangumi': 5,
        'mangaupdates': 7,
        'mangabaka': 11,
      };
      const statusToCode = {
        'reading': 1,
        'completed': 2,
        'on_hold': 3,
        'dropped': 4,
        'plan_to_read': 5,
      };

      lib.dispose();
      lib = Library(
        root,
        host: _FakeBackupHost(
          root,
          onReadBackup: (path) async {
            if (File(path).existsSync()) {
              return jsonDecode(await File(path).readAsString()) as JsonMap;
            }
            return incoming;
          },
          onWriteBackup: (path, snapshot) async {
            final books = (snapshot['books'] as List).cast<JsonMap>();
            final wireBooks = <JsonMap>[];
            for (final b in books) {
              final tracks = (b['tracks'] as Map?) ?? const {};
              final wireTracks = <JsonMap>[];
              for (final e in tracks.entries) {
                final svc = e.key as String;
                final tr = e.value as Map;
                wireTracks.add({
                  'syncId': svcToSyncId[svc],
                  'service': svc,
                  'hasMeta': tr['hasMeta'] == true,
                  'mediaId': tr['media'],
                  'title': tr['title'] ?? '',
                  'lastChapterRead': tr['syncedProgress'] ?? tr['synced'] ?? 0,
                  'status': statusToCode[tr['status']] ?? 0,
                  'score': tr['score'] ?? 0.0,
                  'startedReadingDate': tr['startDate'] ?? '',
                  'finishedReadingDate': tr['finishDate'] ?? '',
                  'private': tr['private'] == true,
                });
              }
              wireBooks.add({
                'source': b['source'],
                'url': b['url'],
                'title': b['title'],
                'cover': b['cover'],
                'labels': b['labels'],
                'note': b['note'],
                'tracking': wireTracks,
                'chapters': b['chapters'],
              });
            }
            await File(path).writeAsString(jsonEncode({
              'total': wireBooks.length,
              'format': 'tachibk',
              'books': wireBooks,
            }));
            return wireBooks.length;
          },
        ),
      );

      await lib.importBackup('dummy.tachibk');
      final exportedPath = p.join(root.path, 'roundtrip.tachibk');
      final exportedCount = await lib.exportTachibk(exportedPath);
      expect(exportedCount, 1);

      final root2 = Directory.systemTemp.createTempSync('review_6c91441_rt_');
      final lib2 = Library(
        root2,
        host: _FakeBackupHost(
          root2,
          onReadBackup: (path) async =>
              jsonDecode(await File(path).readAsString()) as JsonMap,
        ),
      );
      addTearDown(() async {
        await lib2.host.close();
        lib2.dispose();
        if (root2.existsSync()) await root2.delete(recursive: true);
      });

      final plan = await lib2.createBackupImportPlan(exportedPath);
      try {
        expect(plan.preview['tracksCount'], 7);
        expect(plan.preview['notesCount'], 1);
        final res = await lib2.commitBackupImportPlan(plan);
        expect(res['added'], 1);
        expect(res['tracksRestored'], 7);
        expect(res['notesRestored'], 1);
      } finally {
        await plan.dispose();
      }

      final id2 = lib2.books.single['id'] as int;
      expect(lib2.bookMeta(id2)['note'], '中文 test 🐈');
      for (final svc in kTrackerServices) {
        expect(lib2.serviceTrack(id2, svc), isNotNull, reason: 'missing $svc');
      }
      expect(lib2.serviceTrack(id2, 'mangabaka')!['synced'], 7);
      expect(lib2.serviceTrackProgress(id2, 'mangabaka'), closeTo(7.75, 1e-6));
      expect(lib2.serviceTrack(id2, 'anilist')!['private'], isTrue);
    });

    test('late subreply must not complete next web subrequest', () async {
      final lines = StreamController<String>();
      final sent = <JsonMap>[];
      final channel = WorkerIpcChannel(
        lines: lines.stream,
        writeMessage: (msg) async => sent.add(Map<String, dynamic>.from(msg)),
      );
      addTearDown(() async {
        await channel.close();
        await lines.close();
      });

      channel.beginWebAction();
      await expectLater(
        channel.sendSubRequest(
          {'op': 'evalJs', 'code': 'first()'},
          timeout: const Duration(milliseconds: 30),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(sent, hasLength(1));

      // Late reply from the first timed-out subrequest arrives before the next
      // subrequest starts, and must be discarded instead of completing the next.
      JsonMap echoReply(JsonMap request, String result) => {
            'jsResult': result,
            for (final k in const [
              'requestId',
              'sessionId',
              'viewId',
              'navigationId',
              'type',
            ])
              if (request.containsKey(k)) k: request[k],
          };

      lines.add(jsonEncode(echoReply(sent[0], 'old')));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final secondFuture = channel.sendSubRequest(
        {'jsCall': true, 'op': 'evalJs', 'code': 'second()'},
        timeout: const Duration(seconds: 2),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(sent, hasLength(2));
      lines.add(jsonEncode(echoReply(sent[1], 'new')));

      final reply = await secondFuture;
      expect(reply['jsResult'], 'new');
    });

    test(
        'hasMeta == false remote AniList and MangaBaka push does not send synthetic status, score, or private',
        () async {
      final aniBodies = <JsonMap>[];
      final mbBodies = <JsonMap>[];

      final aniServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => aniServer.close(force: true));
      aniServer.listen((req) async {
        final raw = await utf8.decoder.bind(req).join();
        final body = jsonDecode(raw) as JsonMap;
        aniBodies.add(body);
        final query = body['query'] as String? ?? '';
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        if (query.contains('SaveMediaListEntry')) {
          req.response.write(jsonEncode({
            'data': {
              'SaveMediaListEntry': {'progress': 5},
            },
          }));
        } else {
          req.response.write(jsonEncode({
            'data': {
              'Media': {
                'mediaListEntry': {'progress': 2},
              },
            },
          }));
        }
        await req.response.close();
      });

      final mbServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => mbServer.close(force: true));
      mbServer.listen((req) async {
        final raw = await utf8.decoder.bind(req).join();
        if (req.method == 'PATCH' || req.method == 'POST') {
          mbBodies.add(jsonDecode(raw) as JsonMap);
        }
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'data': {
            'progress_chapter': req.method == 'GET' ? 1.5 : 4.25,
          },
        }));
        await req.response.close();
      });

      HttpOverrides.global = _RedirectHttpOverrides({
        'graphql.anilist.co': aniServer.port,
        'api.mangabaka.org': mbServer.port,
      });

      final payload = <String, dynamic>{
        'total': 1,
        'books': [
          {
            'source': '42',
            'url': '/manga/remote-push-nometa',
            'title': '无元数据远端推送测试',
            'cover': '',
            'labels': <String>[],
            'tracking': [
              {
                'syncId': 2,
                'service': 'anilist',
                'hasMeta': false,
                'mediaId': 801,
                'title': '',
                'lastChapterRead': 2,
              },
              {
                'syncId': 11,
                'service': 'mangabaka',
                'hasMeta': false,
                'mediaId': 802,
                'title': '',
                'lastChapterRead': 1.5,
              },
            ],
            'chapters': <JsonMap>[],
          },
        ],
      };

      lib.dispose();
      lib = Library(
        root,
        host: _FakeBackupHost(root, onReadBackup: (_) async => payload),
      );
      await lib.importBackup('dummy.tachibk');
      final bookId = lib.books.single['id'] as int;
      lib.setSecret('ani', 'test-ani-token');
      lib.setSecret('tracker.mangabaka', 'test-mb-token');

      await lib.pushTrack(bookId, progress: 5);
      final mutationReq = aniBodies.last;
      final mutationQuery = mutationReq['query'] as String;
      final mutationVars = mutationReq['variables'] as Map<String, dynamic>;
      expect(mutationQuery, contains('SaveMediaListEntry(mediaId:\$id,progress:\$p)'));
      expect(mutationVars.containsKey('status'), isFalse);
      expect(mutationVars.containsKey('score'), isFalse);
      expect(mutationVars.containsKey('private'), isFalse);

      await lib.pushServiceTrack(bookId, 'mangabaka', progress: 4.25);
      expect(mbBodies, hasLength(1));
      final mbBody = mbBodies.single;
      expect(mbBody['progress_chapter'], closeTo(4.25, 1e-6));
      expect(mbBody.containsKey('state'), isFalse);
      expect(mbBody.containsKey('rating'), isFalse);
      expect(mbBody.containsKey('is_private'), isFalse);
    });

    test('fractional progress 0.5 and 7.75 round-trip with floor synced 0 and 7',
        () async {
      final payload = <String, dynamic>{
        'total': 2,
        'books': [
          {
            'source': '42',
            'url': '/manga/frac-half',
            'title': '小数 0.5',
            'cover': '',
            'labels': <String>[],
            'tracking': [
              {
                'syncId': 11,
                'service': 'mangabaka',
                'hasMeta': false,
                'mediaId': 901,
                'lastChapterRead': 0.5,
              },
            ],
            'chapters': <JsonMap>[],
          },
          {
            'source': '42',
            'url': '/manga/frac-seven',
            'title': '小数 7.75',
            'cover': '',
            'labels': <String>[],
            'tracking': [
              {
                'syncId': 11,
                'service': 'mangabaka',
                'hasMeta': false,
                'mediaId': 902,
                'lastChapterRead': 7.75,
              },
            ],
            'chapters': <JsonMap>[],
          },
        ],
      };

      lib.dispose();
      lib = Library(
        root,
        host: _FakeBackupHost(root, onReadBackup: (_) async => payload),
      );
      await lib.importBackup('dummy.tachibk');

      final halfId = lib.rows(
        'SELECT id FROM books WHERE url=?',
        ['/manga/frac-half'],
      ).single['id'] as int;
      final sevenId = lib.rows(
        'SELECT id FROM books WHERE url=?',
        ['/manga/frac-seven'],
      ).single['id'] as int;

      for (var round = 0; round < 3; round++) {
        expect(lib.serviceTrack(halfId, 'mangabaka')!['synced'], 0);
        expect(lib.serviceTrackProgress(halfId, 'mangabaka'), closeTo(0.5, 1e-6));
        expect(lib.serviceTrack(sevenId, 'mangabaka')!['synced'], 7);
        expect(
            lib.serviceTrackProgress(sevenId, 'mangabaka'), closeTo(7.75, 1e-6));
        lib.merge(lib.snapshot());
      }
    });

    test(
        'ambiguous and unsupported tracker entries are skipped and reported in skippedReasons',
        () async {
      final payload = <String, dynamic>{
        'total': 1,
        'format': 'tachibk',
        'books': [
          {
            'source': '42',
            'url': '/manga/ambiguous-trackers',
            'title': '歧义平台漫画',
            'cover': '',
            'labels': <String>[],
            'tracking': [
              {
                'syncId': 6,
                'service': 'ambiguous',
                'ambiguous': true,
                'reason': 'syncId 6 may be Komga or legacy MangaUpdates',
                'mediaId': 601,
                'lastChapterRead': 3.0,
              },
              {
                'syncId': 99,
                'service': 'unsupported',
                'mediaId': 602,
                'lastChapterRead': 1.0,
              },
              {
                'syncId': 6,
                'service': 'komga',
                'mediaId': 603,
                'lastChapterRead': 2.0,
              },
              {
                'syncId': 1,
                'service': 'mal',
                'hasMeta': true,
                'mediaId': 604,
                'title': 'Valid MAL',
                'lastChapterRead': 2.5,
                'status': 0, // unknown -> must not be forced to 'reading'
              },
            ],
            'chapters': <JsonMap>[],
          },
        ],
      };

      lib.dispose();
      lib = Library(
        root,
        host: _FakeBackupHost(root, onReadBackup: (_) async => payload),
      );

      final preview = await lib.previewBackup('dummy.tachibk');
      expect(preview['tracksCount'], 1);
      expect(preview['skippedFields'], contains('unsupportedTrackers'));
      expect(preview['skippedReasons'], hasLength(3));
      expect(
        (preview['skippedReasons'] as List).join('\n'),
        contains('Komga or legacy MangaUpdates'),
      );

      final result = await lib.importBackupDetailed('dummy.tachibk');
      expect(result['tracksRestored'], 1);
      expect(result['skippedReasons'], hasLength(3));

      final bookId = lib.books.single['id'] as int;
      expect(lib.serviceTrack(bookId, 'mangaupdates'), isNull);
      expect(lib.serviceTrack(bookId, 'mal')!['media'], 604);
      expect(lib.serviceTrack(bookId, 'mal')!['synced'], 2);
      final rawMal =
          jsonDecode(lib.option('track.mal.$bookId')) as Map<String, dynamic>;
      expect(rawMal.containsKey('status'), isFalse);
    });

    test(
        'local .tachibk modified between preview and commit throws and refuses stale commit',
        () async {
      final backupFile = File(p.join(root.path, 'local_test.tachibk'));
      await backupFile.writeAsBytes([1, 2, 3, 4], flush: true);

      final payload = <String, dynamic>{
        'total': 1,
        'books': [
          {
            'source': '42',
            'url': '/manga/local-tamper',
            'title': '本地防篡改测试',
            'cover': '',
            'labels': <String>[],
            'tracking': <JsonMap>[],
            'chapters': <JsonMap>[],
          },
        ],
      };

      lib.dispose();
      lib = Library(
        root,
        host: _FakeBackupHost(root, onReadBackup: (_) async => payload),
      );

      final plan = await lib.createBackupImportPlan(backupFile.path);
      try {
        expect(plan.preview['newBooks'], 1);
        expect(plan.sha256, isNotEmpty);

        // Tamper with the original file after preview.
        await backupFile.writeAsBytes([9, 9, 9, 9], flush: true);

        await expectLater(
          lib.commitBackupImportPlan(plan),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('已发生变化'),
            ),
          ),
        );
        expect(lib.books, isEmpty);
      } finally {
        await plan.dispose();
      }
      expect(plan.snapshotFile.existsSync(), isFalse);
    });

    test(
        'WebDAV yomihime_sync.tachibk replaced between preview and commit is rejected',
        () async {
      var remoteBytes = <int>[1, 2, 3, 4];
      var remoteEtag = '"dav-etag-v1"';
      final methods = <String>[];

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        methods.add('${req.method} ${req.uri.path}');
        if (req.uri.path == '/dav/yomihime_sync.tachibk') {
          req.response.statusCode = 200;
          req.response.headers.set('etag', remoteEtag);
          req.response.add(remoteBytes);
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final davPayload = <String, dynamic>{
        'total': 1,
        'books': [
          {
            'source': '42',
            'url': '/legacy/dav-tamper',
            'title': 'WebDAV 防替换测试',
            'cover': '',
            'labels': <String>[],
            'tracking': <JsonMap>[],
            'chapters': <JsonMap>[],
          },
        ],
      };

      lib.dispose();
      lib = Library(
        root,
        host: _FakeBackupHost(root, onReadBackup: (_) async => davPayload),
      );
      lib.setOption('dav', 'http://127.0.0.1:${server.port}/dav');

      final preview = await lib.previewLegacyDavMigration();
      final plan = preview['plan'] as BackupImportPlan;
      try {
        expect(plan.sha256, isNotEmpty);

        // Replace remote file between preview and commit.
        remoteBytes = <int>[5, 6, 7, 8];
        remoteEtag = '"dav-etag-v2"';

        await expectLater(
          lib.migrateLegacyDavSync(confirmed: true, plan: plan),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('已发生变化'),
            ),
          ),
        );
        expect(lib.books, isEmpty);
        expect(
          methods.any((m) => m.startsWith('PUT ') || m.startsWith('DELETE ')),
          isFalse,
        );
      } finally {
        await plan.dispose();
      }
    });
  });
}
