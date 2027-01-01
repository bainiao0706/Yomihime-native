import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_image_gallery_saver/flutter_image_gallery_saver.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/base.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/utils/file_type.dart';
import 'package:pica_comic/utils/io_tools.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:share_plus/share_plus.dart';

import '../foundation/app.dart';

final RegExp _windowsReservedName = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$',
  caseSensitive: false,
);

String _sanitizePathSegment(String input, {String fallback = 'image'}) {
  var value = input
      .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '')
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  if (value.length > 96) {
    value = String.fromCharCodes(value.runes.take(48))
        .replaceAll(RegExp(r'[. ]+$'), '');
  }
  if (value.isEmpty) {
    return fallback;
  }
  if (_windowsReservedName.hasMatch(value)) {
    value = '_$value';
  }
  return value;
}

String _resolveSaveFileName(String rawName, FileType type) {
  final ext = type.ext.length > 1 ? type.ext : '';
  final baseName = p.basename(rawName);
  final existingExt = p.extension(baseName);
  final sanitizedBase = _sanitizePathSegment(
    existingExt.isEmpty
        ? baseName
        : baseName.substring(0, baseName.length - existingExt.length),
    fallback: 'image',
  );
  final hasValidExt = RegExp(r'^\.[A-Za-z0-9]{1,10}$').hasMatch(existingExt);
  final resolvedExt = hasValidExt ? existingExt : ext;
  return '$sanitizedBase$resolvedExt';
}

///保存图片
Future<void> saveImage(File file, {String? subfolderName}) async {
  try {
    await saveImageBytes(await file.readAsBytes(), file.name,
        subfolderName: subfolderName);
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "Save Image", "$e\n$s");
    showToast(message: "保存失败".tl);
  }
}

Future<void> saveImageBytes(Uint8List data, String name,
    {String? subfolderName, String? confirmation}) async {
  try {
    final imageSaver = ImageGallerySaver();
    final type = detectFileType(data);
    final fileName = _resolveSaveFileName(name, type);
    if (App.isAndroid || App.isIOS) {
      await imageSaver.saveImage(data);
      showToast(message: confirmation ?? "已保存".tl);
    } else if (App.isDesktop) {
      String? initialDir;
      if (appdata.appSettings.readerSaveInSubfolder &&
          subfolderName != null &&
          subfolderName.trim().isNotEmpty) {
        final sanitized = _sanitizePathSegment(subfolderName, fallback: '');
        if (sanitized.isNotEmpty) {
          final homeDir =
              Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
          final targetPath = (homeDir != null && homeDir.isNotEmpty)
              ? p.join(homeDir, 'Pictures', 'Yomihime', sanitized)
              : p.join(App.dataPath, 'saved_images', sanitized);
          try {
            final dir = Directory(targetPath);
            if (!await dir.exists()) {
              await dir.create(recursive: true);
            }
            initialDir = dir.path;
          } catch (_) {
            initialDir = null;
          }
        }
      }
      final String? path = (await getSaveLocation(
        suggestedName: fileName,
        initialDirectory: initialDir,
      ))
          ?.path;
      if (path != null) {
        final mimeType = type.mime;
        final XFile xFile =
            XFile.fromData(data, mimeType: mimeType, name: fileName);
        await xFile.saveTo(path);
        showToast(message: confirmation ?? "已保存".tl);
      }
    }
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "Save Image", "$e\n$s");
    showToast(message: "保存失败".tl);
  }
}

/// Saves a translated image silently without opening a Save As dialog.
/// Returns the saved path/fileName on success, or null on failure.
Future<String?> saveTranslatedImageAuto(
  Uint8List data,
  String name, {
  String? subfolderName,
}) async {
  try {
    final type = detectFileType(data);
    final fileName = _resolveSaveFileName(name, type);
    if (App.isAndroid || App.isIOS) {
      await ImageGallerySaver().saveImage(data);
      return fileName;
    }
    if (App.isDesktop) {
      final sanitized = _sanitizePathSegment(
        subfolderName?.trim() ?? '',
        fallback: 'Translated',
      );
      final homeDir =
          Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      final targetPath = (homeDir != null && homeDir.isNotEmpty)
          ? p.join(homeDir, 'Pictures', 'Yomihime', sanitized)
          : p.join(App.dataPath, 'saved_images', sanitized);
      final dir = Directory(targetPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final base = p.basenameWithoutExtension(fileName);
      final ext = p.extension(fileName).isNotEmpty
          ? p.extension(fileName)
          : (type.ext.length > 1 ? type.ext : '.png');
      final stem = _sanitizePathSegment(base, fallback: 'translated');
      for (var i = 0; ; i++) {
        final suffix = i == 0 ? '' : '_$i';
        final file = File(p.join(dir.path, '$stem$suffix$ext'));
        try {
          await file.create(exclusive: true);
        } on PathExistsException {
          continue;
        }
        try {
          await file.writeAsBytes(data, flush: true);
          return file.path;
        } catch (_) {
          if (await file.exists()) await file.delete();
          rethrow;
        }
      }
    }
    return null;
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "Save Image", "$e\n$s");
    return null;
  }
}

/// Reserve a unique name before writing so an export never overwrites a file.
Future<void> exportTranslatedImage(
    String? directory, String name, Uint8List bytes) async {
  if (directory == null) {
    await ImageGallerySaver().saveImage(bytes);
    return;
  }
  final stem = _sanitizePathSegment(name);
  for (var i = 0; ; i++) {
    final suffix = i == 0 ? '' : '_$i';
    final file = File(p.join(directory, '$stem$suffix.png'));
    try {
      await file.create(exclusive: true);
    } on PathExistsException {
      continue;
    }
    try {
      await file.writeAsBytes(bytes, flush: true);
      return;
    } catch (_) {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }
}

Future<String> persistentCurrentImage(File file) async {
  final data = await file.readAsBytes();
  final type = detectFileType(data);
  final hash = md5.convert(data).toString();
  final ext = type.ext.length > 1 ? type.ext : '';
  final fileName = "$hash$ext";
  final dir = Directory(p.join(App.dataPath, 'images'));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final newFile = File(p.join(dir.path, fileName));
  if (!(await newFile.exists())) {
    final tempFile = File(p.join(
        dir.path, '.${DateTime.now().microsecondsSinceEpoch}_$fileName.tmp'));
    try {
      await tempFile.writeAsBytes(data, flush: true);
      if (await newFile.exists()) {
        await tempFile.delete();
      } else {
        await tempFile.rename(newFile.path);
      }
    } catch (_) {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }
  return newFile.path;
}

void shareImage(File file) {
  Share.shareXFiles([XFile(file.path)]);
}
