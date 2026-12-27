import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';

Future<({int width, int height})> _decodeImage(Uint8List data) async {
  final codec = isAvifBytes(data)
      ? await decodeAvifToCodec(data)
      : await ui.instantiateImageCodec(data);
  try {
    final frame = await codec.getNextFrame();
    try {
      if (frame.image.width <= 0 || frame.image.height <= 0) {
        throw StateError('Invalid decoded image dimensions');
      }
      return (width: frame.image.width, height: frame.image.height);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

List<({String label, int index})> _samplePageIndices(int count) {
  if (count <= 0) throw StateError('No pages to decode');
  final targets = <({String label, int index})>[
    (label: 'first', index: 0),
    if (count > 2) (label: 'middle', index: count ~/ 2),
    if (count > 1) (label: 'last', index: count - 1),
  ];
  return targets;
}

// Opt-in live test, always use a new temp library. Does not use client settings.
//
// Modes:
// - Default / YOMIHIME_WEB_FIXTURE: backwards-compatible single-page smoke test.
// - YOMIHIME_FULL_E2E=1: full P0-02 acceptance chain:
//   install -> search -> add -> chapters -> pages -> decode first/middle/last ->
//   chapter 2 page list + first page decode -> record progress -> download ch1 ->
//   dispose & reopen Library -> verify progress persisted -> uninstall plugin ->
//   verify offline re-read & decode succeeds.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  if (Platform.environment['YOMIHIME_LIVE_TEST'] != '1') exit(2);

  final fullE2e = Platform.environment['YOMIHIME_FULL_E2E'] == '1';
  final fixture = Platform.environment['YOMIHIME_WEB_FIXTURE'];
  final liveExt = Platform.environment['YOMIHIME_LIVE_EXT'];
  final liveQuery = Platform.environment['YOMIHIME_LIVE_QUERY'];
  final bundleEnv = Platform.environment['YOMIHIME_JVM_BUNDLE'];
  final bundle = (bundleEnv != null && bundleEnv.isNotEmpty) ? bundleEnv : null;

  final dir = await Directory.systemTemp.createTemp('online-test-');
  Library? lib = Library(dir, bundle: bundle);
  final out = File(p.join(dir.path, 'result.log'));
  void log(String text) =>
      out.writeAsStringSync('$text\n', mode: FileMode.append, flush: true);
  stderr.writeln('site_smoke log: ${out.path}');

  HttpServer? server;
  int code = 1;
  try {
    String query = liveQuery ?? '';
    if (fixture != null) {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      query = 'http://127.0.0.1:${server.port}${fullE2e ? '/multi' : ''}/fixture';
      server.listen((r) {
        if (r.uri.path.endsWith('/fixture')) {
          r.response.headers.contentType = ContentType.html;
          r.response.write('<a id="page" href="/ok.png">Page</a>');
        } else {
          r.response.headers.contentType = ContentType('image', 'png');
          r.response.add(base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='));
        }
        r.response.close();
      });
    }

    final jarPath = (liveExt != null && liveExt.isNotEmpty)
        ? liveExt
        : (fixture ??
            p.join(File(Platform.resolvedExecutable).parent.path, 'examples',
                'bilimanga-yomihime-v1.0.0.jar'));
    final jar = File(jarPath);
    if (!jar.existsSync()) {
      throw StateError('Extension JAR not found: ${jar.path}');
    }

    await lib.install(jar);
    final id = lib.sources.single['id'] as String;
    log('installed $id (${lib.sources.single['name']})');

    final res = await lib.search(id, query, 1);
    final items = (res['items'] as List).cast<Map<String, dynamic>>();
    log('books ${items.length}');
    if (items.isEmpty) throw StateError('Search returned 0 books');

    final bookId = await lib.add({'source': id, ...items.first});
    final book = lib.book(bookId);
    final chapters = lib.chapters(bookId);
    log('chapters ${chapters.length}');
    if (chapters.isEmpty) throw StateError('Book returned 0 chapters');

    final ch1 = chapters.first;
    final ch1Id = ch1['id'] as int;
    final pages = await lib.pages(book, ch1);
    log('pages ${pages.length}');
    if (pages.isEmpty) throw StateError('Chapter 1 returned 0 pages');

    if (!fullE2e) {
      final data = await lib.image(book, ch1, pages.first, 0);
      log('image bytes ${data.length}');
      final dims = await _decodeImage(data);
      log('decoded ${dims.width} x ${dims.height}');
      code = 0;
    } else {
      if (fixture != null && (chapters.length != 2 || pages.length != 3)) {
        throw StateError('Expected the two-chapter WebView fixture');
      }
      // 1. Fetch & decode first, middle, and last page of chapter 1.
      final samples = _samplePageIndices(pages.length);
      for (final s in samples) {
        final data = await lib.image(book, ch1, pages[s.index], s.index);
        final dims = await _decodeImage(data);
        log('ch1 ${s.label} (idx=${s.index}) bytes=${data.length} decoded=${dims.width}x${dims.height}');
      }

      // 2. Switch to chapter 2 (if available) and verify page list + first page decode.
      if (chapters.length >= 2) {
        final ch2 = chapters[1];
        final ch2Pages = await lib.pages(book, ch2);
        log('ch2 pages ${ch2Pages.length} (${ch2['name']})');
        final ch2Data = await lib.image(book, ch2, ch2Pages.first, 0);
        final ch2Dims = await _decodeImage(ch2Data);
        log('ch2 first bytes=${ch2Data.length} decoded=${ch2Dims.width}x${ch2Dims.height}');
      } else {
        log('ch2 skipped (only ${chapters.length} chapter available)');
      }

      // 3. Record reading progress on chapter 1.
      final resumePage = pages.length >= 2 ? (pages.length ~/ 2) + 1 : 1;
      lib.progress(ch1Id, resumePage, pages.length);
      log('progress saved ch1 page=$resumePage total=${pages.length}');

      // 4. Download full chapter 1 offline.
      final cbz = Platform.environment['YOMIHIME_CBZ_TEST'] == '1';
      lib.setDownloadAsCbz(cbz);
      await lib.download(book, ch1);
      final ch1Downloaded =
          lib.chapters(bookId).singleWhere((c) => c['id'] == ch1Id);
      final offlineDir = ch1Downloaded['offline'] as String?;
      if (offlineDir == null ||
          !File(p.join(offlineDir, cbz ? 'chapter.cbz' : 'index.json')).existsSync()) {
        throw StateError('Offline download incomplete for chapter 1');
      }
      log('offline downloaded $offlineDir');

      // 5. Dispose & reopen Library(dir), verify resume progress persisted.
      await lib.host.close();
      lib.dispose();
      lib = null;

      lib = Library(dir, bundle: bundle);
      final reopenedBook = lib.book(bookId);
      final reopenedCh1 =
          lib.chapters(bookId).singleWhere((c) => c['id'] == ch1Id);
      if (reopenedCh1['page'] != resumePage ||
          reopenedCh1['total'] != pages.length ||
          (reopenedCh1['visited'] as int) <= 0) {
        throw StateError(
            'Progress mismatch after reopen: page=${reopenedCh1['page']} total=${reopenedCh1['total']} visited=${reopenedCh1['visited']}');
      }
      log('reopened progress verified page=${reopenedCh1['page']} total=${reopenedCh1['total']}');

      // 6. Uninstall plugin (Library has no separate disable flag) so online source is unavailable.
      final pluginJar =
          lib.sources.singleWhere((s) => s['id'] == id)['jar'] as String;
      await lib.uninstall(pluginJar);
      if (lib.sources.any((s) => s['id'] == id)) {
        throw StateError('Source $id still registered after uninstall');
      }
      log('plugin uninstalled $pluginJar');

      // 7. Offline re-read & decode must still succeed without the plugin installed.
      final offlinePages = await lib.pages(reopenedBook, reopenedCh1);
      if (offlinePages.length != pages.length) {
        throw StateError(
            'Offline page count mismatch: ${offlinePages.length} != ${pages.length}');
      }
      if (offlinePages.any((entry) => entry['offline'] == null)) {
        throw StateError('Offline pages did not resolve to local files');
      }
      for (final s in _samplePageIndices(offlinePages.length)) {
        final data = await lib.image(
            reopenedBook, reopenedCh1, offlinePages[s.index], s.index);
        final dims = await _decodeImage(data);
        log('offline ${s.label} (idx=${s.index}) bytes=${data.length} decoded=${dims.width}x${dims.height}');
      }

      log('full E2E passed');
      code = 0;
    }
  } catch (e, st) {
    log('$e\n$st');
  } finally {
    if (lib != null) {
      await lib.host.close();
      lib.dispose();
    }
    await server?.close(force: true);
  }
  exit(code);
}
