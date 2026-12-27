import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:archive/archive_io.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/bookshelf.dart';

class _AniClient implements HttpClient {
  _AniClient(this.target, this.inner);
  final Uri target;
  final HttpClient inner;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.host, 'graphql.anilist.co');
    return inner.openUrl(method, target);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final overrides = HttpOverrides.current;
  setUpAll(() {
    HttpOverrides.global = null;
  });
  tearDownAll(() {
    HttpOverrides.global = overrides;
  });
  final bundle = Platform.environment['YOMIHIME_PLUGIN_BUNDLE'];
  late Directory dir;
  late Library lib;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('内置服务 ');
    lib = Library(dir, bundle: bundle);
  });
  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    await dir.delete(recursive: true);
  });
  Map<String, dynamic> sample({int read = 10, int page = 3}) => {
        'format': 'yomihime/1',
        'books': [
          {
            'source': '42',
            'title': '书',
            'url': '/book',
            'cover': '',
            'labels': ['漫画'],
            'chapters': [
              {
                'name': '一',
                'url': '/1',
                'ordinal': 0,
                'added': 1,
                'page': page,
                'total': 10,
                'visited': read,
                'finished': 0,
                'bookmark': 1,
                'marked': 1,
                'number': 1
              }
            ]
          }
        ]
      };
  test('分类、组合筛选、重命名和移除均保留书籍', () {
    lib.merge(sample());
    final id = lib.books.single['id'];
    lib.createCategory('喜爱');
    lib.assign(id, '喜爱', true);
    lib.renameCategory('喜爱', '最爱');
    expect(lib.filtered(label: '最爱', flags: {'未读', '有书签', '读过'}), hasLength(1));
    expect(lib.filtered(label: '最爱', flags: {'已下载'}), isEmpty);
    lib.removeCategory('最爱');
    expect(lib.labels(id), ['漫画']);
    lib.bindTrack(id, 123);
    expect(lib.track(id)!['media'], 123);
    lib.progress(lib.chapters(id).single['id'], 10, 10, finished: true);
    expect(lib.completed(id), 1);
    lib.bindTrack(id, null);
    expect(lib.track(id), isNull);
  });
  test('快照冲突保留较新进度、书签与下载，拒绝远端本地路径并整批回滚', () async {
    lib.merge(sample());
    final c = lib.recent(history: true).single;
    lib.bookmark(c['id'], false);
    lib.db.execute(
        "UPDATE chapters SET offline='C:/private' WHERE id=?", [c['id']]);
    lib.setSecret('ani', 'secret-value');
    expect(lib.secret('ani'), 'secret-value');
    expect(lib.option('secret.ani'), isNot(contains('secret-value')));
    lib.merge(sample(read: 8, page: 1));
    expect(lib.recent(history: true).single['page'], 3);
    lib.merge(sample(read: 20, page: 5));
    final ch = lib.recent(history: true).single;
    expect(ch['page'], 5);
    expect(ch['bookmark'], 0);
    expect(ch['offline'], 'C:/private');
    final file = await lib.backup();
    final bytes = await file.readAsString();
    expect(bytes, isNot(contains('private')));
    expect(bytes, isNot(contains('secret')));
    final bad = sample(read: 40, page: 9);
    bad['books'].add({'source': 'local', 'url': 'C:/'});
    expect(() => lib.merge(bad), throwsFormatException);
    expect(lib.recent(history: true).single['page'], 5);
  }, skip: !Platform.isWindows);
  test('AniList 上报从不回退且只使用绑定编号', () async {
    lib.merge(sample());
    final id = lib.books.single['id'];
    lib.setSecret('ani', 'fixture');
    lib.bindTrack(id, 123);
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    int writes = 0;
    srv.listen((r) async {
      expect(r.headers.value('authorization'), 'Bearer fixture');
      final q = jsonDecode(await utf8.decoder.bind(r).join());
      expect(q['variables']['id'], 123);
      final write = q['query'].startsWith('mutation');
      if (write) {
        writes++;
        expect(q['variables']['p'], 7);
      }
      r.response.write(jsonEncode({
        'data': write
            ? {
                'SaveMediaListEntry': {'progress': 7}
              }
            : {
                'Media': {
                  'mediaListEntry': {'progress': 4}
                }
              }
      }));
      await r.response.close();
    });
    final clients = [HttpClient(), HttpClient(), HttpClient()];
    await HttpOverrides.runZoned(() async {
      expect(await lib.pushTrack(id, progress: 2), 4);
      expect(await lib.pushTrack(id, progress: 7), 7);
    },
        createHttpClient: (_) => _AniClient(
            Uri.parse('http://127.0.0.1:${srv.port}'), clients.removeAt(0)));
    expect(writes, 1);
    expect(lib.track(id)!['synced'], 7);
  }, skip: !Platform.isWindows);
  test('WebDAV 使用条件写入，不向冲突文件重试覆盖', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    int writes = 0;
    srv.listen((r) async {
      expect(r.uri.path, '/dav/yomihime-embedded.json');
      expect(r.headers.value('authorization'), startsWith('Basic '));
      if (r.method == 'GET') {
        r.response.headers.set('etag', '"v1"');
        r.response.add(utf8.encode(jsonEncode(sample())));
      } else {
        expect(r.headers.value('if-match'), '"v1"');
        final data = jsonDecode(await utf8.decoder.bind(r).join());
        expect(data['books'].single['source'], '42');
        writes++;
        r.response.statusCode = writes == 1 ? 204 : 412;
      }
      await r.response.close();
    });
    lib.configure(
        'dav', 'http://127.0.0.1:${srv.port}/dav', 'reader', 'password');
    expect(await lib.syncDav(restoreOnly: true), 1);
    expect(writes, 0);
    expect(lib.books, hasLength(1));
    expect(await lib.syncDav(), 1);
    await expectLater(lib.syncDav(), throwsStateError);
    expect(writes, 2);
    expect(lib.books, hasLength(1));
    expect(() => lib.configure('dav', 'http://example.org', 'user', 'p'),
        throwsFormatException);
  }, skip: !Platform.isWindows);
  test('KOReader 以 CBZ 文件名匹配，拉取不会回退', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final a = Archive();
    for (var i = 0; i < 3; i++) {
      a.addFile(ArchiveFile('$i.png', 1, [i]));
    }
    final f = await File('${dir.path}/test.cbz')
        .writeAsBytes(ZipEncoder().encode(a)!);
    final id = await lib.importLocal(f.path);
    lib.configure('ko', 'http://127.0.0.1:${srv.port}/', 'reader', 'test');
    lib.setKoPolicy('use_remote');
    var target = 2;
    srv.listen((r) async {
      expect(r.headers.value('x-auth-user'), 'reader');
      if (r.method == 'GET') {
        expect(r.uri.path, startsWith('/syncs/progress/'));
        r.response.write(jsonEncode({'progress': '$target'}));
      } else {
        expect(r.uri.path, '/syncs/progress');
        expect(jsonDecode(await utf8.decoder.bind(r).join())['progress'], '2');
      }
      await r.response.close();
    });
    await lib.koSync(lib.chapters(id).single, push: false);
    target = 1;
    await lib.koSync(lib.chapters(id).single, push: false);
    expect(lib.chapters(id).single['page'], 2);
    await lib.koSync(lib.chapters(id).single, push: true);
  }, skip: !Platform.isWindows);
  test('定时任务默认关闭，相同周期只执行一次', () async {
    await lib.runTasks();
    expect(lib.option('taskStatus'), '');
    lib.setOption('interval.backup', '1');
    await Future.wait([lib.runTasks(), lib.runTasks()]);
    await lib.runTasks();
    expect(Directory('${dir.path}/backups').listSync(), hasLength(1));
  });
  test('仓库索引、安装、拒绝版本冒充并保留旧图源', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final apkPath = Platform.environment['YOMIHIME_TEST_APK'];
    final bytes =
        apkPath == null ? <int>[1, 2, 3] : await File(apkPath).readAsBytes();
    srv.listen((r) async {
      if (r.uri.path == '/index.min.json') {
        r.response.write(jsonEncode([
          {
            'pkg': 'eu.kanade.tachiyomi.extension.zh.bilimangayomihime',
            'code': 1,
            'apk': 'local.apk'
          }
        ]));
      } else {
        expect(r.uri.path, '/apk/local.apk');
        r.response.add(bytes);
      }
      await r.response.close();
    });
    final repo = lib.addRepo('http://127.0.0.1:${srv.port}');
    final e = (await lib.catalog(repo)).single;
    expect(lib.upgrade(e), false);
    lib.autoUpdate(repo, true);
    if (apkPath == null) {
      await expectLater(lib.installEntry(e), throwsA(anything));
      expect(lib.plugins, isEmpty);
      return;
    }
    await lib.installEntry(e);
    final id = lib.sources.single['id'];
    final prefs = await lib.options(id, settings: true);
    final pref = prefs.firstWhere((f) => f['type'] == 'choice');
    final value =
        (pref['values'] as List).firstWhere((v) => v != pref['value']);
    await lib.savePreference(id, pref, value);
    expect(
        (await lib.options(id, settings: true))
            .firstWhere((f) => f['key'] == pref['key'])['value'],
        value);
    final site = await lib.site(id);
    await lib.setSession(id, {
      'url': site['url'],
      'cookies': [
        {'name': 'fixture', 'value': 'session', 'path': '/'}
      ]
    });
    expect(lib.option('secret.session.$id'), isNot(contains('fixture')));
    await lib.setSession(id, null);
    expect(await lib.options(id), isNotEmpty);
    final next = {...e, 'code': 2};
    expect(lib.upgrade(next), true);
    await expectLater(lib.installEntry(next), throwsStateError);
    expect(lib.package(e)!['code'], 1);
    expect(lib.sources.single['id'], id);
    final zip = ZipDecoder()
        .decodeBytes(await File(lib.plugins.single['jar']).readAsBytes());
    final xml = zip.findFile('AndroidManifest.xml')!;
    final text = utf8
        .decode(xml.content as List<int>)
        .replaceFirst('android:versionCode="1"', 'android:versionCode="2"');
    final upgraded = Archive();
    for (final f in zip.files) {
      if (f.name != 'AndroidManifest.xml') upgraded.addFile(f);
    }
    final manifest = utf8.encode(text);
    upgraded
        .addFile(ArchiveFile('AndroidManifest.xml', manifest.length, manifest));
    final update = await File('${dir.path}/upgrade.jar')
        .writeAsBytes(ZipEncoder().encode(upgraded)!);
    await lib.install(update, entry: next);
    expect(lib.package(next)!['code'], 2);
    expect(
        (await lib.options(id, settings: true))
            .firstWhere((f) => f['key'] == pref['key'])['value'],
        value);
    await lib.uninstall(lib.plugins.single['jar']);
    expect(lib.package(e), isNull);
  }, skip: bundle == null);
  testWidgets('分类、仓库、同步面板可打开和关闭', (t) async {
    for (final (tab, label) in [(0, '分类与筛选'), (3, '图源仓库'), (4, '备份与同步')]) {
      await t.pumpWidget(MaterialApp(home: Bookshelf(tab: tab, library: lib)));
      await t.pumpAndSettle();
      if (tab == 3) {
        await t.tap(find.byTooltip('更多管理'));
        await t.pumpAndSettle();
        await t.tap(find.text(label));
      } else if (tab == 4) {
        final verticalScroll = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        final tile = find.widgetWithText(ListTile, label);
        await t.scrollUntilVisible(
          tile,
          200,
          scrollable: verticalScroll.first,
        );
        await t.tap(tile);
      } else {
        await t.tap(find.byTooltip(label));
      }
      await t.pumpAndSettle();
      if (tab == 4) {
        expect(find.text('备份、同步与追踪'), findsOneWidget);
        await t.tap(find.byTooltip('打开完整服务面板'));
        await t.pumpAndSettle();
      }
      expect(find.byType(Dialog), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
    }
  });
}
