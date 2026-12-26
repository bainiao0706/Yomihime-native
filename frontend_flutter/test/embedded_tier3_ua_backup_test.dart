import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';

void main() {
  final bundle = Platform.environment['YOMIHIME_PLUGIN_BUNDLE'];
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tier3_ua_backup_');
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  test('writeBackup -> readBackup round-trip exports online books and skips local',
      () async {
    final host = ExtensionHost(root, bundle: bundle);
    addTearDown(host.close);

    final outPath = p.join(root.path, 'nested', 'export.tachibk');
    const visitedUs = 1700000000123000;
    final payload = <String, dynamic>{
      'format': 'yomihime/1',
      'books': [
        {
          'source': 'local',
          'url': '/local/book',
          'title': '本地漫画',
          'cover': '',
          'labels': ['本地'],
          'chapters': [
            {
              'url': '/local/ch1',
              'name': '第1话',
              'page': 3,
              'total': 10,
              'visited': visitedUs,
              'finished': 1,
              'bookmark': 1,
              'marked': 1,
              'number': 1,
            }
          ],
        },
        {
          'source': '0',
          'url': '/zero/book',
          'title': '零源漫画',
          'cover': '',
          'labels': ['无效'],
          'chapters': <dynamic>[],
        },
        {
          'source': 'not-a-number',
          'url': '/bad/book',
          'title': '非数字源',
          'cover': '',
          'labels': <dynamic>[],
          'chapters': <dynamic>[],
        },
        {
          'source': '123456789012345',
          'url': '/manga/alpha',
          'title': 'Alpha',
          'cover': 'https://example.com/alpha.jpg',
          'labels': ['冒险', '动作', '冒险', '   '],
          'chapters': [
            {
              'url': '/manga/alpha/ch1',
              'name': '第1话',
              'page': 9,
              'total': 20,
              'visited': visitedUs,
              'finished': 1,
              'bookmark': 1,
              'marked': 1,
              'number': 1,
            },
            {
              'url': '/manga/alpha/ch2',
              'name': '第2话',
              'page': 1,
              'total': 15,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
              'number': 2,
            },
          ],
        },
        {
          'source': '-987654321',
          'url': '/manga/beta',
          'title': 'Beta',
          'cover': 'https://example.com/beta.jpg',
          'labels': ['动作', '悬疑'],
          'chapters': [
            {
              'url': '/manga/beta/ch1',
              'name': '序章',
              'page': 0,
              'total': 5,
              'visited': visitedUs,
              'finished': 0,
              'bookmark': 1,
              'marked': 0,
              'number': 0,
            }
          ],
        },
      ],
    };

    final exported = await host.writeBackup(outPath, payload);
    expect(exported, 2);
    expect(File(outPath).existsSync(), isTrue);
    expect(File('$outPath.tmp').existsSync(), isFalse);

    final restored = await host.readBackup(outPath);
    expect(restored['total'], 2);
    final books = (restored['books'] as List).cast<JsonMap>();
    expect(books, hasLength(2));

    final alpha = books.firstWhere((b) => b['source'] == '123456789012345');
    expect(alpha['url'], '/manga/alpha');
    expect(alpha['title'], 'Alpha');
    expect(alpha['cover'], 'https://example.com/alpha.jpg');
    expect((alpha['labels'] as List).toSet(), {'冒险', '动作'});
    final alphaChapters = (alpha['chapters'] as List).cast<JsonMap>();
    expect(alphaChapters, hasLength(2));
    final ch1 = alphaChapters.firstWhere((c) => c['url'] == '/manga/alpha/ch1');
    expect(ch1['page'], 9);
    expect(ch1['finished'], 1);
    expect(ch1['bookmark'], 1);
    expect(ch1['visited'], visitedUs);
    final ch2 = alphaChapters.firstWhere((c) => c['url'] == '/manga/alpha/ch2');
    expect(ch2['page'], 1);
    expect(ch2['finished'], 0);
    expect(ch2['bookmark'], 0);
    expect(ch2['visited'], 0);

    final beta = books.firstWhere((b) => b['source'] == '-987654321');
    expect((beta['labels'] as List).toSet(), {'动作', '悬疑'});
    final betaCh = ((beta['chapters'] as List).single as JsonMap);
    expect(betaCh['page'], 1);
    expect(betaCh['finished'], 0);
    expect(betaCh['bookmark'], 1);
    expect(betaCh['visited'], visitedUs);
  }, skip: bundle == null);

  test('ExtensionHost sanitizes CRLF in userAgentProvider and pings cleanly',
      () async {
    var cfg = (ua: '  CustomAgent/1.0\r\nX-Injected: evil\n  ', force: true);
    final host = ExtensionHost(
      root,
      bundle: bundle,
      userAgentProvider: () => cfg,
    );
    addTearDown(host.close);

    expect(await host.ping(), 'ready');

    // Toggle UA config to verify worker restarts cleanly with updated flags.
    cfg = (ua: '   \r\n   ', force: true);
    expect(await host.ping(), 'ready');
  }, skip: bundle == null);
}
