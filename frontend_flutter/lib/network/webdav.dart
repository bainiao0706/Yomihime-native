import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io' as io;

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/utils/io_extensions.dart' show FileSystemEntityExt;
import 'package:pica_comic/utils/io_tools.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:webdav_client/webdav_client.dart';

import '../base.dart';

Future<bool> _retryZone(Future<bool> Function() fn) async {
  int time = 1;
  while (time < 1 << 3) {
    var res = await fn();
    if (res) {
      return true;
    }
    await Future.delayed(Duration(seconds: time));
    time *= 2;
  }
  return false;
}

/// Downloads and uploads share the same settings and database. Coalesce only
/// adjacent uploads to the same account, never a download or another account.
class BackupSyncQueue {
  Future<void> _tail = Future.value();
  Future<bool>? _pending;
  String? _account;

  Future<bool> run(Future<bool> Function() work, {String? uploadAccount}) {
    if (uploadAccount != null &&
        uploadAccount == _account &&
        _pending != null) {
      return _pending!;
    }
    late final Future<bool> result;
    result = _tail.then((_) async {
      if (identical(_pending, result)) {
        _pending = null;
        _account = null;
      }
      return work();
    });
    _account = uploadAccount;
    _pending = result;
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

class Webdav {
  static const int _kConnectTimeoutMs = 8000;
  static const int _kSendTimeoutMs = 30000;
  static const int _kReceiveTimeoutMs = 30000;
  static const Duration _kOpTimeout = Duration(seconds: 30);
  static const Duration _kTransferTimeout = Duration(seconds: 60);

  static final _queue = BackupSyncQueue();

  static int nextBackupVersion(int now, int local, Iterable<int> remote) =>
      max(now, remote.fold<int>(local, max) + 1);

  static int? backupVersion(String? name) {
    final match =
        RegExp(r'^([1-9][0-9]{8,10})\.picadata$').firstMatch(name ?? '');
    return match == null ? null : int.tryParse(match[1]!);
  }

  static String encodeConfig({
    required String url,
    required String user,
    required String password,
    required String path,
  }) {
    return jsonEncode({
      'url': url.trim(),
      'user': user,
      'password': password,
      'path': path.trim(),
    });
  }

  static List<String>? _parseConfig(String? rawConfig) {
    if (rawConfig == null || rawConfig.trim().isEmpty) return null;
    final trimmed = rawConfig.trim();
    String url;
    String user;
    String password;
    String remotePath;
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map) return null;
        url = decoded['url']?.toString().trim() ?? '';
        user = decoded['user']?.toString() ?? '';
        password = decoded['password']?.toString() ?? '';
        remotePath = decoded['path']?.toString().trim() ?? '';
      } catch (_) {
        return null;
      }
    } else {
      // Legacy ';'-delimited format: url;user;password;path
      final parts = rawConfig.split(';');
      if (parts.length != 4) return null;
      url = parts[0].trim();
      user = parts[1];
      password = parts[2];
      remotePath = parts[3].trim();
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') return null;
    if (scheme == 'http') {
      Log.warning('Sync',
          'WebDAV is using insecure HTTP (${uri.host}). Consider switching to HTTPS.');
    }
    final normalizedPath = remotePath.replaceAll('\\', '/');
    final segments = normalizedPath.split('/');
    for (final segment in segments) {
      String decoded;
      try {
        decoded = Uri.decodeComponent(segment);
      } catch (_) {
        Log.error('Sync', 'Rejected WebDAV path with malformed encoding');
        return null;
      }
      if (segment == '..' ||
          decoded == '..' ||
          decoded.contains('/') ||
          decoded.contains('\\')) {
        Log.error(
            'Sync', 'Rejected WebDAV path containing traversal segment (..)');
        return null;
      }
    }
    var folder = normalizedPath;
    if (!folder.endsWith('/')) {
      folder += '/';
    }
    return [url, user, password, folder];
  }

  static Client _createClient(List<String> configs) {
    final client = newClient(
      configs[0],
      user: configs[1],
      password: configs[2],
      debug: false,
    );
    client.setConnectTimeout(_kConnectTimeoutMs);
    client.setSendTimeout(_kSendTimeoutMs);
    client.setReceiveTimeout(_kReceiveTimeoutMs);
    return client;
  }

  /// Sync current data to webdav server. Return true if success.
  static Future<bool> uploadData([String? config]) {
    final account = config ?? appdata.settings[45];
    final manual = config != null;
    return _queue.run(() => _performUpload(account, manual: manual),
        uploadAccount: manual ? null : account);
  }

  static Future<void> publishBackup(Client client, String folder,
      String exportPath, int version, Iterable<int> existing) async {
    final target = '$folder$version.picadata';
    final temp = '$target.${DateTime.now().microsecondsSinceEpoch}.part';
    try {
      await client.writeFromFile(exportPath, temp).timeout(_kTransferTimeout);
      await client.rename(temp, target, false).timeout(_kOpTimeout);
    } catch (_) {
      try {
        await client.remove(temp).timeout(_kOpTimeout);
      } catch (_) {}
      rethrow;
    }
    for (final old in existing) {
      if (old < version && old ~/ 86400 == version ~/ 86400) {
        try {
          await client.remove('$folder$old.picadata').timeout(_kOpTimeout);
        } catch (_) {
          // Retention cleanup must not retry a successful upload.
        }
      }
    }
  }

  static Future<bool> _performUpload(String config, {required bool manual}) async {
    final configs = _parseConfig(config);
    if (configs == null) {
      return false;
    }
    LogManager.addLog(LogLevel.info, "network", "Uploading Data");
    io.Directory? stage;
    try {
      final client = _createClient(configs);
      final files = await client.readDir(configs[3]).timeout(_kOpTimeout);
      final versions = files
          .where((file) => file.isDir != true)
          .map((file) => backupVersion(file.name))
          .whereType<int>()
          .toList();
      final local = int.tryParse(appdata.settings[46]) ?? 0;
      // Never silently publish over a newer remote state.
      if (!manual && versions.any((v) => v > local)) {
        LogManager.addLog(LogLevel.warning, 'Sync', 'Download newer remote backup before uploading');
        return false;
      }
      final version = nextBackupVersion(
          DateTime.now().millisecondsSinceEpoch ~/ 1000, local, versions);
      stage = await io.Directory(App.cachePath).createTemp('webdav-upload-');
      final exportPath = await exportDataToFile(
          false, '${stage.path}/userdata.picadata',
          syncVersion: version.toString());
      await publishBackup(client, configs[3], exportPath, version, versions);
      appdata.settings[46] = version.toString();
      await appdata.updateSettings(false);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Sync",
          "Failed to upload data to webdav server.\n$e\n$s");
      return false;
    } finally {
      await stage?.deleteIgnoreError(recursive: true);
    }
    return true;
  }

  static Future<bool> downloadData([String? config]) {
    final account = config ?? appdata.settings[45];
    return _queue.run(() => _performDownload(account, force: config != null));
  }

  static Future<bool> _performDownload(String config,
      {required bool force}) async {
    io.Directory? stage;
    try {
      final configs = _parseConfig(config);
      if (configs == null) {
        return false;
      }
      LogManager.addLog(LogLevel.info, "network", "Downloading Data");
      var client = _createClient(configs);
      final files = await client.readDir(configs[3]).timeout(_kOpTimeout);
      int? maxVersion;
      for (final file in files) {
        if (file.isDir == true) continue;
        final version = backupVersion(file.name);
        if (version != null) maxVersion = max(maxVersion ?? 0, version);
      }
      if (!force &&
          maxVersion != null &&
          maxVersion <= (int.tryParse(appdata.settings[46]) ?? 0)) {
        return true;
      }

      final fileName = maxVersion != null ? "$maxVersion.picadata" : "picadata";
      stage = await (await getApplicationCacheDirectory())
          .createTemp('webdav-download-');
      final local = '${stage.path}/picadata';
      await client
          .read2File("${configs[3]}$fileName", local)
          .timeout(_kTransferTimeout);
      return await importData(local, maxVersion, force);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Sync",
          "Failed to download data from webdav server.\n$e\n$s");
      return false;
    } finally {
      await stage?.deleteIgnoreError(recursive: true);
    }
  }

  static void syncData() async {
    final configs = _parseConfig(appdata.settings[45]);
    if (configs == null) {
      return;
    }
    final context = App.globalContext;
    if (context == null) {
      return;
    }
    var controller = showLoadingDialog(
      context,
      barrierDismissible: false,
      allowCancel: true,
      message: "同步数据中".tl,
      cancelButtonText: "隐藏".tl,
    );
    var res = await _retryZone(Webdav.downloadData);
    await Future.delayed(const Duration(milliseconds: 50));
    if (!res) {
      controller.close();
      showToast(
        message: "下载数据失败".tl,
        trailing: Button.icon(
          onPressed: () {
            syncData();
          },
          icon: const Icon(Icons.refresh),
        ),
      );
    } else {
      controller.close();
    }
  }
}
