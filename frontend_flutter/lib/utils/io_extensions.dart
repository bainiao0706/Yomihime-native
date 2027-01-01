import 'dart:convert';
import 'dart:io';

import 'package:pica_comic/utils/extensions.dart';

extension FileSystemEntityExt on FileSystemEntity {
  String get name {
    var path = this.path;
    if (path.endsWith('/') || path.endsWith('\\')) {
      path = path.substring(0, path.length - 1);
    }

    int i = path.length - 1;

    while (i >= 0 && path[i] != '\\' && path[i] != '/') {
      i--;
    }

    return path.substring(i + 1);
  }

  Future<void> deleteIgnoreError({bool recursive = false}) async {
    try {
      await delete(recursive: recursive);
    } catch (e) {
      // ignore
    }
  }
}

extension FileExtension on File {
  /// Get file size information in MB
  double getMBSizeSync() {
    var bytes = lengthSync();
    return bytes / 1024 / 1024;
  }

  String get extension => path.split('.').last;
}

extension DirectoryExtension on Directory {
  /// Get directory size information in MB
  ///
  /// if directory is not exist, return 0;
  double getMBSizeSync() {
    if (!existsSync()) return 0;
    double total = 0;
    try {
      for (var f in listSync(recursive: true, followLinks: false)) {
        try {
          if (FileSystemEntity.typeSync(f.path, followLinks: false) ==
              FileSystemEntityType.file) {
            total += File(f.path).lengthSync() / 1024 / 1024;
          }
        } catch (_) {
          // Skip unreadable or concurrently deleted entries.
        }
      }
    } catch (_) {
      // Return partial/zero size if directory cannot be listed.
    }
    return total;
  }

  Future<int> get size async {
    if (!existsSync()) return 0;
    int total = 0;
    try {
      for (var f in listSync(recursive: true, followLinks: false)) {
        try {
          if (FileSystemEntity.typeSync(f.path, followLinks: false) ==
              FileSystemEntityType.file) {
            total += await File(f.path).length();
          }
        } catch (_) {
          // Skip unreadable or concurrently deleted entries.
        }
      }
    } catch (_) {
      // Return partial/zero size if directory cannot be listed.
    }
    return total;
  }

  Directory renameX(String newName) {
    newName = sanitizeFileName(newName);
    return renameSync(path.replaceLast(name, newName));
  }
}

final _reservedName = RegExp(
  r'^(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]) *(?:\.|$)',
  caseSensitive: false,
);
final _invalidNameChars = RegExp(r'[<>:"/\\|?*\x00-\x1f]');

/// Stored paths must identify one exact child. Never map an invalid record
/// onto another, possibly existing, directory by silently sanitizing it.
String validateChildName(String name) {
  if (name.trim().isEmpty || name == '.' || name == '..' ||
      _invalidNameChars.hasMatch(name) ||
      (Platform.isWindows && (name.endsWith('.') || name.endsWith(' ') ||
          _reservedName.hasMatch(name)))) {
    throw const FormatException('Invalid file name');
  }
  return name;
}

String sanitizeFileName(String fileName, {int maxLength = 255}) {
  if (maxLength <= 0) throw const FormatException('Invalid file name length');
  var name = fileName.replaceAll(_invalidNameChars, ' ').trim();
  if (_reservedName.hasMatch(name)) name = '_$name';
  final result = StringBuffer();
  var bytes = 0;
  for (final rune in name.runes) {
    final char = String.fromCharCode(rune);
    bytes += utf8.encode(char).length;
    if (bytes > maxLength) break;
    result.write(char);
  }
  return validateChildName(result.toString().replaceFirst(RegExp(r'[. ]+$'), ''));
}

String findValidDirectoryName(String path, String directory,
    {bool reuseEmpty = false}) {
  for (var i = 0; ; i++) {
    final suffix = i == 0 ? '' : '($i)';
    final name = sanitizeFileName(directory, maxLength: 255 - suffix.length) + suffix;
    final child = Directory('$path/$name');
    final type = FileSystemEntity.typeSync(child.path, followLinks: false);
    if (type == FileSystemEntityType.notFound ||
        (reuseEmpty && type == FileSystemEntityType.directory &&
            child.listSync(followLinks: false).isEmpty)) {
      return name;
    }
  }
}
