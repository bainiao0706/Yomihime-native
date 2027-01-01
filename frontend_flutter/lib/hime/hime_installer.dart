/// Secure `.hime` archive validation, preview, staging extraction, and atomic
/// installation with rollback preservation.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'hime_manifest.dart';
import 'hime_permissions.dart';
import 'hime_registry.dart';

/// Thrown when a `.hime` archive fails security, format, or install checks.
class HimeInstallException implements Exception {
  const HimeInstallException(this.message, {this.code, this.cause});

  final String message;
  final String? code;
  final Object? cause;

  @override
  String toString() => code != null
      ? 'HimeInstallException($code): $message'
      : 'HimeInstallException: $message';
}

/// Preview metadata returned prior to user confirmation.
class HimeInstallPreview {
  const HimeInstallPreview({
    required this.manifest,
    required this.archivePath,
    required this.archiveSha256,
    required this.isUpgrade,
    this.existingVersion,
    required this.permissionDiff,
    required this.conflicts,
    required this.archiveSizeBytes,
    required this.uncompressedBytes,
    required this.entryCount,
  });

  final HimeManifest manifest;
  final String archivePath;
  final String archiveSha256;
  final bool isUpgrade;
  final String? existingVersion;
  final HimePermissionDiff permissionDiff;
  final List<String> conflicts;
  final int archiveSizeBytes;
  final int uncompressedBytes;
  final int entryCount;
}

/// Pure-Dart image header dimension parser supporting PNG, JPEG, GIF, and WebP.
///
/// Returns `null` if [bytes] is not a recognized image format or has a
/// truncated/corrupted header.
({int width, int height})? parseImageDimensions(Uint8List bytes) {
  if (bytes.length < 10) {
    return null;
  }

  // PNG: 89 50 4E 47 0D 0A 1A 0A + length(4) + 'IHDR'(4) + width(4) + height(4)
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A &&
      bytes[12] == 0x49 &&
      bytes[13] == 0x48 &&
      bytes[14] == 0x44 &&
      bytes[15] == 0x52) {
    final bd = ByteData.sublistView(bytes);
    final width = bd.getUint32(16, Endian.big);
    final height = bd.getUint32(20, Endian.big);
    if (width > 0 && height > 0) {
      return (width: width, height: height);
    }
    return null;
  }

  // GIF: 'GIF87a' or 'GIF89a'
  if (bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
    final bd = ByteData.sublistView(bytes);
    final width = bd.getUint16(6, Endian.little);
    final height = bd.getUint16(8, Endian.little);
    if (width > 0 && height > 0) {
      return (width: width, height: height);
    }
    return null;
  }

  // WebP: 'RIFF' <size:4> 'WEBP' <chunk:4>
  if (bytes.length >= 30 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    final chunk = String.fromCharCodes(bytes.sublist(12, 16));
    if (chunk == 'VP8 ') {
      if (bytes[23] == 0x9D && bytes[24] == 0x01 && bytes[25] == 0x2A) {
        final bd = ByteData.sublistView(bytes);
        final width = bd.getUint16(26, Endian.little) & 0x3FFF;
        final height = bd.getUint16(28, Endian.little) & 0x3FFF;
        if (width > 0 && height > 0) {
          return (width: width, height: height);
        }
      }
      return null;
    }
    if (chunk == 'VP8L') {
      if (bytes[20] == 0x2F) {
        final bd = ByteData.sublistView(bytes);
        final bits = bd.getUint32(21, Endian.little);
        final width = (bits & 0x3FFF) + 1;
        final height = ((bits >> 14) & 0x3FFF) + 1;
        if (width > 0 && height > 0) {
          return (width: width, height: height);
        }
      }
      return null;
    }
    if (chunk == 'VP8X') {
      final width = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      final height = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
      if (width > 0 && height > 0) {
        return (width: width, height: height);
      }
      return null;
    }
    return null;
  }

  // JPEG: FF D8 ... SOF marker
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var offset = 2;
    final bd = ByteData.sublistView(bytes);
    while (offset + 1 < bytes.length) {
      if (bytes[offset] != 0xFF) {
        return null;
      }
      while (offset < bytes.length && bytes[offset] == 0xFF) {
        offset++;
      }
      if (offset >= bytes.length) {
        return null;
      }
      final marker = bytes[offset++];
      if (marker == 0xD9 || marker == 0xDA) {
        // EOI or SOS reached without SOF.
        return null;
      }
      if (marker == 0x00 ||
          marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD8)) {
        continue;
      }
      if (offset + 2 > bytes.length) {
        return null;
      }
      final segmentLength = bd.getUint16(offset, Endian.big);
      if (segmentLength < 2 || offset + segmentLength > bytes.length) {
        return null;
      }
      final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF);
      if (isSof) {
        if (segmentLength < 7 || offset + 7 > bytes.length) {
          return null;
        }
        final height = bd.getUint16(offset + 3, Endian.big);
        final width = bd.getUint16(offset + 5, Endian.big);
        if (width > 0 && height > 0) {
          return (width: width, height: height);
        }
        return null;
      }
      offset += segmentLength;
    }
  }

  return null;
}

/// Installer for `.hime` v1 archives.
class HimeInstaller {
  const HimeInstaller._();

  static const int maxArchiveBytes = 20 * 1024 * 1024; // 20 MiB
  static const int maxUncompressedBytes = 64 * 1024 * 1024; // 64 MiB
  static const int maxEntryCount = 256;
  static const int maxSingleFileBytes = 10 * 1024 * 1024; // 10 MiB
  static const int maxImageWidth = 4096;
  static const int maxImageHeight = 4096;

  static const int _unixSymlinkModeMask = 0xF000;
  static const int _unixSymlinkMode = 0xA000; // octal 0120000
  static const int _inflateChunkSize = 16 * 1024;

  static const String _nestedManifestHint =
      'manifest.json 必须位于 .hime 压缩包根目录，请勿多套一层外层目录';

  /// Inspects and validates [himeFile] without modifying installed plugins.
  static Future<HimeInstallPreview> previewArchive(
    File himeFile,
    HimeRegistry registry,
  ) async {
    final inspected = await _inspectArchive(himeFile, extractToDir: null);
    final existing = registry.getPlugin(inspected.manifest.id);
    final existingPerms =
        existing?.grantedPermissions ?? const <String>{};
    final requestedPerms = inspected.manifest.permissions.toSet();
    final diff = HimePermissions.diff(
      existing: existingPerms,
      requested: requestedPerms,
    );
    final conflicts = _detectConflicts(inspected.manifest, registry);

    return HimeInstallPreview(
      manifest: inspected.manifest,
      archivePath: himeFile.path,
      archiveSha256: inspected.archiveSha256,
      isUpgrade: existing != null,
      existingVersion: existing?.manifest.version,
      permissionDiff: diff,
      conflicts: List<String>.unmodifiable(conflicts),
      archiveSizeBytes: inspected.archiveSizeBytes,
      uncompressedBytes: inspected.uncompressedBytes,
      entryCount: inspected.entryCount,
    );
  }

  /// Validates, stages, verifies referenced assets, atomically swaps into
  /// `<root>/<id>/current`, preserves previous version in `previous/`, and
  /// registers the plugin in [registry].
  static Future<HimeInstalledPlugin> installFromArchive(
    File himeFile,
    HimeRegistry registry, {
    required bool confirmed,
    required String expectedSha256,
  }) async {
    if (!confirmed) {
      throw const HimeInstallException(
        '安装插件前必须由用户明确确认权限与预览信息',
        code: 'not_confirmed',
      );
    }

    if (!await registry.rootDir.exists()) {
      await registry.rootDir.create(recursive: true);
    }

    final stagingRoot = Directory(p.join(registry.rootDir.path, '.staging'));
    if (!await stagingRoot.exists()) {
      await stagingRoot.create(recursive: true);
    }
    final stagingDir = Directory(
      p.join(
        stagingRoot.path,
        'stage-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await stagingDir.create(recursive: true);

    try {
      final inspected =
          await _inspectArchive(himeFile, extractToDir: stagingDir);
      if (inspected.archiveSha256 != expectedSha256) {
        throw const HimeInstallException('插件包已发生变化，请重新预览并确认权限',
            code: 'archive_changed');
      }
      final manifest = inspected.manifest;

      // Verify all referenced files exist and stay strictly inside stagingDir.
      final canonicalStaging =
          p.normalize(stagingDir.resolveSymbolicLinksSync());
      for (final relPath in manifest.referencedFiles) {
        final targetPath = p.normalize(
          p.joinAll(<String>[canonicalStaging, ...relPath.split('/')]),
        );
        if (!p.isWithin(canonicalStaging, targetPath)) {
          throw HimeInstallException(
            '引用文件越界: "$relPath"',
            code: 'path_traversal',
          );
        }
        final targetFile = File(targetPath);
        if (!await targetFile.exists()) {
          throw HimeInstallException(
            'manifest 引用的文件不存在: "$relPath"',
            code: 'missing_referenced_file',
          );
        }
      }

      // Verify theme.background image header & max dimensions (<= 4096x4096).
      final bgRel = manifest.theme?.background;
      if (bgRel != null) {
        final bgFile = File(
          p.joinAll(<String>[stagingDir.path, ...bgRel.split('/')]),
        );
        final bgBytes = await bgFile.readAsBytes();
        final dims = parseImageDimensions(bgBytes);
        if (dims == null) {
          throw HimeInstallException(
            '主题背景图无法识别或已损坏: "$bgRel"',
            code: 'invalid_image',
          );
        }
        if (dims.width > maxImageWidth || dims.height > maxImageHeight) {
          throw HimeInstallException(
            '主题背景图尺寸超出限制（${dims.width}x${dims.height}，最大允许 ${maxImageWidth}x$maxImageHeight）',
            code: 'image_too_large',
          );
        }
      }

      // Atomically swap into <root>/<id>/current preserving previous/.
      final pluginRoot = Directory(p.join(registry.rootDir.path, manifest.id));
      if (!await pluginRoot.exists()) {
        await pluginRoot.create(recursive: true);
      }
      final currentDir = Directory(p.join(pluginRoot.path, 'current'));
      final previousDir = Directory(p.join(pluginRoot.path, 'previous'));
      final backupPrevDir = Directory(
        p.join(
          pluginRoot.path,
          '.previous_bak_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );

      var movedOldPrev = false;
      var movedCurrentToPrev = false;
      try {
        if (await previousDir.exists()) {
          await previousDir.rename(backupPrevDir.path);
          movedOldPrev = true;
        }
        if (await currentDir.exists()) {
          await currentDir.rename(previousDir.path);
          movedCurrentToPrev = true;
        }
        await stagingDir.rename(currentDir.path);
      } catch (e) {
        // Restore previous layout cleanly on mid-swap failure.
        if (!await currentDir.exists() &&
            movedCurrentToPrev &&
            await previousDir.exists()) {
          try {
            await previousDir.rename(currentDir.path);
          } catch (_) {}
        }
        if (!await previousDir.exists() &&
            movedOldPrev &&
            await backupPrevDir.exists()) {
          try {
            await backupPrevDir.rename(previousDir.path);
          } catch (_) {}
        }
        throw HimeInstallException(
          '原子切换插件目录失败: $e',
          code: 'atomic_swap_failed',
          cause: e,
        );
      }

      final existing = registry.getPlugin(manifest.id);
      final now = DateTime.now().toUtc();
      final installed = HimeInstalledPlugin(
        manifest: manifest,
        enabled: existing?.enabled ?? true,
        priority: existing?.priority ?? registry.plugins.length,
        grantedPermissions: Set<String>.unmodifiable(manifest.permissions),
        installDir: currentDir.path,
        previousDir: await previousDir.exists() ? previousDir.path : null,
        installedAt: existing?.installedAt ?? now,
        updatedAt: now,
        crashCount: 0,
        safeModeDisabled: false,
      );

      try {
        await registry.registerInstalled(installed);
      } catch (_) {
        try {
          if (await currentDir.exists() && !await stagingDir.exists()) {
            await currentDir.rename(stagingDir.path);
          }
        } catch (_) {}
        if (movedCurrentToPrev) {
          try {
            if (await previousDir.exists() && !await currentDir.exists()) {
              await previousDir.rename(currentDir.path);
            }
          } catch (_) {}
        }
        if (movedOldPrev) {
          try {
            if (await backupPrevDir.exists() && !await previousDir.exists()) {
              await backupPrevDir.rename(previousDir.path);
            }
          } catch (_) {}
        }
        rethrow;
      }
      if (movedOldPrev && await backupPrevDir.exists()) {
        try {
          await backupPrevDir.delete(recursive: true);
        } catch (_) {}
      }

      return registry.getPlugin(manifest.id) ?? installed;
    } finally {
      if (await stagingDir.exists()) {
        try {
          await stagingDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  static Future<_InspectedArchive> _inspectArchive(
    File himeFile, {
    required Directory? extractToDir,
  }) async {
    if (!await himeFile.exists()) {
      throw HimeInstallException(
        '找不到安装包文件: "${himeFile.path}"',
        code: 'file_not_found',
      );
    }

    final archiveSize = await himeFile.length();
    if (archiveSize <= 0) {
      throw const HimeInstallException('安装包为空或已损坏', code: 'corrupted_zip');
    }
    if (archiveSize > maxArchiveBytes) {
      throw HimeInstallException(
        '安装包体积超出 20 MiB 上限（当前 $archiveSize 字节）',
        code: 'archive_too_large',
      );
    }

    final archiveBytes = await himeFile.readAsBytes();
    if (archiveBytes.isEmpty) {
      throw const HimeInstallException('安装包为空或已损坏', code: 'corrupted_zip');
    }
    if (archiveBytes.length > maxArchiveBytes) {
      throw HimeInstallException(
        '安装包体积超出 20 MiB 上限（当前 ${archiveBytes.length} 字节）',
        code: 'archive_too_large',
      );
    }
    final archiveSha256 = sha256.convert(archiveBytes).toString();

    final ZipDecoder decoder = ZipDecoder();
    final Archive archive;
    try {
      archive = decoder.decodeBuffer(InputStream(archiveBytes), verify: false);
    } catch (e) {
      throw HimeInstallException(
        '无法解析 .hime 压缩包（文件可能已损坏或不是有效的 ZIP 格式）',
        code: 'corrupted_zip',
        cause: e,
      );
    }

    if (archive.isEmpty) {
      throw const HimeInstallException(
        '压缩包为空，未包含任何文件',
        code: 'corrupted_zip',
      );
    }
    if (archive.length > maxEntryCount) {
      throw HimeInstallException(
        '压缩包内条目数超出 $maxEntryCount 上限（当前 ${archive.length}）',
        code: 'too_many_entries',
      );
    }

    final seenLowerPaths = <String>{};
    var totalUncompressed = 0;
    ArchiveFile? rootManifestEntry;
    String? nestedManifestPath;
    final fileEntries = <_ValidatedEntry>[];

    for (final entry in archive) {
      if (entry.isSymbolicLink ||
          (entry.mode & _unixSymlinkModeMask) == _unixSymlinkMode) {
        throw HimeInstallException(
          '安全策略禁止压缩包内包含符号链接: "${entry.name}"',
          code: 'symlink_not_allowed',
        );
      }

      final isDirEntry = !entry.isFile || entry.name.endsWith('/');
      final normalizedName = _validateZipEntryName(
        entry.name,
        isDirectory: isDirEntry,
      );

      final lowerKey = normalizedName.toLowerCase();
      if (!seenLowerPaths.add(lowerKey)) {
        throw HimeInstallException(
          '压缩包包含大小写冲突的重复路径: "$normalizedName"',
          code: 'duplicate_entry',
        );
      }

      if (isDirEntry) {
        continue;
      }

      if (entry.size < 0 || entry.size > maxSingleFileBytes) {
        throw HimeInstallException(
          '单个文件 "$normalizedName" 解压体积超出 10 MiB 上限',
          code: 'file_too_large',
        );
      }

      if (normalizedName == 'manifest.json') {
        rootManifestEntry = entry;
      } else if (normalizedName.endsWith('/manifest.json')) {
        nestedManifestPath ??= normalizedName;
      }

      fileEntries.add(_ValidatedEntry(normalizedName, entry));
    }

    if (rootManifestEntry == null) {
      if (nestedManifestPath != null) {
        throw const HimeInstallException(
          _nestedManifestHint,
          code: 'nested_manifest',
        );
      }
      throw const HimeInstallException(
        '压缩包根目录缺少 manifest.json',
        code: 'missing_manifest',
      );
    }

    Uint8List? manifestBytes;
    Uint8List? bgBytesForPreview;
    final extractedBytesByPath = <String, Uint8List>{};

    // Incrementally decompress and verify actual uncompressed sizes so forged
    // ZIP headers (zip bombs) cannot exhaust memory or disk.
    for (final item in fileEntries) {
      final remainingBudget = maxUncompressedBytes - totalUncompressed;
      if (remainingBudget < 0) {
        throw const HimeInstallException(
          '压缩包总解压体积超出 64 MiB 上限',
          code: 'uncompressed_too_large',
        );
      }
      final perEntryCap = remainingBudget < maxSingleFileBytes
          ? remainingBudget
          : maxSingleFileBytes;

      final bytes = _decompressBounded(
        item.entry,
        maxBytes: perEntryCap,
        entryName: item.relativePath,
      );
      totalUncompressed += bytes.length;
      if (totalUncompressed > maxUncompressedBytes) {
        throw const HimeInstallException(
          '压缩包总解压体积超出 64 MiB 上限',
          code: 'uncompressed_too_large',
        );
      }

      if (item.relativePath == 'manifest.json') {
        manifestBytes = bytes;
      }

      if (extractToDir != null) {
        final outFile = File(
          p.joinAll(<String>[extractToDir.path, ...item.relativePath.split('/')]),
        );
        if (!await outFile.parent.exists()) {
          await outFile.parent.create(recursive: true);
        }
        await outFile.writeAsBytes(bytes, flush: true);
      } else {
        extractedBytesByPath[item.relativePath] = bytes;
      }
    }

    final HimeManifest manifest;
    try {
      final decoded = jsonDecode(utf8.decode(manifestBytes!));
      if (decoded is! Map<String, dynamic>) {
        throw const HimeManifestException('manifest.json 根节点必须是 JSON 对象');
      }
      manifest = HimeManifest.fromJson(decoded);
    } on HimeManifestException {
      rethrow;
    } catch (e) {
      throw HimeInstallException(
        'manifest.json 解析失败: $e',
        code: 'invalid_manifest_json',
        cause: e,
      );
    }

    // In preview mode, also validate referenced files and theme background image
    // so callers learn about broken archives before confirmation.
    if (extractToDir == null) {
      for (final relPath in manifest.referencedFiles) {
        if (!extractedBytesByPath.containsKey(relPath)) {
          throw HimeInstallException(
            'manifest 引用的文件不存在: "$relPath"',
            code: 'missing_referenced_file',
          );
        }
      }
      final bgRel = manifest.theme?.background;
      if (bgRel != null) {
        bgBytesForPreview = extractedBytesByPath[bgRel];
        if (bgBytesForPreview != null) {
          final dims = parseImageDimensions(bgBytesForPreview);
          if (dims == null) {
            throw HimeInstallException(
              '主题背景图无法识别或已损坏: "$bgRel"',
              code: 'invalid_image',
            );
          }
          if (dims.width > maxImageWidth || dims.height > maxImageHeight) {
            throw HimeInstallException(
              '主题背景图尺寸超出限制（${dims.width}x${dims.height}，最大允许 ${maxImageWidth}x$maxImageHeight）',
              code: 'image_too_large',
            );
          }
        }
      }
    }

    return _InspectedArchive(
      manifest: manifest,
      archiveSha256: archiveSha256,
      archiveSizeBytes: archiveSize,
      uncompressedBytes: totalUncompressed,
      entryCount: archive.length,
    );
  }

  static String _validateZipEntryName(
    String rawName, {
    required bool isDirectory,
  }) {
    var trimmed = rawName;
    if (isDirectory && trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    try {
      return validateRelativePath(trimmed, fieldName: 'archive');
    } on HimeManifestException catch (e) {
      throw HimeInstallException(
        '压缩包包含非法路径 "$rawName": ${e.message}',
        code: 'path_traversal',
        cause: e,
      );
    }
  }

  static Uint8List _decompressBounded(
    ArchiveFile entry, {
    required int maxBytes,
    required String entryName,
  }) {
    final raw = entry.rawContent;
    if (raw == null) {
      // Fallback for in-memory ArchiveFile without rawContent stream.
      final content = entry.content;
      if (content is Uint8List) {
        if (content.length > maxBytes) {
          throw HimeInstallException(
            '文件 "$entryName" 解压体积超出限制',
            code: 'file_too_large',
          );
        }
        return content;
      }
      if (content is List<int>) {
        if (content.length > maxBytes) {
          throw HimeInstallException(
            '文件 "$entryName" 解压体积超出限制',
            code: 'file_too_large',
          );
        }
        return Uint8List.fromList(content);
      }
      return Uint8List(0);
    }

    raw.reset();

    if (entry.compressionType == ArchiveFile.STORE) {
      final length = raw.length;
      if (length > maxBytes) {
        throw HimeInstallException(
          '文件 "$entryName" 体积超出限制',
          code: 'file_too_large',
        );
      }
      return raw.toUint8List();
    }

    if (entry.compressionType == ArchiveFile.DEFLATE) {
      final builder = BytesBuilder(copy: false);
      var totalOut = 0;
      final _BoundedSink boundedSink = _BoundedSink(
        maxBytes: maxBytes,
        entryName: entryName,
        onChunk: (List<int> chunk) {
          totalOut += chunk.length;
          if (totalOut > maxBytes) {
            throw HimeInstallException(
              '文件 "$entryName" 实际解压体积超出限制（疑似压缩炸弹）',
              code: 'uncompressed_too_large',
            );
          }
          builder.add(chunk);
        },
      );

      final inflateSink =
          ZLibCodec(raw: true).decoder.startChunkedConversion(boundedSink);
      try {
        while (!raw.isEOS) {
          final chunkStream = raw.readBytes(_inflateChunkSize);
          final chunk = chunkStream.toUint8List();
          if (chunk.isEmpty) {
            break;
          }
          inflateSink.add(chunk);
        }
        inflateSink.close();
      } on HimeInstallException {
        rethrow;
      } catch (e) {
        throw HimeInstallException(
          '解压文件 "$entryName" 失败（压缩数据可能已损坏）',
          code: 'corrupted_zip',
          cause: e,
        );
      }
      return builder.takeBytes();
    }

    throw HimeInstallException(
      '文件 "$entryName" 使用了不支持的 ZIP 压缩方式 (${entry.compressionType})',
      code: 'unsupported_compression',
    );
  }

  static List<String> _detectConflicts(
    HimeManifest incoming,
    HimeRegistry registry,
  ) {
    final conflicts = <String>[];
    for (final existing in registry.plugins) {
      if (existing.id == incoming.id || !existing.isActive) {
        continue;
      }
      if (incoming.theme != null && existing.manifest.theme != null) {
        conflicts.add(
          '主题冲突：与已启用的「${existing.manifest.name}」(${existing.id}) 存在主题覆盖，可通过优先级控制生效顺序',
        );
      }
      for (final code in incoming.locales.keys) {
        if (existing.manifest.locales.containsKey(code)) {
          conflicts.add(
            '语言包冲突：语言 "$code" 与已启用的「${existing.manifest.name}」(${existing.id}) 重叠，高优先级插件将优先覆盖同键文案',
          );
        }
      }
      final existingPageIds = existing.manifest.pages.map((e) => e.id).toSet();
      for (final page in incoming.pages) {
        if (existingPageIds.contains(page.id)) {
          conflicts.add(
            '页面 ID 冲突：页面 "${page.id}" 与已启用的「${existing.manifest.name}」(${existing.id}) 同名',
          );
        }
      }
    }
    return conflicts;
  }
}

class _ValidatedEntry {
  const _ValidatedEntry(this.relativePath, this.entry);

  final String relativePath;
  final ArchiveFile entry;
}

class _InspectedArchive {
  const _InspectedArchive({
    required this.manifest,
    required this.archiveSha256,
    required this.archiveSizeBytes,
    required this.uncompressedBytes,
    required this.entryCount,
  });

  final HimeManifest manifest;
  final String archiveSha256;
  final int archiveSizeBytes;
  final int uncompressedBytes;
  final int entryCount;
}

class _BoundedSink implements Sink<List<int>> {
  _BoundedSink({
    required this.maxBytes,
    required this.entryName,
    required this.onChunk,
  });

  final int maxBytes;
  final String entryName;
  final void Function(List<int> chunk) onChunk;

  @override
  void add(List<int> data) {
    if (data.isNotEmpty) {
      onChunk(data);
    }
  }

  @override
  void close() {}
}
