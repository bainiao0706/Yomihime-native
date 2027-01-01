import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Library lib;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('yomihime_backup_retention_');
    lib = Library(dir);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });

  Directory seedBackups(List<String> onlineNames, {List<String> extras = const []}) {
    final backupsDir = Directory(p.join(dir.path, 'backups'))
      ..createSync(recursive: true);
    for (final name in [...onlineNames, ...extras]) {
      File(p.join(backupsDir.path, name)).writeAsStringSync('seed:$name');
    }
    return backupsDir;
  }

  test('retention only deletes generated timestamped names', () {
    final dir = seedBackups(
        ['auto-online-1700000000000001.json', 'auto-online-1700000000000002.json'],
        extras: ['online-personal.json']);
    expect(lib.pruneAutoBackups(keep: 1), 1);
    expect(File(p.join(dir.path, 'online-personal.json')).existsSync(), isTrue);
  });

  test(
      'pruneAutoBackups(keep: 3) removes oldest auto-online-*.json and preserves other files',
      () {
    final backupsDir = seedBackups(
      const [
        'auto-online-1700000000000001.json',
        'auto-online-1700000000000002.json',
        'auto-online-1700000000000003.json',
        'auto-online-1700000000000004.json',
        'auto-online-1700000000000005.json',
        'auto-online-1700000000000006.json',
      ],
      extras: const [
        'yomihime-keep.tachibk',
        'library-list-1.csv',
      ],
    );

    final deleted = lib.pruneAutoBackups(keep: 3);
    expect(deleted, 3);

    final remaining = backupsDir
        .listSync(followLinks: false)
        .whereType<File>()
        .map((f) => p.basename(f.path))
        .toList()
      ..sort();

    expect(
      remaining,
      [
        'auto-online-1700000000000004.json',
        'auto-online-1700000000000005.json',
        'auto-online-1700000000000006.json',
        'library-list-1.csv',
        'yomihime-keep.tachibk',
      ],
    );
  });

  test('pruneAutoBackups() reads backup.keep option when keep is omitted', () {
    final backupsDir = seedBackups(
      const [
        'auto-online-1700000000000001.json',
        'auto-online-1700000000000002.json',
        'auto-online-1700000000000003.json',
        'auto-online-1700000000000004.json',
      ],
      extras: const [
        'yomihime-keep.tachibk',
        'library-list-1.csv',
      ],
    );

    lib.setOption('backup.keep', '2');
    final deleted = lib.pruneAutoBackups();
    expect(deleted, 2);

    final remaining = backupsDir
        .listSync(followLinks: false)
        .whereType<File>()
        .map((f) => p.basename(f.path))
        .toList()
      ..sort();

    expect(
      remaining,
      [
        'auto-online-1700000000000003.json',
        'auto-online-1700000000000004.json',
        'library-list-1.csv',
        'yomihime-keep.tachibk',
      ],
    );
  });

  test('scheduled backup task prunes auto-backups while manual backup stays non-destructive',
      () async {
    final backupsDir = seedBackups(
      const [
        'auto-online-1700000000000001.json',
        'auto-online-1700000000000002.json',
        'auto-online-1700000000000003.json',
      ],
      extras: const ['yomihime-keep.tachibk'],
    );
    lib.setOption('backup.keep', '2');

    // Manual backup defaults to prune: false.
    await lib.backup(now: () => DateTime.fromMicrosecondsSinceEpoch(1700000000000004));
    expect(
      backupsDir
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) => p.basename(f.path).contains('online-'))
          .length,
      4,
    );

    // Scheduled backup task runs pruneAutoBackups().
    lib.setOption('interval.backup', '1');
    await lib.runTasks(
      force: true,
      now: () => DateTime.fromMicrosecondsSinceEpoch(1700000000000005),
    );

    final remaining = backupsDir
        .listSync(followLinks: false)
        .whereType<File>()
        .map((f) => p.basename(f.path))
        .toList()
      ..sort();

    expect(
      remaining,
      [
        'auto-online-1700000000000003.json',
        'auto-online-1700000000000005.json',
        'online-1700000000000004.json',
        'yomihime-keep.tachibk',
      ],
    );
  });
}
