import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Submit an immediate task to the desktop app. The CLI only acknowledges submission. Never use a path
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

  static String addressFor(Map<String, dynamic> page) {
    for (final key in ['image', 'imageUrl']) {
      final candidate = (page[key] ?? '').toString().trim();
      if (candidate.isNotEmpty) return candidate;
    }
    // Some sources expose the direct file only as the page URL.
    final url = (page['url'] ?? '').toString().trim();
    return RegExp(r'\.(png|jpe?g|gif|webp|avif|bmp)$', caseSensitive: false)
            .hasMatch(url)
        ? url
        : '';
  }

  static Future<Uint8List?> fetch(String address, bool Function() cancelled,
      {required int chapter,
      required int page,
      void Function()? onSubmitted}) async {
    if (!accepts(address) || !available || cancelled()) return null;
    // Keep late desktop writes outside the committed offline chapter.
    final folder = await Directory.systemTemp.createTemp('yomihime-mdm-');
    final nonce = p.basename(folder.path).split('-').last;
    final name = 'Yomihime-$chapter-${page + 1}-$nonce.img';
    final target = File(p.join(folder.path, name));
    final partial = File('${target.path}.mdm.part');
    const limit = 48 * 1024 * 1024;
    try {
      if (cancelled()) return null;
      final process = await Process.start(
          executable,
          [
            'add',
            '--silent',
            '--private',
            '--json',
            '-o',
            folder.path,
            '-f',
            name,
            address,
          ],
          runInShell: false);
      final streams = Future.wait(
          [process.stdout.drain<void>(), process.stderr.drain<void>()]);
      final code = await process.exitCode.timeout(const Duration(seconds: 8),
          onTimeout: () {
        process.kill();
        return -1;
      });
      await streams.timeout(const Duration(seconds: 2));
      if (code != 0 || cancelled()) return null;
      onSubmitted?.call();
      // MDM preallocates .mdm.part and renames it only on completion.
      // Its CLI returns before the file exists. Never import a partial file.
      final elapsed = Stopwatch()..start();
      while (!cancelled() && elapsed.elapsed < const Duration(seconds: 60)) {
        if (await target.exists()) {
          final size = await target.length();
          if (size <= 0 || size > limit) return null;
          return await target.readAsBytes();
        }
        final stat = await partial.stat();
        if (stat.size > limit) return null;
        if (stat.type == FileSystemEntityType.notFound &&
            elapsed.elapsed >= const Duration(seconds: 8)) {
          return null;
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      return null;
    } on TimeoutException {
      return null;
    } on ProcessException {
      return null;
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 112) rethrow;
      return null;
    } finally {
      try {
        await folder.delete(recursive: true);
      } on FileSystemException {
        // An already submitted desktop transfer may still hold the file.
      }
    }
  }
}
