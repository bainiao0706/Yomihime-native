import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/embedded/reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Library lib;
  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
  final bundle = Platform.environment['YOMIHIME_PLUGIN_BUNDLE'];
  setUp(() {
    root = Directory.systemTemp.createTempSync('书架测试');
    lib = Library(root, bundle: bundle);
  });
  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    await root.delete(recursive: true);
  });
  test('directory order, re-index, privacy and progress after restart',
      () async {
    final book = Directory('${root.path}/书')..createSync();
    for (final n in [10, 2]) {
      final ch = Directory('${book.path}/第$n章')..createSync();
      for (final i in [11, 3, 1]) {
        File('${ch.path}/$i.png').writeAsBytesSync([i]);
      }
    }
    final id = await lib.importLocal(book.path);
    final list = lib.chapters(id);
    expect(list.first['name'], '第2章');
    final reader = EmbeddedReadingData(lib, lib.book(id), list);
    final pages = await reader.loadEp(1);
    expect(pages.success, isTrue, reason: pages.errorMessage);
    expect((await reader.loadImage(1, 1, pages.data[1]).single).data, [3]);
    reader.onReadingProgress(1, 2, 3);
    final private = EmbeddedReadingData(lib, lib.book(id), list, private: true);
    private.onReadingProgress(1, 3, 3);
    expect(private.recordHistory, isFalse);
    lib.dispose();
    lib = Library(root);
    expect(await lib.importLocal(book.path), id);
    expect(lib.recent(history: true).single['page'], 2);
    expect(lib.chapters(id).first['finished'], 0);
    lib.bookmark(list.first['id'], true);
    lib.favorite(id, false);
    expect(lib.books, isEmpty);
    expect(Directory(book.path).existsSync(), isTrue);
    await lib.importLocal(book.path);
    expect(lib.chapters(id).first['bookmark'], 1);
  });
  test('CBZ sorted page bytes, release file handle, reject empty imports',
      () async {
    final file = File('${root.path}/测试.cbz');
    final archive = Archive();
    for (final name in ['10.png', '2.png', 'ComicInfo.xml']) {
      archive.addFile(ArchiveFile(name, png.length, png));
    }
    await file.writeAsBytes(ZipEncoder().encode(archive)!);
    final id = await lib.importLocal(file.path);
    final ch = lib.chapters(id).single;
    final pages = await lib.pages(lib.book(id), ch);
    expect(pages.map((e) => e['url']), ['2.png', '10.png']);
    expect(await lib.image(lib.book(id), ch, pages.first, 0), png);
    await file.rename('${root.path}/moved.cbz');
    await expectLater(lib.add(lib.book(id)), throwsA(anything));
    expect(lib.chapters(id), hasLength(1));
    final empty = Directory('${root.path}/empty')..createSync();
    await expectLater(lib.importLocal(empty.path), throwsStateError);
    expect(lib.books, hasLength(1));
  });
  testWidgets('five tabs work without Java or any backend connection',
      (tester) async {
    for (final i in [0, 1, 2, 3, 4]) {
      await tester
          .pumpWidget(MaterialApp(home: Bookshelf(tab: i, library: lib)));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    expect(find.text('无痕阅读'), findsOneWidget);
  });
  test(
      'compressed backup restores bookmark, history and page without overwriting',
      () async {
    List<int> field(int tag, List<int> value) => [tag, value.length, ...value];
    final url = utf8.encode('/ch');
    final ch = [
      ...field(10, url),
      ...field(18, utf8.encode('第一话')),
      32,
      1,
      40,
      1,
      48,
      8,
      80,
      1
    ];
    final manga = [
      8,
      42,
      ...field(18, utf8.encode('/comic')),
      ...field(26, utf8.encode('测试')),
      130,
      ...field(1, ch),
      136,
      1,
      7,
      194,
      ...field(6, [...field(10, url), 16, 100])
    ];
    final file = File('${root.path}/backup.tachibk');
    await file.writeAsBytes(gzip.encode([
      ...field(10, manga),
      ...field(18, [...field(10, utf8.encode('冒险')), 16, 7])
    ]));
    expect((await lib.importBackup(file.path)).added, 1);
    expect(lib.labels(lib.books.single['id']), ['冒险']);
    final row = lib.recent(history: true).single;
    expect(row['page'], 9);
    expect(row['bookmark'], 1);
    expect(row['finished'], 1);
    lib.progress(row['id'], 5, 15);
    expect((await lib.importBackup(file.path)).skipped, 1);
    expect(lib.recent(history: true).single['page'], 5);
  }, skip: bundle == null);

  test('bundled extension → search → chapter → pages → offline after uninstall',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var broken = true;
    final avifPath = Platform.environment['YOMIHIME_TEST_AVIF'];
    final sample = avifPath == null ? png : await File(avifPath).readAsBytes();
    server.listen((r) {
      r.response.headers.contentType = ContentType('image', 'png');
      r.response.add(broken ? utf8.encode('<html>bad image</html>') : sample);
      r.response.close();
    });
    final jar =
        File('../backend/reader-runtime/build/libs/fixture.jar').absolute;
    await lib.install(jar);
    final src = lib.sources.single['id'];
    expect((await lib.options(src)).map((v) => v['key']), ['0', '0.0', '0.1']);
    final filtered =
        await lib.search(src, '', 1, filters: {'0.0': 1, '0.1': '作者甲'});
    expect(filtered['items'].first['title'], '作者甲');
    await expectLater(
        lib.search(src, '', 1, filters: {'0.0': 3}), throwsStateError);
    final result =
        await lib.search(src, 'http://127.0.0.1:${server.port}/image', 1);
    expect(result['items'].first['title'], '漫画');
    final id = await lib
        .add({'source': src, ...result['items'].first as Map<String, dynamic>});
    final book = lib.book(id), ch = lib.chapters(id).single;
    await expectLater(lib.download(book, ch), throwsFormatException);
    expect(lib.chapters(id).single['offline'], isNull);
    expect(lib.downloads, isEmpty);
    broken = false;
    await lib.download(book, ch);
    await lib.uninstall(lib.plugins.single['jar']);
    expect(lib.sources, isEmpty);
    final local = lib.chapters(id).single;
    final pages = await lib.pages(book, local);
    expect(await lib.image(book, local, pages.single, 0), sample);
    await lib.install(jar);
    expect(lib.sources.single['id'], src);
    await expectLater(lib.install(jar), throwsStateError);
    expect(lib.chapters(id).single['offline'], local['offline']);
  }, skip: bundle == null, timeout: const Timeout(Duration(minutes: 2)));
}
