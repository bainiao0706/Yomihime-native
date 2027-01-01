import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:sqlite3/sqlite3.dart' show sqlite3, OpenMode;
import 'package:synchronized/synchronized.dart';

import 'package:file_picker/file_picker.dart';
//import 'package:file_picker_ohos/file_picker_ohos.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/comic_details_cache.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/cache_manager.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/image_translation/translation_store.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/foundation/platform_utils.dart';
import 'package:pica_comic/foundation/sqlite_connection.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/utils/io_extensions.dart';
import 'package:pica_comic/utils/zip_utils.dart';

import '../foundation/app.dart';
import 'backup_files.dart';

export 'backup_files.dart' show copyDirectory;

Future<double> getFolderSize(Directory path) async {
  double total = 0;
  if (!path.existsSync()) return 0;
  try {
    for (var f in path.listSync(recursive: true, followLinks: false)) {
      try {
        if (FileSystemEntity.typeSync(f.path, followLinks: false) ==
            FileSystemEntityType.file) {
          total += File(f.path).lengthSync() / 1024 / 1024;
        }
      } catch (_) {}
    }
  } catch (e, s) {
    Log.error('IO', 'Failed to compute folder size for ${path.path}: $e\n$s');
  }
  return total;
}

Future<bool> exportComic(String id, String name,
    [List<String>? epNames]) async {
  Directory? tempDir;
  File? zipFile;
  try {
    name = sanitizeFileName(name, maxLength: 251);
    final basePath = downloadManager.path;
    if (basePath == null || basePath.isEmpty) {
      return false;
    }
    tempDir = await Directory(basePath).createTemp('.export_comic_');
    final outputPath = p.join(tempDir.path, '$name.zip');
    zipFile = File(outputPath);
    var data = ExportComicData(
      id,
      basePath,
      name,
      epNames,
      downloadManager.getDirectory(id),
      outputPath: outputPath,
    );
    var res = await compute(runningExportComic, data);
    if (!res) {
      return false;
    }

    if (PlatformUtils.isOhos) {
      await FilePicker.platform.saveFile(
        fileName: '$name.zip',
        type: FileType.any,
        bytes: await zipFile.readAsBytes(),
      );
    } else if (App.isMobile) {
      var params = SaveFileDialogParams(sourceFilePath: outputPath);
      await FlutterFileDialog.saveFile(params: params);
    } else {
      final FileSaveLocation? result =
          await getSaveLocation(suggestedName: '$name.zip');

      if (result != null) {
        const String mimeType = 'application/zip';
        final XFile textFile = XFile(outputPath, mimeType: mimeType);
        await textFile.saveTo(result.path);
      }
    }

    return true;
  } catch (e, s) {
    Log.error('exportComic', '$e\n$s');
    return false;
  } finally {
    if (zipFile != null) {
      try {
        if (await zipFile.exists()) {
          await zipFile.delete();
        }
      } catch (e, s) {
        Log.error('exportComic', 'Failed to delete temp zip: $e\n$s');
      }
    }
    if (tempDir != null) {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (e, s) {
        Log.error('exportComic', 'Failed to delete temp dir: $e\n$s');
      }
    }
  }
}

Future<bool> exportComics(List<DownloadedItem> comics) async {
  if (comics.isEmpty) return false;
  Directory? tempDir;
  File? zipFile;
  try {
    final basePath = downloadManager.path;
    if (basePath == null || basePath.isEmpty) {
      return false;
    }
    tempDir = await Directory(basePath).createTemp('.export_comics_');
    final outputPath = p.join(tempDir.path, 'comics.zip');
    zipFile = File(outputPath);
    var exportDatas = <ExportComicData>[];
    for (var comic in comics) {
      var id = comic.id;
      var name = sanitizeFileName(comic.name);
      var epNames = comic.eps;
      exportDatas.add(ExportComicData(
        id,
        basePath,
        name,
        epNames,
        downloadManager.getDirectory(id),
        outputPath: exportDatas.isEmpty ? outputPath : null,
      ));
    }
    final ok = await Isolate.run(() => runningExportComics(exportDatas));
    if (!ok) {
      return false;
    }
    if (PlatformUtils.isOhos) {
      await FilePicker.platform.saveFile(
        fileName: 'comics.zip',
        type: FileType.any,
        bytes: await zipFile.readAsBytes(),
      );
    } else if (App.isMobile) {
      var params = SaveFileDialogParams(sourceFilePath: outputPath);
      await FlutterFileDialog.saveFile(params: params);
    } else {
      final FileSaveLocation? result =
          await getSaveLocation(suggestedName: 'comics.zip');

      if (result != null) {
        const String mimeType = 'application/zip';
        final XFile textFile = XFile(outputPath, mimeType: mimeType);
        await textFile.saveTo(result.path);
      }
    }
    return true;
  } catch (e, s) {
    Log.error('exportComics', '$e\n$s');
    return false;
  } finally {
    if (zipFile != null) {
      try {
        if (await zipFile.exists()) {
          await zipFile.delete();
        }
      } catch (e, s) {
        Log.error('exportComics', 'Failed to delete temp zip: $e\n$s');
      }
    }
    if (tempDir != null) {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (e, s) {
        Log.error('exportComics', 'Failed to delete temp dir: $e\n$s');
      }
    }
  }
}

Future<bool> exportPdf(String pdfPath) async {
  try {
    var saved = false;
    final pdfFile = File(pdfPath);
    if (PlatformUtils.isOhos) {
      final savedPath = await FilePicker.platform.saveFile(
        fileName: pdfFile.name,
        type: FileType.any,
        bytes: await pdfFile.readAsBytes(),
      );
      saved = savedPath != null && savedPath.isNotEmpty;
    } else if (App.isMobile) {
      var params = SaveFileDialogParams(sourceFilePath: pdfPath);
      final savedPath = await FlutterFileDialog.saveFile(params: params);
      saved = savedPath != null && savedPath.isNotEmpty;
    } else {
      final FileSaveLocation? result = await getSaveLocation(
        suggestedName: pdfFile.name,
        acceptedTypeGroups: [
          const XTypeGroup(label: 'pdf', extensions: ['pdf'])
        ],
      );

      if (result != null) {
        const String mimeType = 'application/pdf';
        final XFile textFile = XFile(pdfPath, mimeType: mimeType);
        await textFile.saveTo(result.path);
        saved = true;
      }
    }
    if (saved) {
      try {
        if (await pdfFile.exists()) {
          await pdfFile.delete();
        }
      } catch (e, s) {
        Log.error('exportPdf', 'Failed to delete exported pdf: $e\n$s');
      }
    }
    return saved;
  } catch (e, s) {
    Log.error('exportPdf', '$e\n$s');
    return false;
  }
}

class ExportComicData {
  String id;
  String path;
  String name;
  String directory;
  List<String>? epNames;
  String? outputPath;

  ExportComicData(
    this.id,
    this.path,
    this.name,
    this.epNames,
    this.directory, {
    this.outputPath,
  });
}

Future<bool> runningExportComic(ExportComicData data) async {
  final fileName = data.outputPath ?? '${data.path}/${data.name}.zip';
  try {
    final path = Directory("${data.path}/${data.directory}");
    var zipFile = createZipWriter(fileName);
    try {
      void walk(String path, [String? currentDirName]) {
        for (var entry in Directory(path).listSync(followLinks: false)) {
          if (entry is Link) continue;
          if (entry is Directory) {
            final parsedIndex = int.tryParse(entry.name);
            final index = parsedIndex != null ? parsedIndex - 1 : -1;
            final nextDirName = sanitizeFileName(
                (index >= 0 ? data.epNames?.elementAtOrNull(index) : null) ??
                    (index >= 0 ? "Chapter ${index + 1}" : entry.name));
            walk(entry.path, nextDirName);
          } else if (entry is File) {
            var filePathInZip = sanitizeFileName(data.name);
            if (currentDirName != null) {
              filePathInZip += "/$currentDirName";
            }
            filePathInZip += "/${entry.name}";
            zipFile.addFile(filePathInZip, entry.path);
          }
        }
      }

      walk(path.path);
    } finally {
      zipFile.close();
    }
    return true;
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "IO", "$e\n$s");
    return false;
  }
}

Future<bool> runningExportComics(List<ExportComicData> datas) async {
  if (datas.isEmpty) return false;
  try {
    var result = datas.first.outputPath ?? "${datas.first.path}/comics.zip";
    if (File(result).existsSync()) {
      File(result).deleteSync();
    }
    var zipFile = createZipWriter(result);
    try {
      for (var data in datas) {
        final directory = Directory('${data.path}/${data.directory}');

        void walk(String path, [String? currentDirName]) {
          for (var entry in Directory(path).listSync(followLinks: false)) {
            if (entry is Link) continue;
            if (entry is Directory) {
              final parsedIndex = int.tryParse(entry.name);
              final index = parsedIndex != null ? parsedIndex - 1 : -1;
              final nextDirName = sanitizeFileName(
                  (index >= 0 ? data.epNames?.elementAtOrNull(index) : null) ??
                      (index >= 0 ? "Chapter ${index + 1}" : entry.name));
              walk(entry.path, nextDirName);
            } else if (entry is File) {
              var filePathInZip = sanitizeFileName(data.name);
              if (currentDirName != null) {
                filePathInZip += "/$currentDirName";
              }
              filePathInZip += "/${entry.name}";
              zipFile.addFile(filePathInZip, entry.path);
            }
          }
        }

        walk(directory.path);
      }
    } finally {
      zipFile.close();
    }
    return true;
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "IO", "$e\n$s");
    return false;
  }
}

Future<void> eraseCache() async {
  return CacheManager().clear();
}

///检查下载目录是否可用, 不可用则重置
Future<void> checkDownloadPath() async {
  var path = appdata.settings[22];
  if (PlatformUtils.isOhos) {
    if (path.isNotEmpty) {
      appdata.settings[22] = "";
      appdata.updateSettings();
    }
    return;
  }
  if (path.isNotEmpty) {
    var directory = Directory(path);
    if (!directory.existsSync()) {
      appdata.settings[22] = "";
      appdata.updateSettings();
    }
  }
}

Future<String?> _exportData(String path, String appdataString,
    String? downloadPath, String outPath) async {
  final scratch = p.dirname(outPath);
  final encode = createPortableZipWriter(outPath);
  try {
    void addDatabase(String name, File source) {
      final copy = p.join(scratch, p.basename(name));
      snapshotDatabase(source.path, copy);
      encode.addFile(name, copy);
    }

    void addDirectoryToZip(Directory directory, String zipPath) {
      for (final entry in directory.listSync(followLinks: false)) {
        if (p.equals(entry.path, scratch) || p.isWithin(scratch, entry.path)) continue;
        if (entry is File) {
          if (zipPath == 'download' && entry.name == 'download.db') {
            addDatabase('download/download.db', entry);
          } else if (zipPath != 'download' ||
              !const {'download.db-wal', 'download.db-shm', 'download.db-journal'}
                  .contains(entry.name)) {
            encode.addFile('$zipPath/${entry.name}', entry.path);
          }
        } else if (entry is Directory) {
          addDirectoryToZip(entry, '$zipPath/${entry.name}');
        }
      }
    }

    void addOptionalDirectoryWithMarker(String name) {
      final directory = Directory("$path$pathSep$name");
      final marker = File(p.join(scratch, "$name.marker"));
      if (directory.existsSync()) {
        marker.writeAsStringSync("");
        encode.addFile(marker.name, marker.path);
        addDirectoryToZip(directory, name);
      }
    }

    final file = File(p.join(scratch, 'appdata'))..writeAsStringSync(appdataString);
    encode.addFile('appdata', file.path);
    for (final name in [
      'local_favorite.db', 'history.db', 'image_translation.db',
      'details_cache.db', 'local_comic_folders.json', 'local_add_comic_ui.json', 'cookies.db',
    ]) {
      final item = File(p.join(path, name));
      if (!item.existsSync()) continue;
      if (name.endsWith('.db')) {
        addDatabase(name, item);
      } else {
        encode.addFile(name, item.path);
      }
    }
    final sources = Directory(p.join(path, 'comic_source'));
    if (sources.existsSync()) {
      for (final entry in sources.listSync(followLinks: false).whereType<File>()) {
        encode.addFile('comic_source/${entry.name}', entry.path);
      }
    }
    for (final name in ['local_add_comic', 'chapter_comments', 'comic_comments']) {
      addOptionalDirectoryWithMarker(name);
    }
    if (downloadPath != null) {
      final downloadDir = Directory(downloadPath);
      if (downloadDir.existsSync()) {
        addDirectoryToZip(downloadDir, 'download');
      }
    }
    return null;
  } catch (e) {
    return e.toString();
  } finally {
    encode.close();
  }
}

// Keep file replacement and archive reads mutually exclusive, without
// blocking unrelated database activity for the duration of ZIP compression.
final _backupLock = Lock();

Future<String> exportDataToFile(bool includeDownload, String outPath,
    {String? syncVersion}) =>
    _backupLock.synchronized(
        () => _writeBackup(includeDownload, outPath, syncVersion));

Future<String> _writeBackup(
    bool includeDownload, String outPath, String? syncVersion) async {
  final path = App.dataPath;
  final output = File(outPath).absolute;
  await output.parent.create(recursive: true);
  final stage = await output.parent.createTemp('.export-');
  try {
    final snapshot = appdata.toJson();
    if (syncVersion != null) (snapshot['settings'] as List)[46] = syncVersion;
    final appdataString = jsonEncode(snapshot);
    final archive = File(p.join(stage.path, 'backup.picadata'));
    var downloadPath = includeDownload ? DownloadManager().path : null;
    await HistoryManager.cache?.flush();
    await LocalFavoritesManager.cache?.flush();
    if (TranslationStore().isInitialized) await TranslationStore().flush();
    var res = await compute<List<String?>, String?>(
        (message) =>
            _exportData(message[0]!, message[1]!, message[2], message[3]!),
        [path, appdataString, downloadPath, archive.path]);

    if (res != null) {
      throw Exception(res);
    }
    await archive.rename(output.path);
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "IO", "$e\n$s");
    rethrow;
  } finally {
    await stage.deleteIgnoreError(recursive: true);
  }
  return outPath;
}

Future<bool> runExportData(bool includeDownload) async {
  LoadingDialogController? dialog;
  var outPath = '${App.cachePath}/userdata.picadata';
  try {
    if (App.isDesktop) {
      final FileSaveLocation? result =
          await getSaveLocation(suggestedName: 'userData.picadata');
      if (result == null) {
        return true;
      }
      outPath = result.path;
    }
    final ctx = App.globalContext;
    if (ctx != null && ctx.mounted) {
      dialog = showLoadingDialog(
        ctx,
        barrierDismissible: false,
        allowCancel: false,
      );
    }
    await exportDataToFile(includeDownload, outPath);

    if (PlatformUtils.isOhos) {
      await downloadManager.init();
      var downloadPath = downloadManager.path;
      if (downloadPath == null || downloadPath.isEmpty) {
        throw Exception("Download directory unavailable");
      }
      var targetFile = File("$downloadPath/userData.picadata");
      if (await targetFile.exists()) {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        targetFile = File("$downloadPath/userData_$timestamp.picadata");
      }
      await File(outPath).copy(targetFile.path);
      try {
        await File(outPath).delete();
      } catch (e, s) {
        Log.error('runExportData', 'Failed to delete temp export file: $e\n$s');
      }
    } else if (App.isMobile) {
      var params = SaveFileDialogParams(sourceFilePath: outPath);
      await FlutterFileDialog.saveFile(params: params);
      try {
        final tempFile = File(outPath);
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (e, s) {
        Log.error('runExportData', 'Failed to delete temp export file: $e\n$s');
      }
    }
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "IO", "$e\n$s");
    return false;
  } finally {
    dialog?.close();
  }
  return true;
}

bool _importing = false;

Future<({String root, Map<String, dynamic> settings})> _prepareImport(
    (String, String) paths) async {
  await extractZipFile(paths.$1, paths.$2);
  final root = backupRoot(Directory(paths.$2));
  return (root: root.path, settings: readBackupSettings(root));
}

/// Merge in private files. The caller holds the database queue until all
/// replacements commit or roll back, so a local write cannot be overwritten.
List<String> stageBackupDatabases(
    (String, String, String, List) args) {
  final (live, root, stage, history) = args;
  final result = <String>[];
  final legacy = File(p.join(root, 'localFavorite'));
  for (final name in ['local_favorite.db', 'history.db', 'image_translation.db']) {
    final replace = name == 'local_favorite.db' && legacy.existsSync();
    final input = replace ? legacy : File(p.join(root, name));
    if (!input.existsSync() && !(name == 'history.db' && history.isNotEmpty)) {
      continue;
    }
    final target = p.join(stage, name);
    final current = p.join(live, name);
    if (File(current).existsSync()) snapshotDatabase(current, target);
    final db = sqlite3.open(target);
    try {
      db.execute('PRAGMA journal_mode=DELETE');
      if (name == 'local_favorite.db') {
        LocalFavoritesManager.mergeBackup(db, input.path, legacy: replace);
      } else {
        final src = input.existsSync()
            ? openSqliteDatabase(input.path, mode: OpenMode.readOnly)
            : null;
        try {
          if (name == 'history.db') {
            db.execute('BEGIN');
            HistoryManager.mergeBackup(db, src, history);
            db.execute('COMMIT');
          } else {
            TranslationStore.mergeBackup(db, src!);
          }
        } finally {
          src?.dispose();
        }
      }
      if (db.select('PRAGMA quick_check(1)').first[0] != 'ok') {
        throw FormatException('Invalid merged database: $name');
      }
    } finally {
      db.dispose();
    }
    result.add(name);
  }
  return result;
}

Future<bool> importData([String? filePath, int? syncVersion, bool force = false]) {
  if (_importing) return Future.value(false);
  return _backupLock.synchronized(() => _restoreBackup(filePath, syncVersion, force));
}

Future<bool> _restoreBackup(String? filePath, int? syncVersion, bool force) async {
  final enableCheck = filePath != null && !force;
  var path = App.dataPath;
  String? ohosTempFilePath;
  try {
    if (filePath == null) {
      if (PlatformUtils.isOhos) {
        try {
          final result = await FilePicker.platform.pickFiles(
            type: FileType.custom,
            allowedExtensions: const ['picadata'],
            allowMultiple: false,
            withData: true,
          );
          if (result != null && result.files.isNotEmpty) {
            final picked = result.files.first;
            filePath = picked.path;
            if ((filePath == null || filePath.isEmpty) &&
                picked.bytes != null &&
                picked.bytes!.isNotEmpty) {
              final temp = File(
                  '$path${pathSep}picked_${DateTime.now().millisecondsSinceEpoch}.picadata');
              temp.writeAsBytesSync(picked.bytes!);
              ohosTempFilePath = temp.path;
              filePath = temp.path;
              LogManager.addLog(LogLevel.info, "importData",
                  "OHOS picker fallback: wrote bytes to $filePath");
            }
          }
        } catch (e, s) {
          LogManager.addLog(
              LogLevel.error, "importData", "OHOS file picker failed: $e\n$s");
        }
        if (filePath == null) {
          return false;
        }
      }
      if (filePath == null && App.isMobile) {
        var params = const OpenFileDialogParams();
        filePath = await FlutterFileDialog.pickFile(params: params);
      } else if (filePath == null && !PlatformUtils.isOhos) {
        const XTypeGroup typeGroup = XTypeGroup(
          label: 'data',
        );
        final XFile? file =
            await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
        filePath = file?.path;
      }
      if (filePath == null) {
        LogManager.addLog(LogLevel.error, "importData", "filePath is null");
        return false;
      }
    }
    try {
      final pickedFile = File(filePath);
      final exists = pickedFile.existsSync();
      final size = exists ? pickedFile.lengthSync() : 0;
      LogManager.addLog(LogLevel.info, "importData",
          "准备导入: $filePath, 存在=$exists, 大小=${size}B");
      if (!exists || size == 0) {
        LogManager.addLog(LogLevel.error, "importData", "选中的备份文件不存在或大小为0");
        return false;
      }
      final raf = pickedFile.openSync();
      try {
        final header = raf.readSync(4);
        LogManager.addLog(LogLevel.info, "importData",
            "文件头: ${header.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}");
      } finally {
        raf.closeSync();
      }
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "importData", "检查备份文件出错: $e\n$s\n路径: $filePath");
      return false;
    }
    if (_importing) return false;
    _importing = true;
    Directory? staging;
    var paused = false;
    var reloadSources = false;
    final transaction = BackupFileTransaction();
    var committed = false;
    try {
      staging = await Directory(path).createTemp('.import-');
      final prepared = await compute(_prepareImport, (filePath, staging.path));
      final json = prepared.settings;
      final settings = json['settings'] as List;
      // Older clients wrote the previous version inside the new archive.
      if (syncVersion != null && settings.length > 46) {
        settings[46] = syncVersion.toString();
      }
      final rawFileVersion = settings.elementAtOrNull(46)?.toString() ?? '1';
      final fileVersion = syncVersion ?? int.tryParse(rawFileVersion) ?? 1;
      final currentVersion = int.tryParse(appdata.settings[46]) ?? 0;
      if (enableCheck && fileVersion <= currentVersion) {
        LogManager.addLog(
            LogLevel.info, 'Appdata', 'Skipping old backup $fileVersion');
        return false;
      }
      final root = Directory(prepared.root);
      final downloads = backupDownloads(root);
      final destination = DownloadManager().path;
      if (downloads != null &&
          (destination == null ||
              destination.isEmpty ||
              !p.isAbsolute(destination) ||
              p.equals(destination, p.rootPrefix(destination)) ||
              p.equals(destination, path) ||
              p.isWithin(destination, path))) {
        throw const FormatException('无效的下载目录');
      }
      paused = true;
      SingleInstanceCookieJar.instance?.dispose();
      DownloadManager().dispose();
      ComicDetailsCache().close();
      await LocalFavoritesManager.cache?.flush();
      if (TranslationStore().isInitialized) await TranslationStore().flush();
      final merged = await staging.createTemp('merged-');
      final legacyHistory = json.remove('history') as List? ?? const [];
      final changed = await DatabaseGateway.instance.runExclusive(() async {
        try {
          final names = await compute(stageBackupDatabases,
              (path, root.path, merged.path, legacyHistory));
          reloadSources = Directory(p.join(root.path, 'comic_source')).existsSync();
          transaction.restoreFiles(root, Directory(path), merged: merged);
          if (downloads != null) {
            await transaction.restoreDownloads(downloads, Directory(destination!));
          }
          transaction.protectSettings(Directory(path));
          if (!await appdata.readDataFromJson(json)) {
            throw StateError('Failed to save restored settings');
          }
          committed = true;
          return names;
        } finally {
          transaction.finish(commit: committed);
        }
      });
      if (changed.contains('local_favorite.db')) {
        await LocalFavoritesManager().reloadAfterRestore();
      }
      if (changed.contains('history.db')) {
        await HistoryManager().reloadAfterRestore();
      }
      if (changed.contains('image_translation.db')) {
        TranslationStore().close();
        await TranslationStore().init();
      }
    } catch (e, s) {
      Log.error('importData', '$e\n$s');
      return false;
    } finally {
      try {
        await staging?.deleteIgnoreError(recursive: true);
        if (paused) {
          try {
            if (committed && reloadSources) await ComicSource.reload();
          } finally {
            SingleInstanceCookieJar.instance?.init();
            await DownloadManager().init();
          }
        }
      } finally {
        _importing = false;
      }
    }
    return true;
  } finally {
    if (ohosTempFilePath != null) {
      try {
        final temp = File(ohosTempFilePath);
        if (await temp.exists()) {
          await temp.delete();
        }
      } catch (e, s) {
        Log.error('importData', 'Failed to delete OHOS temp file: $e\n$s');
      }
    }
  }
}

Future<void> saveLog(String log) async {
  File? file;
  try {
    var path = (await getTemporaryDirectory()).path;
    file = File("$path${pathSep}logs.txt");
    await file.writeAsString(log);
    if (PlatformUtils.isOhos) {
      await FilePicker.platform.saveFile(
        fileName: "logs.txt",
        type: FileType.any,
        bytes: await file.readAsBytes(),
      );
    } else if (App.isMobile) {
      var params = SaveFileDialogParams(sourceFilePath: file.path);
      await FlutterFileDialog.saveFile(params: params);
    } else {
      final String? directoryPath = await getDirectoryPath();
      if (directoryPath != null) {
        await file.copy("$directoryPath${pathSep}logs.txt");
      }
    }
  } catch (e, s) {
    Log.error('saveLog', '$e\n$s');
  } finally {
    if (file != null) {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }
}

Future<void> exportStringDataAsFile(String data, String fileName) async {
  fileName = sanitizeFileName(p.basename(fileName));
  if (PlatformUtils.isOhos) {
    final Uint8List fileData =
        Uint8List.fromList(const Utf8Encoder().convert(data));
    await FilePicker.platform.saveFile(
      fileName: fileName,
      type: FileType.any,
      bytes: fileData,
    );
  } else if (App.isMobile) {
    var cachePath = (await getApplicationCacheDirectory()).path;
    var file = File("$cachePath$pathSep$fileName");
    if (!file.existsSync()) {
      file.createSync();
    }
    file.writeAsStringSync(data);
    var params = SaveFileDialogParams(sourceFilePath: file.path);
    await FlutterFileDialog.saveFile(params: params);
  } else {
    final FileSaveLocation? result =
        await getSaveLocation(suggestedName: fileName);
    if (result == null) {
      return;
    }

    final Uint8List fileData =
        Uint8List.fromList(const Utf8Encoder().convert(data));
    const String mimeType = 'text/plain';
    final XFile textFile =
        XFile.fromData(fileData, mimeType: mimeType, name: fileName);
    await textFile.saveTo(result.path);
  }
}

Future<String?> getDataFromUserSelectedFile(List<String> extensions) async {
  if (PlatformUtils.isOhos) {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: extensions,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) {
        return null;
      }
      final picked = result.files.first;
      final path = picked.path;
      if (path != null && path.isNotEmpty) {
        return File(path).readAsStringSync();
      }
      final bytes = picked.bytes;
      if (bytes != null && bytes.isNotEmpty) {
        return utf8.decode(bytes, allowMalformed: true);
      }
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "getDataFromUserSelectedFile",
          "OHOS file picker failed: $e\n$s");
    }
    return null;
  }

  String? filePath;
  if (App.isMobile) {
    var params = const OpenFileDialogParams();
    filePath = await FlutterFileDialog.pickFile(params: params);
  } else {
    XTypeGroup typeGroup = XTypeGroup(
      label: 'data',
      extensions: extensions,
    );
    final XFile? file =
        await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
    filePath = file?.path;
  }
  if (filePath == null) {
    return null;
  }
  return File(filePath).readAsStringSync();
}

extension FileExtension on File {
  String get name => uri.pathSegments.last;
}

String bytesLengthToReadableSize(int size) {
  if (size < 1024) {
    return "$size B";
  } else if (size < 1024 * 1024) {
    return "${(size / 1024).toStringAsFixed(2)} KB";
  } else if (size < 1024 * 1024 * 1024) {
    return "${(size / 1024 / 1024).toStringAsFixed(2)} MB";
  } else {
    return "${(size / 1024 / 1024 / 1024).toStringAsFixed(2)} GB";
  }
}
