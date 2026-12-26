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
  _FakeHost(super.home, this.handler, {this.onWriteBackup});

  final Future<dynamic> Function(String sourceId, JsonMap command) handler;
  final Future<int> Function(String path, JsonMap data)? onWriteBackup;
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
  Future<int> writeBackup(String path, JsonMap data) async {
    if (onWriteBackup != null) {
      return onWriteBackup!(path, data);
    }
    return (data['books'] as List? ?? const []).length;
  }

  @override
  Future<void> close() async {}
}

void _registerSource(Library lib, String id, String name) {
  final jar = p.join(lib.home.path, 'ext-$id.jar');
  lib.db.execute(
    'INSERT OR IGNORE INTO plugins(jar, label, runtime) VALUES(?,?,0)',
    [jar, '$name.jar'],
  );
  lib.db.execute(
    'INSERT OR REPLACE INTO sources(id, name, lang, jar) VALUES(?,?,?,?)',
    [id, name, 'zh', jar],
  );
}

int _insertBook(
  Library lib, {
  String source = '10',
  String url = '/m/1',
  String title = '测试漫画',
}) {
  lib.db.execute(
    'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
    [source, url, title, ''],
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
  int finished = 0,
  String? offline,
}) {
  lib.db.execute(
    '''INSERT INTO chapters(book, url, name, ordinal, added, active, finished, offline)
       VALUES(?,?,?,?,?,?,?,?)''',
    [bookId, url, name, ordinal, ordinal + 1, active, finished, offline],
  );
  return lib.db.lastInsertRowId;
}

String _createCompleteOfflineDir(Directory root, String name) {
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

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_tier3_');
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('Custom User-Agent & tachibk export', () {
    test('strips CR/LF, trims, and persists across Library reopen', () async {
      final lib = Library(root);
      try {
        expect(lib.customUserAgent, '');
        expect(lib.forceUserAgent, isFalse);

        lib.setCustomUserAgent('  Mozilla/5.0\r\nX-Injected: 1\n  ', force: true);
        expect(lib.customUserAgent, 'Mozilla/5.0X-Injected: 1');
        expect(lib.forceUserAgent, isTrue);
        expect(lib.host.userAgentProvider?.call(), (
          ua: 'Mozilla/5.0X-Injected: 1',
          force: true,
        ));
      } finally {
        lib.dispose();
      }

      final reopened = Library(root);
      try {
        expect(reopened.customUserAgent, 'Mozilla/5.0X-Injected: 1');
        expect(reopened.forceUserAgent, isTrue);
        expect(reopened.host.userAgentProvider?.call(), (
          ua: 'Mozilla/5.0X-Injected: 1',
          force: true,
        ));

        reopened.setCustomUserAgent('CustomUA/2.0', force: false);
        expect(reopened.customUserAgent, 'CustomUA/2.0');
        expect(reopened.forceUserAgent, isFalse);
      } finally {
        reopened.dispose();
      }
    });

    test('exportTachibk delegates snapshot to host.writeBackup', () async {
      String? capturedPath;
      JsonMap? capturedSnapshot;
      final fake = _FakeHost(
        root,
        (_, __) async => null,
        onWriteBackup: (path, data) async {
          capturedPath = path;
          capturedSnapshot = data;
          return (data['books'] as List).length;
        },
      );
      final lib = Library(root, host: fake);
      try {
        final bookId = _insertBook(lib, source: '42', url: '/b/1', title: '导出测试');
        _insertChapter(lib, bookId, url: '/c/1', name: '第1话', ordinal: 0);

        final outPath = p.join(root.path, 'backup.tachibk');
        final count = await lib.exportTachibk(outPath);
        expect(count, 1);
        expect(capturedPath, outPath);
        expect(capturedSnapshot?['format'], 'yomihime/1');
        expect((capturedSnapshot?['books'] as List).single['title'], '导出测试');
      } finally {
        lib.dispose();
      }
    });
  });

  group('FIFO download queue', () {
    test('enqueueUnreadDownloads skips finished/offline/duplicate/local and honors limit',
        () async {
      final lib = Library(root, host: _FakeHost(root, (_, __) async => []));
      try {
        _registerSource(lib, '10', '源A');
        lib.pauseDownloads();
        expect(lib.downloadsPaused, isTrue);

        final localBookId = _insertBook(lib, source: 'local', url: '/local/1', title: '本地');
        _insertChapter(lib, localBookId, url: '/local/1/c1', name: '本地1', ordinal: 0);
        expect(lib.enqueueUnreadDownloads(localBookId), 0);

        final bookId = _insertBook(lib, source: '10', url: '/m/1', title: '队列测试');
        final offlineDir = _createCompleteOfflineDir(root, 'chapter-offline-1');
        _insertChapter(lib, bookId, url: '/c/0', name: '已读', ordinal: 0, finished: 1);
        _insertChapter(
          lib,
          bookId,
          url: '/c/1',
          name: '已离线',
          ordinal: 1,
          offline: offlineDir,
        );
        final ch2 = _insertChapter(lib, bookId, url: '/c/2', name: '第2话', ordinal: 2);
        final ch3 = _insertChapter(lib, bookId, url: '/c/3', name: '第3话', ordinal: 3);
        _insertChapter(lib, bookId, url: '/c/4', name: '第4话', ordinal: 4);

        final queuedFirst = lib.enqueueUnreadDownloads(bookId, limit: 2);
        expect(queuedFirst, 2);
        expect(lib.downloadQueue.map((t) => t.chapterId).toList(), [ch2, ch3]);
        expect(lib.downloadQueue.every((t) => t.status == 'paused'), isTrue);

        // Calling again with limit 2 skips ch2 & ch3 (already queued) and adds ch4.
        final queuedSecond = lib.enqueueUnreadDownloads(bookId, limit: 2);
        expect(queuedSecond, 1);
        expect(lib.downloadQueue, hasLength(3));

        // Duplicate enqueueDownload on existing chapter is ignored.
        final bookRow = lib.book(bookId);
        final ch2Row = lib.chapters(bookId).firstWhere((c) => c['id'] == ch2);
        lib.enqueueDownload(bookRow, ch2Row);
        expect(lib.downloadQueue, hasLength(3));
      } finally {
        lib.dispose();
      }
    });

    test('pause, resume, retryFailed, and clearDownloadQueue transitions',
        () async {
      var failCh1 = true;
      final ch1Gate = Completer<void>();
      final ch2Gate = Completer<void>();
      final order = <String>[];

      final fake = _FakeHost(root, (sourceId, command) async {
        final op = command['op'];
        final url = command['url'] as String?;
        if (op == 'pages') {
          order.add(url ?? '');
          if (url == '/c/1' && !failCh1) {
            await ch1Gate.future;
          }
          if (url == '/c/2') {
            await ch2Gate.future;
          }
          return [
            {'url': '$url/p0.png'}
          ];
        }
        if (op == 'image') {
          if (url == '/c/1/p0.png' && failCh1) {
            throw StateError('网络错误');
          }
          return base64Encode(_validPngBytes);
        }
        throw UnimplementedError('Unexpected: $op $url');
      });

      final lib = Library(root, host: fake);
      try {
        _registerSource(lib, '10', '源A');
        final bookId = _insertBook(lib);
        final ch1 = _insertChapter(lib, bookId, url: '/c/1', name: '第1话', ordinal: 0);
        final ch2 = _insertChapter(lib, bookId, url: '/c/2', name: '第2话', ordinal: 1);
        final ch3 = _insertChapter(lib, bookId, url: '/c/3', name: '第3话', ordinal: 2);
        final book = lib.book(bookId);
        final chs = lib.chapters(bookId);

        lib.enqueueDownload(book, chs[0]);
        lib.enqueueDownload(book, chs[1]);
        lib.enqueueDownload(book, chs[2]);

        await _waitUntil(() =>
            lib.downloadQueue.any((t) => t.chapterId == ch1 && t.status == 'failed'));
        expect(order.first, '/c/1');
        expect(
          lib.downloadQueue.firstWhere((t) => t.chapterId == ch1).error,
          contains('网络错误'),
        );

        // Pause while ch2 is in-flight; ch3 should become paused.
        lib.pauseDownloads();
        final ch3Task = lib.downloadQueue.firstWhere((t) => t.chapterId == ch3);
        expect(ch3Task.status, 'paused');

        // Cancel ch3 while paused.
        lib.cancelDownload(ch3);
        expect(lib.downloadQueue.any((t) => t.chapterId == ch3), isFalse);

        // Clear removes failed ch1 while leaving in-flight ch2 untouched.
        lib.clearDownloadQueue();
        expect(lib.downloadQueue.any((t) => t.chapterId == ch1), isFalse);
        expect(
          lib.downloadQueue.any((t) => t.chapterId == ch2 && t.status == 'downloading'),
          isTrue,
        );

        // Finish ch2 and test retryFailedDownloads on ch1.
        ch2Gate.complete();
        await _waitUntil(() => lib.downloadQueue.isEmpty);
        expect(lib.chapters(bookId).firstWhere((c) => c['id'] == ch2)['offline'], isNotNull);

        lib.resumeDownloads();
        failCh1 = true;
        lib.enqueueDownload(book, chs[0]);
        await _waitUntil(() =>
            lib.downloadQueue.any((t) => t.chapterId == ch1 && t.status == 'failed'));

        failCh1 = false;
        lib.retryFailedDownloads();
        await _waitUntil(() =>
            lib.downloadQueue.any((t) => t.chapterId == ch1 && t.status == 'downloading'));
        expect(lib.downloadQueue.firstWhere((t) => t.chapterId == ch1).error, isNull);
        expect(lib.downloadQueue.firstWhere((t) => t.chapterId == ch1).progress, 0);

        ch1Gate.complete();
        await _waitUntil(() => lib.downloadQueue.isEmpty);
        expect(lib.chapters(bookId).firstWhere((c) => c['id'] == ch1)['offline'], isNotNull);
      } finally {
        lib.dispose();
      }
    });

    test('cancelDownload mid-flight cleans staging dir without marking failed',
        () async {
      final page0Started = Completer<void>();
      final allowPage0Finish = Completer<void>();

      final fake = _FakeHost(root, (sourceId, command) async {
        final op = command['op'];
        if (op == 'pages') {
          return [
            {'url': '/c/1/p0.png'},
            {'url': '/c/1/p1.png'},
          ];
        }
        if (op == 'image') {
          if (command['index'] == 0) {
            page0Started.complete();
            await allowPage0Finish.future;
          }
          return base64Encode(_validPngBytes);
        }
        throw UnimplementedError('Unexpected: $op');
      });

      final lib = Library(root, host: fake);
      try {
        _registerSource(lib, '10', '源A');
        final bookId = _insertBook(lib);
        final ch1 = _insertChapter(lib, bookId, url: '/c/1', name: '第1话', ordinal: 0);

        lib.enqueueDownload(lib.book(bookId), lib.chapters(bookId).single);
        await page0Started.future;

        lib.cancelDownload(ch1);
        allowPage0Finish.complete();
        await _waitUntil(() => lib.downloadQueue.isEmpty && lib.downloads.isEmpty);

        expect(lib.chapters(bookId).single['offline'], isNull);
        final offlineRoot = Directory(p.join(root.path, 'offline'));
        final leftover = offlineRoot.existsSync()
            ? offlineRoot.listSync(followLinks: false)
            : const <FileSystemEntity>[];
        expect(leftover, isEmpty);
      } finally {
        lib.dispose();
      }
    });
  });

  group('Catalog gzip & jar support', () {
    test('parses gzip-compressed index, prefers jarUrl over apkUrl, and rejects unsafe entries',
        () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));

      final payload = jsonEncode([
        {
          'pkg': 'com.example.jarpreferred',
          'code': 3,
          'name': 'JAR Preferred',
          'jarUrl': 'https://cdn.example.com/ext/preferred.jar',
          'apkUrl': 'https://cdn.example.com/ext/fallback.apk',
        },
        {
          'pkg': 'com.example.nestedjar',
          'code': 2,
          'name': 'Nested JAR',
          'resources': {
            'jarUrl': 'jar/nested.jar',
            'apkUrl': 'apk/nested.apk',
          },
        },
        {
          'pkg': 'com.example.apkonly',
          'code': 1,
          'name': 'APK Only',
          'apk': 'legacy.apk',
        },
        {
          'pkg': 'com.example.apkurljar',
          'code': 4,
          'name': 'ApkUrl JAR',
          'apkUrl': 'https://cdn.example.com/ext/from-apkurl.jar',
        },
        {
          'pkg': 'com.example.badext',
          'code': 5,
          'name': 'Bad Ext',
          'apkUrl': 'https://cdn.example.com/ext/malware.exe',
        },
        {
          'pkg': 'com.example.insecurehttp',
          'code': 6,
          'name': 'Insecure HTTP',
          'jarUrl': 'http://evil.example.com/ext/insecure.jar',
        },
      ]);
      final gzPayload = gzip.encode(utf8.encode(payload));

      // ~17 MiB of zeroes compresses to a tiny gzip payload to exercise the decompression cap.
      final bombRaw = List<int>.filled(17 * 1024 * 1024, 0);
      final gzBomb = gzip.encode(bombRaw);

      srv.listen((req) async {
        if (req.uri.path == '/index.min.json') {
          req.response.headers.contentType = ContentType.binary;
          req.response.add(gzPayload);
        } else if (req.uri.path == '/bomb.min.json') {
          req.response.headers.contentType = ContentType.binary;
          req.response.add(gzBomb);
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final lib = Library(root, host: _FakeHost(root, (_, __) async => []));
      try {
        final repo = lib.addRepo('http://127.0.0.1:${srv.port}');
        final entries = await lib.catalog(repo);
        final byPkg = {for (final e in entries) e['pkg'] as String: e};

        expect(byPkg.keys, {
          'com.example.jarpreferred',
          'com.example.nestedjar',
          'com.example.apkonly',
          'com.example.apkurljar',
        });
        expect(
          byPkg['com.example.jarpreferred']!['url'],
          'https://cdn.example.com/ext/preferred.jar',
        );
        expect(
          byPkg['com.example.nestedjar']!['url'],
          'http://127.0.0.1:${srv.port}/jar/nested.jar',
        );
        expect(
          byPkg['com.example.apkonly']!['url'],
          'http://127.0.0.1:${srv.port}/apk/legacy.apk',
        );
        expect(
          byPkg['com.example.apkurljar']!['url'],
          'https://cdn.example.com/ext/from-apkurl.jar',
        );

        await expectLater(
          lib.catalog('http://127.0.0.1:${srv.port}/bomb.min.json'),
          throwsFormatException,
        );
      } finally {
        HttpOverrides.global = prevOverrides;
        lib.dispose();
      }
    });
  });
}
