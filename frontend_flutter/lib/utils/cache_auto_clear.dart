import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 清除长期未使用的缓存
Future<void> _autoClearCache(String cachePath) async{
  final thresholdMs = DateTime.now().millisecondsSinceEpoch - 604800000;
  for (final dirName in const ['imageCache', 'cachedNetwork']) {
    final dir = Directory("$cachePath${Platform.pathSeparator}$dirName");
    if (!dir.existsSync()) continue;
    try {
      for (final file in dir.listSync(followLinks: false)) {
        if (file is! File) continue;
        try {
          if (file.lastAccessedSync().millisecondsSinceEpoch < thresholdMs) {
            file.deleteSync();
          }
        } catch (_) {
          // Skip files that are locked or removed concurrently.
        }
      }
    } catch (_) {
      // Skip unreadable cache directories.
    }
  }
}

/// 清除长期未使用的缓存
Future<void> startClearCache() async{
  var cachePath = await getTemporaryDirectory();
  return await compute(_autoClearCache, cachePath.path);
}