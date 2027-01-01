import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pica_comic/foundation/log.dart';

import 'io_extensions.dart';

Future<void> copyDirectory(Directory source, Directory destination) async {
  await destination.create(recursive: true);
  final from = await source.resolveSymbolicLinks();
  final to = await destination.resolveSymbolicLinks();
  if (p.equals(from, to) || p.isWithin(from, to) || p.isWithin(to, from)) {
    throw const FileSystemException('Source and destination overlap');
  }

  Future<void> copy(Directory src, Directory dst) async {
    await for (final item in src.list(followLinks: false)) {
      final target = p.join(dst.path, item.name);
      if (item is Link || await FileSystemEntity.isLink(target)) {
        throw FileSystemException('Cannot copy a symbolic link', item.path);
      }
      if (item is File) {
        await item.copy(target);
      } else if (item is Directory) {
        final child = await Directory(target).create();
        await copy(item, child);
      }
    }
  }

  await copy(source, destination);
}

/// Some legacy exports wrapped the backup in one or more parent folders.
/// Inspect the selected folder in place. Never move siblings into the backup.
Directory backupRoot(Directory extracted) {
  if (File(p.join(extracted.path, 'appdata')).existsSync()) return extracted;
  final roots = extracted
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((file) => file.name == 'appdata');
  if (roots.length != 1) throw const FormatException('无法确定备份中的 appdata 文件');
  return roots.single.parent;
}

Directory? backupDownloads(Directory root) {
  // Older backups used the basename of the user-selected download directory.
  // Metadata folders such as __MACOSX must never trigger download restoration.
  final candidates = root
      .listSync(followLinks: false)
      .whereType<Directory>()
      .where((dir) => !const {
            'comic_source',
            'local_add_comic',
            'comic_comments',
            'chapter_comments',
            '__MACOSX',
          }.contains(dir.name))
      .where((dir) =>
          File(p.join(dir.path, 'download.db')).existsSync() ||
          File(p.join(dir.path, 'newDownload.json')).existsSync() ||
          (dir.name == 'download' &&
              dir.listSync(followLinks: false).whereType<Directory>().any(
                  (comic) =>
                      File(p.join(comic.path, 'info.json')).existsSync())))
      .toList();
  if (candidates.length > 1) throw const FormatException('备份包含多个下载目录');
  return candidates.singleOrNull;
}

Map<String, dynamic> readBackupSettings(Directory root) {
  final data =
      jsonDecode(File(p.join(root.path, 'appdata')).readAsStringSync());
  if (data is! Map<String, dynamic>) throw const FormatException('无效的备份');
  for (final key in [
    'settings',
    'firstUse',
    'blockingKeywords',
    'favoriteTags'
  ]) {
    final values = data[key];
    if (values == null && (key == 'blockingKeywords' || key == 'favoriteTags')) {
      continue;
    }
    if (values is! List || values.any((v) => v is! String)) {
      throw FormatException('无效的备份字段 $key');
    }
  }
  if ((data['settings'] as List).isEmpty ||
      (data['history'] != null && data['history'] is! List)) {
    throw const FormatException('备份数据不完整');
  }
  return data;
}

/// Publish files on their target volume. A copy error must not erase the
/// previous library, even if the downloads live on a different drive.
class BackupFileTransaction {
  final _undo = <void Function()>[];
  final _work = <String, Directory>{};

  void _publish(FileSystemEntity source, String target) {
    final type = FileSystemEntity.typeSync(target, followLinks: false);
    final expected = source is File
        ? FileSystemEntityType.file
        : FileSystemEntityType.directory;
    if (type != FileSystemEntityType.notFound && type != expected) {
      throw FileSystemException('Unexpected restore destination', target);
    }
    final parent = p.dirname(target);
    final work = _work.putIfAbsent(
        parent, () => Directory(parent).createTempSync('.restore-'));
    final previous = p.join(work.path, 'previous-${_undo.length}');
    FileSystemEntity? saved;
    if (type != FileSystemEntityType.notFound) {
      final FileSystemEntity old =
          source is File ? File(target) : Directory(target);
      saved = old.renameSync(previous);
    }
    FileSystemEntity? published;
    _undo.add(() {
      published?.deleteSync(recursive: true);
      saved?.renameSync(target);
    });
    if (source is File && target.endsWith('.db')) {
      for (final suffix in const ['-wal', '-shm', '-journal']) {
        final sidecarPath = '$target$suffix';
        if (FileSystemEntity.typeSync(sidecarPath, followLinks: false) ==
            FileSystemEntityType.file) {
          final savedSidecar = File(sidecarPath)
              .renameSync(p.join(work.path, 'previous-${_undo.length}$suffix'));
          _undo.add(() {
            savedSidecar.renameSync(sidecarPath);
          });
        }
      }
    }
    published = source.renameSync(target);
  }

  /// Settings writes use their own temporary files. Keep an independent
  /// recovery copy so a blocked .tmp path cannot prevent rollback.
  void protectSettings(Directory data) {
    final work = _work.putIfAbsent(
        data.path, () => data.createTempSync('.restore-'));
    for (final name in [
      'settings',
      'image_translation_settings.json',
      'image_translation_implicit_data.json',
    ]) {
      final target = File(p.join(data.path, name));
      final type = FileSystemEntity.typeSync(target.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        _undo.add(() {
          if (target.existsSync()) target.deleteSync();
        });
      } else if (type == FileSystemEntityType.file) {
        final saved = target.copySync(p.join(work.path, name));
        _undo.add(() => saved.renameSync(target.path));
      } else {
        throw FileSystemException('Unexpected settings destination', target.path);
      }
    }
  }

  void restoreFiles(Directory root, Directory data, {Directory? merged}) {
    if (merged != null) {
      for (final name in ['history.db', 'local_favorite.db', 'image_translation.db']) {
        final file = File(p.join(merged.path, name));
        if (file.existsSync()) _publish(file, p.join(data.path, name));
      }
    }
    final files = {
      'details_cache.db': 'details_cache.db',
      'local_comic_folders.json': 'local_comic_folders.json',
      'local_add_comic_ui.json': 'local_add_comic_ui.json',
      'cookies.db': 'cookies.db',
    };
    for (final entry in files.entries) {
      final file = File(p.join(root.path, entry.key));
      if (file.existsSync()) _publish(file, p.join(data.path, entry.value));
    }
    for (final name in [
      'comic_source',
      'local_add_comic',
      'chapter_comments',
      'comic_comments'
    ]) {
      final dir = Directory(p.join(root.path, name));
      if (name != 'comic_source' && File('${dir.path}.marker').existsSync()) {
        dir.createSync();
      }
      if (dir.existsSync()) _publish(dir, p.join(data.path, name));
    }
  }

  Future<void> restoreDownloads(Directory source, Directory target) async {
    await target.create(recursive: true);
    final stage = await target.createTemp('.incoming-');
    try {
      await copyDirectory(source, stage);
      void merge(Directory from, Directory to) {
        for (final item in from.listSync(followLinks: false)) {
          final path = p.join(to.path, validateChildName(item.name));
          if (item is Directory &&
              FileSystemEntity.typeSync(path, followLinks: false) ==
                  FileSystemEntityType.directory) {
            // Custom download locations may also contain unrelated files.
            merge(item, Directory(path));
          } else {
            _publish(item, path);
          }
        }
      }

      merge(stage, target);
    } finally {
      await stage.deleteIgnoreError(recursive: true);
    }
  }

  void finish({required bool commit}) {
    var rollbackFailed = false;
    if (!commit) {
      // If rollback fails, retain the recovery directories.
      for (final undo in _undo.reversed) {
        try {
          undo();
        } catch (e, s) {
          rollbackFailed = true;
          Log.error('BackupFileTransaction', 'Rollback step failed: $e\n$s');
        }
      }
    }
    if (rollbackFailed) {
      Log.error(
        'BackupFileTransaction',
        'Retaining recovery directories due to rollback failure: '
            '${_work.values.map((d) => d.path).join(', ')}',
      );
      return;
    }
    for (final dir in _work.values) {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A locked recovery file does not invalidate a completed restore.
      }
    }
  }
}
