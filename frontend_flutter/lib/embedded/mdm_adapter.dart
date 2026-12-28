import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Submit an immediate task to the desktop app. The CLI only acknowledges submission. Never use a path
/// supplied by a source, a plugin, or an imported settings database.
class MdmAdapter {
  const MdmAdapter({this.idleTimeout = const Duration(minutes: 2)});
  final Duration idleTimeout;

  bool get installed => available;
  static String get executable => p.join(
      Platform.environment['ProgramW6432'] ??
          Platform.environment['ProgramFiles'] ??
          r'C:\Program Files',
      'Mister Download Manager',
      'misterdownloadmanager-cli.exe');

  static bool get available =>
      Platform.isWindows && File(executable).existsSync();

  // One desktop job per chapter. MDM may probe, disconnect and GET again.
  // Every request reads the same verified archive, never the source URLs.
  Future<bool> receiveChapter({
    required File archive,
    required String fileName,
    required bool Function() finished,
    required bool Function() cancelled,
    required void Function() onSubmitted,
  }) async {
    if (!finished() ||
        !installed ||
        cancelled() ||
        fileName != p.basename(fileName) ||
        !fileName.endsWith('.cbz')) {
      return false;
    }
    HttpServer? server;
    Directory? folder;
    final idle = Stopwatch();
    try {
      final random = Random.secure();
      final token = List.generate(
              24, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();
      final path = '/$token/chapter.cbz';
      final temp = await Directory.systemTemp.createTemp('yomihime-mdm-');
      folder = temp;
      final target = File(p.join(temp.path, fileName));
      final size = await archive.length();
      final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server = listener;
      listener.listen((request) async {
        final response = request.response;
        try {
          if (request.uri.path != path ||
              (request.method != 'GET' && request.method != 'HEAD')) {
            response.statusCode = HttpStatus.notFound;
            await response.close();
            return;
          }
          response.headers.contentType = ContentType('application', 'zip');
          response.headers.set('Accept-Ranges', 'none');
          response.headers.set('Cache-Control', 'no-store');
          response.bufferOutput = false;
          response.contentLength = size;
          if (request.method == 'GET') {
            idle.reset();
            await response.addStream(archive.openRead().map((data) {
              idle.reset();
              return data;
            }));
            idle.reset();
          }
          await response.close();
        } on Exception {
          // An initial probe may be aborted by MDM before the actual GET.
          try {
            await response.close();
          } catch (_) {}
        }
      }, onError: (Object _) {});
      if (cancelled()) return false;
      final address = Uri.parse('http://127.0.0.1:${listener.port}$path');
      final code = await submit(address, target);
      if (code != 0) return false;
      // An accepted desktop task owns its URL until delivery or bounded idle
      // expiry. Cancelling the app-side import must not break a delayed GET.
      idle.start();
      onSubmitted();
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(minutes: 10)) {
        if (await target.exists() && await target.length() == size) {
          final original = await sha256.bind(archive.openRead()).first;
          if (original != await sha256.bind(target.openRead()).first ||
              cancelled()) {
            return false;
          }
          final destination = File(p.join(archive.parent.path, 'chapter.cbz'));
          if (await destination.exists()) return false;
          try {
            await target.rename(destination.path);
          } on FileSystemException {
            // A custom download folder can be on another volume.
            await target.copy(destination.path);
          }
          return true;
        }
        if (idle.elapsed > idleTimeout) return false;
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    } on Exception {
      // The validated local archive is still usable if the desktop app fails.
    } finally {
      await server?.close(force: true);
      try {
        await folder?.delete(recursive: true);
      } on FileSystemException {
        // A cancelled desktop transfer can still have its temporary file open.
      }
    }
    return false;
  }

  Future<int> submit(Uri address, File target) async {
    final process = await Process.start(
        executable,
        [
          'add',
          '--silent',
          '--private',
          '--json',
          '-o',
          target.parent.path,
          '-f',
          p.basename(target.path),
          address.toString(),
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
    return code;
  }
}
