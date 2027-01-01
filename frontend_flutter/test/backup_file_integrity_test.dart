import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/network/webdav.dart';
import 'package:pica_comic/utils/backup_files.dart';
import 'package:pica_comic/utils/io_extensions.dart';
import 'package:pica_comic/utils/io_tools.dart' show exportDataToFile;
import 'package:pica_comic/utils/zip_utils.dart';
import 'package:webdav_client/webdav_client.dart' as dav;

class _Dav implements dav.Client {
  final calls = <String>[];
  bool failMove = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final method = invocation.memberName;
    final args = invocation.positionalArguments;
    if (method == #writeFromFile) {
      calls.add('write');
    } else if (method == #rename) {
      calls.add('move ${args[1]}');
      if (failMove) return Future<void>.error(StateError('remote failure'));
    } else if (method == #remove) {
      calls.add('delete ${args.first}');
    } else {
      return super.noSuchMethod(invocation);
    }
    return Future<void>.value();
  }
}

void main() {
  late Directory root;
  setUpAll(() {
    root = Directory.systemTemp.createTempSync('yh-backup-test-');
    App.dataPath = root.path;
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  Directory folder(String name) =>
      Directory(p.normalize(p.join(root.path, name)))..createSync(recursive: true);

  test('copy reports nested failures and never follows a directory into itself',
      () async {
    final original = folder('original');
    final dest = folder('destination');
    File(p.join(folder('original/a/b').path, 'file'))
        .writeAsStringSync('original');
    folder('destination/a/b/file');
    await expectLater(
        copyDirectory(original, dest), throwsA(isA<FileSystemException>()));
    await expectLater(copyDirectory(original, folder('original/sub')),
        throwsA(isA<FileSystemException>()));
    expect(
        File(p.join(original.path, 'a/b/file')).readAsStringSync(), 'original');
  });

  test('long or repeated names retain suffix and complete Unicode characters',
      () {
    final title = '漫' * 120;
    final base = sanitizeFileName(title);
    folder('names/$base');
    final unique = findValidDirectoryName(folder('names').path, title);
    expect(unique, endsWith('(1)'));
    expect(utf8.encode(unique).length, lessThanOrEqualTo(255));
    expect(sanitizeFileName('a🐱b', maxLength: 4), 'a');
    for (final bad in ['.', '..', ' ', '../file', r'..\file', 'a:b']) {
      expect(() => validateChildName(bad), throwsFormatException);
    }
  });

  test(
      'nested archive ignores unrelated folders and rejects incomplete settings',
      () {
    final nested = folder('archive/wrapper');
    final settings = File(p.join(nested.path, 'appdata'))
      ..writeAsStringSync('{}');
    folder('archive/__MACOSX');
    folder('archive/wrapper/misc');
    expect(backupRoot(folder('archive')).path, nested.path);
    expect(backupDownloads(nested), isNull);
    expect(() => readBackupSettings(nested), throwsFormatException);
    settings.writeAsStringSync(jsonEncode(Appdata().toJson()));
    expect(readBackupSettings(nested)['settings'], isNotEmpty);
    final old = folder('archive/wrapper/custom-downloads');
    File(p.join(old.path, 'download.db')).createSync();
    expect(backupDownloads(nested)?.path, old.path);
  });

  test('failed restore rolls back files and directories already replaced',
      () async {
    final local = folder('live');
    final backup = folder('restore');
    final cookies = File(p.join(local.path, 'cookies.db'))
      ..writeAsStringSync('old');
    File(p.join(backup.path, 'cookies.db')).writeAsStringSync('new');
    final comment = File(p.join(folder('live/comic_comments').path, 'one'))
      ..writeAsStringSync('saved');
    File(p.join(backup.path, 'comic_comments.marker')).createSync();
    final tx = BackupFileTransaction();
    tx.restoreFiles(backup, local);
    expect(cookies.readAsStringSync(), 'new');
    expect(comment.existsSync(), isFalse);
    File(p.join(folder('restore/download').path, 'bad')).createSync();
    folder('live/download/bad');
    await expectLater(
        tx.restoreDownloads(
            folder('restore/download'), folder('live/download')),
        throwsA(isA<FileSystemException>()));
    tx.finish(commit: false);
    expect(cookies.readAsStringSync(), 'old');
    expect(comment.readAsStringSync(), 'saved');
  });

  test('restore to shared directory preserves non-backup files', () async {
    final target = folder('shared');
    final src = folder('download-src');
    final keep = File(p.join(folder('shared/book').path, 'notes'))
      ..writeAsStringSync('keep');
    File(p.join(folder('download-src/book').path, '1.jpg'))
        .writeAsStringSync('image');
    final tx = BackupFileTransaction();
    await tx.restoreDownloads(src, target);
    tx.finish(commit: true);
    expect(keep.readAsStringSync(), 'keep');
    expect(
        File(p.join(target.path, 'book', '1.jpg')).readAsStringSync(), 'image');
  });

  test('portable settings do not transfer credentials or executable scripts',
      () {
    final data = Appdata();
    data.settings[45] = 'webdav-secret';
    data.translationSettings = {
      'imageTranslationScripts': {'one': 'private-script'},
      'imageTranslationLlmKey': 'legacy-secret',
      'imageTranslationProviders': [
        {'id': 'one', 'url': 'https://example.org', 'key': 'api-secret'}
      ],
    };
    final encoded = jsonEncode(data.toJson());
    expect(encoded, isNot(contains('secret')));
    expect(encoded, isNot(contains('private-script')));
    expect(data.settings[45], 'webdav-secret');
    final incoming =
        jsonDecode(encoded)['translationSettings'] as Map<String, dynamic>;
    incoming['imageTranslationScripts'] = {'one': 'remote'};
    final merged = data.portableTranslationSettings(incoming, restoring: true);
    expect(merged['imageTranslationScripts']['one'], 'private-script');
    expect(merged['imageTranslationProviders'][0]['key'], 'api-secret');
    incoming['imageTranslationProviders'][0]['url'] =
        'https://different.example';
    expect(
        data.portableTranslationSettings(incoming,
            restoring: true)['imageTranslationProviders'][0]['key'],
        isNull);
  });

  test('concurrent saves preserve the last settings and translation pair',
      () async {
    final data = Appdata();
    final writes = <Future<void>>[];
    for (var i = 0; i < 12; i++) {
      data.settings[46] = '$i';
      data.translationSettings['counter'] = i;
      writes.add(data.updateSettings(false));
    }
    await Future.wait(writes);
    expect(
        jsonDecode(File(p.join(root.path, 'settings')).readAsStringSync())[46],
        '11');
    expect(
        jsonDecode(File(p.join(root.path, 'image_translation_settings.json'))
            .readAsStringSync())['counter'],
        11);
  });

  test('upload and download serialize, coalesce and recover after failure',
      () async {
    final queue = BackupSyncQueue();
    final gate = Completer<bool>();
    final order = <int>[];
    final download = queue.run(() {
      order.add(1);
      return gate.future;
    });
    final upload = queue.run(() async {
      order.add(2);
      throw StateError('offline');
    }, uploadAccount: 'a');
    expect(identical(upload, queue.run(() async => false, uploadAccount: 'a')),
        isTrue);
    final next = queue.run(() async {
      order.add(3);
      return true;
    }, uploadAccount: 'b');
    final failed = expectLater(upload, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    expect(order, [1]);
    gate.complete(true);
    expect(await download, isTrue);
    await failed;
    expect(await next, isTrue);
    expect(order, [1, 2, 3]);
  });

  test('only published backups are considered for retention', () async {
    expect(Webdav.backupVersion('1700000000.picadata'), 1700000000);
    for (final name in [
      '1700000000.jpg',
      '1700000000.picadata.part',
      '10',
      null
    ]) {
      expect(Webdav.backupVersion(name), isNull);
    }
    final client = _Dav()..failMove = true;
    Future<void> publish() => Webdav.publishBackup(
        client, '/backups/', 'local', 1700000001, [1700000000, 1699900000]);
    await expectLater(publish(), throwsStateError);
    expect(client.calls.last, endsWith('.part'));
    expect(
        client.calls, isNot(contains('delete /backups/1700000000.picadata')));
    client.calls.clear();
    client.failMove = false;
    await publish();
    expect(client.calls, [
      'write',
      'move /backups/1700000001.picadata',
      'delete /backups/1700000000.picadata'
    ]);
  });

  test('portable extraction verifies CRC before publishing a corrupt entry',
      () async {
    final data = utf8.encode('original');
    final archive = zip.Archive()
      ..addFile(
          zip.ArchiveFile('appdata', data.length, data)..compress = false);
    final encoded = zip.ZipEncoder().encode(archive)!;
    final i = latin1.decode(encoded).indexOf('original');
    expect(i, isNonNegative);
    encoded[i] ^= 1;
    final input = File(p.join(root.path, 'crc.zip'))..writeAsBytesSync(encoded);
    final dest = folder('crc');
    await expectLater(
        extractPortableZipFile(input.path, dest.path), throwsFormatException);
    expect(dest.listSync(), isEmpty);
  });

  test('export publishes sync version without altering live appdata', () async {
    final saved = File(p.join(root.path, 'appdata'))
      ..writeAsStringSync('preserve');
    final path = p.join(root.path, 'result.picadata');
    final version = appdata.settings[46];
    await exportDataToFile(false, path, syncVersion: '1700000001');
    final dest = folder('decoded');
    await extractPortableZipFile(path, dest.path);
    expect(readBackupSettings(dest)['settings'][46], '1700000001');
    expect(appdata.settings[46], version);
    expect(saved.readAsStringSync(), 'preserve');
  });
}
