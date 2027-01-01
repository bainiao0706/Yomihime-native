import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/network/webdav.dart';
import 'package:pica_comic/utils/backup_files.dart';
import 'package:pica_comic/utils/io_tools.dart'
    show stageBackupDatabases, exportDataToFile, importData;
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root, live, input, stage;
  setUp(() {
    root = Directory.systemTemp.createTempSync('yh-merge-');
    live = root.createTempSync('live');
    input = root.createTempSync('input');
    stage = root.createTempSync('stage');
  });
  tearDown(() => root.deleteSync(recursive: true));

  void history(Directory dir, int time, int page, [int type = 1]) {
    final db = sqlite3.open(p.join(dir.path, 'history.db'));
    try {
      HistoryManager.mergeBackup(db, null, [
        {
          'target': 'book',
          'title': 'Book',
          'cover': '',
          'subtitle': '',
          'type': type,
          'time': time,
          'ep': 1,
          'page': page,
          'readEpisode': [1]
        }
      ]);
    } finally {
      db.dispose();
    }
  }

  int page(Directory dir) {
    final db =
        sqlite3.open(p.join(dir.path, 'history.db'), mode: OpenMode.readOnly);
    try {
      return db.select('SELECT page FROM history').single[0] as int;
    } finally {
      db.dispose();
    }
  }

  void merge() =>
      stageBackupDatabases((live.path, input.path, stage.path, const []));

  test('newer progress is staged and reversible until commit', () {
    history(live, 100, 2);
    history(input, 200, 15);
    merge();
    expect(page(stage), 15);
    expect(page(live), 2);
    final transaction = BackupFileTransaction();
    transaction.restoreFiles(input, live, merged: stage);
    expect(page(live), 15);
    transaction.finish(commit: false);
    expect(page(live), 2);
  });

  test('older progress and a different source never overwrite local history',
      () {
    history(live, 200, 15);
    history(input, 100, 2);
    merge();
    expect(page(stage), 15);
    stage = root.createTempSync('other');
    input = root.createTempSync('other-input');
    history(input, 300, 1, 2);
    merge();
    expect(page(stage), 15);
  });

  test('corrupt later input does not change the live history', () {
    history(live, 100, 2);
    history(input, 200, 15);
    File(p.join(input.path, 'image_translation.db'))
        .writeAsStringSync('broken');
    expect(merge, throwsA(isA<SqliteException>()));
    expect(page(live), 2);
  });

  test('legacy migration rolls back failed replacement and keeps input', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final file = File(p.join(input.path, 'localFavorite'));
    file.writeAsStringSync('{"saved":[]}');
    LocalFavoritesManager.mergeBackup(db, file.path, legacy: true);
    file.writeAsStringSync('{"first":[],"invalid":[{}]}');
    expect(() => LocalFavoritesManager.mergeBackup(db, file.path, legacy: true),
        throwsA(anything));
    expect(file.existsSync(), isTrue);
    expect(db.select('PRAGMA table_info(saved)'), isNotEmpty);
    expect(db.select('PRAGMA table_info(first)'), isEmpty);
  });

  test('empty folders, folder order and per-comic order survive import', () {
    final db = sqlite3.open(p.join(input.path, 'local_favorite.db'));
    db.execute("""
      CREATE TABLE folder_order(folder_name TEXT PRIMARY KEY,order_value INTEGER);
      INSERT INTO folder_order VALUES('Empty',4),('Shelf',1);
      CREATE TABLE Empty(target TEXT);
      CREATE TABLE Shelf(target TEXT,name TEXT,author TEXT,type INTEGER,tags TEXT,cover_path TEXT,time TEXT,display_order INTEGER);
      INSERT INTO Shelf VALUES('a','A','',1,'','','',8),('b','B','',1,'','','',2);
    """);
    db.dispose();
    merge();
    final result = sqlite3.open(p.join(stage.path, 'local_favorite.db'));
    addTearDown(result.dispose);
    expect(result.select('SELECT * FROM Empty'), isEmpty);
    expect(
        result
            .select(
                "SELECT order_value FROM folder_order WHERE folder_name='Empty'")
            .single[0],
        4);
    expect(
        result
            .select('SELECT target FROM Shelf ORDER BY display_order')
            .map((r) => r[0]),
        ['b', 'a']);
  });

  test('picadata export and restore refresh the live progress cache', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    App.dataPath = live.path;
    final archive = p.join(root.path, 'sync.picadata');
    history(live, 200, 15);
    await exportDataToFile(false, archive);
    final db = sqlite3.open(p.join(live.path, 'history.db'));
    db.execute('UPDATE history SET time = 100, page = 2');
    db.dispose();
    // Fail after publication, while settings are being persisted.
    final settings = File(p.join(live.path, 'settings'))
      ..writeAsStringSync('["original"]');
    final blocker =
        Directory(p.join(live.path, 'image_translation_settings.json.tmp'))
          ..createSync();
    expect(await importData(archive, 1800000105, true), isFalse);
    expect(page(live), 2);
    expect(settings.readAsStringSync(), '["original"]');
    expect(
        File(p.join(live.path, 'image_translation_implicit_data.json'))
            .existsSync(),
        isFalse);
    blocker.deleteSync();
    expect(await importData(archive, 1800000105, true), isTrue);
    expect(page(live), 15);
    expect(HistoryManager().findSync('book')?.page, 15);
  });

  test('backup versions advance despite clock rollback', () {
    expect(Webdav.nextBackupVersion(100, 105, [103, 105]), 106);
    expect(Webdav.nextBackupVersion(100, 109, []), 110);
    expect(Webdav.nextBackupVersion(120, 109, [115]), 120);
  });
}
