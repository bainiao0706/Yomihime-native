import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// The installed MDM CLI writes one file synchronously. Never use a path
/// supplied by a source, a plugin, or an imported settings database.
class MdmAdapter {
  static String get executable => p.join(
      Platform.environment['ProgramW6432'] ??
          Platform.environment['ProgramFiles'] ??
          r'C:\Program Files',
      'Mister Download Manager',
      'misterdownloadmanager-cli.exe');

  static bool get available =>
      Platform.isWindows && File(executable).existsSync();

  static bool accepts(String address) {
    final uri = Uri.tryParse(address);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        !address.contains(RegExp(r'[\x00-\x20"\\]'));
  }

  static Future<Uint8List?> fetch(
      String address, Directory stage, bool Function() cancelled) async {
    if (!accepts(address) || !available || cancelled()) return null;
    final folder = await stage.createTemp('mdm-');
    final target = File(p.join(folder.path, 'page.img'));
    const limit = 48 * 1024 * 1024;
    Timer? watchdog;
    try {
      final process = await Process.start(executable,
          ['get', '--direct', '--json', '-c', '1', '-o', target.path, address],
          runInShell: false);
      final elapsed = Stopwatch()..start();
      var aborted = false;
      watchdog = Timer.periodic(const Duration(milliseconds: 200), (_) {
        try {
          if (cancelled() ||
              elapsed.elapsed >= const Duration(seconds: 60) ||
              folder
                  .listSync(followLinks: false)
                  .whereType<File>()
                  .any((file) => file.statSync().size > limit)) {
            aborted = true;
            process.kill();
          }
        } on FileSystemException {
          aborted = true;
          process.kill();
        }
      });
      // Drain both streams without retaining URLs or error responses in logs.
      final code = process.exitCode;
      await Future.wait(
          [process.stdout.drain<void>(), process.stderr.drain<void>()]);
      if (await code != 0 || aborted || cancelled() || !await target.exists()) {
        return null;
      }
      final size = await target.length();
      if (size <= 0 || size > limit) return null;
      return await target.readAsBytes();
    } on ProcessException {
      return null;
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 112) rethrow;
      return null;
    } finally {
      watchdog?.cancel();
      if (await folder.exists()) await folder.delete(recursive: true);
    }
  }
}
