import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

/// Security note:
/// `.hime` plugins can NEVER configure or invoke external downloader executable
/// paths. Executable paths may only originate from native user settings, and
/// external processes are always spawned via explicit argument lists with
/// `runInShell: false`. No cookies, Authorization headers, User-Agent, Referer,
/// or browser profile flags are ever forwarded to the external downloader.

/// Starts an external downloader process with an explicit argument list
/// (`runInShell: false` in the default implementation) and returns its exit
/// code (`0` indicates the command was accepted).
typedef ExternalProcessStarter = Future<int> Function(
  String executable,
  List<String> arguments,
);

/// Default [ExternalProcessStarter] that never invokes a shell.
Future<int> defaultExternalProcessStarter(
  String executable,
  List<String> arguments, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final process = await Process.start(
    executable,
    arguments,
    runInShell: false,
  );
  unawaited(process.stdin.close().catchError((_) {}));
  // Drain stdio streams so child output cannot stall the process on full pipes.
  unawaited(process.stdout.drain<void>().catchError((_) {}));
  unawaited(process.stderr.drain<void>().catchError((_) {}));
  // GUI downloaders like IDMan.exe can stay running after accepting a queued item.
  return process.exitCode.timeout(timeout, onTimeout: () => 0);
}

/// A single candidate page/file for external downloading.
class ExternalDownloadItem {
  const ExternalDownloadItem({
    required this.pageIndex,
    required this.url,
    required this.suggestedFileName,
    this.requiresAuthOrCustomHeaders = false,
    this.requiresDecryption = false,
    this.reason,
  });

  final int pageIndex;
  final String url;
  final String suggestedFileName;
  final bool requiresAuthOrCustomHeaders;
  final bool requiresDecryption;
  final String? reason;

  ExternalDownloadItem copyWith({
    int? pageIndex,
    String? url,
    String? suggestedFileName,
    bool? requiresAuthOrCustomHeaders,
    bool? requiresDecryption,
    String? reason,
  }) {
    return ExternalDownloadItem(
      pageIndex: pageIndex ?? this.pageIndex,
      url: url ?? this.url,
      suggestedFileName: suggestedFileName ?? this.suggestedFileName,
      requiresAuthOrCustomHeaders:
          requiresAuthOrCustomHeaders ?? this.requiresAuthOrCustomHeaders,
      requiresDecryption: requiresDecryption ?? this.requiresDecryption,
      reason: reason ?? this.reason,
    );
  }
}

/// App-reviewed preview before handing direct URLs to an external downloader.
class ExternalDownloadPreview {
  const ExternalDownloadPreview({
    required this.targetDomains,
    required this.fileCount,
    required this.saveDirectory,
    required this.hasSignedUrls,
    required this.eligibleItems,
    required this.fallbackBuiltinItems,
    required this.signedUrlReasons,
  });

  final List<String> targetDomains;
  final int fileCount;
  final String saveDirectory;
  final bool hasSignedUrls;
  final List<ExternalDownloadItem> eligibleItems;
  final List<ExternalDownloadItem> fallbackBuiltinItems;
  final List<String> signedUrlReasons;
}

/// Result of submitting a preview batch to an external downloader.
///
/// On success, [status] is ALWAYS `'submitted'` and NEVER implies that files
/// are downloaded or offline-readable. Offline readability requires a separate
/// [ExternalDownloaderAdapter.verifyAndImportToCbz] pass.
class ExternalDownloadSubmitResult {
  const ExternalDownloadSubmitResult({
    required this.submittedCount,
    required this.fallbackCount,
    required this.status,
    required this.saveDirectory,
    required this.expectedFiles,
    required this.batchCount,
    required this.errors,
  });

  final int submittedCount;
  final int fallbackCount;
  final String status;
  final String saveDirectory;
  final List<String> expectedFiles;
  final int batchCount;
  final List<String> errors;
}

/// Result of verifying externally downloaded files and atomically importing
/// them into a CBZ archive.
class ExternalDownloadImportResult {
  const ExternalDownloadImportResult({
    required this.verified,
    required this.verifiedFiles,
    required this.missingFiles,
    required this.invalidFiles,
    required this.cbzPath,
    required this.error,
  });

  final bool verified;
  final List<String> verifiedFiles;
  final List<String> missingFiles;
  final List<String> invalidFiles;
  final String? cbzPath;
  final String? error;
}

/// Adapter interface for user-configured external download managers.
///
/// Security invariant: `.hime` plugins must never be allowed to set, override,
/// or invoke external downloader executable paths.
abstract class ExternalDownloaderAdapter {
  String get id;

  String get displayName;

  ({bool ok, String? error}) validateExecutable(String path);

  ExternalDownloadPreview buildPreview(
    List<ExternalDownloadItem> items,
    String saveDirectory,
  );

  Future<ExternalDownloadSubmitResult> submitBatch(
    ExternalDownloadPreview preview, {
    required String executablePath,
    int batchSize = 16,
    ExternalProcessStarter? processStarter,
  });

  Future<ExternalDownloadImportResult> verifyAndImportToCbz({
    required String saveDirectory,
    required List<String> expectedFiles,
    required String targetCbzPath,
    bool Function(Uint8List bytes)? imageValidator,
  });
}

/// Internet Download Manager (IDM) implementation of
/// [ExternalDownloaderAdapter].
///
/// Security design:
/// - `.hime` plugins can NEVER configure or invoke `IDMan.exe` or any other
///   external downloader executable path.
/// - Commands are executed via `Process.start(exe, args, runInShell: false)`
///   with exact arguments `['/d', url, '/p', saveDirectory, '/f', fileName, '/a']`.
/// - No Cookie, Authorization, User-Agent, Referer, or browser profile flags
///   are ever passed.
/// - Signed URL query parameters and fragments are redacted via
///   [redactUrlForLog] whenever errors are recorded.
class IdmDownloadAdapter implements ExternalDownloaderAdapter {
  const IdmDownloadAdapter();

  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');
  static final RegExp _windowsReservedBase = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
    caseSensitive: false,
  );

  static const Set<String> _safeImageExtensions = <String>{
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.avif',
    '.bmp',
    '.jxl',
  };

  static const List<String> _signedParamMarkers = <String>[
    'token',
    'sig',
    'signature',
    'expires',
    'expire',
    'x-amz-',
    'x-goog-',
    'auth',
    'key',
    'hdnts',
    'verify',
    'md5',
    'wssecret',
    'wstime',
  ];

  @override
  String get id => 'idm';

  @override
  String get displayName => 'Internet Download Manager (IDM)';

  @override
  ({bool ok, String? error}) validateExecutable(String path) {
    if (_controlChars.hasMatch(path)) {
      return (ok: false, error: '下载器可执行文件路径包含非法控制字符');
    }
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      return (ok: false, error: '下载器可执行文件路径不能为空');
    }
    if (!p.isAbsolute(trimmed)) {
      return (ok: false, error: '下载器可执行文件必须使用绝对路径');
    }
    if (trimmed.startsWith(r'\\') || trimmed.startsWith('//')) {
      return (ok: false, error: '不支持网络共享或设备路径作为下载器可执行文件');
    }
    if (p.extension(trimmed).toLowerCase() != '.exe') {
      return (ok: false, error: '下载器可执行文件必须为 .exe 文件');
    }
    final type = FileSystemEntity.typeSync(trimmed, followLinks: true);
    if (type == FileSystemEntityType.notFound) {
      return (ok: false, error: '找不到指定的下载器可执行文件：$trimmed');
    }
    if (type == FileSystemEntityType.directory) {
      return (ok: false, error: '指定路径是目录而非可执行文件：$trimmed');
    }
    if (type != FileSystemEntityType.file) {
      return (ok: false, error: '指定路径不是有效的可执行文件：$trimmed');
    }
    return (ok: true, error: null);
  }

  /// Strips query parameters, fragments, and embedded userInfo so signed URLs
  /// or tokens are never written to logs or error messages.
  static String redactUrlForLog(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
      return Uri(
        scheme: parsed.scheme,
        host: parsed.host,
        port: parsed.hasPort ? parsed.port : null,
        path: parsed.path,
      ).toString();
    }
    var result = trimmed;
    final queryIdx = result.indexOf('?');
    if (queryIdx >= 0) {
      result = result.substring(0, queryIdx);
    }
    final hashIdx = result.indexOf('#');
    if (hashIdx >= 0) {
      result = result.substring(0, hashIdx);
    }
    final schemeEnd = result.indexOf('://');
    if (schemeEnd >= 0) {
      final authorityStart = schemeEnd + 3;
      final pathStart = result.indexOf('/', authorityStart);
      final authorityEnd = pathStart >= 0 ? pathStart : result.length;
      final atIdx = result.lastIndexOf('@', authorityEnd - 1);
      if (atIdx >= authorityStart) {
        result = result.substring(0, authorityStart) +
            result.substring(atIdx + 1);
      }
    }
    return result;
  }

  /// Builds an app-controlled, single-segment filename such as `page_0001.jpg`.
  ///
  /// Arbitrary remote/suggested basenames, path separators, traversal segments,
  /// and Windows reserved device names are never trusted.
  static String sanitizeFileName(
    String rawSuggestedName,
    int pageIndex, {
    String? fallbackUrl,
  }) {
    final indexNumber = pageIndex >= 0 ? pageIndex + 1 : 1;
    final padded = indexNumber.toString().padLeft(4, '0');
    final ext = _extractSafeImageExtension(rawSuggestedName) ??
        _extractSafeImageExtensionFromUrl(fallbackUrl) ??
        '.img';
    return 'page_$padded$ext';
  }

  static String? _extractSafeImageExtension(String candidate) {
    if (_controlChars.hasMatch(candidate)) return null;
    final trimmed = candidate.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains('/') ||
        trimmed.contains(r'\') ||
        trimmed.contains('..') ||
        trimmed.contains(':')) {
      return null;
    }
    final dot = trimmed.lastIndexOf('.');
    if (dot <= 0) return null;
    final baseName = trimmed.substring(0, dot);
    final firstDot = trimmed.indexOf('.');
    final primaryBase = firstDot > 0 ? trimmed.substring(0, firstDot) : baseName;
    if (_windowsReservedBase.hasMatch(baseName) ||
        _windowsReservedBase.hasMatch(primaryBase)) {
      return null;
    }
    final ext = trimmed.substring(dot).toLowerCase();
    return _safeImageExtensions.contains(ext) ? ext : null;
  }

  static String? _extractSafeImageExtensionFromUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.pathSegments.isEmpty) return null;
    final last = uri.pathSegments.last;
    return _extractSafeImageExtension(last);
  }

  static bool _isSafeSingleSegmentName(String name) {
    if (name.isEmpty || _controlChars.hasMatch(name)) return false;
    if (name.contains('/') ||
        name.contains(r'\') ||
        name.contains(':') ||
        name == '.' ||
        name == '..' ||
        name.contains('..')) {
      return false;
    }
    final dot = name.indexOf('.');
    final base = dot >= 0 ? name.substring(0, dot) : name;
    if (base.isEmpty || _windowsReservedBase.hasMatch(base)) return false;
    return p.basename(name) == name;
  }

  static Uri? _parseEligibleDirectUri(String rawUrl) {
    if (_controlChars.hasMatch(rawUrl)) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (!uri.hasAuthority || uri.host.isEmpty) return null;
    if (uri.userInfo.isNotEmpty) return null;
    return uri;
  }

  static List<String> _detectSignedQueryKeys(Uri uri) {
    final matched = <String>{};
    if (uri.query.isEmpty) return const <String>[];
    for (final rawKey in uri.queryParameters.keys) {
      final lower = rawKey.toLowerCase();
      for (final marker in _signedParamMarkers) {
        if (lower == marker || lower.contains(marker)) {
          matched.add(rawKey);
          break;
        }
      }
    }
    return matched.toList(growable: false);
  }

  @override
  ExternalDownloadPreview buildPreview(
    List<ExternalDownloadItem> items,
    String saveDirectory,
  ) {
    if (_controlChars.hasMatch(saveDirectory)) {
      throw ArgumentError.value(
        saveDirectory,
        'saveDirectory',
        '保存目录不能为空且不能包含控制字符',
      );
    }
    final normalizedDir = saveDirectory.trim();
    if (normalizedDir.isEmpty) {
      throw ArgumentError.value(
        saveDirectory,
        'saveDirectory',
        '保存目录不能为空且不能包含控制字符',
      );
    }

    final domains = <String>{};
    final signedReasons = <String>{};
    final eligible = <ExternalDownloadItem>[];
    final fallback = <ExternalDownloadItem>[];
    final usedNames = <String>{};

    for (final item in items) {
      if (item.requiresAuthOrCustomHeaders) {
        fallback.add(
          item.copyWith(reason: '依赖登录态或自定义请求头，建议改用内置下载器'),
        );
        continue;
      }
      if (item.requiresDecryption) {
        fallback.add(
          item.copyWith(reason: '页面内容需要应用内解密或重组，建议改用内置下载器'),
        );
        continue;
      }

      final uri = _parseEligibleDirectUri(item.url);
      if (uri == null) {
        final rawUri = Uri.tryParse(item.url.trim());
        final reason = rawUri != null && rawUri.userInfo.isNotEmpty
            ? 'URL 包含内嵌凭据信息，已回退内置下载器'
            : '仅支持无内嵌凭据的 http/https 直链，已回退内置下载器';
        fallback.add(item.copyWith(reason: reason));
        continue;
      }

      final host = uri.host.toLowerCase();
      domains.add(host);

      final signedKeys = _detectSignedQueryKeys(uri);
      if (signedKeys.isNotEmpty) {
        signedReasons.add(
          '$host 包含疑似签名或时效参数：${signedKeys.join(', ')}',
        );
      }

      var fileName = sanitizeFileName(
        item.suggestedFileName,
        item.pageIndex,
        fallbackUrl: uri.toString(),
      );
      if (usedNames.contains(fileName.toLowerCase())) {
        final dot = fileName.lastIndexOf('.');
        final stem = dot >= 0 ? fileName.substring(0, dot) : fileName;
        final ext = dot >= 0 ? fileName.substring(dot) : '';
        var suffix = 2;
        while (usedNames.contains('${stem}_$suffix$ext'.toLowerCase())) {
          suffix++;
        }
        fileName = '${stem}_$suffix$ext';
      }
      usedNames.add(fileName.toLowerCase());

      eligible.add(
        item.copyWith(
          url: uri.toString(),
          suggestedFileName: fileName,
          reason: null,
        ),
      );
    }

    return ExternalDownloadPreview(
      targetDomains: List<String>.unmodifiable(domains),
      fileCount: eligible.length,
      saveDirectory: normalizedDir,
      hasSignedUrls: signedReasons.isNotEmpty,
      eligibleItems: List<ExternalDownloadItem>.unmodifiable(eligible),
      fallbackBuiltinItems: List<ExternalDownloadItem>.unmodifiable(fallback),
      signedUrlReasons: List<String>.unmodifiable(signedReasons),
    );
  }

  @override
  Future<ExternalDownloadSubmitResult> submitBatch(
    ExternalDownloadPreview preview, {
    required String executablePath,
    int batchSize = 16,
    ExternalProcessStarter? processStarter,
  }) async {
    final fallbackCount = preview.fallbackBuiltinItems.length;
    final validation = validateExecutable(executablePath);
    if (!validation.ok) {
      return ExternalDownloadSubmitResult(
        submittedCount: 0,
        fallbackCount: fallbackCount,
        status: 'failed',
        saveDirectory: preview.saveDirectory,
        expectedFiles: const <String>[],
        batchCount: 0,
        errors: <String>[validation.error ?? '下载器可执行文件无效'],
      );
    }

    if (_controlChars.hasMatch(preview.saveDirectory)) {
      return ExternalDownloadSubmitResult(
        submittedCount: 0,
        fallbackCount: fallbackCount,
        status: 'failed',
        saveDirectory: preview.saveDirectory,
        expectedFiles: const <String>[],
        batchCount: 0,
        errors: const <String>['保存目录无效或包含控制字符'],
      );
    }
    final saveDir = preview.saveDirectory.trim();
    if (saveDir.isEmpty) {
      return ExternalDownloadSubmitResult(
        submittedCount: 0,
        fallbackCount: fallbackCount,
        status: 'failed',
        saveDirectory: preview.saveDirectory,
        expectedFiles: const <String>[],
        batchCount: 0,
        errors: const <String>['保存目录无效或包含控制字符'],
      );
    }

    final starter = processStarter ?? defaultExternalProcessStarter;
    final exe = executablePath.trim();
    final effectiveBatchSize = batchSize.clamp(1, 64);
    final items = preview.eligibleItems;

    var submittedCount = 0;
    var batchCount = 0;
    final expectedFiles = <String>[];
    final errors = <String>[];

    for (var start = 0; start < items.length; start += effectiveBatchSize) {
      batchCount++;
      final end = (start + effectiveBatchSize < items.length)
          ? start + effectiveBatchSize
          : items.length;
      for (var i = start; i < end; i++) {
        final item = items[i];
        final uri = _parseEligibleDirectUri(item.url);
        if (uri == null) {
          errors.add(
            '第 ${item.pageIndex + 1} 项 URL 无效或包含内嵌凭据：'
            '${redactUrlForLog(item.url)}',
          );
          continue;
        }
        if (!_isSafeSingleSegmentName(item.suggestedFileName)) {
          errors.add(
            '第 ${item.pageIndex + 1} 项文件名不安全：${item.suggestedFileName}',
          );
          continue;
        }

        // Exact IDM queue arguments — never pass cookies, auth, UA, Referer,
        // or browser profile flags.
        final args = <String>[
          '/d',
          uri.toString(),
          '/p',
          saveDir,
          '/f',
          item.suggestedFileName,
          '/a',
        ];

        try {
          final exitCode = await starter(exe, args);
          if (exitCode == 0) {
            submittedCount++;
            expectedFiles.add(item.suggestedFileName);
          } else {
            errors.add(
              'IDM 拒绝任务（退出码 $exitCode）：${redactUrlForLog(uri.toString())}',
            );
          }
        } catch (e) {
          errors.add(
            '启动 IDM 失败（${redactUrlForLog(uri.toString())}）：$e',
          );
        }
      }
    }

    return ExternalDownloadSubmitResult(
      submittedCount: submittedCount,
      fallbackCount: fallbackCount,
      status: submittedCount > 0 ? 'submitted' : 'failed',
      saveDirectory: saveDir,
      expectedFiles: List<String>.unmodifiable(expectedFiles),
      batchCount: batchCount,
      errors: List<String>.unmodifiable(errors),
    );
  }

  /// Default magic-byte check for common comic image formats:
  /// PNG, JPEG, GIF, WebP, BMP, AVIF, JXL, and TIFF.
  static bool defaultImageValidator(Uint8List bytes) {
    final len = bytes.length;
    if (len < 4) return false;

    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (len >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return true;
    }

    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }

    // GIF: GIF87a / GIF89a
    if (len >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return true;
    }

    // WebP: RIFF....WEBP
    if (len >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }

    // BMP: BM
    if (len >= 6 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return true;
    }

    // AVIF: ....ftyp(avif|avis|mif1|msf1)
    if (len >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      if (brand == 'avif' ||
          brand == 'avis' ||
          brand == 'mif1' ||
          brand == 'msf1') {
        return true;
      }
    }

    // JXL codestream: FF 0A
    if (bytes[0] == 0xFF && bytes[1] == 0x0A) {
      return true;
    }

    // JXL container: 00 00 00 0C 4A 58 4C 20 0D 0A 87 0A
    if (len >= 12 &&
        bytes[0] == 0x00 &&
        bytes[1] == 0x00 &&
        bytes[2] == 0x00 &&
        bytes[3] == 0x0C &&
        bytes[4] == 0x4A &&
        bytes[5] == 0x58 &&
        bytes[6] == 0x4C &&
        bytes[7] == 0x20 &&
        bytes[8] == 0x0D &&
        bytes[9] == 0x0A &&
        bytes[10] == 0x87 &&
        bytes[11] == 0x0A) {
      return true;
    }

    // TIFF: II*\0 or MM\0*
    if ((bytes[0] == 0x49 &&
            bytes[1] == 0x49 &&
            bytes[2] == 0x2A &&
            bytes[3] == 0x00) ||
        (bytes[0] == 0x4D &&
            bytes[1] == 0x4D &&
            bytes[2] == 0x00 &&
            bytes[3] == 0x2A)) {
      return true;
    }

    return false;
  }

  @override
  Future<ExternalDownloadImportResult> verifyAndImportToCbz({
    required String saveDirectory,
    required List<String> expectedFiles,
    required String targetCbzPath,
    bool Function(Uint8List bytes)? imageValidator,
  }) async {
    if (_controlChars.hasMatch(saveDirectory)) {
      return ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: const <String>[],
        missingFiles: const <String>[],
        invalidFiles: List<String>.unmodifiable(expectedFiles),
        cbzPath: null,
        error: '保存目录无效或包含控制字符',
      );
    }
    final normalizedSaveDir = saveDirectory.trim();
    if (normalizedSaveDir.isEmpty) {
      return ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: const <String>[],
        missingFiles: const <String>[],
        invalidFiles: List<String>.unmodifiable(expectedFiles),
        cbzPath: null,
        error: '保存目录无效或包含控制字符',
      );
    }
    if (_controlChars.hasMatch(targetCbzPath)) {
      return const ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: <String>[],
        missingFiles: <String>[],
        invalidFiles: <String>[],
        cbzPath: null,
        error: '目标 CBZ 路径无效或包含控制字符',
      );
    }
    final normalizedCbzPath = targetCbzPath.trim();
    if (normalizedCbzPath.isEmpty) {
      return const ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: <String>[],
        missingFiles: <String>[],
        invalidFiles: <String>[],
        cbzPath: null,
        error: '目标 CBZ 路径无效或包含控制字符',
      );
    }
    if (expectedFiles.isEmpty) {
      return const ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: <String>[],
        missingFiles: <String>[],
        invalidFiles: <String>[],
        cbzPath: null,
        error: '预期文件列表为空',
      );
    }

    final rootDir = Directory(p.normalize(p.absolute(normalizedSaveDir)));
    if (!rootDir.existsSync()) {
      return ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: const <String>[],
        missingFiles: List<String>.unmodifiable(expectedFiles),
        invalidFiles: const <String>[],
        cbzPath: null,
        error: '保存目录不存在：$normalizedSaveDir',
      );
    }

    final rootPath = p.normalize(rootDir.path);
    String resolvedRootPath;
    try {
      resolvedRootPath = p.normalize(rootDir.resolveSymbolicLinksSync());
    } catch (_) {
      resolvedRootPath = rootPath;
    }

    final validator = imageValidator ?? defaultImageValidator;
    final verifiedFiles = <String>[];
    final missingFiles = <String>[];
    final invalidFiles = <String>[];
    final verifiedEntries = <({String name, Uint8List bytes})>[];

    for (final expected in expectedFiles) {
      if (expected.isEmpty ||
          _controlChars.hasMatch(expected) ||
          p.isAbsolute(expected)) {
        invalidFiles.add(expected);
        continue;
      }

      final candidatePath = p.normalize(p.join(rootPath, expected));
      if (!p.isWithin(rootPath, candidatePath) ||
          !_isSafeSingleSegmentName(expected)) {
        invalidFiles.add(expected);
        continue;
      }

      final file = File(candidatePath);
      if (!file.existsSync()) {
        missingFiles.add(expected);
        continue;
      }

      try {
        final resolvedFilePath = p.normalize(file.resolveSymbolicLinksSync());
        if (!p.isWithin(resolvedRootPath, resolvedFilePath)) {
          invalidFiles.add(expected);
          continue;
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty || !validator(bytes)) {
          invalidFiles.add(expected);
          continue;
        }
        verifiedFiles.add(expected);
        verifiedEntries.add((name: expected, bytes: bytes));
      } catch (_) {
        invalidFiles.add(expected);
      }
    }

    if (missingFiles.isNotEmpty || invalidFiles.isNotEmpty) {
      return ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: List<String>.unmodifiable(verifiedFiles),
        missingFiles: List<String>.unmodifiable(missingFiles),
        invalidFiles: List<String>.unmodifiable(invalidFiles),
        cbzPath: null,
        error: '校验未通过：缺少 ${missingFiles.length} 个文件，'
            '无效 ${invalidFiles.length} 个文件',
      );
    }

    final targetFile = File(p.normalize(p.absolute(normalizedCbzPath)));
    final tmpPath = '${targetFile.path}.tmp';
    final tmpFile = File(tmpPath);
    ZipFileEncoder? encoder;

    try {
      await targetFile.parent.create(recursive: true);
      if (tmpFile.existsSync()) {
        await tmpFile.delete();
      }
      encoder = ZipFileEncoder()..create(tmpPath);
      for (final entry in verifiedEntries) {
        encoder.addArchiveFile(
          ArchiveFile(entry.name, entry.bytes.length, entry.bytes)
            ..compress = false,
        );
      }
      final activeEncoder = encoder;
      encoder = null;
      await activeEncoder.close();
      await tmpFile.rename(targetFile.path);
      return ExternalDownloadImportResult(
        verified: true,
        verifiedFiles: List<String>.unmodifiable(verifiedFiles),
        missingFiles: const <String>[],
        invalidFiles: const <String>[],
        cbzPath: normalizedCbzPath,
        error: null,
      );
    } catch (e) {
      try {
        await encoder?.close();
      } catch (_) {}
      try {
        if (tmpFile.existsSync()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      return ExternalDownloadImportResult(
        verified: false,
        verifiedFiles: List<String>.unmodifiable(verifiedFiles),
        missingFiles: const <String>[],
        invalidFiles: const <String>[],
        cbzPath: null,
        error: '打包 CBZ 失败：$e',
      );
    }
  }
}

/// Opens an ordinary `http`/`https` URL in the system default browser.
///
/// This helper is intentionally distinct from [IdmDownloadAdapter.submitBatch]
/// and does NOT enqueue batch downloads in IDM.
Future<bool> openUrlInDefaultBrowser(Uri uri) async {
  final scheme = uri.scheme.toLowerCase();
  if ((scheme != 'http' && scheme != 'https') ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return false;
  }
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}
