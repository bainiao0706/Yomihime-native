import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart' as archive;
import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;
import 'package:zip_flutter/zip_flutter.dart' as zip_flutter;

import '../foundation/platform_utils.dart';
import 'io_extensions.dart' show validateChildName;

abstract class ZipArchiveWriter {
  void addFile(String archivePath, String sourcePath);
  void close();
}

const _maxArchiveEntries = 20000;
const _maxArchiveFileBytes = 256 * 1024 * 1024;
const _maxArchiveTotalBytes = 8 * 1024 * 1024 * 1024;

String _validateArchiveEntryPath(
  String rawName, {
  bool isSymbolicLink = false,
}) {
  final name = rawName.replaceAll('\\', '/');
  if (isSymbolicLink ||
      name.startsWith('/') ||
      name.contains('\u0000') ||
      RegExp(r'^[A-Za-z]:').hasMatch(name) ||
      name.split('/').contains('..')) {
    throw const FormatException('Unsafe archive entry');
  }
  final parts = name.split('/').where((s) => s.isNotEmpty && s != '.');
  return parts.map(validateChildName).join('/');
}

/// Validate the entire destination before writing the first entry. Lexical
/// containment alone does not account for existing directory links.
class _ArchiveTargets {
  _ArchiveTargets(this.root, String input)
      : input = p.normalize(File(input).absolute.path);

  final String root;
  final String input;
  final _seen = <String>{};

  void check(String name) {
    final target = p.normalize(p.join(root, name));
    if (!p.isWithin(root, target) || p.equals(target, input) ||
        !_seen.add(Platform.isWindows ? target.toLowerCase() : target)) {
      throw const FormatException('Unsafe or duplicate archive target');
    }
    var current = root;
    if (FileSystemEntity.isLinkSync(root)) {
      throw const FormatException('Archive target is a link');
    }
    for (final part in name.split('/')) {
      current = p.join(current, part);
      if (FileSystemEntity.isLinkSync(current)) {
        throw const FormatException('Archive target is a link');
      }
    }
  }
}

class _BoundedCrcOutputStream extends archive.OutputStreamBase {
  _BoundedCrcOutputStream(
    this._raf, {
    required this.maxFileBytes,
    required this.maxTotalBytes,
    required this.initialTotalBytes,
  });

  static const _chunkSize = 64 * 1024;
  static const _windowSize = 64 * 1024;

  final RandomAccessFile _raf;
  final int maxFileBytes;
  final int maxTotalBytes;
  final int initialTotalBytes;
  final _window = Uint8List(_windowSize);
  final _buf = Uint8List(_chunkSize);

  int _bufLen = 0;
  int _written = 0;
  int _crc = 0;

  @override
  int get length => _written;

  int get crc32 {
    _flushBuffer();
    return _crc & 0xffffffff;
  }

  void _flushBuffer() {
    if (_bufLen == 0) return;
    final view = Uint8List.sublistView(_buf, 0, _bufLen);
    _crc = archive.getCrc32(view, _crc);
    _raf.writeFromSync(view);
    _bufLen = 0;
  }

  void _appendWindow(List<int> bytes, int len, int nextWritten) {
    if (len >= _windowSize) {
      final copyStart = len - _windowSize;
      for (var i = 0; i < _windowSize; i++) {
        _window[(nextWritten - _windowSize + i) % _windowSize] =
            bytes[copyStart + i];
      }
    } else {
      for (var i = 0; i < len; i++) {
        _window[(_written + i) % _windowSize] = bytes[i];
      }
    }
  }

  List<int> subset(int start, [int? end]) {
    final resolvedStart = start < 0 ? _written + start : start;
    final resolvedEnd =
        end == null ? _written : (end < 0 ? _written + end : end);
    if (resolvedEnd <= resolvedStart) {
      return const <int>[];
    }
    final earliest = _written > _windowSize ? _written - _windowSize : 0;
    if (resolvedStart < earliest || resolvedEnd > _written) {
      throw RangeError(
          'subset($start, $end) outside rolling window [$earliest, $_written]');
    }
    final out = Uint8List(resolvedEnd - resolvedStart);
    for (var i = 0; i < out.length; i++) {
      out[i] = _window[(resolvedStart + i) % _windowSize];
    }
    return out;
  }

  void _recordBytes(List<int> bytes, int len) {
    final nextWritten = _written + len;
    if (nextWritten > maxFileBytes ||
        initialTotalBytes + nextWritten > maxTotalBytes) {
      throw const FormatException('Archive exceeds extraction size limits');
    }
    if (len >= _chunkSize) {
      _flushBuffer();
      if (len == bytes.length) {
        _crc = archive.getCrc32(bytes, _crc);
        _raf.writeFromSync(bytes);
      } else {
        final slice = Uint8List.fromList(bytes.sublist(0, len));
        _crc = archive.getCrc32(slice, _crc);
        _raf.writeFromSync(slice);
      }
    } else {
      if (_bufLen + len > _chunkSize) {
        _flushBuffer();
      }
      _buf.setRange(_bufLen, _bufLen + len, bytes);
      _bufLen += len;
    }
    _appendWindow(bytes, len, nextWritten);
    _written = nextWritten;
  }

  @override
  void flush() {
    _flushBuffer();
    _raf.flushSync();
  }

  @override
  void writeByte(int value) {
    final nextWritten = _written + 1;
    if (nextWritten > maxFileBytes ||
        initialTotalBytes + nextWritten > maxTotalBytes) {
      throw const FormatException('Archive exceeds extraction size limits');
    }
    if (_bufLen >= _chunkSize) {
      _flushBuffer();
    }
    final b = value & 0xff;
    _buf[_bufLen++] = b;
    _window[_written % _windowSize] = b;
    _written = nextWritten;
  }

  @override
  void writeBytes(List<int> bytes, [int? len]) {
    final actualLen = len ?? bytes.length;
    if (actualLen <= 0) return;
    _recordBytes(bytes, actualLen);
  }

  @override
  void writeInputStream(archive.InputStreamBase stream) {
    while (!stream.isEOS) {
      final remaining = stream.length;
      if (remaining <= 0) break;
      final chunkLen = remaining < _chunkSize ? remaining : _chunkSize;
      final bytes = stream.readBytes(chunkLen).toUint8List();
      if (bytes.isEmpty) break;
      writeBytes(bytes);
    }
  }

  @override
  void writeUint16(int value) {
    final data = Uint8List(2);
    data[0] = value & 0xff;
    data[1] = (value >> 8) & 0xff;
    _recordBytes(data, 2);
  }

  @override
  void writeUint32(int value) {
    final data = Uint8List(4);
    data[0] = value & 0xff;
    data[1] = (value >> 8) & 0xff;
    data[2] = (value >> 16) & 0xff;
    data[3] = (value >> 24) & 0xff;
    _recordBytes(data, 4);
  }

  @override
  void writeUint64(int value) {
    final data = Uint8List(8);
    for (var i = 0; i < 8; i++) {
      data[i] = (value >> (8 * i)) & 0xff;
    }
    _recordBytes(data, 8);
  }
}

class _ZipEntryMeta {
  _ZipEntryMeta({
    required this.header,
    required this.name,
    required this.isFile,
    required this.isSymbolicLink,
    required this.size,
    required this.crc32,
  });

  final archive.ZipFileHeader header;
  final String name;
  final bool isFile;
  final bool isSymbolicLink;
  final int size;
  final int crc32;
}

// archive 3 reads Zip64 data descriptors as 32-bit values. Our native ZIP
// writer uses these descriptors, so the local size can be zero for a valid
// nonempty file. Always use the central directory for sizes and checksums.
List<_ZipEntryMeta> _readZipEntries(archive.InputStreamBase input) {
  final directory = archive.ZipDirectory.read(input);
  final headers = directory.fileHeaders;
  if (headers.length > _maxArchiveEntries) {
    throw const FormatException('Archive contains too many entries');
  }
  final seen = <String>{};
  final entries = <_ZipEntryMeta>[];
  for (final header in headers) {
    final normalizedHeaderName = header.filename.replaceAll('\\', '/');
    if (!seen.add(normalizedHeaderName)) {
      throw const FormatException('Duplicate archive entry');
    }
    final mode = (header.externalFileAttributes ?? 0) >> 16;
    var isSymbolicLink = false;
    bool isFile;
    if (header.versionMadeBy >> 8 == 3) {
      final fileType = mode & 0xF000;
      isSymbolicLink = fileType == 0xA000;
      isFile = (fileType == 0x8000 || fileType == 0x0000) &&
          !normalizedHeaderName.endsWith('/');
    } else {
      isFile = !normalizedHeaderName.endsWith('/');
    }
    entries.add(_ZipEntryMeta(
      header: header,
      name: normalizedHeaderName,
      isFile: isFile,
      isSymbolicLink: isSymbolicLink,
      size: header.uncompressedSize ?? -1,
      crc32: (header.crc32 ?? 0) & 0xffffffff,
    ));
  }
  return entries;
}

int _streamExtractEntry(
  _ZipEntryMeta entry,
  String targetPath, {
  required int initialTotalBytes,
}) {
  final zf = entry.header.file;
  if (zf == null) {
    throw const FormatException('Missing archive file entry');
  }
  final raw = zf.rawContent;
  if (raw == null) {
    throw const FormatException('Missing archive entry stream');
  }
  final targetFile = File(targetPath);
  targetFile.createSync(recursive: true);
  final raf = targetFile.openSync(mode: FileMode.write);
  final out = _BoundedCrcOutputStream(
    raf,
    maxFileBytes: _maxArchiveFileBytes,
    maxTotalBytes: _maxArchiveTotalBytes,
    initialTotalBytes: initialTotalBytes,
  );
  var ok = false;
  try {
    switch (zf.compressionMethod) {
      case archive.ZipFile.zipCompressionStore:
        out.writeInputStream(raw);
      case archive.ZipFile.zipCompressionDeflate:
        archive.Inflate.stream(raw, out);
      case archive.ZipFile.zipCompressionBZip2:
        archive.BZip2Decoder().decodeStream(raw, out);
      default:
        throw FormatException(
            'Unsupported archive compression method: ${zf.compressionMethod}');
    }
    out.flush();
    if (out.length != entry.size || out.crc32 != entry.crc32) {
      throw const FormatException('Invalid archive file checksum');
    }
    ok = true;
    return out.length;
  } finally {
    raf.closeSync();
    if (!ok) {
      try {
        if (targetFile.existsSync()) targetFile.deleteSync();
      } catch (_) {}
    }
  }
}

/// Flatten a script archive into numbered pages for the existing local reader.
Future<int> extractComicArchive(List<String> paths) async {
  final input = archive.InputFileStream(paths[0]);
  final output = Directory(paths[1]);
  Directory? tempDir;
  Directory? backupDir;
  try {
    final contents = _readZipEntries(input);
    var totalSize = 0;
    for (final file in contents) {
      _validateArchiveEntryPath(
        file.name,
        isSymbolicLink: file.isSymbolicLink,
      );
      if (file.size < 0 ||
          file.size > _maxArchiveFileBytes ||
          totalSize > _maxArchiveTotalBytes - file.size) {
        throw const FormatException('Archive exceeds extraction size limits');
      }
      totalSize += file.size;
    }
    final images = contents.where((file) {
      final name = file.name.replaceAll('\\', '/');
      return file.isFile &&
          !name.split('/').contains('__MACOSX') &&
          !name.split('/').last.startsWith('._') &&
          RegExp(r'\.(jpg|jpeg|png|gif|webp|avif|bmp)$', caseSensitive: false)
              .hasMatch(name);
    }).toList()
      ..sort((a, b) => compareNatural(a.name, b.name));
    if (images.isEmpty) {
      throw const FormatException('Archive contains no images');
    }
    await output.parent.create(recursive: true);
    tempDir = await output.parent.createTemp('.extract-comic-');
    var extractedTotal = 0;
    for (var i = 0; i < images.length; i++) {
      final file = images[i];
      final extension = file.name.split('.').last.toLowerCase();
      final targetPath = p.join(tempDir.path, '$i.$extension');
      extractedTotal += _streamExtractEntry(
        file,
        targetPath,
        initialTotalBytes: extractedTotal,
      );
    }
    if (await output.exists()) {
      backupDir = await output.parent.createTemp('.backup-comic-');
      await backupDir.delete();
      await output.rename(backupDir.path);
    }
    try {
      await tempDir.rename(output.path);
      tempDir = null;
    } catch (_) {
      if (backupDir != null && await backupDir.exists()) {
        await backupDir.rename(output.path);
        backupDir = null;
      }
      rethrow;
    }
    if (backupDir != null && await backupDir.exists()) {
      try {
        await backupDir.delete(recursive: true);
      } catch (_) {}
      backupDir = null;
    }
    return images.length;
  } finally {
    await input.close();
    if (tempDir != null && await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }
}

ZipArchiveWriter createPortableZipWriter(String outputPath) {
  if (PlatformUtils.isOhos) {
    return _ArchiveZipWriter(outputPath);
  }
  return _ZipFlutterWriter(outputPath);
}

ZipArchiveWriter createZipWriter(String outputPath) {
  if (PlatformUtils.isOhos) {
    return _ArchiveZipWriter(outputPath);
  }
  return _ZipFlutterWriter(outputPath);
}

Future<void> extractPortableZipFile(
    String zipFilePath, String destinationDir) async {
  final input = archive.InputFileStream(zipFilePath);
  try {
    final entries = _readZipEntries(input);
    Directory(destinationDir).createSync(recursive: true);
    final root = p.normalize(Directory(destinationDir).absolute.path);
    final targets = _ArchiveTargets(root, zipFilePath);
    var declaredTotal = 0;
    for (final file in entries) {
      final name = _validateArchiveEntryPath(
        file.name,
        isSymbolicLink: file.isSymbolicLink,
      );
      if (name.isEmpty || name == '.') continue;
      targets.check(name);
      if (file.size < 0 ||
          file.size > _maxArchiveFileBytes ||
          declaredTotal > _maxArchiveTotalBytes - file.size) {
        throw const FormatException('Archive exceeds extraction size limits');
      }
      declaredTotal += file.size;
    }
    var extractedTotal = 0;
    for (final file in entries) {
      final name = _validateArchiveEntryPath(
        file.name,
        isSymbolicLink: file.isSymbolicLink,
      );
      if (name.isEmpty || name == '.') continue;
      final target = p.normalize(p.join(root, name));
      if (target == root) continue;
      if (!p.isWithin(root, target)) {
        throw const FormatException('Archive entry escapes target directory');
      }
      if (file.isFile) {
        extractedTotal += _streamExtractEntry(
          file,
          target,
          initialTotalBytes: extractedTotal,
        );
      } else {
        Directory(target).createSync(recursive: true);
      }
    }
  } finally {
    await input.close();
  }
}

Future<(int size, int crc32)> _computeFileSizeAndCrc32(File file) async {
  var total = 0;
  var crc = 0;
  await for (final chunk in file.openRead()) {
    total += chunk.length;
    if (total > _maxArchiveFileBytes) {
      throw const FormatException('Archive exceeds extraction size limits');
    }
    crc = archive.getCrc32(chunk, crc);
  }
  return (total, crc & 0xffffffff);
}

Future<void> extractZipFile(String zipFilePath, String destinationDir) async {
  if (PlatformUtils.isOhos) {
    // 在 OHOS 上使用 streaming archive 解压
    await extractPortableZipFile(zipFilePath, destinationDir);
    return;
  }
  Directory(destinationDir).createSync(recursive: true);
  final zip = zip_flutter.ZipFile.openRead(zipFilePath);
  try {
    final count = zip.entriesCount;
    if (count > _maxArchiveEntries) {
      throw const FormatException('Archive contains too many entries');
    }
    final root = p.normalize(Directory(destinationDir).absolute.path);
    final targets = _ArchiveTargets(root, zipFilePath);
    var totalSize = 0;
    for (var i = 0; i < count; i++) {
      final entry = zip.getEntryByIndex(i);
      if (entry.name.isEmpty) continue;
      final normalizedName = _validateArchiveEntryPath(entry.name);
      if (normalizedName.isEmpty || normalizedName == '.') continue;
      targets.check(normalizedName);
      if (entry.size < 0 ||
          entry.size > _maxArchiveFileBytes ||
          totalSize > _maxArchiveTotalBytes - entry.size) {
        throw const FormatException('Archive exceeds extraction size limits');
      }
      totalSize += entry.size;
    }
    var extractedTotal = 0;
    for (var i = 0; i < count; i++) {
      final entry = zip.getEntryByIndex(i);
      if (entry.name.isEmpty) continue;
      final normalizedName = _validateArchiveEntryPath(entry.name);
      if (normalizedName.isEmpty || normalizedName == '.') continue;
      final target = p.normalize(p.join(root, normalizedName));
      if (target == root) continue;
      if (!p.isWithin(root, target)) {
        throw const FormatException('Archive entry escapes target directory');
      }
      if (entry.isDir) {
        Directory(target).createSync(recursive: true);
      } else {
        entry.writeToFile(target);
        final targetFile = File(target);
        try {
          if (FileSystemEntity.typeSync(target, followLinks: false) !=
              FileSystemEntityType.file) {
            throw const FormatException('Unsafe extracted archive entry');
          }
          final (writtenSize, writtenCrc) =
              await _computeFileSizeAndCrc32(targetFile);
          extractedTotal += writtenSize;
          final expectedCrc = entry.crc32 & 0xffffffff;
          if (writtenSize != entry.size ||
              extractedTotal > _maxArchiveTotalBytes ||
              ((entry.size > 0 || expectedCrc != 0) &&
                  writtenCrc != expectedCrc)) {
            throw const FormatException('Invalid archive file checksum');
          }
        } catch (_) {
          try {
            if (FileSystemEntity.typeSync(target, followLinks: false) !=
                FileSystemEntityType.notFound) {
              targetFile.deleteSync();
            }
          } catch (_) {}
          rethrow;
        }
      }
    }
  } finally {
    zip.close();
  }
}

class _ZipFlutterWriter implements ZipArchiveWriter {
  final zip_flutter.ZipFile _zipFile;

  _ZipFlutterWriter(String outputPath)
      : _zipFile = zip_flutter.ZipFile.open(outputPath);

  @override
  void addFile(String archivePath, String sourcePath) {
    final needsAsciiPath = Platform.isWindows &&
        sourcePath.codeUnits.any((codeUnit) => codeUnit > 0x7f);
    if (!needsAsciiPath) {
      _zipFile.addFile(archivePath, sourcePath);
      return;
    }

    // zip_flutter stats source files through a narrow-character path on
    // Windows. Let it read an ASCII temporary copy while retaining archivePath.
    final tempDir = Directory.systemTemp.createTempSync('pica_comic_zip_');
    try {
      final tempPath = p.join(tempDir.path, 'input${p.extension(sourcePath)}');
      File(sourcePath).copySync(tempPath);
      _zipFile.addFile(archivePath, tempPath);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  }

  @override
  void close() {
    _zipFile.close();
  }
}

class _ArchiveZipWriter implements ZipArchiveWriter {
  final archive.ZipFileEncoder _encoder = archive.ZipFileEncoder();

  _ArchiveZipWriter(String outputPath) {
    _encoder.create(outputPath);
  }

  @override
  void addFile(String archivePath, String sourcePath) {
    final file = File(sourcePath);
    if (!file.existsSync()) {
      throw FileSystemException("File not found", sourcePath);
    }
    // archive 3.6.1 的 GZIP 会将整个文件读入内存，STORE 始终分块写入。
    _encoder.addFile(file, archivePath, archive.ZipFileEncoder.STORE);
  }

  @override
  void close() {
    _encoder.close();
  }
}
