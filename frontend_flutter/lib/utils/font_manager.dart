import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';

class FontManager {
  static final FontManager _instance = FontManager._internal();
  factory FontManager() => _instance;
  FontManager._internal();

  List<String> availableFonts = [];
  Future<void>? _scanInFlight;
  bool _rescanRequested = false;

  Future<void> init() async {
    await scanFonts();
  }

  Future<String?> _getBaseDir() async {
    if (Platform.isAndroid) {
      return (await getExternalStorageDirectory())?.path;
    }
    return App.dataPath;
  }

  Future<String?> getFontsDir() async {
    final baseDir = await _getBaseDir();
    if (baseDir != null) {
      return "$baseDir/fonts";
    }
    return null;
  }

  Future<void> scanFonts() async {
    if (_scanInFlight != null) {
      _rescanRequested = true;
      await _scanInFlight;
      return;
    }
    _scanInFlight = _runScanLoop();
    try {
      await _scanInFlight;
    } finally {
      _scanInFlight = null;
    }
  }

  Future<void> _runScanLoop() async {
    do {
      _rescanRequested = false;
      await _scanFontsOnce();
    } while (_rescanRequested);
  }

  Future<void> _scanFontsOnce() async {
    final loadedNames = <String>[];
    final seenNames = <String>{};
    final baseDir = await _getBaseDir();

    if (baseDir != null) {
      final fontsDir = Directory("$baseDir/fonts");
      if (!await fontsDir.exists()) {
        try {
          await fontsDir.create();
        } catch (e) {
          LogManager.addLog(LogLevel.error, "FontManager",
              "Failed to create fonts directory: $e");
          availableFonts = loadedNames;
          return;
        }
      }

      try {
        await for (var entity in fontsDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final path = entity.path.toLowerCase();
          if (!path.endsWith('.ttf') && !path.endsWith('.otf')) continue;
          final name = p.basenameWithoutExtension(entity.path);
          if (!seenNames.add(name)) {
            continue;
          }
          try {
            final loader = FontLoader(name);
            loader.addFont(Future.value(
                ByteData.sublistView(await entity.readAsBytes())));
            await loader.load();
            loadedNames.add(name);
            LogManager.addLog(
                LogLevel.info, "FontManager", "Loaded font: $name");
          } catch (e) {
            seenNames.remove(name);
            LogManager.addLog(LogLevel.error, "FontManager",
                "Failed to load font $name: $e");
          }
        }
      } catch (e) {
        LogManager.addLog(
            LogLevel.error, "FontManager", "Error listing fonts: $e");
      }
    }
    availableFonts = loadedNames;
  }

  Future<String?> addFont(String path) async {
    File? tempFile;
    try {
      final file = File(path);
      if (!await file.exists()) return null;

      final baseDir = await _getBaseDir();
      if (baseDir == null) return null;
      final fontsDir = Directory("$baseDir/fonts");
      if (!await fontsDir.exists()) {
        await fontsDir.create();
      }

      final fileName = p.basename(file.path);
      final newPath = p.join(fontsDir.path, fileName);
      final resolvedSrc = p.normalize(file.absolute.path);
      final resolvedDst = p.normalize(File(newPath).absolute.path);

      if (!p.equals(resolvedSrc, resolvedDst)) {
        tempFile = File(p.join(fontsDir.path,
            '.${DateTime.now().microsecondsSinceEpoch}_$fileName.tmp'));
        await file.copy(tempFile.path);
        final dstFile = File(newPath);
        File? backupFile;
        if (Platform.isWindows && await dstFile.exists()) {
          backupFile = File(p.join(fontsDir.path,
              '.${DateTime.now().microsecondsSinceEpoch}_$fileName.bak'));
          await dstFile.rename(backupFile.path);
        }
        try {
          await tempFile.rename(newPath);
          tempFile = null;
        } catch (_) {
          if (backupFile != null && await backupFile.exists()) {
            await backupFile.rename(newPath);
          }
          rethrow;
        }
        if (backupFile != null && await backupFile.exists()) {
          try {
            await backupFile.delete();
          } catch (_) {}
        }
      }

      // Reload fonts
      await scanFonts();

      return p.basenameWithoutExtension(fileName);
    } catch (e) {
      LogManager.addLog(LogLevel.error, "FontManager", "Error adding font: $e");
      return null;
    } finally {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        } catch (_) {}
      }
    }
  }
}
