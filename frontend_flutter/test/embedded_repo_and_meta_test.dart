import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

final _validPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final _validPngBase64 = base64Encode(_validPngBytes);

class _MetaFakeHost extends ExtensionHost {
  _MetaFakeHost(
    super.home, {
    this.metaResult = const {},
    this.inspectSources = const [],
  });

  final JsonMap metaResult;
  final List<JsonMap> inspectSources;

  @override
  Future<JsonMap> inspectMeta(String path) async => metaResult;

  @override
  Future<JsonMap> inspect(
    String jar, {
    String? apk,
    String? runtime,
    JsonMap? entry,
  }) async {
    await File(jar).writeAsBytes([1, 2, 3, 4], flush: true);
    return {'accepted': inspectSources, 'skipped': <JsonMap>[]};
  }

  @override
  Future<JsonMap> signature(String path) async => {
        'signers': const <String>[],
        'signatureVerified': false,
        'scheme': 'none',
      };

  @override
  Future<void> close() async {}
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('yomihime-repo-meta-');
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  test('catalog follows 302 redirect, normalizes Keiyoushi entries, and installEntry follows redirect',
      () async {
    final fakeJarBytes = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]);
    final fakeJarSha = sha256.convert(fakeJarBytes).toString();
    String? seenUa;
    String? seenAccept;
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));

    srv.listen((req) async {
      seenUa ??= req.headers.value(HttpHeaders.userAgentHeader);
      seenAccept ??= req.headers.value(HttpHeaders.acceptHeader);
      switch (req.uri.path) {
        case '/entry/index.min.json':
          req.response.statusCode = 302;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            '/v2/index.min.json',
          );
          break;
        case '/v2/index.min.json':
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode([
            {
              'name': 'Tachiyomi: Demo Reader',
              'pkg': 'eu.kanade.tachiyomi.extension.zh.demo',
              'apk': 'demo-v1.apk',
              'lang': 'zh',
              'version': '1.4.9',
              'code': '9',
              'nsfw': 1,
              'sha256': fakeJarSha,
            },
            {
              'name': 'Direct Path Ext',
              'pkg': 'eu.kanade.tachiyomi.extension.en.direct',
              'apk': 'apk/direct-v2.apk',
              'lang': 'en',
              'version': '1.4.2',
              'code': 2,
              'nsfw': 0,
            },
          ]));
          break;
        case '/v2/apk/demo-v1.apk':
          req.response.statusCode = 307;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            '/cdn/demo-v1.apk',
          );
          break;
        case '/cdn/demo-v1.apk':
          req.response.add(fakeJarBytes);
          break;
        default:
          req.response.statusCode = 404;
      }
      await req.response.close();
    });

    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final fakeHost = _MetaFakeHost(
      root,
      metaResult: {
        'pkg': 'eu.kanade.tachiyomi.extension.zh.demo',
        'name': 'Demo Reader',
        'version': '1.4.9',
        'code': 9,
        'lang': 'zh',
        'nsfw': true,
        'iconBase64': _validPngBase64,
      },
      inspectSources: [
        {'id': '12345', 'name': 'Demo Reader', 'lang': 'zh'},
      ],
    );
    final lib = Library(root, host: fakeHost);
    try {
      final rawUrl = 'http://127.0.0.1:${srv.port}/entry/index.min.json';
      final added = lib.addRepo(
        'tachiyomi://add-repo?url=${Uri.encodeQueryComponent(rawUrl)}',
      );
      expect(added, rawUrl);

      final entries = await lib.catalog(added);
      expect(entries.length, 2);
      expect(seenUa, isNotNull);
      expect(seenUa, contains('Yomihime'));
      expect(seenAccept, contains('application/json'));

      final demo = entries[0];
      expect(demo['name'], 'Demo Reader');
      expect(demo['code'], 9);
      expect(
        demo['url'],
        'http://127.0.0.1:${srv.port}/v2/apk/demo-v1.apk',
      );
      expect(
        demo['iconUrl'],
        'http://127.0.0.1:${srv.port}/v2/icon/eu.kanade.tachiyomi.extension.zh.demo.png',
      );
      expect(demo['nsfw'], isTrue);

      final direct = entries[1];
      expect(
        direct['url'],
        'http://127.0.0.1:${srv.port}/v2/apk/direct-v2.apk',
      );

      await lib.installEntry(demo);
      expect(lib.plugins.length, 1);
      final plugin = lib.plugins.single;
      expect(plugin['name'], 'Demo Reader');
      expect(plugin['pkg'], 'eu.kanade.tachiyomi.extension.zh.demo');
      expect(plugin['version'], '1.4.9');
      expect(plugin['code'], 9);
      expect(plugin['lang'], 'zh');
      expect(plugin['nsfw'], isTrue);
      final iconPath = plugin['iconPath'] as String;
      expect(iconPath, isNotEmpty);
      expect(File(iconPath).existsSync(), isTrue);
    } finally {
      HttpOverrides.global = prevOverrides;
      lib.dispose();
    }
  });

  test('local install persists extracted metadata & icon and uninstall cleans them up',
      () async {
    final fakeHost = _MetaFakeHost(
      root,
      metaResult: {
        'pkg': 'eu.kanade.tachiyomi.extension.zh.localext',
        'name': 'Tachiyomi: Local Comic',
        'version': '1.5.12',
        'code': 12,
        'lang': 'zh',
        'nsfw': true,
        'iconBase64': _validPngBase64,
      },
      inspectSources: [
        {'id': '88801', 'name': 'Local Comic', 'lang': 'zh'},
      ],
    );
    final lib = Library(root, host: fakeHost);
    try {
      final localJar = File(p.join(root.path, 'random-file.jar'));
      await localJar.writeAsBytes([9, 8, 7, 6], flush: true);

      await lib.install(localJar);
      final plugin = lib.plugins.single;
      final jarPath = plugin['jar'] as String;
      final iconPath = plugin['iconPath'] as String;
      expect(plugin['label'], 'Local Comic');
      expect(plugin['name'], 'Local Comic');
      expect(plugin['pkg'], 'eu.kanade.tachiyomi.extension.zh.localext');
      expect(plugin['version'], '1.5.12');
      expect(plugin['code'], 12);
      expect(plugin['lang'], 'zh');
      expect(plugin['nsfw'], isTrue);
      expect(iconPath, endsWith('.png'));
      expect(File(iconPath).existsSync(), isTrue);
      expect(lib.option('source.nsfw.88801'), '1');

      await lib.uninstall(jarPath);
      expect(lib.plugins, isEmpty);
      expect(File(iconPath).existsSync(), isFalse);
      expect(lib.option('plugin.meta.$jarPath'), isEmpty);
    } finally {
      lib.dispose();
    }
  });

  testWidgets('Plugins tab add button fetches repo catalog without nested run skip',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final srv = await tester.runAsync(
      () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    addTearDown(() => srv!.close(force: true));
    var hitCount = 0;
    srv!.listen((req) async {
      if (req.uri.path == '/index.min.json') {
        hitCount++;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode([
          {
            'name': 'Tachiyomi: Live Repo Plugin',
            'pkg': 'eu.kanade.tachiyomi.extension.zh.liverepo',
            'apk': 'liverepo.apk',
            'lang': 'zh',
            'version': '1.4.3',
            'code': 3,
            'nsfw': 0,
          },
        ]));
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });

    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final lib = Library(root, host: _MetaFakeHost(root));
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Bookshelf(
            library: lib,
            tab: 3,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('插件'));
      await tester.pumpAndSettle();

      final repoUrl = 'http://127.0.0.1:${srv.port}/index.min.json';
      await tester.enterText(
        find.widgetWithText(TextField, '插件仓库地址'),
        repoUrl,
      );
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.text('添加'));
        await tester.pump();
        for (var i = 0; i < 60; i++) {
          if (hitCount > 0 && find.text('Live Repo Plugin').evaluate().isNotEmpty) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      });
      await tester.pump(const Duration(milliseconds: 200));

      expect(lib.repos.map((r) => r['url']), contains(repoUrl));
      expect(hitCount, greaterThanOrEqualTo(1));
      expect(find.text('Live Repo Plugin'), findsOneWidget);
    } finally {
      HttpOverrides.global = prevOverrides;
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  final runtime = Platform.environment['YOMIHIME_PLUGIN_BUNDLE'];
  test('packaged JVM reads protobuf catalogs and retains JSON checksums',
      () async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    final lib = Library(root, bundle: runtime);
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = 'http://127.0.0.1:${srv.port}';
    final checksum = sha256.convert(utf8.encode('expected')).toString();
    List<int> field(int tag, List<int> bytes) =>
        [...(tag == 101 ? [0xaa, 0x06] : [tag * 8 + 2]), bytes.length, ...bytes];
    final legacy = field(1, [
      ...field(2, utf8.encode('example.plugin')),
      ...field(3, field(1, utf8.encode('example.apk'))),
      40, 7,
    ]);
    srv.listen((request) async {
      switch (request.uri.path) {
        case '/wrapped.pb':
          request.response.add(gzip.encode(field(101, legacy)));
        case '/legacy.pb':
          request.response.add(legacy);
        case '/index.bin':
          request.response.write(jsonEncode([
            {'pkg': 'example.plugin', 'code': 7, 'url': 'example.apk',
             'sha256': checksum},
          ]));
        default:
          request.response.write('unexpected');
      }
      await request.response.close();
    });
    try {
      expect(await lib.host.ping(), 'ready');
      for (final path in ['legacy.pb', 'wrapped.pb']) {
        final entry = (await lib.catalog('$base/$path')).single;
        expect(entry['pkg'], 'example.plugin');
        expect(entry['code'], 7);
        expect(entry['url'], '$base/example.apk');
      }
      final entry = (await lib.catalog('$base/index.bin')).single;
      expect(entry['sha256'], checksum);
      await expectLater(lib.installEntry(entry), throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', '插件校验失败')));
    } finally {
      await srv.close(force: true);
      await lib.host.close();
      lib.dispose();
    }
  }, skip: runtime == null || runtime.isEmpty);

  test('real JVM inspectMeta reads metadata from YOMIHIME_TEST_APK', () async {
    final bundle = Platform.environment['YOMIHIME_PLUGIN_BUNDLE'];
    final apkPath = Platform.environment['YOMIHIME_TEST_APK'];
    if (bundle == null ||
        bundle.isEmpty ||
        apkPath == null ||
        apkPath.isEmpty ||
        !File(apkPath).existsSync()) {
      return;
    }
    final host = ExtensionHost(root, bundle: bundle);
    try {
      final meta = await host.inspectMeta(apkPath);
      expect((meta['pkg'] as String?)?.isNotEmpty, isTrue);
      expect((meta['name'] as String?)?.isNotEmpty, isTrue);
      expect((meta['version'] as String?)?.isNotEmpty, isTrue);
      expect((meta['code'] as int? ?? 0) > 0, isTrue);
    } finally {
      await host.close();
    }
  });
}
