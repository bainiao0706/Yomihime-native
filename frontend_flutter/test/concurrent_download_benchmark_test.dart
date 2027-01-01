import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:pica_comic/embedded/mdm_adapter.dart';
import 'dart:typed_data';
import 'package:archive/archive.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _validPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

HttpClient _createRealHttpClient() {
  final saved = HttpOverrides.current;
  HttpOverrides.global = null;
  try {
    return HttpClient()..maxConnectionsPerHost = 256;
  } finally {
    HttpOverrides.global = saved;
  }
}

// Exercise the real loopback CBZ relay without launching the user's MDM.
class _TestMdm extends MdmAdapter {
  const _TestMdm();
  @override
  bool get installed => true;

  @override
  Future<int> submit(Uri address, File target) async {
    final client = _createRealHttpClient();
    try {
      final request = await client.getUrl(address);
      final response = await request.close();
      final part = File('${target.path}.part');
      await response.pipe(part.openWrite());
      await part.rename(target.path);
      return 0;
    } finally {
      client.close(force: true);
    }
  }
}

class _LoopbackImageServer {
  _LoopbackImageServer._(this._server);

  final HttpServer _server;
  int inFlight = 0;
  int peakInFlight = 0;
  int totalRequests = 0;
  Duration delay = const Duration(milliseconds: 25);

  int get port => _server.port;

  void resetCounters() {
    inFlight = 0;
    peakInFlight = 0;
    totalRequests = 0;
  }

  static Future<_LoopbackImageServer> start({
    Duration delay = const Duration(milliseconds: 25),
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final wrapper = _LoopbackImageServer._(server)..delay = delay;
    unawaited(wrapper._serve());
    return wrapper;
  }

  Future<void> _serve() async {
    await for (final req in _server) {
      inFlight++;
      totalRequests++;
      if (inFlight > peakInFlight) {
        peakInFlight = inFlight;
      }
      unawaited(_handleRequest(req));
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentType = ContentType('image', 'png');
      req.response.add(_validPngBytes);
      await req.response.close();
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    } finally {
      inFlight--;
    }
  }

  Future<void> close() async {
    await _server.close(force: true);
  }
}

class _LoopbackHttpHost extends ExtensionHost {
  _LoopbackHttpHost(
    super.home, {
    required this.serverPort,
    required this.pagesPerChapter,
    this.onImageRequest,
  }) : _client = _createRealHttpClient();

  final int serverPort;
  final int pagesPerChapter;
  final Future<String> Function(String sourceId, JsonMap command)?
      onImageRequest;
  final HttpClient _client;

  @override
  bool get supportsStreamingDownload => false;

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    final op = command['op'];
    if (op == 'pages') {
      final chUrl = (command['url'] ?? '').toString();
      return List<JsonMap>.generate(
        pagesPerChapter,
        (i) => {
          'url': 'http://127.0.0.1:$serverPort$chUrl/page_$i.png',
          'image': 'http://127.0.0.1:$serverPort$chUrl/page_$i.png',
        },
      );
    }
    if (op == 'image') {
      if (onImageRequest != null) {
        return onImageRequest!(id, command);
      }
      final url = (command['image'] ?? command['url']).toString();
      final req = await _client.getUrl(Uri.parse(url));
      final res = await req.close();
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
      }
      if (res.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
      }
      return base64Encode(builder.takeBytes());
    }
    throw UnsupportedError('Unsupported test op: $op');
  }

  @override
  Future<void> close() async {
    _client.close(force: true);
  }
}

class _StreamingMockHost extends ExtensionHost {
  _StreamingMockHost(
    super.home, {
    required this.pagesPerChapter,
    this.stepDelay = const Duration(milliseconds: 20),
  });

  final int pagesPerChapter;
  final Duration stepDelay;
  bool loseTask = false;
  void Function(String outputDir)? beforeStreaming;
  final List<JsonMap> limitsCalls = <JsonMap>[];
  final List<JsonMap> enqueueCalls = <JsonMap>[];
  final List<String> cancelledTasks = <String>[];
  final Map<String, JsonMap> _tasks = <String, JsonMap>{};

  @override
  bool get supportsStreamingDownload => true;

  @override
  bool get hasActiveWorker => true;

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    if (loseTask && command['op'] == 'image') return base64Encode(_validPngBytes);
    if (command['op'] == 'pages') {
      final chUrl = (command['url'] ?? '').toString();
      return List<JsonMap>.generate(
        pagesPerChapter,
        (i) => {'url': '$chUrl/p$i', 'image': 'https://example.test$chUrl/$i.png'},
      );
    }
    throw UnsupportedError('Unexpected op: ${command['op']}');
  }

  @override
  Future<JsonMap> dlSetLimits({
    required int maxChapters,
    required int maxGlobalImages,
  }) async {
    final call = <String, dynamic>{
      'ok': true,
      'maxChapters': maxChapters,
      'maxGlobalImages': maxGlobalImages,
      'conservative': false,
    };
    limitsCalls.add(call);
    return call;
  }

  @override
  Future<JsonMap> dlEnqueue({
    required String source,
    required String taskId,
    required String outputDir,
    required List<JsonMap> pages,
    required int maxChapters,
    required int maxGlobalImages,
    String? jar,
    String? runtime,
    String profileId = 'default',
    JsonMap? Function()? session,
  }) async {
    beforeStreaming?.call(outputDir);
    enqueueCalls.add({
      'source': source,
      'taskId': taskId,
      'outputDir': outputDir,
      'pages': pages,
      'maxChapters': maxChapters,
      'maxGlobalImages': maxGlobalImages,
    });
    final state = <String, dynamic>{
      'taskId': taskId,
      'state': 'running',
      'completed': 0,
      'total': pages.length,
      'failed': 0,
      'activeRequests': pages.length,
      'peakRequests': pages.length,
      'activeChapters': 1,
      'peakChapters': 1,
      'globalActiveRequests': pages.length,
      'globalPeakRequests': pages.length,
      'errors': <String>[],
      'files': <String>[],
    };
    if (loseTask) return {'taskId': taskId, 'state': 'queued'};
    _tasks[taskId] = state;
    unawaited(() async {
      for (var i = 0; i < pages.length; i++) {
        if (state['state'] == 'cancelled') return;
        await Future<void>.delayed(stepDelay);
        if (state['state'] == 'cancelled') return;
        final filePath = p.join(outputDir, '$i.img');
        await File(filePath).writeAsBytes(_validPngBytes, flush: true);
        (state['files'] as List<String>).add(filePath);
        state['completed'] = i + 1;
      }
      if (state['state'] != 'cancelled') {
        state['activeRequests'] = 0;
        state['globalActiveRequests'] = 0;
        state['state'] = 'completed';
      }
    }());
    return {
      'ok': true,
      'taskId': taskId,
      'state': 'queued',
      'total': pages.length,
    };
  }

  @override
  Future<JsonMap> dlStatus(String taskId) async {
    if (loseTask) return {'taskId': taskId, 'state': 'not_found'};
    final task = _tasks[taskId];
    if (task == null) {
      throw StateError('Unknown task: $taskId');
    }
    return Map<String, dynamic>.from(task);
  }

  @override
  Future<JsonMap> dlCancel(String taskId) async {
    cancelledTasks.add(taskId);
    final task = _tasks[taskId];
    if (task != null) {
      task['state'] = 'cancelled';
      task['activeRequests'] = 0;
      task['globalActiveRequests'] = 0;
    }
    return {'taskId': taskId, 'state': 'cancelled'};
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
  String url = '/m/bench',
  String title = '并发压测漫画',
}) {
  lib.db.execute(
    'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,1)',
    [source, url, title, ''],
  );
  return lib.db.lastInsertRowId;
}

List<int> _insertChapters(Library lib, int bookId, int count) {
  final ids = <int>[];
  for (var i = 0; i < count; i++) {
    lib.db.execute(
      '''INSERT INTO chapters(book, url, name, ordinal, added, active, finished, offline)
         VALUES(?,?,?,?,?,?,0,NULL)''',
      [bookId, '/ch/$i', '第 ${i + 1} 话', i, i + 1, 1],
    );
    ids.add(lib.db.lastInsertRowId);
  }
  return ids;
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > timeout) {
      throw TimeoutException('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _Ack extends MdmAdapter {
  _Ack({super.idleTimeout});
  final targets = <File>[];
  Future<void> collect(int n) async {
    final client = _createRealHttpClient();
    try {
      final response = await (await client.getUrl(addresses[n])).close();
      expect(response.statusCode, 200);
      expect(response.contentLength, greaterThan(0));
      await response.pipe(targets[n].openWrite());
    } finally {
      client.close(force: true);
    }
  }

  final addresses = <Uri>[];
  @override
  bool get installed => true;
  @override
  Future<int> submit(Uri address, File target) async {
    addresses.add(address);
    targets.add(target);
    return 0;
  }
}

class _Fail extends _StreamingMockHost {
  _Fail(super.home) : super(pagesPerChapter: 1) {
    loseTask = true;
  }
  @override
  Future<JsonMap> dlStatus(String taskId) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return {
      'state': 'failed',
      'errors': ['local failure']
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
    root = Directory.systemTemp.createTempSync('yomihime_dl_bench_');
  });

  tearDown(() async {
    LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
    if (root.existsSync()) {
      try {
        await root.delete(recursive: true);
      } catch (_) {}
    }
  });

  Library create(ExtensionHost host, MdmAdapter mdm) {
    LabsConfig.instance.resetForTesting(unlocked: true, loaded: true);
    final lib = Library(root, host: host, mdm: mdm);
    addTearDown(lib.dispose);
    lib.setLabsDownloadEnabled(true);
    lib.setLabsDownloadChapters(6);
    lib.setDownloadMode('external_mdm');
    _registerSource(lib, '10', 'review');
    return lib;
  }

  test('cancel fifth waiting job', () async {
    final host = _StreamingMockHost(root, pagesPerChapter: 1);
    final mdm = _Ack();
    final lib = create(host, mdm);
    final book = _insertBook(lib);
    _insertChapters(lib, book, 5);
    lib.enqueueBookDownloads(book);

    await _waitUntil(() => mdm.addresses.length == 4);
    final fifth = lib.downloadQueue
        .singleWhere((t) => t.status != 'downloading')
        .chapterId;
    lib.cancelDownload(fifth);
    expect(lib.downloadQueue, hasLength(4));
    final active = lib.downloadQueue.first.chapterId;
    lib.cancelDownload(active);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await Future.wait(List.generate(4, mdm.collect));
    await _waitUntil(() => lib.downloadQueue.isEmpty);
    expect(mdm.addresses, hasLength(4));
    expect(lib.offlineDirectory(active), isNull);
    expect(lib.offlineDirectory(fifth), isNull);
  });
  test(
      'idle MDM keeps the verified local archive and publishes only after delivery',
      () async {
    final mdm = _Ack(idleTimeout: const Duration(milliseconds: 400));
    final lib = create(_StreamingMockHost(root, pagesPerChapter: 3), mdm);
    final book = _insertBook(lib);
    final id = _insertChapters(lib, book, 1).single;
    lib.enqueueBookDownloads(book);
    await _waitUntil(() => mdm.addresses.isNotEmpty);
    expect(lib.downloads[id], lessThan(1));
    expect(lib.offlineDirectory(id), isNull);
    await _waitUntil(() => lib.downloadQueue.isEmpty);
    expect(lib.offlineDirectory(id), isNotNull);
  });
  for (final urlOnly in [false, true]) {
    test('custom curl hands off one readable CBZ (URL only: $urlOnly)', () async {
      final host = _StreamingMockHost(root, pagesPerChapter: 3);
      final lib = create(host, const _TestMdm());
      final program = p.join(Platform.environment['SystemRoot']!, 'System32', 'curl.exe');
      final args = urlOnly
          ? ['--disable', '--noproxy', '*', '--fail', '{url}']
          : CustomDownloader.templates['curl']!;
      await lib.configureDownloader(CustomDownloader(program, args));
      final book = _insertBook(lib);
      final id = _insertChapters(lib, book, 1).single;
      final routes = <String>{};
      lib.addListener(() {
        for (final task in lib.downloadQueue) {
          routes.add(task.route.toString());
        }
      });
      lib.enqueueBookDownloads(book);
      await _waitUntil(() => lib.downloadQueue.isEmpty);
      expect(routes, contains(urlOnly ? 'curl 已接收整话，保留本地 CBZ' : 'curl 整话校验完成'));
      final file = File(p.join(lib.offlineDirectory(id)!.path, 'chapter.cbz'));
      final zip = ZipDecoder().decodeBytes(await file.readAsBytes(), verify: true);
      expect(zip.files.where((e) => e.name.endsWith('.png')), hasLength(3));
    }, skip: !Platform.isWindows);
  }
  test('source failure before MDM submission', () async {
    final mdm = _Ack();
    final lib = create(_Fail(root), mdm);
    final book = _insertBook(lib);
    _insertChapters(lib, book, 1);
    lib.enqueueBookDownloads(book);
    await _waitUntil(() => lib.downloadQueue.first.status == 'failed');
    expect(mdm.addresses, isEmpty);
  });
  test('book folder first file empty', () async {
    final host = _StreamingMockHost(root, pagesPerChapter: 1);
    final lib = create(host, const _TestMdm());
    final book = _insertBook(lib);
    _insertChapters(lib, book, 2);
    lib.enqueueBookDownloads(book);
    await _waitUntil(() => lib.downloadQueue.isEmpty);
    final first = lib.downloadedBookDirectory(book)!;
    File(p.join(first.path, 'chapter.cbz')).writeAsBytesSync([]);
    expect(lib.downloadedBookDirectory(book)?.path, isNot(first.path));
  });
  group('Labs download config & reset hook', () {
    test('effective concurrency respects legacy, Labs, conservative, and lock states',
        () async {
      final lib = Library(root);
      addTearDown(lib.dispose);

      // Legacy mode (Labs locked).
      lib.setDownloadConcurrency(4);
      lib.setDownloadImageThreads(8);
      lib.setLabsDownloadChapters(12);
      lib.setLabsDownloadImages(128);
      lib.setLabsDownloadEnabled(true);
      expect(lib.effectiveDownloadChapters, 4);
      expect(lib.effectiveGlobalImageConcurrency, 8);

      // Labs unlocked + enabled -> 12/128.
      await LabsConfig.instance.unlock();
      expect(lib.effectiveDownloadChapters, 12);
      expect(lib.effectiveGlobalImageConcurrency, 128);

      // Clamping checks.
      lib.setLabsDownloadChapters(99);
      lib.setLabsDownloadImages(999);
      expect(lib.labsDownloadChapters, 12);
      expect(lib.labsDownloadImages, 128);
      lib.setLabsDownloadChapters(0);
      lib.setLabsDownloadImages(0);
      expect(lib.labsDownloadChapters, 1);
      expect(lib.labsDownloadImages, 1);
      lib.setLabsDownloadChapters(12);
      lib.setLabsDownloadImages(128);

      // Conservative mode overrides everything to 1/1.
      lib.setConservativeRequests(true);
      expect(lib.effectiveDownloadChapters, 1);
      expect(lib.effectiveGlobalImageConcurrency, 1);

      // Turning conservative off restores 12/128.
      lib.setConservativeRequests(false);
      expect(lib.effectiveDownloadChapters, 12);
      expect(lib.effectiveGlobalImageConcurrency, 128);

      // Locking Labs falls back to legacy 4/8 and disables labsDownloadEnabled.
      await LabsConfig.instance.lockAndResetDefaults();
      expect(lib.labsDownloadEnabled, isFalse);
      expect(lib.effectiveDownloadChapters, 4);
      expect(lib.effectiveGlobalImageConcurrency, 8);
    });

    test('LabsConfig reset hook disables labsDownloadEnabled & resets downloadMode without deleting downloaded files',
        () async {
      final server = await _LoopbackImageServer.start(delay: Duration.zero);
      addTearDown(server.close);
      final host = _LoopbackHttpHost(
        root,
        serverPort: server.port,
        pagesPerChapter: 2,
      );
      final lib = Library(root, host: host, mdm: const _TestMdm());
      addTearDown(lib.dispose);

      _registerSource(lib, '10', '测试图源');
      final bookId = _insertBook(lib);
      final chIds = _insertChapters(lib, bookId, 1);

      await LabsConfig.instance.unlock();
      lib.setLabsDownloadEnabled(true);
      lib.setDownloadMode('external_mdm');
      expect(lib.labsDownloadEnabled, isTrue);
      expect(lib.downloadMode, 'external_mdm');

      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => lib.downloadQueue.isEmpty);

      final offlineDir = lib.offlineDirectory(chIds.first);
      expect(offlineDir, isNotNull);
      expect(offlineDir!.existsSync(), isTrue);
      final saved = File(p.join(offlineDir.path, 'chapter.cbz'));
      expect(saved.existsSync(), isTrue);
      final original = await saved.readAsBytes();

      await LabsConfig.instance.lockAndResetDefaults();

      expect(LabsConfig.instance.unlocked, isFalse);
      expect(lib.labsDownloadEnabled, isFalse);
      expect(lib.downloadMode, 'builtin');
      expect(offlineDir.existsSync(), isTrue);
      expect(await saved.readAsBytes(), original);
    });
  });

  group('Concurrent download engine & loopback HTTP benchmark', () {
    test('MDM submits one verified CBZ per multi-page chapter', () async {
      final server = await _LoopbackImageServer.start(delay: const Duration(milliseconds: 120));
      addTearDown(server.close);
      final host = _LoopbackHttpHost(root, serverPort: server.port, pagesPerChapter: 4);
      final lib = Library(root, host: host, mdm: const _TestMdm());
      addTearDown(lib.dispose);
      LabsConfig.instance.resetForTesting(unlocked: true);
      lib.setDownloadMode('external_mdm');
      lib.setDownloadAsCbz(false);
      _registerSource(lib, '10', 'MDM');
      final bookId = _insertBook(lib);
      final ids = _insertChapters(lib, bookId, 2);
      final routes = <int, List<String>>{};
      lib.addListener(() {
        for (final t in lib.downloadQueue) {
          final log = routes.putIfAbsent(t.chapterId, () => []);
          if (log.isEmpty || log.last != t.route) log.add(t.route);
        }
      });
      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => lib.downloadQueue.isEmpty, timeout: const Duration(seconds: 80));
      expect(server.totalRequests, 8);
      for (final id in ids) {
        expect(routes[id], contains('MDM 整话校验完成'), reason: routes.toString());
        expect(routes[id]!.where((r) => r.startsWith('MDM ·')), hasLength(1));
        final dir = lib.offlineDirectory(id)!;
        final file = File(p.join(dir.path, 'chapter.cbz'));
        expect(lib.downloadedBookDirectory(bookId), isNotNull);
        final book = lib.rows('SELECT * FROM books WHERE id=?', [bookId]).single;
        final chapter = lib.rows('SELECT * FROM chapters WHERE id=?', [id]).single;
        final pages = await lib.pages(book, chapter);
        expect(pages, hasLength(4));
        for (var index = 0; index < pages.length; index++) {
          expect(await lib.image(book, chapter, pages[index], index), _validPngBytes);
        }
        final zip = ZipDecoder().decodeBytes(await file.readAsBytes(), verify: true);
        expect(zip.files.map((e) => e.name).where((n) => n.endsWith('.png')),
            ['0001.png', '0002.png', '0003.png', '0004.png']);
        expect(dir.listSync().where((f) => f.path.endsWith('.img')), isEmpty);
      }
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('switching off MDM mid-chapter keeps the complete local CBZ', () async {
      final server = await _LoopbackImageServer.start(delay: const Duration(milliseconds: 200));
      addTearDown(server.close);
      final host = _LoopbackHttpHost(root, serverPort: server.port, pagesPerChapter: 3);
      final lib = Library(root, host: host, mdm: const _TestMdm());
      addTearDown(lib.dispose);
      LabsConfig.instance.resetForTesting(unlocked: true);
      lib.setDownloadMode('external_mdm');
      _registerSource(lib, '10', 'MDM');
      final bookId = _insertBook(lib);
      final id = _insertChapters(lib, bookId, 1).single;
      lib.enqueueBookDownloads(bookId);
      var verified = false;
      lib.addListener(() {
        verified |= lib.downloadQueue.any((task) => task.route == 'MDM 整话校验完成');
      });
      await _waitUntil(() => server.totalRequests > 0);
      lib.setDownloadMode('builtin');
      await _waitUntil(() => lib.downloadQueue.isEmpty);
      expect(verified, isTrue);
      final dir = lib.offlineDirectory(id)!;
      final file = File(p.join(dir.path, 'chapter.cbz'));
      final zip = ZipDecoder().decodeBytes(await file.readAsBytes(), verify: true);
      expect(zip.files.where((e) => e.name.endsWith('.png')), hasLength(3));
      expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    });

    test('MDM rejects output outside the temporary chapter folder', () async {
      expect(await const _TestMdm().receiveChapter(archive: File(p.join(root.path,'test.cbz')),
        fileName: '../outside.cbz', finished: () => true, cancelled: () => false,
        onSubmitted: () => fail('should not submit')), isFalse);
    });

    test('1/1 mode caps server peak at 1 and active chapters peak at 1',
        () async {
      final server = await _LoopbackImageServer.start(
        delay: const Duration(milliseconds: 25),
      );
      addTearDown(server.close);
      final host = _LoopbackHttpHost(
        root,
        serverPort: server.port,
        pagesPerChapter: 4,
      );
      final lib = Library(root, host: host);
      addTearDown(lib.dispose);

      lib.setDownloadConcurrency(1);
      lib.setDownloadImageThreads(1);

      _registerSource(lib, '10', '单线程图源');
      final bookId = _insertBook(lib);
      final chIds = _insertChapters(lib, bookId, 3);

      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => lib.downloadQueue.isEmpty);

      final metrics = lib.downloadMetrics;
      expect(server.totalRequests, 12);
      expect(server.peakInFlight, 1);
      expect(metrics['peakChapters'], 1);
      expect(metrics['peakImageRequests'], 1);
      expect(metrics['completedPages'], 12);
      for (final chId in chIds) {
        expect(lib.offlineDirectory(chId), isNotNull);
      }
    });

    for (final streaming in [false, true]) {
      test('102 chapters at 12/32 with streaming=$streaming', () async {
        const count = 102;
        const pages = 16;
        final server = await _LoopbackImageServer.start();
        addTearDown(server.close);
        final host = streaming
            ? _StreamingMockHost(root,
                pagesPerChapter: pages, stepDelay: Duration.zero)
            : _LoopbackHttpHost(root,
                serverPort: server.port, pagesPerChapter: pages);
        final lib = Library(root, host: host);
        addTearDown(lib.dispose);
        await LabsConfig.instance.unlock();
        lib.setLabsDownloadEnabled(true);
        lib.setLabsDownloadChapters(12);
        lib.setLabsDownloadImages(32);
        _registerSource(lib, '10', 'Batch');
        final bookId = _insertBook(lib);
        final ids = _insertChapters(lib, bookId, count);
        var updates = 0;
        var notifications = 0;
        lib.downloadProgress.addListener(() => updates++);
        lib.addListener(() => notifications++);
        final watch = Stopwatch()..start();
        var lastTick = 0;
        var maxGap = 0;
        final timer = Timer.periodic(const Duration(milliseconds: 10), (_) {
          final now = watch.elapsedMilliseconds;
          if (now - lastTick > maxGap) maxGap = now - lastTick;
          lastTick = now;
        });
        addTearDown(timer.cancel);
        expect(lib.enqueueChapters(lib.book(bookId), lib.chapters(bookId)), count);
        expect(notifications, lessThan(count));
        await _waitUntil(() => lib.downloadQueue.isEmpty,
            timeout: const Duration(seconds: 90));
        timer.cancel();
        final metrics = lib.downloadMetrics;
        printOnFailure('102 chapters streaming=$streaming: $metrics, '
            'progress updates=$updates, max tick gap=${maxGap}ms');
        expect(metrics['peakChapters'], 12);
        expect(metrics['completedPages'], count * pages);
        expect(updates, inInclusiveRange(1, watch.elapsedMilliseconds ~/ 150 + 1));
        expect(maxGap, lessThan(2000));
        if (host is _StreamingMockHost) {
          expect(host.enqueueCalls, hasLength(count));
          expect(host.enqueueCalls.every((c) => c['maxGlobalImages'] == 32), isTrue);
        } else {
          expect(server.totalRequests, count * pages);
          expect(metrics['peakImageRequests'], 32);
          expect(server.peakInFlight, lessThanOrEqualTo(32));
        }
        for (final id in ids) {
          expect(lib.offlineDirectory(id), isNotNull);
        }
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    test('12/128 mode runs 12 chapters x 16 pages = 192 pages with shared global semaphore & UI responsiveness',
        () async {
      final server = await _LoopbackImageServer.start(
        delay: const Duration(milliseconds: 60),
      );
      addTearDown(server.close);
      final host = _LoopbackHttpHost(
        root,
        serverPort: server.port,
        pagesPerChapter: 16,
      );
      final lib = Library(root, host: host);
      addTearDown(lib.dispose);

      await LabsConfig.instance.unlock();
      lib.setLabsDownloadEnabled(true);
      lib.setLabsDownloadChapters(12);
      lib.setLabsDownloadImages(128);

      _registerSource(lib, '10', '高并发图源');
      final bookId = _insertBook(lib);
      final chIds = _insertChapters(lib, bookId, 12);

      // Measure event-loop tick max latency (UI responsiveness proxy).
      var maxTickLatencyMs = 0;
      var lastTick = DateTime.now();
      final tickTimer = Timer.periodic(const Duration(milliseconds: 10), (_) {
        final now = DateTime.now();
        final deltaMs = now.difference(lastTick).inMilliseconds;
        final lagMs = deltaMs > 10 ? deltaMs - 10 : 0;
        if (lagMs > maxTickLatencyMs) {
          maxTickLatencyMs = lagMs;
        }
        lastTick = now;
      });
      addTearDown(tickTimer.cancel);

      final watch = Stopwatch()..start();
      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => lib.downloadQueue.isEmpty);
      watch.stop();
      tickTimer.cancel();

      final metrics = lib.downloadMetrics;
      final elapsedSec = watch.elapsedMilliseconds / 1000.0;
      final throughput = elapsedSec > 0 ? 192 / elapsedSec : 0.0;
      final maxRssMb = ProcessInfo.maxRss / (1024 * 1024);

      // ignore: avoid_print
      print(
        '[BENCHMARK 12/128] pages=192, elapsed=${watch.elapsedMilliseconds}ms, '
        'throughput=${throughput.toStringAsFixed(1)} pages/s, '
        'peakChapters=${metrics['peakChapters']}, '
        'peakImageRequests=${metrics['peakImageRequests']}, '
        'serverPeakInFlight=${server.peakInFlight}, '
        'maxRss=${maxRssMb.toStringAsFixed(1)}MB, '
        'eventLoopMaxLag=${maxTickLatencyMs}ms',
      );

      expect(server.totalRequests, 192);
      expect(metrics['peakChapters'] as int, greaterThan(4));
      expect(metrics['peakChapters'] as int, lessThanOrEqualTo(12));
      expect(server.peakInFlight, greaterThan(8));
      expect(server.peakInFlight, lessThanOrEqualTo(128));
      expect(metrics['peakImageRequests'] as int, greaterThan(8));
      expect(metrics['peakImageRequests'] as int, lessThanOrEqualTo(128));
      expect(metrics['completedPages'], 192);
      for (final chId in chIds) {
        expect(lib.offlineDirectory(chId), isNotNull);
      }
    });

    test('lowering concurrency mid-download (12/128 -> 2/4) drops zero tasks and finishes all pages',
        () async {
      final server = await _LoopbackImageServer.start(
        delay: const Duration(milliseconds: 35),
      );
      addTearDown(server.close);
      final host = _LoopbackHttpHost(
        root,
        serverPort: server.port,
        pagesPerChapter: 8,
      );
      final lib = Library(root, host: host);
      addTearDown(lib.dispose);

      await LabsConfig.instance.unlock();
      lib.setLabsDownloadEnabled(true);
      lib.setLabsDownloadChapters(12);
      lib.setLabsDownloadImages(128);

      _registerSource(lib, '10', '动态降额图源');
      final bookId = _insertBook(lib);
      final chIds = _insertChapters(lib, bookId, 8);

      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => server.inFlight >= 8);

      // Lower limits mid-flight.
      lib.setLabsDownloadChapters(2);
      lib.setLabsDownloadImages(4);

      await _waitUntil(() => lib.downloadQueue.isEmpty);

      expect(server.totalRequests, 64);
      expect(lib.downloadMetrics['completedPages'], 64);
      for (final chId in chIds) {
        expect(lib.offlineDirectory(chId), isNotNull);
      }
    });

    test('pause, resume, and cancel clean up cleanly', () async {
      final gate = Completer<void>();
      final server = await _LoopbackImageServer.start(
        delay: const Duration(milliseconds: 10),
      );
      addTearDown(server.close);
      var firstStarted = false;
      final host = _LoopbackHttpHost(
        root,
        serverPort: server.port,
        pagesPerChapter: 2,
        onImageRequest: (sourceId, command) async {
          firstStarted = true;
          await gate.future;
          return base64Encode(_validPngBytes);
        },
      );
      final lib = Library(root, host: host);
      addTearDown(lib.dispose);

      lib.setDownloadConcurrency(1);
      lib.setDownloadImageThreads(1);

      _registerSource(lib, '10', '队列控制图源');
      final bookId = _insertBook(lib);
      final chIds = _insertChapters(lib, bookId, 3);

      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => firstStarted);

      final stage = Directory(
          lib.rows('SELECT path FROM pending_downloads').single['path'] as String);
      for (var i = 0; i < 2; i++) {
        expect(await File(p.join(stage.path, '$i.img')).length(), 0);
      }
      expect(lib.downloads[chIds.first], 0);
      expect(lib.offlineDirectory(chIds.first), isNull);

      // Pause queue: queued tasks become paused.
      lib.pauseDownloads();
      expect(lib.downloadsPaused, isTrue);
      expect(
        lib.downloadQueue
            .where((t) => t.chapterId != chIds[0])
            .every((t) => t.status == 'paused'),
        isTrue,
      );

      // Cancel chIds[0] (in-flight) and chIds[1] (paused).
      lib.cancelDownload(chIds[0]);
      lib.cancelDownload(chIds[1]);
      gate.complete();

      await _waitUntil(
        () => !lib.downloads.containsKey(chIds[0]),
      );
      expect(lib.offlineDirectory(chIds[0]), isNull);
      expect(lib.offlineDirectory(chIds[1]), isNull);

      await _waitUntil(() => !stage.existsSync());

      // Resume downloads: chIds[2] should complete cleanly.
      lib.resumeDownloads();
      await _waitUntil(() => lib.downloadQueue.isEmpty);
      expect(lib.offlineDirectory(chIds[2]), isNotNull);
    });

    test('disk-full FileSystemException (errorCode 112) pauses the download queue',
        () async {
      final server = await _LoopbackImageServer.start(delay: Duration.zero);
      addTearDown(server.close);
      final host = _LoopbackHttpHost(
        root,
        serverPort: server.port,
        pagesPerChapter: 2,
        onImageRequest: (sourceId, command) async {
          throw const FileSystemException(
            'There is not enough space on the disk.',
            'C:\\fake\\0.img',
            OSError('No space left on device', 112),
          );
        },
      );
      final lib = Library(root, host: host);
      addTearDown(lib.dispose);

      lib.setDownloadConcurrency(1);
      _registerSource(lib, '10', '磁盘满图源');
      final bookId = _insertBook(lib);
      final chIds = _insertChapters(lib, bookId, 2);

      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => lib.downloadsPaused);

      expect(lib.downloadsPaused, isTrue);
      expect(
        lib.downloadQueue.firstWhere((t) => t.chapterId == chIds[0]).status,
        'failed',
      );
      expect(
        lib.downloadQueue.firstWhere((t) => t.chapterId == chIds[1]).status,
        'paused',
      );
    });

    test('only expired journal entries with matching markers are cleaned', () {
      final first = Library(root);
      final dir = Directory(p.join(root.path, 'offline', 'chapter-999-old'))
        ..createSync(recursive: true);
      final token = 'a' * 32;
      File(p.join(dir.path, '.yomihime-pending')).writeAsStringSync(token);
      File(p.join(dir.path, '0.img')).writeAsBytesSync(_validPngBytes);
      first.db.execute(
          'INSERT INTO pending_downloads(path,token,created) VALUES(?,?,0)',
          [dir.resolveSymbolicLinksSync(), token]);
      first.dispose();
      final second = Library(root);
      addTearDown(second.dispose);
      expect(dir.existsSync(), isFalse);
    });
    test('unmarked chapter directories survive Library reopen', () async {
      final orphanDir =
          Directory(p.join(root.path, 'offline', 'chapter-999-orphan'))
            ..createSync(recursive: true);
      File(p.join(orphanDir.path, '0.img'))
          .writeAsBytesSync(_validPngBytes, flush: true);

      expect(orphanDir.existsSync(), isTrue);

      final lib = Library(root);
      addTearDown(lib.dispose);

      expect(orphanDir.existsSync(), isTrue);
    });
  });

  group('Worker streaming download bridge', () {
    test('a missing worker task retries through the source instead of polling forever', () async {
      final host = _StreamingMockHost(root, pagesPerChapter: 2)..loseTask = true;
      final lib = Library(root, host: host);
      addTearDown(lib.dispose);
      await LabsConfig.instance.unlock();
      lib.setLabsDownloadEnabled(true);
      _registerSource(lib, '10', '流式图源');
      final bookId = _insertBook(lib);
      final id = _insertChapters(lib, bookId, 1).single;
      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => lib.downloadQueue.isEmpty);
      expect(host.enqueueCalls, hasLength(1));
      expect(lib.offlineDirectory(id), isNotNull);
    });

    test('uses dlEnqueue/dlStatus/dlSetLimits when Labs streaming is enabled and packs CBZ atomically',
        () async {
      final host = _StreamingMockHost(
        root,
        pagesPerChapter: 3,
        stepDelay: const Duration(milliseconds: 10),
      );
      final lib = Library(root, host: host);
      addTearDown(lib.dispose);

      await LabsConfig.instance.unlock();
      lib.setLabsDownloadEnabled(true);
      lib.setLabsDownloadChapters(6);
      lib.setLabsDownloadImages(32);
      lib.setDownloadAsCbz(true);

      _registerSource(lib, '10', '流式图源');
      final bookId = _insertBook(lib);
      final chIds = _insertChapters(lib, bookId, 1);

      final initialLengths = <int>[];
      host.beforeStreaming = (path) {
        for (var i = 0; i < 3; i++) {
          initialLengths.add(File(p.join(path, '$i.img')).lengthSync());
        }
      };
      lib.enqueueBookDownloads(bookId);
      await _waitUntil(() => lib.downloadQueue.isEmpty);

      expect(host.limitsCalls, isNotEmpty);
      expect(initialLengths, [0, 0, 0]);
      expect(host.limitsCalls.last['maxChapters'], 6);
      expect(host.limitsCalls.last['maxGlobalImages'], 32);
      expect(host.enqueueCalls.length, 1);
      expect(host.enqueueCalls.first['source'], '10');
      expect((host.enqueueCalls.first['pages'] as List).length, 3);

      final offlineDir = lib.offlineDirectory(chIds.first);
      expect(offlineDir, isNotNull);
      expect(File(p.join(offlineDir!.path, 'chapter.cbz')).existsSync(), isTrue);
    });
  });
}
