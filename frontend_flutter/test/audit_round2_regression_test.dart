import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/image_translation/translation_store.dart';
import 'package:pica_comic/foundation/sqlite_connection.dart';
import 'package:pica_comic/utils/io_tools.dart' show exportDataToFile;
import 'package:pica_comic/utils/zip_utils.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('yh-r2-reg-');
    App.dataPath = root.path;
  });

  tearDownAll(() async {
    TranslationStore().close();
    try {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    } catch (_) {}
  });

  tearDown(() async {
    TranslationStore().close();
    for (final name in [
      'image_translation.db',
      'image_translation.db-wal',
      'image_translation.db-shm',
      'corrupt_translation.db',
    ]) {
      final f = File(p.join(root.path, name));
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
  });

  test('exportDataToFile snapshots WAL while another reader pins the old history',
      () async {
    final historyPath = p.join(root.path, 'history.db');
    final favPath = p.join(root.path, 'local_favorite.db');

    // A checkpoint cannot advance past this reader's snapshot.
    final historyDb = sqlite3.open(historyPath);
    final favDb = sqlite3.open(favPath);
    final reader = sqlite3.open(historyPath);
    try {
      historyDb.execute('PRAGMA journal_mode=WAL;');
      historyDb.execute(
        'CREATE TABLE history (target TEXT PRIMARY KEY, title TEXT);',
      );
      reader.execute('BEGIN');
      expect(reader.select('SELECT * FROM history'), isEmpty);
      historyDb.execute(
        'INSERT INTO history (target, title) VALUES (?, ?);',
        ['comic-1', 'Committed In WAL'],
      );

      favDb.execute('PRAGMA journal_mode=WAL;');
      favDb.execute(
        'CREATE TABLE folder_order (folder TEXT PRIMARY KEY, idx INT);',
      );
      favDb.execute(
        'INSERT INTO folder_order (folder, idx) VALUES (?, ?);',
        ['Reading', 0],
      );

      final outZip = p.join(root.path, 'backup.picadata');
      await exportDataToFile(false, outZip);

      final extracted = Directory(p.join(root.path, 'extracted'))
        ..createSync(recursive: true);
      await extractPortableZipFile(outZip, extracted.path);

      final exportedHistory = sqlite3.open(
        p.join(extracted.path, 'history.db'),
        mode: OpenMode.readOnly,
      );
      try {
        final rows = exportedHistory.select('SELECT target, title FROM history;');
        expect(rows, hasLength(1));
        expect(rows.single['target'], 'comic-1');
        expect(rows.single['title'], 'Committed In WAL');
      } finally {
        exportedHistory.dispose();
      }

      final exportedFav = sqlite3.open(
        p.join(extracted.path, 'local_favorite.db'),
        mode: OpenMode.readOnly,
      );
      try {
        final rows = exportedFav.select('SELECT folder FROM folder_order;');
        expect(rows, hasLength(1));
        expect(rows.single['folder'], 'Reading');
      } finally {
        exportedFav.dispose();
      }
    } finally {
      reader.dispose();
      historyDb.dispose();
      favDb.dispose();
    }
  });

  test('TranslationStore deleteByPrefix and countByPrefix are case-sensitive',
      () async {
    final store = TranslationStore();
    await store.init();

    const prefixUpper = 'ja>zh@src@comicA@ch1@';
    const prefixLower = 'ja>zh@src@comica@ch1@';
    const chapterUpper = TranslationChapterIdentity(
      scopePrefix: prefixUpper,
      sourceKey: 'src',
      comicId: 'comicA',
      chapterId: 'ch1',
      sourceLang: 'ja',
      targetLang: 'zh',
      comicTitle: 'Comic A',
    );
    const chapterLower = TranslationChapterIdentity(
      scopePrefix: prefixLower,
      sourceKey: 'src',
      comicId: 'comica',
      chapterId: 'ch1',
      sourceLang: 'ja',
      targetLang: 'zh',
      comicTitle: 'Comic a',
    );

    store.put('${prefixUpper}0.jpg', const [], chapter: chapterUpper);
    store.put('${prefixLower}0.jpg', const [], chapter: chapterLower);
    await store.flush();

    expect(store.countByPrefix(prefixUpper), 1);
    expect(store.countByPrefix(prefixLower), 1);

    final removed = store.deleteByPrefix(prefixUpper);
    expect(removed, 1);
    await store.flush();

    expect(store.countByPrefix(prefixUpper), 0);
    expect(store.countByPrefix(prefixLower), 1);

    // Re-open straight from SQLite on disk to prove DB-level deletion was exact.
    final dbPath = p.join(root.path, 'image_translation.db');
    final remaining = await DatabaseGateway.instance.isolateOp(dbPath, (db) {
      return db
          .select('SELECT cache_key FROM translated_page;')
          .map((r) => r['cache_key'] as String)
          .toList();
    });
    expect(remaining, ['${prefixLower}0.jpg']);

    final remainingChapters =
        await DatabaseGateway.instance.isolateOp(dbPath, (db) {
      return db
          .select('SELECT scope_prefix FROM translated_chapter_index;')
          .map((r) => r['scope_prefix'] as String)
          .toList();
    });
    expect(remainingChapters, [prefixLower]);
  });

  test('TranslationStore.mergeFrom throws on corrupt DB instead of returning 0',
      () async {
    final store = TranslationStore();
    await store.init();

    // Missing source file still safely returns 0.
    final missingPath = p.join(root.path, 'missing_translation.db');
    expect(await store.mergeFrom(missingPath), 0);

    // Existing corrupted / non-SQLite file must throw instead of silently returning 0.
    final corruptPath = p.join(root.path, 'corrupt_translation.db');
    File(corruptPath).writeAsStringSync('not a valid sqlite database payload');
    await expectLater(
      store.mergeFrom(corruptPath),
      throwsA(anything),
    );
  });
}
