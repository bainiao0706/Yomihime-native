import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

/// Reproducibly packs the 3 sample `.hime` plugin directories under
/// `../extensions/hime_samples/` into `../extensions/hime_samples/dist/*.hime`.
///
/// Run from `frontend_flutter/`:
///   dart run tool/pack_hime_samples.dart
void main(List<String> args) {
  final scriptDir = p.dirname(Platform.script.toFilePath());
  final samplesRoot = args.isNotEmpty
      ? p.normalize(args.first)
      : p.normalize(p.join(scriptDir, '..', '..', 'extensions', 'hime_samples'));
  final distDir = Directory(p.join(samplesRoot, 'dist'));
  distDir.createSync(recursive: true);

  const sampleNames = <String>[
    'night_study_bg',
    'zh_hk_locale',
    'reading_timer',
  ];

  // Fixed UTC epoch timestamp (2026-01-01T00:00:00Z) for reproducible ZIP output.
  const fixedModTime = 1767225600;

  for (final name in sampleNames) {
    final sourceDir = Directory(p.join(samplesRoot, name));
    if (!sourceDir.existsSync()) {
      stderr.writeln('ERROR: Sample directory not found: ${sourceDir.path}');
      exitCode = 1;
      return;
    }

    final manifestFile = File(p.join(sourceDir.path, 'manifest.json'));
    if (!manifestFile.existsSync()) {
      stderr.writeln('ERROR: Missing root manifest.json in ${sourceDir.path}');
      exitCode = 1;
      return;
    }
    // Sanity-check manifest JSON syntax before packing.
    final decoded = jsonDecode(manifestFile.readAsStringSync());
    if (decoded is! Map<String, dynamic>) {
      stderr.writeln('ERROR: Invalid manifest.json object in ${sourceDir.path}');
      exitCode = 1;
      return;
    }

    final files = sourceDir
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .toList()
      ..sort((a, b) {
        final relA = _normalizeRelative(sourceDir.path, a.path);
        final relB = _normalizeRelative(sourceDir.path, b.path);
        return relA.compareTo(relB);
      });

    final archive = Archive();
    var hasRootManifest = false;
    for (final file in files) {
      final relPath = _normalizeRelative(sourceDir.path, file.path);
      if (relPath.isEmpty ||
          relPath.startsWith('/') ||
          relPath.contains('../') ||
          relPath == '..') {
        stderr.writeln('ERROR: Unsafe archive entry path: $relPath');
        exitCode = 1;
        return;
      }
      if (relPath == 'manifest.json') {
        hasRootManifest = true;
      }
      final bytes = file.readAsBytesSync();
      final entry = ArchiveFile(relPath, bytes.length, bytes)
        ..lastModTime = fixedModTime
        ..compress = true;
      archive.addFile(entry);
    }

    if (!hasRootManifest) {
      stderr.writeln('ERROR: Root manifest.json missing from archive for $name');
      exitCode = 1;
      return;
    }

    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      stderr.writeln('ERROR: ZipEncoder returned null for $name');
      exitCode = 1;
      return;
    }

    final outFile = File(p.join(distDir.path, '$name.hime'));
    outFile.writeAsBytesSync(encoded, flush: true);
    stdout.writeln(
      'Packed ${outFile.path} (${encoded.length} bytes, ${archive.files.length} entries)',
    );
  }
}

String _normalizeRelative(String rootPath, String filePath) {
  final rel = p.relative(filePath, from: rootPath);
  return rel.replaceAll(r'\', '/');
}
