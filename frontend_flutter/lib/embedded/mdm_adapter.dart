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

  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');

  bool get installed => available;
  bool get expectsFile => true;
  String get label => 'MDM';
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
        fileName.isEmpty ||
        fileName.startsWith('-') ||
        _controlChars.hasMatch(fileName) ||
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
      var delivered = false;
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
          response.headers.set('Content-Disposition',
              "attachment; filename=\"chapter.cbz\"; filename*=UTF-8''${Uri.encodeComponent(fileName)}");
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
          if (request.method == 'GET') delivered = true;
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
      Digest? originalDigest;
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(minutes: 10)) {
        if (!expectsFile &&
            delivered &&
            idle.elapsed >= const Duration(seconds: 2)) {
          return !cancelled();
        }
        if (expectsFile &&
            delivered &&
            await target.exists() &&
            await target.length() == size) {
          if (cancelled()) return false;
          originalDigest ??= await sha256.bind(archive.openRead()).first;
          Digest? targetDigest;
          try {
            targetDigest = await sha256.bind(target.openRead()).first;
          } on FileSystemException {
            targetDigest = null;
          }
          if (targetDigest == originalDigest) {
            if (cancelled()) return false;
            final destination =
                File(p.join(archive.parent.path, 'chapter.cbz'));
            if (await destination.exists()) return false;
            try {
              await target.rename(destination.path);
            } on FileSystemException {
              // A custom download folder can be on another volume.
              final tempCopy = File('${destination.path}.copy.tmp');
              try {
                await target.copy(tempCopy.path);
                await tempCopy.rename(destination.path);
              } catch (_) {
                try {
                  if (await tempCopy.exists()) {
                    await tempCopy.delete();
                  }
                } catch (_) {}
                rethrow;
              }
            }
            return true;
          }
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

/// Only constructed from a locally confirmed executable and argument list.
class CustomDownloader extends MdmAdapter {
  static const templates = <String, List<String>>{
    '仅链接': ['{url}'],
    'MDM': [
      'add',
      '--silent',
      '--private',
      '--json',
      '-o',
      '{dir}',
      '-f',
      '{name}',
      '{url}'
    ],
    'IDM': ['/d', '{url}', '/p', '{dir}', '/f', '{name}', '/n'],
    'aria2c': [
      '--no-conf=true',
      '--split=1',
      '--auto-file-renaming=false',
      '--dir={dir}',
      '--out={name}',
      '{url}'
    ],
    'curl': [
      '--disable',
      '--noproxy',
      '*',
      '--fail',
      '--output',
      '{file}',
      '{url}'
    ],
  };
  final String program;
  final List<String> arguments;
  CustomDownloader(this.program, List<String> args, {super.idleTimeout})
      : arguments = List.unmodifiable(args) {
    if (!p.isAbsolute(program) ||
        p.extension(program).toLowerCase() != '.exe' ||
        program.startsWith(r'\\') ||
        program.startsWith('//') ||
        program.contains('\u0000')) {
      throw const FormatException('请选择本机下载器的 .exe 文件');
    }
    final joined = args.join('\n');
    if (!joined.contains('{url}')) throw const FormatException('参数必须包含 {url}');
    if (joined.contains('{dir}') != joined.contains('{name}')) {
      throw const FormatException('{dir} 和 {name} 必须配对使用');
    }
    if (args.any(
        (a) => a.contains('\u0000') || a.contains('\n') || a.contains('\r'))) {
      throw const FormatException('每行只能填写一个参数');
    }
  }
  @override
  bool get installed => Platform.isWindows && File(program).existsSync();
  @override
  String get label => p.basenameWithoutExtension(program);
  @override
  bool get expectsFile =>
      arguments.any((a) => a.contains('{file}') || a.contains('{dir}'));
  List<String> expand(Uri address, File target) {
    final values = {
      '{url}': address.toString(),
      '{file}': target.path,
      '{dir}': target.parent.path,
      '{name}': p.basename(target.path)
    };
    return [
      for (final arg in arguments)
        arg.replaceAllMapped(
            RegExp(r'\{(?:url|file|dir|name)\}'), (m) => values[m[0]]!)
    ];
  }

  @override
  Future<int> submit(Uri address, File target) async {
    final process = await Process.start(program, expand(address, target),
        runInShell: false);
    unawaited(process.stdin.close().catchError((_) {}));
    unawaited(process.stdout.drain<void>().catchError((_) {}));
    unawaited(process.stderr.drain<void>().catchError((_) {}));
    // A GUI process can remain open after accepting the task.
    return process.exitCode
        .timeout(const Duration(milliseconds: 600), onTimeout: () => 0);
  }
}
