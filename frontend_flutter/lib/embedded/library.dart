import 'package:pica_comic/hime/hime_hooks.dart' show HimeEventBus;
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random, log, max, min, sqrt;
import 'dart:ui' as ui;
import 'dart:typed_data' show BytesBuilder;

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:synchronized/synchronized.dart';
import 'secrets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show Database;
import 'package:pica_comic/foundation/sqlite_connection.dart';
import 'package:pica_comic/foundation/app.dart' show App;
import 'package:pica_comic/foundation/history.dart' show HistoryManager;
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/foundation/log.dart' show LogLevel, LogManager;
import 'package:pica_comic/network/http_client.dart';
import 'extension_host.dart';
import 'mdm_adapter.dart';
part 'catalog.dart';
part 'sync.dart';

String _detectImageExt(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return '.png';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return '.webp';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return '.jpg';
  }
  return '.png';
}

String _cleanExtensionName(String raw) =>
    raw.trim().replaceFirst(RegExp(r'^Tachiyomi:\s*', caseSensitive: false), '').trim();

class BackupImportPlan {
  BackupImportPlan({
    required this.originalPath,
    required this.snapshotFile,
    required this.sha256,
    required this.preview,
    this.etag,
    this.isLegacyDav = false,
  });

  final String? originalPath;
  final File snapshotFile;
  final String sha256;
  final String? etag;
  final JsonMap preview;
  final bool isLegacyDav;

  Future<void> dispose() async {
    try {
      if (await snapshotFile.exists()) {
        await snapshotFile.delete();
      }
    } catch (_) {}
  }
}

const _images = {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.avif', '.bmp'};
const _archives = {'.cbz', '.zip'};
bool _image(String name) =>
    _images.contains(p.extension(name).toLowerCase()) &&
    !name.startsWith('__MACOSX/') &&
    !p.basename(name).startsWith('.');
int _natural(String a, String b) {
  String pad(String s) => s
      .toLowerCase()
      .replaceAllMapped(RegExp(r'\d+'), (m) => m[0]!.padLeft(18, '0'));
  final order = pad(a).compareTo(pad(b));
  return order == 0 ? a.compareTo(b) : order;
}

T _zip<T>(String path, T Function(Archive) action) {
  final stream = InputFileStream(path);
  try {
    return action(ZipDecoder().decodeBuffer(stream));
  } finally {
    stream.closeSync();
  }
}

List<JsonMap> _localPages(String path) {
  final files = Directory(path).existsSync()
      ? Directory(path)
          .listSync(followLinks: false)
          .whereType<File>()
          .map((f) => f.path)
          .where(_image)
          .toList()
      : _zip(
          path,
          (z) => z.files
              .where((e) => e.isFile && !e.isSymbolicLink && _image(e.name))
              .map((e) => e.name)
              .toList());
  files.sort(_natural);
  return [
    for (final f in files) {'url': f}
  ];
}

List<JsonMap> _scan(String path) {
  final dir = Directory(path);
  if (!dir.existsSync()) {
    if (!_archives.contains(p.extension(path).toLowerCase()) ||
        _localPages(path).isEmpty) {
      throw FormatException('没有可读图片：$path');
    }
    return [
      {'url': path, 'name': p.basenameWithoutExtension(path)}
    ];
  }
  final entries = dir.listSync(followLinks: false);
  final parts = entries
      .where((e) =>
          e is Directory ||
          (e is File && _archives.contains(p.extension(e.path).toLowerCase())))
      .map((e) => e.path)
      .toList()
    ..sort(_natural);
  if (entries.whereType<File>().any((e) => _image(e.path))) {
    parts.insert(0, path);
  }
  return [
    for (final part in parts)
      if (_localPages(part).isNotEmpty)
        {
          'url': part,
          'name': Directory(part).existsSync()
              ? p.basename(part)
              : p.basenameWithoutExtension(part)
        }
  ];
}

Uint8List _localImage(String path, String name) {
  const max = 48 * 1024 * 1024;
  if (Directory(path).existsSync()) {
    final file = File(name);
    if (!p.equals(p.dirname(name), path) || file.lengthSync() > max) {
      throw const FormatException('图片路径或大小异常');
    }
    return file.readAsBytesSync();
  }
  return _zip(path, (z) {
    final image = z.findFile(name);
    if (image == null ||
        !image.isFile ||
        image.isSymbolicLink ||
        image.size < 1 ||
        image.size > max) {
      throw const FormatException('压缩包图片无效或过大');
    }
    final bytes = image.content as List<int>;
    if (bytes.length != image.size || getCrc32(bytes) != image.crc32) {
      throw const FormatException('图片校验失败');
    }
    return Uint8List.fromList(bytes);
  });
}

// Keep isolate closures outside the database owner. Capturing a shared
// closure context here would send the native SQLite handle to another isolate.
Future<List<JsonMap>> _scanAsync(String path) => Isolate.run(() => _scan(path));
Future<List<JsonMap>> _pagesAsync(String path) =>
    Isolate.run(() => _localPages(path));
Future<Uint8List> _readAsync(String path, String name) =>
    Isolate.run(() => _localImage(path, name));

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}

/// Dynamic permit semaphore that allows runtime limit changes without dropping
/// waiting or in-flight tasks.
class _DynamicSemaphore {
  _DynamicSemaphore(int maxPermits)
      : _maxPermits = maxPermits < 1 ? 1 : maxPermits;

  int _maxPermits;
  int _active = 0;
  int _peak = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  int get maxPermits => _maxPermits;
  int get active => _active;
  int get peak => _peak;

  void setMaxPermits(int value) {
    final next = value < 1 ? 1 : value;
    if (next == _maxPermits) return;
    _maxPermits = next;
    _dispatch();
  }

  bool tryAcquire() {
    if (_active >= _maxPermits || _waiters.isNotEmpty) return false;
    _active++;
    if (_active > _peak) _peak = _active;
    return true;
  }

  Future<void> acquire() {
    if (tryAcquire()) return Future<void>.value();
    final completer = Completer<void>();
    _waiters.addLast(completer);
    _dispatch();
    return completer.future;
  }

  Future<T> withPermit<T>(Future<T> Function() work) async {
    await acquire();
    try {
      return await work();
    } finally {
      release();
    }
  }

  void release() {
    if (_active > 0) {
      _active--;
    }
    _dispatch();
  }

  void _dispatch() {
    while (_active < _maxPermits && _waiters.isNotEmpty) {
      final next = _waiters.removeFirst();
      if (!next.isCompleted) {
        _active++;
        if (_active > _peak) _peak = _active;
        next.complete();
      }
    }
  }
}

class DownloadTask {
  DownloadTask({
    required this.chapterId,
    required this.bookId,
    required this.bookTitle,
    required this.chapterName,
    this.status = 'queued',
    this.progress = 0,
    this.error,
  });
  final int chapterId;
  final int bookId;
  final String bookTitle;
  final String chapterName;
  String status;
  double progress;
  String? error;
  String route = '';
}

enum PluginOpKind { install, update, uninstall }

enum PluginOpPhase { queued, running }

class PluginOpState {
  const PluginOpState({
    required this.key,
    required this.name,
    required this.kind,
    required this.phase,
  });

  final String key;
  final String name;
  final PluginOpKind kind;
  final PluginOpPhase phase;

  String get label => switch ((phase, kind)) {
        (PluginOpPhase.queued, _) => '排队中',
        (PluginOpPhase.running, PluginOpKind.install) => '安装中…',
        (PluginOpPhase.running, PluginOpKind.update) => '更新中…',
        (PluginOpPhase.running, PluginOpKind.uninstall) => '卸载中…',
      };
}

class _PluginOpItem<T> {
  _PluginOpItem({
    required this.key,
    required this.name,
    required this.kind,
    required this.task,
    required this.completer,
  });

  final String key;
  final String name;
  final PluginOpKind kind;
  final Future<T> Function() task;
  final Completer<T> completer;
}

class Library extends ChangeNotifier {
  final bool Function(bool manual)? shouldSyncProgress;
  final MdmAdapter mdm;
  Library(this.home,
      {String? bundle,
      ExtensionHost? host,
      this.mdm = const MdmAdapter(),
      this.downloadTemplate,
      this.shouldSyncProgress,
      this.onDownloaded}) {
    home.createSync(recursive: true);
    db = openSqliteDatabase(p.join(home.path, 'library.sqlite3'));
    try {
      try {
        db.execute('PRAGMA temp_store = MEMORY; PRAGMA cache_size = -16000;');
      } catch (_) {}
      this.host = host ??
          ExtensionHost(
            home,
            bundle: bundle,
            proxyProvider: () => proxyHttpOverrides?.proxyStr,
            userAgentProvider: () => (
              ua: _disposed ? '' : option('net.ua'),
              force: !_disposed && option('net.uaForce') == '1',
            ),
            conservativeProvider: () =>
                !_disposed && option('net.conservative') == '1',
            conservativeIntervalMsProvider: () =>
                _disposed ? 800 : conservativeIntervalMs,
            conservativeThrottleImagesProvider: () =>
                !_disposed && conservativeThrottleImages,
            onDiagnostic: (line) =>
                LogManager.addLog(LogLevel.info, 'ExtensionWorker', line),
          );
      db.execute('''
      CREATE TABLE IF NOT EXISTS plugins(jar TEXT PRIMARY KEY, label TEXT NOT NULL, runtime INTEGER NOT NULL);
      CREATE UNIQUE INDEX IF NOT EXISTS one_runtime ON plugins(runtime) WHERE runtime=1;
      CREATE TABLE IF NOT EXISTS sources(id TEXT PRIMARY KEY, name TEXT NOT NULL, lang TEXT NOT NULL,
        jar TEXT NOT NULL REFERENCES plugins(jar) ON DELETE CASCADE);
      CREATE TABLE IF NOT EXISTS books(id INTEGER PRIMARY KEY, source TEXT NOT NULL, url TEXT NOT NULL,
        title TEXT NOT NULL, cover TEXT NOT NULL, favorite INTEGER NOT NULL DEFAULT 1, UNIQUE(source,url));
      CREATE TABLE IF NOT EXISTS book_meta(
        book INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
        author TEXT NOT NULL DEFAULT '',
        artist TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL DEFAULT '',
        genres TEXT NOT NULL DEFAULT '[]',
        status INTEGER NOT NULL DEFAULT 0,
        note TEXT NOT NULL DEFAULT ''
      );
      CREATE TABLE IF NOT EXISTS chapters(id INTEGER PRIMARY KEY, book INTEGER NOT NULL REFERENCES books(id),
        url TEXT NOT NULL, name TEXT NOT NULL, ordinal INTEGER NOT NULL, added INTEGER NOT NULL,
        active INTEGER NOT NULL DEFAULT 1, page INTEGER NOT NULL DEFAULT 1, total INTEGER NOT NULL DEFAULT 0,
        visited INTEGER NOT NULL DEFAULT 0, finished INTEGER NOT NULL DEFAULT 0, bookmark INTEGER NOT NULL DEFAULT 0,
        offline TEXT, UNIQUE(book,url));
      CREATE INDEX IF NOT EXISTS recent_reads ON chapters(visited);
      CREATE INDEX IF NOT EXISTS chapters_book_visited ON chapters(book, visited DESC, id DESC);
      CREATE INDEX IF NOT EXISTS chapters_added ON chapters(added DESC, id DESC);
      CREATE INDEX IF NOT EXISTS chapters_offline ON chapters(offline);
      CREATE INDEX IF NOT EXISTS books_fav_id ON books(favorite, id DESC);
      CREATE INDEX IF NOT EXISTS chapters_book_active_ord ON chapters(book, active, ordinal, id);
      CREATE INDEX IF NOT EXISTS sources_jar ON sources(jar);
      CREATE TABLE IF NOT EXISTS options(key TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS categories(name TEXT PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS membership(book INTEGER REFERENCES books(id), category TEXT REFERENCES categories(name) ON DELETE CASCADE ON UPDATE CASCADE, PRIMARY KEY(book,category));
      CREATE INDEX IF NOT EXISTS membership_category ON membership(category, book);
      CREATE TABLE IF NOT EXISTS packages(repo TEXT, pkg TEXT, code INTEGER NOT NULL, jar TEXT UNIQUE REFERENCES plugins(jar) ON DELETE CASCADE, PRIMARY KEY(repo,pkg));
      CREATE TABLE IF NOT EXISTS tracks(book INTEGER PRIMARY KEY REFERENCES books(id), media INTEGER NOT NULL, synced INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS repositories(url TEXT PRIMARY KEY, automatic INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS chapter_meta(chapter INTEGER PRIMARY KEY REFERENCES chapters(id), number REAL, marked INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS pending_downloads(
        path TEXT PRIMARY KEY, token TEXT NOT NULL, created INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS category_meta(
        category TEXT PRIMARY KEY REFERENCES categories(name) ON DELETE CASCADE ON UPDATE CASCADE,
        is_hidden INTEGER NOT NULL DEFAULT 0,
        include_in_update INTEGER NOT NULL DEFAULT 1,
        sort_key TEXT NOT NULL DEFAULT '',
        sort_asc INTEGER NOT NULL DEFAULT 0
      );
    ''');
      _ensureColumn('books', 'unfavorited', 'INTEGER NOT NULL DEFAULT 0');
      _ensureColumn('books', 'favorite_updated', 'INTEGER NOT NULL DEFAULT 0');
      _ensureColumn('chapter_meta', 'scanlator', "TEXT NOT NULL DEFAULT ''");
      _ensureColumn('chapter_meta', 'uploaded', 'INTEGER NOT NULL DEFAULT 0');
      _ensureColumn(
          'chapter_meta', 'status_updated', 'INTEGER NOT NULL DEFAULT 0');
      _ensureColumn(
          'chapter_meta', 'history_cleared', 'INTEGER NOT NULL DEFAULT 0');
      _sweepOrphanedStagingDirsSync();
      unawaited(_sweepStaleWorkerHttpCaches().catchError((_) => 0));
      _globalImageSemaphore = _DynamicSemaphore(effectiveGlobalImageConcurrency);
      _unregisterLabsResetHook = LabsConfig.instance.registerResetHook(() async {
        if (_disposed) return;
        setOption('labs.download.enabled', '0');
        setOption('dl.mode', 'builtin');
        _syncGlobalImageSemaphoreLimit();
        _changed();
        _pushWorkerDownloadLimits();
      });
    } catch (_) {
      try {
        db.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  void _ensureColumn(String table, String column, String definition) {
    final cols = db.select('PRAGMA table_info($table)');
    if (cols.any((row) => row['name'] == column)) return;
    db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  final Directory home;
  final String Function()? downloadTemplate;
  final void Function(String title, String chapter)? onDownloaded;
  late final ExtensionHost host;
  late final Database db;
  final downloads = <int, double>{};
  final _downloadQueue = <DownloadTask>[];
  bool _downloadsPaused = false;
  int _activeDownloadWorkers = 0;
  final _cancelledDownloads = <int>{};
  final _mdmSlots = _DynamicSemaphore(4);
  late final _DynamicSemaphore _globalImageSemaphore;
  final _DynamicSemaphore _imageDecodeSemaphore = _DynamicSemaphore(4);
  VoidCallback? _unregisterLabsResetHook;
  int _activeChapters = 0;
  int _peakChapters = 0;
  int _activeStreamingChapters = 0;
  int _activeStreamingImageRequests = 0;
  int _peakStreamingImageRequests = 0;
  int _completedPages = 0;
  final _activeChapterIds = <int, int>{};
  final _activeChapterReads = <int, int>{};
  final _pendingAutoDelete = <int>{};
  final _stopping = <String>{};
  final _pluginLock = Lock();
  final _pluginOpQueue = Queue<_PluginOpItem<dynamic>>();
  final _pluginOps = <String, PluginOpState>{};
  final _pluginOpFutures = <String, Future<dynamic>>{};
  final _pluginOpCompleters = <String, Completer<dynamic>>{};
  bool _pluginOpDraining = false;

  @visibleForTesting
  Future<JsonMap> Function(JsonMap entry)? installEntryRunner;

  @visibleForTesting
  Future<void> Function(String jar)? uninstallRunner;

  static String pluginOpKey({String? pkg, String? jar}) {
    final trimmedPkg = (pkg ?? '').trim();
    if (trimmedPkg.isNotEmpty) return trimmedPkg;
    return (jar ?? '').trim();
  }

  PluginOpState? pluginOpState(String key) => _pluginOps[key.trim()];

  bool get hasPendingPluginOps => _pluginOps.isNotEmpty;

  int get pendingPluginOpCount => _pluginOps.length;

  Future<JsonMap> enqueueInstallEntry(
    JsonMap entry, {
    bool isUpdate = false,
  }) {
    if (_disposed) {
      return Future<JsonMap>.error(StateError('已关闭'));
    }
    final key = pluginOpKey(
      pkg: entry['pkg']?.toString(),
      jar: entry['apk']?.toString(),
    );
    if (key.isNotEmpty && _pluginOps.containsKey(key)) {
      final existing = _pluginOpFutures[key];
      if (existing is Future<JsonMap>) return existing;
      if (existing != null) {
        return existing.then((value) =>
            value is JsonMap ? value : <String, dynamic>{});
      }
    }
    final cleanedName = _cleanExtensionName((entry['name'] ?? '').toString());
    final name = cleanedName.isNotEmpty ? cleanedName : key;
    final kind = isUpdate ? PluginOpKind.update : PluginOpKind.install;
    final completer = Completer<JsonMap>();
    final item = _PluginOpItem<JsonMap>(
      key: key,
      name: name,
      kind: kind,
      task: () => installEntryRunner != null
          ? installEntryRunner!(entry)
          : installEntry(entry),
      completer: completer,
    );
    _pluginOps[key] = PluginOpState(
      key: key,
      name: name,
      kind: kind,
      phase: PluginOpPhase.queued,
    );
    _pluginOpFutures[key] = completer.future;
    _pluginOpCompleters[key] = completer;
    _pluginOpQueue.add(item);
    _changed();
    unawaited(_drainPluginOpQueue());
    return completer.future;
  }

  Future<void> enqueueUninstall(
    String jar, {
    String? pkg,
    String? name,
  }) {
    if (_disposed) {
      return Future<void>.error(StateError('已关闭'));
    }
    final key = pluginOpKey(pkg: pkg, jar: jar);
    if (key.isNotEmpty && _pluginOps.containsKey(key)) {
      final existing = _pluginOpFutures[key];
      if (existing is Future<void>) return existing;
    }
    final cleanedName = _cleanExtensionName((name ?? '').trim());
    final resolvedName = cleanedName.isNotEmpty
        ? cleanedName
        : (jar.trim().isNotEmpty ? p.basename(jar.trim()) : key);
    final completer = Completer<void>();
    final item = _PluginOpItem<void>(
      key: key,
      name: resolvedName,
      kind: PluginOpKind.uninstall,
      task: () => uninstallRunner != null
          ? uninstallRunner!(jar)
          : uninstall(jar),
      completer: completer,
    );
    _pluginOps[key] = PluginOpState(
      key: key,
      name: resolvedName,
      kind: PluginOpKind.uninstall,
      phase: PluginOpPhase.queued,
    );
    _pluginOpFutures[key] = completer.future;
    _pluginOpCompleters[key] = completer;
    _pluginOpQueue.add(item);
    _changed();
    unawaited(_drainPluginOpQueue());
    return completer.future;
  }

  Future<void> _drainPluginOpQueue() async {
    if (_pluginOpDraining) return;
    _pluginOpDraining = true;
    try {
      while (_pluginOpQueue.isNotEmpty && !_disposed) {
        final item = _pluginOpQueue.removeFirst();
        _pluginOps[item.key] = PluginOpState(
          key: item.key,
          name: item.name,
          kind: item.kind,
          phase: PluginOpPhase.running,
        );
        _changed();
        try {
          final result = await item.task();
          if (!item.completer.isCompleted) {
            item.completer.complete(result);
          }
        } catch (e, st) {
          if (!item.completer.isCompleted) {
            item.completer.completeError(e, st);
          }
        } finally {
          _pluginOps.remove(item.key);
          _pluginOpFutures.remove(item.key);
          _pluginOpCompleters.remove(item.key);
          _changed();
        }
      }
    } finally {
      _pluginOpDraining = false;
    }
  }
  final _syncLock = Lock();
  Timer? _timer;
  bool _running = false;
  final _pendingCovers = <String, List<_CoverBatchReq>>{};
  final _scheduledCoverBatches = <String>{};
  String option(String key, [String fallback = '']) =>
      rows('SELECT value FROM options WHERE key=?', [key])
          .firstOrNull?['value'] ??
      fallback;
  void setOption(String key, String value) {
    db.execute('INSERT OR REPLACE INTO options VALUES(?,?)', [key, value]);
  }

  String secret(String key) {
    final raw = option('secret.$key');
    return raw.isEmpty ? '' : openSecret(raw);
  }

  void setSecret(String key, String value) =>
      setOption('secret.$key', value.isEmpty ? '' : protectSecret(value));

  String get customUserAgent => option('net.ua');
  bool get forceUserAgent => option('net.uaForce') == '1';
  void setCustomUserAgent(String ua, {required bool force}) {
    final cleaned = ua.replaceAll(RegExp(r'[\r\n]+'), '').trim();
    _transaction(() {
      setOption('net.ua', cleaned);
      setOption('net.uaForce', force ? '1' : '0');
    });
  }

  bool get conservativeRequests => option('net.conservative') == '1';
  void setConservativeRequests(bool value) {
    setOption('net.conservative', value ? '1' : '0');
    _syncGlobalImageSemaphoreLimit();
    _changed();
    if (!value && !_downloadsPaused) {
      unawaited(_drainDownloadQueue());
    }
    _pushWorkerDownloadLimits();
  }

  int get conservativeIntervalMs =>
      (int.tryParse(option('net.conservativeIntervalMs', '800')) ?? 800)
          .clamp(100, 10000);
  void setConservativeIntervalMs(int ms) {
    setOption('net.conservativeIntervalMs', ms.clamp(100, 10000).toString());
    notifyListeners();
  }

  bool get conservativeThrottleImages =>
      option('net.conservativeThrottleImages') == '1';
  void setConservativeThrottleImages(bool value) {
    setOption('net.conservativeThrottleImages', value ? '1' : '0');
    notifyListeners();
  }

  int get retentionMode => autoDeleteReadOffline
      ? (int.tryParse(option('dl.retention')) ?? 1).clamp(1, 3)
      : 0;
  void setRetentionMode(int mode) {
    setOption('dl.retention', mode.clamp(1, 3).toString());
    setAutoDeleteReadOffline(mode > 0);
  }

  bool get autoDeleteReadOffline => option('dl.autoDeleteRead') == '1';
  void setAutoDeleteReadOffline(bool value) {
    setOption('dl.autoDeleteRead', value ? '1' : '0');
    _changed();
  }

  int get readAheadCount {
    final raw = int.tryParse(option('dl.readAhead', '0')) ?? 0;
    return raw.clamp(0, 10);
  }

  void setReadAheadCount(int count) {
    setOption('dl.readAhead', count.clamp(0, 10).toString());
    _changed();
  }

  void triggerReadAhead(JsonMap book, int currentChapterId) {
    if (_disposed || book['source'] == 'local') return;
    final count = readAheadCount;
    if (count <= 0) return;
    final bookId = book['id'] as int;
    final list = chapters(bookId);
    final idx = list.indexWhere((c) => c['id'] == currentChapterId);
    if (idx < 0) return;
    var queued = 0;
    for (var i = idx + 1; i < list.length && queued < count; i++) {
      final ch = list[i];
      if (ch['active'] != 1) continue;
      if (((ch['finished'] as int?) ?? 0) != 0) continue;
      if (_enqueueSingle(book, ch)) queued++;
    }
    if (queued > 0) {
      _changed();
      if (!_downloadsPaused) unawaited(_drainDownloadQueue());
    }
  }

  int get gridColumns =>
      (int.tryParse(option('ui.gridColumns')) ?? 0).clamp(0, 10);

  void setGridColumns(int columns) {
    setOption('ui.gridColumns', columns.clamp(0, 10).toString());
    _changed();
  }

  bool get downloadedOnly => option('ui.downloadedOnly') == '1';
  void setDownloadedOnly(bool value) {
    setOption('ui.downloadedOnly', value ? '1' : '0');
    _changed();
  }

  JsonMap categoryMeta(String name) {
    final row = rows(
      'SELECT is_hidden, include_in_update, sort_key, sort_asc FROM category_meta WHERE category=?',
      [name],
    ).firstOrNull;
    if (row == null) {
      return {
        'isHidden': false,
        'includeInUpdate': true,
        'sortKey': '',
        'sortAsc': false,
      };
    }
    return {
      'isHidden': ((row['is_hidden'] as int?) ?? 0) != 0,
      'includeInUpdate': ((row['include_in_update'] as int?) ?? 1) != 0,
      'sortKey': (row['sort_key'] as String?) ?? '',
      'sortAsc': ((row['sort_asc'] as int?) ?? 0) != 0,
    };
  }

  void setCategoryMeta(
    String name, {
    bool? isHidden,
    bool? includeInUpdate,
    String? sortKey,
    bool? sortAsc,
  }) {
    final exists =
        rows('SELECT 1 FROM categories WHERE name=?', [name]).isNotEmpty;
    if (!exists) return;
    final current = categoryMeta(name);
    final nextHidden = (isHidden ?? (current['isHidden'] as bool)) ? 1 : 0;
    final nextInclude =
        (includeInUpdate ?? (current['includeInUpdate'] as bool)) ? 1 : 0;
    final nextSortKey = sortKey ?? (current['sortKey'] as String);
    final nextSortAsc = (sortAsc ?? (current['sortAsc'] as bool)) ? 1 : 0;
    db.execute(
      '''INSERT INTO category_meta(category, is_hidden, include_in_update, sort_key, sort_asc)
         VALUES(?,?,?,?,?)
         ON CONFLICT(category) DO UPDATE SET
           is_hidden=excluded.is_hidden,
           include_in_update=excluded.include_in_update,
           sort_key=excluded.sort_key,
           sort_asc=excluded.sort_asc''',
      [name, nextHidden, nextInclude, nextSortKey, nextSortAsc],
    );
    _changed();
  }

  bool _hiddenUnlocked = false;
  bool get hiddenCategoriesUnlocked => _hiddenUnlocked;
  void setHiddenCategoriesUnlocked(bool value) {
    _hiddenUnlocked = value;
    _changed();
  }

  String get customDownloadDir => option('dl.dir');
  void _rememberDownloadRoot(String next) {
    final old = customDownloadDir;
    if (old.isNotEmpty && old != next) {
      final key =
          'dl.previous.${sha256.convert(utf8.encode(_normalizedFsPath(_canonicalPath(old))))}';
      setOption(key, '1');
    }
    setOption('dl.dir', next);
  }

  void setCustomDownloadDir(String dir) {
    final trimmed = dir.trim();
    if (trimmed.isEmpty) {
      _rememberDownloadRoot('');
      _changed();
      return;
    }
    if (!p.isAbsolute(trimmed)) {
      throw FormatException('下载目录必须是绝对路径：$trimmed');
    }
    final entityType = FileSystemEntity.typeSync(trimmed);
    if (entityType != FileSystemEntityType.notFound &&
        entityType != FileSystemEntityType.directory) {
      throw FileSystemException('下载路径不是目录', trimmed);
    }
    final target = Directory(trimmed);
    if (!target.existsSync()) {
      target.createSync(recursive: true);
    }
    final probe = File(
      p.join(
        target.path,
        '.write-probe-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 32)}.tmp',
      ),
    );
    try {
      probe.writeAsStringSync('');
    } finally {
      try {
        if (probe.existsSync()) probe.deleteSync();
      } catch (_) {}
    }
    _rememberDownloadRoot(trimmed);
    _changed();
  }

  bool get downloadAsCbz => option('dl.asCbz') == '1';
  void setDownloadAsCbz(bool v) {
    setOption('dl.asCbz', v ? '1' : '0');
    _changed();
  }

  bool get embedComicInfo => option('dl.comicInfo', '1') != '0';
  void setEmbedComicInfo(bool v) {
    setOption('dl.comicInfo', v ? '1' : '0');
    _changed();
  }

  String _xmlEscape(String input) => input
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  String buildComicInfoXml(JsonMap book, JsonMap ch, int pageCount) {
    final bookId = book['id'];
    final meta = bookId is int ? bookMeta(bookId) : const <String, dynamic>{};

    String pickBookField(String key) {
      final direct = book[key];
      if (direct is String && direct.isNotEmpty) return direct;
      final fromMeta = meta[key];
      return fromMeta is String ? fromMeta : '';
    }

    final series = (book['title'] as String?) ?? '';
    final title = (ch['name'] as String?) ?? '';
    Object? rawNumber = ch['number'];
    String translator = (ch['scanlator'] as String?) ?? '';
    if (ch['id'] is int && (rawNumber == null || translator.isEmpty)) {
      final chMeta = rows(
        'SELECT number, scanlator FROM chapter_meta WHERE chapter=?',
        [ch['id']],
      ).firstOrNull;
      if (chMeta != null) {
        rawNumber ??= chMeta['number'];
        if (translator.isEmpty && chMeta['scanlator'] is String) {
          translator = chMeta['scanlator'] as String;
        }
      }
    }
    String number = '';
    if (rawNumber is int) {
      number = rawNumber.toString();
    } else if (rawNumber is num) {
      if (rawNumber.isFinite) {
        number = rawNumber == rawNumber.truncateToDouble()
            ? rawNumber.toInt().toString()
            : rawNumber.toString();
      }
    } else if (rawNumber != null) {
      final text = rawNumber.toString().trim();
      final lower = text.toLowerCase();
      if (lower != 'nan' && lower != 'infinity' && lower != '-infinity') {
        number = text;
      }
    }

    final writer = pickBookField('author');
    final penciller = pickBookField('artist');
    final summary = pickBookField('description');
    final rawGenres = book['genres'] ?? meta['genres'];
    final genre = rawGenres is List
        ? rawGenres
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .join(', ')
        : rawGenres is String
            ? rawGenres.trim()
            : '';
    final safePageCount = pageCount < 0 ? 0 : pageCount;

    return '<?xml version="1.0" encoding="utf-8"?>\n'
        '<ComicInfo xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\n'
        '  <Title>${_xmlEscape(title)}</Title>\n'
        '  <Series>${_xmlEscape(series)}</Series>\n'
        '  <Number>${_xmlEscape(number)}</Number>\n'
        '  <Writer>${_xmlEscape(writer)}</Writer>\n'
        '  <Penciller>${_xmlEscape(penciller)}</Penciller>\n'
        '  <Summary>${_xmlEscape(summary)}</Summary>\n'
        '  <Genre>${_xmlEscape(genre)}</Genre>\n'
        '  <Translator>${_xmlEscape(translator)}</Translator>\n'
        '  <PageCount>$safePageCount</PageCount>\n'
        '</ComicInfo>\n';
  }

  Set<String> get filteredScanlators {
    final raw = option('reader.filteredScanlators');
    if (raw.isEmpty) return const <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>{};
      return decoded
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
    } catch (_) {
      return const <String>{};
    }
  }

  void setFilteredScanlators(Iterable<String> names) {
    final cleaned = names
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    setOption(
      'reader.filteredScanlators',
      cleaned.isEmpty ? '' : jsonEncode(cleaned),
    );
    _changed();
  }

  String get visibleBookIdsSql => hiddenCategoriesUnlocked
      ? 'SELECT id FROM books'
      : '''SELECT id FROM books WHERE id NOT IN (
           SELECT m.book FROM membership m JOIN category_meta cm ON cm.category=m.category
           WHERE cm.is_hidden!=0 AND m.book IS NOT NULL)''';

  bool isBookHidden(int id) =>
      !hiddenCategoriesUnlocked &&
      rows(
          'SELECT 1 FROM membership m JOIN category_meta cm ON cm.category=m.category WHERE m.book=? AND cm.is_hidden!=0 LIMIT 1',
          [id]).isNotEmpty;

  bool includedInUpdates(int id) {
    final cats = labels(id);
    return cats.isEmpty ||
        cats.any((name) => categoryMeta(name)['includeInUpdate'] != false);
  }

  List<JsonMap> get updateErrors {
    final records = _storedErrors;
    if (hiddenCategoriesUnlocked || records.isEmpty) return records;
    final hidden =
        rows('SELECT title FROM books WHERE id NOT IN ($visibleBookIdsSql)')
            .map((row) => row['title'])
            .toSet();
    return records
        .where((e) => e['bookId'] is int
            ? !isBookHidden(e['bookId'])
            : !hidden.contains(e['book']))
        .toList();
  }

  List<JsonMap> get _storedErrors {
    final raw = option('updates.errors');
    if (raw.isEmpty) return const <JsonMap>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <JsonMap>[];
      return decoded.whereType<Map>().map((e) => JsonMap.from(e)).toList();
    } catch (_) {
      return const <JsonMap>[];
    }
  }

  void recordUpdateError(String bookTitle, String message, {int? bookId}) {
    final current = List<JsonMap>.from(_storedErrors);
    current.insert(0, {
      'book': bookTitle,
      if (bookId != null) 'bookId': bookId,
      'message': message,
      'time': DateTime.now().toIso8601String(),
    });
    if (current.length > 100) {
      current.removeRange(100, current.length);
    }
    setOption('updates.errors', jsonEncode(current));
    _changed();
  }

  Future<void> retryUpdateError(JsonMap entry) async {
    final id = entry['bookId'];
    final matches = id is int
        ? rows('SELECT * FROM books WHERE id=? AND favorite=1', [id])
        : rows('SELECT * FROM books WHERE title=? AND favorite=1',
            [entry['book']]);
    if (matches.length != 1 || isBookHidden(matches.single['id'])) {
      throw StateError('无法唯一定位原作品，请在书架中手动刷新');
    }
    await add(matches.single);
    clearUpdateError(entry);
  }

  void clearUpdateError(JsonMap entry) {
    final id = entry['bookId'];
    final records = _storedErrors;
    records.removeWhere((e) =>
        e['time'] == entry['time'] &&
        e['book'] == entry['book'] &&
        e['bookId'] == id);
    setOption('updates.errors', jsonEncode(records));
    _changed();
  }

  void clearUpdateErrors() {
    setOption('updates.errors', '[]');
    _changed();
  }

  bool get notifyEnabled => option('ui.winNotify', '1') != '0';
  void setNotifyEnabled(bool v) {
    setOption('ui.winNotify', v ? '1' : '0');
    _changed();
  }

  Future<int> exportTachibk(String path, {bool? includeHidden}) =>
      host.writeBackup(
        path,
        snapshot(
          includeHidden: includeHidden ?? hiddenCategoriesUnlocked,
          includeUnfavorited: false,
        ),
      );

  List<DownloadTask> get downloadQueue {
    if (_downloadQueue.isEmpty || hiddenCategoriesUnlocked) {
      return List.unmodifiable(_downloadQueue);
    }
    final hidden = rows(
            'SELECT DISTINCT m.book FROM membership m JOIN category_meta cm ON cm.category=m.category WHERE cm.is_hidden!=0')
        .map((r) => r['book'])
        .toSet();
    return List.unmodifiable(
        _downloadQueue.where((task) => !hidden.contains(task.bookId)));
  }

  bool get downloadsPaused => _downloadsPaused;

  bool _enqueueSingle(JsonMap book, JsonMap ch) {
    if (book['source'] == 'local') return false;
    final int id = ch['id'] as int;
    if (_isOfflineComplete(ch['offline'] as String?)) return false;
    if (downloads.containsKey(id)) return false;
    final existing =
        _downloadQueue.where((t) => t.chapterId == id).firstOrNull;
    if (existing != null) {
      if (existing.status != 'failed') return false;
      _downloadQueue.remove(existing);
    }
    _cancelledDownloads.remove(id);
    _downloadQueue.add(DownloadTask(
      chapterId: id,
      bookId: book['id'] as int,
      bookTitle: (book['title'] as String?) ?? '',
      chapterName: (ch['name'] as String?) ?? '',
      status: _downloadsPaused ? 'paused' : 'queued',
    ));
    return true;
  }

  void enqueueDownload(JsonMap book, JsonMap ch) {
    enqueueChapters(book, [ch]);
  }

  int enqueueChapters(JsonMap book, Iterable<JsonMap> chapters,
      {int? limit}) {
    var added = 0;
    for (final ch in chapters) {
      if (_enqueueSingle(book, ch)) added++;
      if (limit != null && limit > 0 && added >= limit) break;
    }
    if (added == 0) return 0;
    _changed();
    if (!_downloadsPaused) unawaited(_drainDownloadQueue());
    return added;
  }

  int enqueueUnreadDownloads(int bookId, {int? limit}) =>
      enqueueBookDownloads(bookId, unreadOnly: true, limit: limit);

  int enqueueBookDownloads(int bookId, {bool unreadOnly = false, int? limit}) {
    final bookRow =
        rows('SELECT * FROM books WHERE id=?', [bookId]).firstOrNull;
    if (bookRow == null || bookRow['source'] == 'local') return 0;
    final candidates = chapters(bookId).where((ch) =>
        ch['active'] == 1 && (!unreadOnly || ch['finished'] != 1));
    return enqueueChapters(bookRow, candidates, limit: limit);
  }

  void pauseDownloads() {
    _downloadsPaused = true;
    for (final task in _downloadQueue) {
      if (task.status == 'queued') {
        task.status = 'paused';
      }
    }
    _changed();
  }

  void resumeDownloads() {
    _downloadsPaused = false;
    for (final task in _downloadQueue) {
      if (task.status == 'paused') {
        task.status = 'queued';
      }
    }
    _changed();
    unawaited(_drainDownloadQueue());
  }

  void cancelDownload(int chapterId) {
    _cancelledDownloads.add(chapterId);
    _downloadQueue.removeWhere(
      (t) => t.chapterId == chapterId && t.status != 'downloading',
    );
    _changed();
  }

  void retryFailedDownloads() {
    var changed = false;
    for (final task in _downloadQueue) {
      if (task.status == 'failed') {
        task.status = _downloadsPaused ? 'paused' : 'queued';
        task.error = null;
        task.progress = 0;
        _cancelledDownloads.remove(task.chapterId);
        changed = true;
      }
    }
    if (changed) _changed();
    if (!_downloadsPaused) {
      unawaited(_drainDownloadQueue());
    }
  }

  void clearDownloadQueue() {
    for (final task in _downloadQueue) {
      if (task.status != 'downloading') {
        _cancelledDownloads.add(task.chapterId);
      }
    }
    _downloadQueue.removeWhere((t) => t.status != 'downloading');
    _changed();
  }

  void reorderDownload(int chapterId, int delta) {
    if (delta == 0) return;
    final index = _downloadQueue.indexWhere((t) => t.chapterId == chapterId);
    if (index < 0) return;
    if (_downloadQueue[index].status == 'downloading') return;
    final minIndex =
        _downloadQueue.lastIndexWhere((t) => t.status == 'downloading') + 1;
    if (minIndex >= _downloadQueue.length) return;
    final target = (index + delta).clamp(minIndex, _downloadQueue.length - 1);
    if (target == index) return;
    final task = _downloadQueue.removeAt(index);
    _downloadQueue.insert(target, task);
    _changed();
  }

  void moveDownloadToEnd(int chapterId) {
    if (!downloadQueue.any((t) => t.chapterId == chapterId)) return;
    reorderDownload(chapterId, _downloadQueue.length);
  }

  void moveDownloadToTop(int chapterId) {
    final index = _downloadQueue.indexWhere((t) => t.chapterId == chapterId);
    if (index < 0) return;
    if (_downloadQueue[index].status == 'downloading') return;
    final minIndex =
        _downloadQueue.lastIndexWhere((t) => t.status == 'downloading') + 1;
    if (minIndex >= _downloadQueue.length || index <= minIndex) return;
    final task = _downloadQueue.removeAt(index);
    _downloadQueue.insert(minIndex, task);
    _changed();
  }

  void reorderDownloadVisible(int chapterId, int delta) {
    if (delta == 0) return;
    final visible = downloadQueue;
    final visibleIdx = visible.indexWhere((t) => t.chapterId == chapterId);
    if (visibleIdx < 0) return;
    final targetVisibleIdx = visibleIdx + (delta < 0 ? -1 : 1);
    if (targetVisibleIdx < 0 || targetVisibleIdx >= visible.length) return;
    final moving = visible[visibleIdx];
    final neighbor = visible[targetVisibleIdx];
    if (moving.status == 'downloading' || neighbor.status == 'downloading') {
      return;
    }
    final fromIndex =
        _downloadQueue.indexWhere((t) => t.chapterId == chapterId);
    final neighborIndex =
        _downloadQueue.indexWhere((t) => t.chapterId == neighbor.chapterId);
    if (fromIndex < 0 || neighborIndex < 0 || fromIndex == neighborIndex) {
      return;
    }
    final task = _downloadQueue.removeAt(fromIndex);
    _downloadQueue.insert(neighborIndex, task);
    _changed();
  }

  int rebuildDownloadAll() {
    final eligibleBooks = rows('''
      SELECT b.* FROM books b
      WHERE b.favorite=1 AND b.source!='local' AND b.id IN ($visibleBookIdsSql)
        AND (
          NOT EXISTS (SELECT 1 FROM membership m WHERE m.book=b.id)
          OR EXISTS (
            SELECT 1 FROM membership m
            LEFT JOIN category_meta cm ON cm.category=m.category
            WHERE m.book=b.id AND coalesce(cm.include_in_update, 1)=1
          )
        )
      ORDER BY b.id DESC
    ''');
    var added = 0;
    for (final bookRow in eligibleBooks) {
      final bookId = bookRow['id'] as int;
      for (final ch in chapters(bookId)) {
        if (ch['active'] != 1 || ((ch['finished'] as int?) ?? 0) != 0) {
          continue;
        }
        if (_enqueueSingle(bookRow, ch)) {
          added++;
        }
      }
    }
    if (added > 0) {
      _changed();
      if (!_downloadsPaused) {
        unawaited(_drainDownloadQueue());
      }
    }
    return added;
  }

  int get downloadConcurrency =>
      (int.tryParse(option('dl.concurrent')) ?? 1).clamp(1, 4);

  void setDownloadConcurrency(int limit) {
    setOption('dl.concurrent', limit.clamp(1, 4).toString());
    _changed();
    if (!_downloadsPaused) {
      unawaited(_drainDownloadQueue());
    }
    _pushWorkerDownloadLimits();
  }

  int get downloadImageThreads =>
      (int.tryParse(option('dl.imageThreads', '2')) ?? 2).clamp(1, 8);

  void setDownloadImageThreads(int count) {
    setOption('dl.imageThreads', count.clamp(1, 8).toString());
    _syncGlobalImageSemaphoreLimit();
    _changed();
    _pushWorkerDownloadLimits();
  }

  bool get labsDownloadEnabled => option('labs.download.enabled') == '1';

  void setLabsDownloadEnabled(bool value) {
    setOption('labs.download.enabled', value ? '1' : '0');
    _syncGlobalImageSemaphoreLimit();
    _changed();
    if (!_downloadsPaused) {
      unawaited(_drainDownloadQueue());
    }
    _pushWorkerDownloadLimits();
  }

  int get labsDownloadChapters =>
      (int.tryParse(option('labs.download.chapters', '4')) ?? 4).clamp(1, 12);

  void setLabsDownloadChapters(int value) {
    setOption('labs.download.chapters', value.clamp(1, 12).toString());
    _changed();
    if (!_downloadsPaused) {
      unawaited(_drainDownloadQueue());
    }
    _pushWorkerDownloadLimits();
  }

  int get labsDownloadImages =>
      (int.tryParse(option('labs.download.images', '16')) ?? 16).clamp(1, 128);

  void setLabsDownloadImages(int value) {
    setOption('labs.download.images', value.clamp(1, 128).toString());
    _syncGlobalImageSemaphoreLimit();
    _changed();
    _pushWorkerDownloadLimits();
  }

  // Legacy external_mdm settings remain usable until the user changes them.
  String get downloadMode => switch (option('dl.mode', 'builtin')) {
        'external_mdm' => 'external_mdm',
        'custom' when customDownloader != null => 'custom',
        _ => 'builtin',
      };
  CustomDownloader? get customDownloader {
    final saved = LabsConfig.instance.downloader;
    if (saved == null) return null;
    try {
      return CustomDownloader(saved.first, saved.skip(1).toList());
    } on FormatException {
      return null;
    }
  }

  MdmAdapter? get externalDownloader => !LabsConfig.instance.unlocked
      ? null
      : switch (downloadMode) {
          'external_mdm' => mdm,
          'custom' => customDownloader,
          _ => null,
        };
  Future<void> configureDownloader(CustomDownloader config) async {
    if (!config.installed) throw StateError('下载器文件不存在');
    await LabsConfig.instance
        .saveDownloader([config.program, ...config.arguments]);
    if (!_disposed) setDownloadMode('custom');
  }

  void setDownloadMode(String mode) {
    final normalized = mode == 'custom' && customDownloader != null
        ? 'custom'
        : mode == 'external_mdm'
            ? 'external_mdm'
            : 'builtin';
    setOption('dl.mode', normalized);
    if (!_downloadsPaused) unawaited(_drainDownloadQueue());
    _changed();
  }

  int get effectiveDownloadChapters {
    if (conservativeRequests) return 1;
    if (LabsConfig.instance.unlocked && labsDownloadEnabled) {
      return labsDownloadChapters;
    }
    return downloadConcurrency;
  }

  int get effectiveGlobalImageConcurrency {
    if (conservativeRequests) return 1;
    if (LabsConfig.instance.unlocked && labsDownloadEnabled) {
      return labsDownloadImages;
    }
    return downloadImageThreads;
  }

  JsonMap get downloadMetrics => {
        'activeChapters': _activeChapters,
        'peakChapters': _peakChapters,
        'activeImageRequests':
            _globalImageSemaphore.active + _activeStreamingImageRequests,
        'peakImageRequests': max(
          _globalImageSemaphore.peak,
          _peakStreamingImageRequests,
        ),
        'completedPages': _completedPages,
      };

  void _syncGlobalImageSemaphoreLimit() {
    _globalImageSemaphore.setMaxPermits(effectiveGlobalImageConcurrency);
  }

  void _pushWorkerDownloadLimits() {
    if (_disposed || !host.hasActiveWorker) return;
    unawaited(
      host
          .dlSetLimits(
            maxChapters: effectiveDownloadChapters,
            maxGlobalImages: effectiveGlobalImageConcurrency,
          )
          .catchError((_) => <String, dynamic>{}),
    );
  }

  int get chapterWorkerLimit =>
      externalDownloader?.installed == true && effectiveDownloadChapters > 4
          ? 4
          : effectiveDownloadChapters;

  Future<void> _drainDownloadQueue() async {
    while (!_downloadsPaused &&
        !_disposed &&
        _activeDownloadWorkers < chapterWorkerLimit &&
        _downloadQueue.any((t) => t.status == 'queued')) {
      _activeDownloadWorkers++;
      unawaited(_consumeDownloads());
    }
  }

  Future<void> _consumeDownloads() async {
    try {
      while (!_downloadsPaused &&
          !_disposed &&
          _activeDownloadWorkers <= chapterWorkerLimit) {
        final task =
            _downloadQueue.where((t) => t.status == 'queued').firstOrNull;
        if (task == null) break;
        final id = task.chapterId;
        if (_cancelledDownloads.remove(id)) {
          _downloadQueue.remove(task);
          _changed();
          continue;
        }
        final bookRow =
            rows('SELECT * FROM books WHERE id=?', [task.bookId]).firstOrNull;
        final chRow =
            rows('SELECT * FROM chapters WHERE id=?', [id]).firstOrNull;
        if (bookRow == null ||
            chRow == null ||
            bookRow['source'] == 'local' ||
            _isOfflineComplete(chRow['offline'] as String?)) {
          _downloadQueue.remove(task);
          _changed();
          continue;
        }
        task.status = 'downloading';
        task.progress = 0;
        task.error = null;
        _changed();
        try {
          await download(bookRow, chRow);
          _downloadQueue.remove(task);
        } on _DownloadCancelled {
          _downloadQueue.remove(task);
        } catch (e) {
          if (_cancelledDownloads.remove(id)) {
            _downloadQueue.remove(task);
          } else {
            task.status = 'failed';
            task.error = e.toString();
            final code = e is FileSystemException ? e.osError?.errorCode : null;
            if (code == 112 || code == 28 || code == 39) {
              pauseDownloads();
            }
          }
        } finally {
          _cancelledDownloads.remove(id);
          _changed();
        }
      }
    } finally {
      _activeDownloadWorkers--;
    }
  }

  static const _maxCoverCacheEntries = 256;
  static const _maxCoverCacheBytes = 48 * 1024 * 1024;
  static const _maxPageCacheEntries = 24;
  static const _maxPageCacheBytes = 64 * 1024 * 1024;
  static const _maxSingleCachedPageBytes = 16 * 1024 * 1024;
  final _inFlight = <String, Future<Uint8List>>{};
  final _coverCache = <String, Uint8List>{};
  int _coverCacheBytes = 0;
  final _pageCache = <String, Uint8List>{};
  int _pageCacheBytes = 0;
  String get _imageCacheDir => p.join(home.path, 'cache', 'images');
  String get _coverCacheDir => p.join(home.path, 'cache', 'covers');
  int get _now => DateTime.now().microsecondsSinceEpoch;
  bool _disposed = false;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Uint8List? _getCachedCover(String key) {
    final hit = _coverCache.remove(key);
    if (hit != null) {
      _coverCache[key] = hit;
    }
    return hit;
  }

  void _removeCachedCover(String key) {
    final removed = _coverCache.remove(key);
    if (removed != null) _coverCacheBytes -= removed.lengthInBytes;
  }

  void _clearCoverMemoryCache() {
    _coverCache.clear();
    _coverCacheBytes = 0;
  }

  void _putCachedCover(String key, Uint8List bytes) {
    final existing = _coverCache.remove(key);
    if (existing != null) _coverCacheBytes -= existing.lengthInBytes;
    _coverCache[key] = bytes;
    _coverCacheBytes += bytes.lengthInBytes;
    while (_coverCache.length > _maxCoverCacheEntries ||
        (_coverCacheBytes > _maxCoverCacheBytes && _coverCache.length > 1)) {
      final oldestKey = _coverCache.keys.first;
      final oldest = _coverCache.remove(oldestKey);
      if (oldest != null) _coverCacheBytes -= oldest.lengthInBytes;
    }
  }

  Uint8List? _getCachedPage(String key) {
    final hit = _pageCache.remove(key);
    if (hit != null) {
      _pageCache[key] = hit;
    }
    return hit;
  }

  void _clearPageMemoryCache() {
    _pageCache.clear();
    _pageCacheBytes = 0;
  }

  void _putCachedPage(String key, Uint8List bytes) {
    if (bytes.isEmpty || bytes.lengthInBytes > _maxSingleCachedPageBytes) {
      return;
    }
    final existing = _pageCache.remove(key);
    if (existing != null) _pageCacheBytes -= existing.lengthInBytes;
    _pageCache[key] = bytes;
    _pageCacheBytes += bytes.lengthInBytes;
    while (_pageCache.length > _maxPageCacheEntries ||
        (_pageCacheBytes > _maxPageCacheBytes && _pageCache.length > 1)) {
      final oldestKey = _pageCache.keys.first;
      final oldest = _pageCache.remove(oldestKey);
      if (oldest != null) _pageCacheBytes -= oldest.lengthInBytes;
    }
  }

  Future<String?> _writeCacheFileAtomically(
      String dirPath, String fileName, Uint8List bytes,
      {bool durable = true}) async {
    File? tmpFile;
    try {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final targetPath = p.join(dirPath, fileName);
      tmpFile = File(
        '$targetPath.${DateTime.now().microsecondsSinceEpoch}.${Random().nextInt(1 << 32)}.tmp',
      );
      await tmpFile.writeAsBytes(bytes, flush: durable);
      try {
        await tmpFile.rename(targetPath);
        return targetPath;
      } catch (_) {
        try {
          if (tmpFile.existsSync()) await tmpFile.delete();
        } catch (_) {}
        final existing = File(targetPath);
        if (existing.existsSync() && existing.lengthSync() > 0) {
          return targetPath;
        }
        return null;
      }
    } catch (_) {
      if (tmpFile != null) {
        try {
          if (tmpFile.existsSync()) await tmpFile.delete();
        } catch (_) {}
      }
      return null;
    }
  }

  String _onlineImageKey(JsonMap book, JsonMap ch, JsonMap page, int index) =>
      sha256
          .convert(
              utf8.encode(jsonEncode([book['source'], ch['id'], index, page])))
          .toString();

  String _localArchiveImageKey(String archivePath, String entryName) => sha256
      .convert(utf8.encode(jsonEncode(['local', archivePath, entryName])))
      .toString();

  List<JsonMap> rows(String sql, [List<Object?> args = const []]) =>
      db.select(sql, args).map((r) => JsonMap.from(r)).toList();

  T _transaction<T>(T Function() work) {
    db.execute('BEGIN IMMEDIATE');
    late T result;
    try {
      result = work();
      db.execute('COMMIT');
    } catch (_) {
      try {
        db.execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    }
    if (!_disposed) {
      try {
        notifyListeners();
      } catch (e, st) {
        LogManager.addLog(
          LogLevel.error,
          'EmbeddedLibrary',
          'notifyListeners failed after commit: $e\n$st',
        );
      }
    }
    return result;
  }

  String _canonicalPath(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } catch (_) {
      return p.normalize(p.absolute(path));
    }
  }

  bool _isManagedOfflineDir(String path) {
    if (path.isEmpty) return false;
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return false;
      }
      final resolved = _canonicalPath(path);
      if (!p.basename(resolved).startsWith('chapter-')) return false;
      final roots = <String>[
        p.join(home.path, 'offline'),
        if (customDownloadDir.trim().isNotEmpty) customDownloadDir.trim(),
      ];
      for (final root in roots) {
        if (p.equals(_canonicalPath(root), p.dirname(resolved))) {
          return true;
        }
      }
      final parent = _normalizedFsPath(p.dirname(resolved));
      return option('dl.previous.${sha256.convert(utf8.encode(parent))}') ==
          '1';
    } catch (_) {
      return false;
    }
  }

  Directory _chapterParent(JsonMap book, JsonMap ch) {
    final root = _offlineRootDir();
    final template = downloadTemplate?.call().trim() ?? '';
    if (template.isEmpty) return root;
    final scanlator = (ch['scanlator'] ?? '').toString().trim();
    final values = <String, Object?>{
      'source': rows('SELECT name FROM sources WHERE id=?', [book['source']])
              .firstOrNull?['name'] ??
          book['source'],
      'sourceId': book['source'],
      'manga': book['title'],
      'mangaId': book['id'],
      'author': bookMeta(book['id'])['author'],
      'chapter': ch['name'],
      'chapterId': ch['id'],
      'chapterNumber': ch['number'],
      'scanlator': scanlator,
      'scanlatorPrefix': scanlator.isEmpty ? '' : '${scanlator}_',
    };
    final rawParts = template
        .replaceAll('\\', '/')
        .split('/')
        .map((part) => part.replaceAllMapped(
            RegExp(r'\{(\w+)\}'), (m) => values[m[1]]?.toString() ?? ''))
        .toList();
    final rawNonEmpty = rawParts
        .map((part) => _sanitizeExportName(part, fallback: '', maxLength: 52))
        .where((s) => s.isNotEmpty)
        .toList();
    if (rawNonEmpty.isEmpty) return root;
    if (rawNonEmpty.length > 8) throw const FormatException('下载路径模板层级过多');
    final base = _canonicalPath(root.path);
    final segments = <String>[];
    if (Platform.isWindows) {
      // Reserve space for chapter stage dir and leaf filenames under MAX_PATH (260).
      var remainingBudget = 240 - base.length - 40;
      for (final part in rawParts) {
        final avail = remainingBudget - 1;
        if (avail <= 0) break;
        var maxLen = avail < 52 ? avail : 52;
        var sanitized =
            _sanitizeExportName(part, fallback: '', maxLength: maxLen);
        while (sanitized.length > maxLen && maxLen > 0) {
          maxLen--;
          sanitized =
              _sanitizeExportName(part, fallback: '', maxLength: maxLen);
        }
        if (sanitized.isEmpty) continue;
        segments.add(sanitized);
        remainingBudget -= sanitized.length + 1;
      }
      if (segments.isEmpty) return root;
    } else {
      segments.addAll(rawNonEmpty);
    }
    var current = root;
    for (final name in segments) {
      final child = Directory(p.join(current.path, name));
      if (FileSystemEntity.typeSync(child.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw StateError('下载路径中包含链接，已停止下载');
      }
      child.createSync();
      if (!p.isWithin(base, child.resolveSymbolicLinksSync())) {
        throw StateError('下载目录超出指定范围');
      }
      current = child;
    }
    final parent = _normalizedFsPath(current.resolveSymbolicLinksSync());
    setOption('dl.previous.${sha256.convert(utf8.encode(parent))}', '1');
    return current;
  }

  Directory _offlineRootDir() {
    final custom = customDownloadDir.trim();
    if (custom.isNotEmpty) {
      try {
        final customDir = Directory(custom);
        if (!customDir.existsSync()) {
          customDir.createSync(recursive: true);
        }
        if (customDir.existsSync()) {
          return customDir;
        }
      } catch (e) {
        LogManager.addLog(
          LogLevel.warning,
          'Library',
          '自定义下载目录不可用，已回退到默认目录 ($custom): $e',
        );
      }
    }
    return Directory(p.join(home.path, 'offline'))..createSync(recursive: true);
  }

  String? _resolveOfflineDir(String? offline) {
    if (offline == null || offline.isEmpty) return null;
    if (_isManagedOfflineDir(offline)) return offline;
    final baseName = p.basename(offline);
    final custom = customDownloadDir.trim();
    if (custom.isNotEmpty) {
      final customRelocated = p.join(custom, baseName);
      if (_isManagedOfflineDir(customRelocated)) return customRelocated;
    }
    final relocated = p.join(home.path, 'offline', baseName);
    return _isManagedOfflineDir(relocated) ? relocated : null;
  }

  Directory? offlineDirectory(int chapterId) {
    final entry = rows(
        'SELECT offline FROM chapters WHERE id=? AND book IN ($visibleBookIdsSql)',
        [chapterId]).firstOrNull;
    final dir = _resolveOfflineDir(entry?['offline'] as String?);
    return dir == null ? null : Directory(dir);
  }

  Directory? downloadedBookDirectory(int bookId) {
    final entries = rows(
        'SELECT offline FROM chapters WHERE book=? AND offline IS NOT NULL '
        'AND book IN ($visibleBookIdsSql) ORDER BY active DESC, ordinal, id',
        [bookId]);
    for (final entry in entries) {
      final dir = _resolveOfflineDir(entry['offline'] as String?);
      if (dir != null && _readValidOfflineCount(dir) != null) {
        return Directory(dir);
      }
    }
    for (final entry in entries) {
      final dir = _resolveOfflineDir(entry['offline'] as String?);
      if (dir != null) return Directory(dir);
    }
    return null;
  }

  int? _readValidOfflineCount(String dir) {
    final cbz = p.join(dir, 'chapter.cbz');
    if (File(cbz).existsSync()) {
      try {
        final pages = _localPages(cbz);
        return pages.isEmpty ? null : pages.length;
      } catch (_) {
        return null;
      }
    }
    final indexFile = File(p.join(dir, 'index.json'));
    if (!indexFile.existsSync()) return null;
    try {
      final decoded = jsonDecode(indexFile.readAsStringSync());
      if (decoded is! int || decoded < 1) return null;
      for (var i = 0; i < decoded; i++) {
        final img = File(p.join(dir, '$i.img'));
        if (!img.existsSync() || img.lengthSync() < 1) return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  bool _isOfflineComplete(String? offline) {
    final dir = _resolveOfflineDir(offline);
    return dir != null && _readValidOfflineCount(dir) != null;
  }

  static final _offlineArtifactName = RegExp(
    r'^(?:\d+\.img|index\.json(?:\.tmp)?|ComicInfo\.xml|chapter\.cbz(?:\.tmp)?)$',
  );

  static const _pendingMarker = '.yomihime-pending';

  void _registerStage(Directory dir) {
    final token = _secureStageToken();
    final canonical = dir.resolveSymbolicLinksSync();
    File(p.join(canonical, _pendingMarker))
        .writeAsStringSync(token, flush: true);
    db.execute(
        'INSERT INTO pending_downloads(path,token,created) VALUES(?,?,?)',
        [canonical, token, DateTime.now().millisecondsSinceEpoch]);
  }

  String _secureStageToken() {
    final random = Random.secure();
    return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
  }

  // Do not enumerate download roots. Both this library's journal and the
  // matching marker are required before removing any expired staging files.
  void _sweepOrphanedStagingDirsSync() {
    final cutoff =
        DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch;
    final expired = rows(
        'SELECT path,token FROM pending_downloads WHERE created<?', [cutoff]);
    if (expired.isEmpty) return;
    final referenced =
        rows('SELECT offline FROM chapters WHERE offline IS NOT NULL')
            .map((row) =>
                _normalizedFsPath(_canonicalPath(row['offline'] as String)))
            .toSet();
    for (final row in expired) {
      final path = row['path'] as String;
      final dir = Directory(path);
      try {
        if (dir.existsSync()) {
          if (!_isManagedOfflineDir(path) ||
              !p.equals(dir.resolveSymbolicLinksSync(), path) ||
              referenced.contains(_normalizedFsPath(path))) {
            continue;
          }
          final marker = File(p.join(path, _pendingMarker));
          if (FileSystemEntity.typeSync(marker.path, followLinks: false) !=
                  FileSystemEntityType.file ||
              marker.lengthSync() != 32 ||
              marker.readAsStringSync() != row['token']) {
            continue;
          }
          final files = dir.listSync(followLinks: false);
          if (files.any((e) =>
              e is! File ||
              (e.path != marker.path &&
                  !_offlineArtifactName.hasMatch(p.basename(e.path))))) {
            continue;
          }
          for (final file in files) {
            if (file.path != marker.path) file.deleteSync();
          }
          marker.deleteSync();
          dir.deleteSync();
        }
        db.execute('DELETE FROM pending_downloads WHERE path=?', [path]);
      } on FileSystemException {
        // Leave locked files untouched until a later startup.
      }
    }
  }

  // Never sweep a shared download root. A chapter- prefix is not proof
  // of ownership. Only remove recognized payloads of a detached chapter.
  Future<void> _removeDetachedDownload(String dir) async {
    if (!_isManagedOfflineDir(dir)) return;
    if (rows('SELECT 1 FROM chapters WHERE offline=? LIMIT 1', [dir])
        .isNotEmpty) {
      return;
    }
    final folder = Directory(dir);
    try {
      final files = folder.listSync(followLinks: false);
      if (files.any((f) =>
          f is! File || !_offlineArtifactName.hasMatch(p.basename(f.path)))) {
        return;
      }
      for (final file in files) {
        await file.delete();
      }
      await folder.delete();
    } on FileSystemException {
      // A reader may still hold the file on Windows.
    }
  }

  List<JsonMap> get books =>
      rows('SELECT * FROM books WHERE favorite=1 ORDER BY id DESC');
  List<JsonMap> get sources => rows('SELECT * FROM sources ORDER BY name');
  JsonMap pluginMeta(String jar) {
    final raw = option('plugin.meta.$jar');
    if (raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is JsonMap ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  List<JsonMap> get plugins {
    final rawPlugins = rows('''
      SELECT p.jar, p.label, p.runtime, pk.pkg AS pkg_id, pk.code AS pkg_code, pk.repo AS pkg_repo
      FROM plugins p
      LEFT JOIN packages pk ON pk.jar = p.jar
      ORDER BY p.runtime DESC, p.label
    ''');
    final metaByJar = <String, JsonMap>{};
    for (final row in rows(
        "SELECT key, value FROM options WHERE substr(key, 1, 12) = 'plugin.meta.'")) {
      final key = (row['key'] as String?) ?? '';
      final raw = (row['value'] as String?) ?? '';
      if (!key.startsWith('plugin.meta.') || raw.isEmpty) continue;
      final jar = key.substring('plugin.meta.'.length);
      try {
        final decoded = jsonDecode(raw);
        if (decoded is JsonMap) metaByJar[jar] = decoded;
      } catch (_) {}
    }
    final sourceLangsByJar = <String, Set<String>>{};
    for (final s in rows('SELECT jar, lang FROM sources')) {
      final jar = (s['jar'] as String?) ?? '';
      final lang = ((s['lang'] as String?) ?? '').trim();
      if (jar.isNotEmpty && lang.isNotEmpty) {
        (sourceLangsByJar[jar] ??= <String>{}).add(lang);
      }
    }
    return rawPlugins.map((row) {
      final jar = (row['jar'] as String?) ?? '';
      final meta = metaByJar[jar] ?? const <String, dynamic>{};
      final metaName = _cleanExtensionName((meta['name'] ?? '').toString());
      final label = (row['label'] as String?) ?? '';
      final name = metaName.isNotEmpty
          ? metaName
          : _cleanExtensionName(label).isNotEmpty
              ? _cleanExtensionName(label)
              : label;
      final pkg = ((meta['pkg'] ?? row['pkg_id']) ?? '').toString().trim();
      final rawCode = meta['code'] ?? row['pkg_code'];
      final code = rawCode is int
          ? rawCode
          : (rawCode is num && rawCode.isFinite ? rawCode.toInt() : 0);
      final metaLang = (meta['lang'] ?? '').toString().trim();
      final fallbackLangs = sourceLangsByJar[jar];
      final lang = metaLang.isNotEmpty
          ? metaLang
          : (fallbackLangs != null && fallbackLangs.isNotEmpty
              ? (fallbackLangs.toList()..sort()).join(', ')
              : '');
      final version = (meta['version'] ?? '').toString().trim();
      final iconPath = (meta['iconPath'] ?? '').toString().trim();
      final iconUrl = (meta['iconUrl'] ?? '').toString().trim();
      final nsfw = meta['nsfw'] == true || meta['nsfw'] == 1;
      return <String, dynamic>{
        'jar': jar,
        'label': label,
        'runtime': row['runtime'],
        'name': name,
        'pkg': pkg,
        'repo': (row['pkg_repo'] ?? '').toString().trim(),
        'version': version,
        'code': code,
        'lang': lang,
        'nsfw': nsfw,
        'iconPath': iconPath,
        'iconUrl': iconUrl,
      };
    }).toList();
  }

  List<JsonMap> chapters(int book) => rows('''
    SELECT c.*, m.number, coalesce(m.scanlator,'') AS scanlator, coalesce(m.uploaded,0) AS uploaded
    FROM chapters c
    LEFT JOIN chapter_meta m ON m.chapter=c.id
    WHERE c.book=? AND (c.active=1 OR c.offline IS NOT NULL)
    ORDER BY c.ordinal, c.id
  ''', [book]);
  JsonMap book(int id) => rows('SELECT * FROM books WHERE id=?', [id]).single;
  List<String> bookGenres(Object? rawGenres) {
    List<String> genres = <String>[];
    if (rawGenres is String && rawGenres.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawGenres);
        if (decoded is List) {
          genres = decoded
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }
    return genres;
  }

  JsonMap bookMeta(int bookId) {
    final row = rows(
      'SELECT author, artist, description, genres, status, note FROM book_meta WHERE book=?',
      [bookId],
    ).firstOrNull;
    if (row == null) {
      return {
        'author': '',
        'artist': '',
        'description': '',
        'genres': <String>[],
        'status': 0,
        'note': '',
      };
    }
    final genres = bookGenres(row['genres']);
    return {
      'author': (row['author'] as String?) ?? '',
      'artist': (row['artist'] as String?) ?? '',
      'description': (row['description'] as String?) ?? '',
      'genres': genres,
      'status': (row['status'] as int?) ?? 0,
      'note': (row['note'] as String?) ?? '',
    };
  }

  void setBookNote(int bookId, String note) => _transaction(() {
        db.execute(
            '''INSERT INTO book_meta(book,note) VALUES(?,?)
               ON CONFLICT(book) DO UPDATE SET note=excluded.note''',
            [bookId, note]);
      });

  Future<JsonMap> fetchDetails(JsonMap book) async {
    final int id = book['id'] as int;
    final String source = (book['source'] as String?) ?? '';
    if (source == 'local') return bookMeta(id);
    final String url = (book['url'] as String?) ?? '';
    final String title = (book['title'] as String?) ?? '';
    final raw = await _call(
      source,
      {'op': 'details', 'url': url, 'title': title},
    ) as JsonMap;
    final author = (raw['author'] as String?) ?? '';
    final artist = (raw['artist'] as String?) ?? '';
    final description = (raw['description'] as String?) ?? '';
    final rawGenres = raw['genres'];
    final genres = rawGenres is List
        ? rawGenres
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList()
        : rawGenres is String
            ? rawGenres
                .split(',')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : <String>[];
    final rawStatus = raw['status'];
    final status = rawStatus is int
        ? rawStatus
        : rawStatus is num
            ? rawStatus.toInt()
            : 0;
    final nextTitle = (raw['title'] as String?)?.trim() ?? '';
    final nextCover = (raw['cover'] as String?)?.trim() ?? '';
    _transaction(() {
      db.execute(
          '''INSERT INTO book_meta(book,author,artist,description,genres,status)
             VALUES(?,?,?,?,?,?)
             ON CONFLICT(book) DO UPDATE SET
               author=excluded.author,
               artist=excluded.artist,
               description=excluded.description,
               genres=excluded.genres,
               status=excluded.status''',
          [id, author, artist, description, jsonEncode(genres), status]);
      if (nextTitle.isNotEmpty) {
        db.execute('UPDATE books SET title=? WHERE id=?', [nextTitle, id]);
      }
      if (nextCover.isNotEmpty) {
        db.execute('UPDATE books SET cover=? WHERE id=?', [nextCover, id]);
      }
    });
    return bookMeta(id);
  }

  ({String whereClause, List<Object?> args}) _recentWhere({
    required bool history,
    required bool offline,
    required bool deduplicateBooks,
    required String query,
    required bool unfinishedOnly,
    required bool startedOnly,
    required bool notInLibraryOnly,
    required bool unreadOnly,
    required bool bookmarkedOnly,
    required bool offlineOnly,
    required Iterable<String> excludedScanlators,
  }) {
    final conditions = <String>['c.book IN ($visibleBookIdsSql)'];
    final args = <Object?>[];
    if (offline) {
      conditions.add('c.offline IS NOT NULL');
    } else if (history) {
      conditions.add('c.visited>0');
    } else {
      conditions.add('b.favorite=1 AND c.active=1');
    }
    if (history && !offline && deduplicateBooks) {
      conditions.add('''NOT EXISTS (
        SELECT 1 FROM chapters c2
        WHERE c2.book=c.book AND c2.visited>0
          AND (c2.visited>c.visited OR (c2.visited=c.visited AND c2.id>c.id))
      )''');
    }
    final q = query.trim().toLowerCase();
    if (q.isNotEmpty) {
      final escaped = q
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      final pattern = '%$escaped%';
      conditions.add(
          "(lower(b.title) LIKE ? ESCAPE '\\' OR lower(c.name) LIKE ? ESCAPE '\\')");
      args.add(pattern);
      args.add(pattern);
    }
    if (startedOnly) {
      conditions.add('(c.finished=1 OR c.visited>0 OR c.page>1)');
    }
    if (unfinishedOnly) {
      conditions.add('c.finished!=1');
    }
    if (notInLibraryOnly) {
      conditions.add('b.favorite!=1');
    }
    if (unreadOnly) {
      if (history) {
        conditions.add('''EXISTS (
          SELECT 1 FROM chapters cu
          WHERE cu.book=c.book AND (cu.active=1 OR cu.offline IS NOT NULL) AND cu.finished!=1
        )''');
      } else {
        conditions.add('c.finished!=1');
      }
    }
    if (bookmarkedOnly) {
      conditions.add('c.bookmark=1');
    }
    if (offlineOnly) {
      conditions.add('c.offline IS NOT NULL');
    }
    final excluded = excludedScanlators
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    if (excluded.isNotEmpty) {
      final placeholders = List.filled(excluded.length, '?').join(',');
      conditions.add(
        "NOT EXISTS (SELECT 1 FROM chapter_meta cmx WHERE cmx.chapter=c.id AND lower(trim(coalesce(cmx.scanlator,''))) IN ($placeholders))",
      );
      args.addAll(excluded);
    }
    return (whereClause: conditions.join(' AND '), args: args);
  }

  List<JsonMap> recent({
    bool history = false,
    bool offline = false,
    bool deduplicateBooks = false,
    String query = '',
    bool unfinishedOnly = false,
    bool startedOnly = false,
    bool notInLibraryOnly = false,
    bool unreadOnly = false,
    bool bookmarkedOnly = false,
    bool offlineOnly = false,
    Iterable<String> excludedScanlators = const [],
    int limit = 0,
    int offset = 0,
  }) {
    final filter = _recentWhere(
      history: history,
      offline: offline,
      deduplicateBooks: deduplicateBooks,
      query: query,
      unfinishedOnly: unfinishedOnly,
      startedOnly: startedOnly,
      notInLibraryOnly: notInLibraryOnly,
      unreadOnly: unreadOnly,
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
    );
    final args = List<Object?>.from(filter.args);
    final safeOffset = offset < 0 ? 0 : offset;
    final pagination = StringBuffer();
    if (limit > 0) {
      pagination.write(' LIMIT ?');
      args.add(limit);
      if (safeOffset > 0) {
        pagination.write(' OFFSET ?');
        args.add(safeOffset);
      }
    } else if (safeOffset > 0) {
      pagination.write(' LIMIT -1 OFFSET ?');
      args.add(safeOffset);
    }
    return rows('''
      SELECT c.*, b.title, b.favorite, b.source, b.url AS book_url, b.cover, coalesce(cm.scanlator,'') AS scanlator
      FROM chapters c
      JOIN books b ON c.book=b.id
      LEFT JOIN chapter_meta cm ON cm.chapter=c.id
      WHERE ${filter.whereClause}
      ORDER BY ${history ? 'c.visited' : 'c.added'} DESC, c.id DESC$pagination
    ''', args);
  }

  int recentCount({
    bool history = false,
    bool offline = false,
    bool deduplicateBooks = false,
    String query = '',
    bool unfinishedOnly = false,
    bool startedOnly = false,
    bool notInLibraryOnly = false,
    bool unreadOnly = false,
    bool bookmarkedOnly = false,
    bool offlineOnly = false,
    Iterable<String> excludedScanlators = const [],
  }) {
    final filter = _recentWhere(
      history: history,
      offline: offline,
      deduplicateBooks: deduplicateBooks,
      query: query,
      unfinishedOnly: unfinishedOnly,
      startedOnly: startedOnly,
      notInLibraryOnly: notInLibraryOnly,
      unreadOnly: unreadOnly,
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
    );
    final row = rows('''
      SELECT COUNT(*) AS cnt
      FROM chapters c
      JOIN books b ON c.book=b.id
      WHERE ${filter.whereClause}
    ''', filter.args).firstOrNull;
    return (row?['cnt'] as int?) ?? 0;
  }

  void _purgeNativeHistorySync({Iterable<String>? targets}) {
    final targetList = targets?.toSet().toList();
    unawaited(_purgeNativeHistoryAsync(targets: targetList));
  }

  Future<void> _purgeNativeHistoryAsync({List<String>? targets}) async {
    String? dbPath;
    try {
      final dataPath = App.dataPath;
      if (dataPath.isNotEmpty) {
        dbPath = '$dataPath/history.db';
      }
    } catch (e, st) {
      LogManager.addLog(
        LogLevel.error,
        'EmbeddedLibrary',
        'Failed to resolve history.db path: $e\n$st',
      );
      return;
    }
    if (dbPath == null) return;
    final file = File(dbPath);
    if (await file.exists()) {
      try {
        await DatabaseGateway.instance.isolateOp(dbPath, (historyDb) {
          final hasTable = historyDb
              .select(
                "SELECT 1 FROM sqlite_master WHERE type='table' AND name='history';",
              )
              .isNotEmpty;
          if (!hasTable) return;
          if (targets == null) {
            historyDb.execute(
                "DELETE FROM history WHERE substr(target, 1, 7) = 'native-'");
          } else if (targets.isNotEmpty) {
            historyDb.execute('BEGIN IMMEDIATE');
            try {
              const chunkSize = 400;
              for (var i = 0; i < targets.length; i += chunkSize) {
                final end = i + chunkSize < targets.length
                    ? i + chunkSize
                    : targets.length;
                final chunk = targets.sublist(i, end);
                final placeholders = List.filled(chunk.length, '?').join(',');
                historyDb.execute(
                  'DELETE FROM history WHERE target IN ($placeholders)',
                  chunk,
                );
              }
              historyDb.execute('COMMIT');
            } catch (_) {
              try {
                historyDb.execute('ROLLBACK');
              } catch (_) {}
              rethrow;
            }
          }
        });
      } catch (e, st) {
        LogManager.addLog(
          LogLevel.error,
          'EmbeddedLibrary',
          'Failed to purge native history: $e\n$st',
        );
      }
    }
    try {
      final manager = HistoryManager.cache;
      if (manager != null) {
        await manager.updateCache();
        await manager.syncOhosWidgetHistory();
      }
    } catch (e, st) {
      LogManager.addLog(
        LogLevel.error,
        'EmbeddedLibrary',
        'Failed to refresh history cache/widget after purge: $e\n$st',
      );
    }
  }

  void clearHistory({int? bookId, int? chapterId, Iterable<int>? bookIds}) {
    final now = _now;
    List<String>? targetsToPurge;
    var purgeAllNative = false;
    _transaction(() {
      if (chapterId != null) {
        final row = rows('SELECT book FROM chapters WHERE id=?', [chapterId])
            .firstOrNull;
        db.execute('UPDATE chapters SET visited=0 WHERE id=?', [chapterId]);
        db.execute(
          '''INSERT INTO chapter_meta(chapter,history_cleared) VALUES(?,?)
             ON CONFLICT(chapter) DO UPDATE SET history_cleared=max(history_cleared,excluded.history_cleared)''',
          [chapterId, now],
        );
        if (row != null && row['book'] is int) {
          final bId = row['book'] as int;
          final remaining = rows(
            'SELECT 1 FROM chapters WHERE book=? AND visited>0 LIMIT 1',
            [bId],
          );
          if (remaining.isEmpty) {
            targetsToPurge = ['native-$bId'];
          }
        }
      } else if (bookId != null || bookIds != null) {
        final ids = <int>{
          if (bookId != null) bookId,
          ...?bookIds,
        };
        if (ids.isEmpty) return;
        targetsToPurge = <String>[];
        for (final id in ids) {
          final bRow = rows(
            'SELECT source, url FROM books WHERE id=?',
            [id],
          ).firstOrNull;
          if (bRow != null) {
            final source = bRow['source'] as String? ?? '';
            final url = bRow['url'] as String? ?? '';
            if (source.isNotEmpty && url.isNotEmpty) {
              setOption('history.cleared.$source::$url', '$now');
            }
          }
          db.execute('UPDATE chapters SET visited=0 WHERE book=?', [id]);
          targetsToPurge!.add('native-$id');
        }
      } else {
        final hasHiddenBooks = !hiddenCategoriesUnlocked &&
            rows(
              'SELECT 1 FROM membership m JOIN category_meta cm ON cm.category=m.category WHERE cm.is_hidden!=0 AND m.book IS NOT NULL LIMIT 1',
            ).isNotEmpty;
        if (!hasHiddenBooks) {
          setOption('history.clearedAt', '$now');
          db.execute(
              'UPDATE chapters SET visited=0 WHERE visited>0 AND book IN ($visibleBookIdsSql)');
          purgeAllNative = true;
        } else {
          final visibleBooks = rows(
            'SELECT id, source, url FROM books WHERE id IN ($visibleBookIdsSql)',
          );
          targetsToPurge = <String>[];
          for (final bRow in visibleBooks) {
            final id = bRow['id'] as int;
            final source = bRow['source'] as String? ?? '';
            final url = bRow['url'] as String? ?? '';
            if (source.isNotEmpty && url.isNotEmpty) {
              setOption('history.cleared.$source::$url', '$now');
            }
            targetsToPurge!.add('native-$id');
          }
          db.execute(
              'UPDATE chapters SET visited=0 WHERE visited>0 AND book IN ($visibleBookIdsSql)');
        }
      }
    });
    if (purgeAllNative) {
      _purgeNativeHistorySync();
    } else if (targetsToPurge != null && targetsToPurge!.isNotEmpty) {
      _purgeNativeHistorySync(targets: targetsToPurge);
    }
  }

  void clearBookHistories(Iterable<int> ids) {
    final visible = ids.toSet().where((id) => !isBookHidden(id)).toList();
    if (visible.isEmpty) return;
    clearHistory(bookIds: visible);
  }

  void favorite(int id, bool value) => batchFavorite([id], value);
  void _assignDefaultCategory(int id) {
    final name = defaultCategory;
    if (name.isEmpty || !categories.contains(name) || labels(id).isNotEmpty) {
      return;
    }
    db.execute('INSERT OR IGNORE INTO membership(book,category) VALUES(?,?)',
        [id, name]);
  }

  void batchFavorite(Iterable<int> bookIds, bool value) {
    final ids = bookIds.toSet().toList();
    if (ids.isEmpty) return;
    final fav = value ? 1 : 0;
    final unfav = value ? 0 : 1;
    final now = _now;
    _transaction(() {
      for (final id in ids) {
        if (value &&
            rows('SELECT id FROM books WHERE id=? AND favorite=0', [id])
                .isNotEmpty) {
          _assignDefaultCategory(id);
        }
        db.execute(
            'UPDATE books SET favorite=?, unfavorited=?, favorite_updated=? WHERE id=?',
            [fav, unfav, now, id]);
      }
    });
  }

  void batchAssignCategory(
      Iterable<int> bookIds, String category, bool assign) {
    final name = category.trim();
    final ids = bookIds.toSet().toList();
    if (name.isEmpty || ids.isEmpty) return;
    _transaction(() {
      if (assign) {
        db.execute('INSERT OR IGNORE INTO categories(name) VALUES(?)', [name]);
        for (final id in ids) {
          db.execute(
              'INSERT OR IGNORE INTO membership(book,category) VALUES(?,?)',
              [id, name]);
        }
      } else {
        for (final id in ids) {
          db.execute(
              'DELETE FROM membership WHERE book=? AND category=?', [id, name]);
        }
      }
    });
  }

  Future<void> _syncFinished(Iterable<int> ids, {required bool manual}) async {
    if (_disposed || shouldSyncProgress?.call(manual) != true) return;
    final books = <int>{};
    for (final id in ids) {
      final b = rows(
          'SELECT book FROM chapters WHERE id=? AND book IN ($visibleBookIdsSql)',
          [id]).firstOrNull?['book'];
      if (b is int) books.add(b);
    }
    for (final id in books) {
      for (final svc in kTrackerServices) {
        if (_disposed ||
            shouldSyncProgress?.call(manual) != true ||
            isBookHidden(id)) {
          return;
        }
        try {
          final binding = serviceTrack(id, svc);
          if (binding == null ||
              completed(id) <= (binding['synced'] as int? ?? 0)) {
            continue;
          }
          await pushServiceTrack(id, svc);
        } catch (_) {
          if (!_disposed) {
            setOption('taskStatus', '${trackerLabel(svc)} 进度同步失败，请检查账号设置');
          }
        }
      }
    }
  }

  void markChaptersRead(Iterable<int> chapterIds, bool read) {
    final ids = chapterIds.toSet().toList();
    if (ids.isEmpty) return;
    _transaction(() {
      final now = _now;
      final finished = read ? 1 : 0;
      for (final id in ids) {
        db.execute('UPDATE chapters SET finished=? WHERE id=?', [finished, id]);
        db.execute(
            '''INSERT INTO chapter_meta(chapter,status_updated) VALUES(?,?)
               ON CONFLICT(chapter) DO UPDATE SET status_updated=excluded.status_updated''',
            [id, now]);
      }
    });
    if (read) {
      unawaited(_syncFinished(ids, manual: true));
      if (option('dl.deleteManual') == '1') {
        for (final id in ids) {
          scheduleAutoDeleteIfEligible(id, manual: true);
        }
      }
    }
  }

  void markChaptersBelow(int bookId, int chapterId, bool read) {
    final list = chapters(bookId);
    final target = list.where((c) => c['id'] == chapterId).firstOrNull;
    if (target == null) return;
    final targetOrdinal = target['ordinal'] as int;
    final targetIds = list
        .where((c) => (c['ordinal'] as int) <= targetOrdinal)
        .map((c) => c['id'] as int);
    markChaptersRead(targetIds, read);
  }

  bool _isChapterBusy(int chapterId) =>
      (_activeChapterIds[chapterId] ?? 0) > 0 ||
      (_activeChapterReads[chapterId] ?? 0) > 0;

  final _manualDeletes = <int>{};
  bool _isAutoDeleteEligible(int chapterId, {bool manual = false}) {
    if (_disposed ||
        !(manual ? option('dl.deleteManual') == '1' : autoDeleteReadOffline)) {
      return false;
    }
    final ch = rows(
      'SELECT offline, bookmark, finished FROM chapters WHERE id=?',
      [chapterId],
    ).firstOrNull;
    if (ch == null) return false;
    return ch['offline'] != null &&
        ch['finished'] == 1 &&
        (ch['bookmark'] != 1 || option('dl.deleteBookmarked') == '1');
  }

  void registerActiveChapter(int chapterId) {
    _activeChapterIds[chapterId] = (_activeChapterIds[chapterId] ?? 0) + 1;
  }

  void unregisterActiveChapter(int chapterId) {
    final next = (_activeChapterIds[chapterId] ?? 0) - 1;
    if (next <= 0) {
      _activeChapterIds.remove(chapterId);
      _flushPendingAutoDelete(chapterId);
    } else {
      _activeChapterIds[chapterId] = next;
    }
  }

  void beginChapterRead(int chapterId) {
    _activeChapterReads[chapterId] = (_activeChapterReads[chapterId] ?? 0) + 1;
  }

  void endChapterRead(int chapterId) {
    final next = (_activeChapterReads[chapterId] ?? 0) - 1;
    if (next <= 0) {
      _activeChapterReads.remove(chapterId);
      _flushPendingAutoDelete(chapterId);
    } else {
      _activeChapterReads[chapterId] = next;
    }
  }

  void scheduleAutoDeleteIfEligible(int chapterId, {bool manual = false}) {
    if (_disposed ||
        !(manual ? option('dl.deleteManual') == '1' : autoDeleteReadOffline)) {
      return;
    }
    if (_isChapterBusy(chapterId)) {
      if (manual) _manualDeletes.add(chapterId);
      _pendingAutoDelete.add(chapterId);
      return;
    }
    if (_isAutoDeleteEligible(chapterId, manual: manual)) {
      unawaited(deleteOffline(chapterId));
    }
  }

  void _flushPendingAutoDelete(int chapterId) {
    if (_disposed) return;
    if (!_pendingAutoDelete.contains(chapterId)) return;
    if (_isChapterBusy(chapterId)) return;
    _pendingAutoDelete.remove(chapterId);
    final manual = _manualDeletes.remove(chapterId);
    if (_isAutoDeleteEligible(chapterId, manual: manual)) {
      unawaited(deleteOffline(chapterId));
    }
  }

  void bookmark(int id, bool value) => _transaction(() {
        db.execute(
            'UPDATE chapters SET bookmark=? WHERE id=?', [value ? 1 : 0, id]);
        db.execute(
            'INSERT INTO chapter_meta(chapter,marked) VALUES(?,?) ON CONFLICT(chapter) DO UPDATE SET marked=excluded.marked',
            [id, _now]);
      });
  void progress(int chapter, int page, int total, {bool finished = false}) {
    if (total < 1 || page < 1 || page > total) return;
    final newlyFinished = finished &&
        shouldSyncProgress != null &&
        rows('SELECT id FROM chapters WHERE id=? AND finished=0', [chapter])
            .isNotEmpty;
    final now = _now;
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute(
          'UPDATE chapters SET page=?, total=?, visited=?, finished=max(finished,?) WHERE id=?',
          [page, total, now, finished ? 1 : 0, chapter]);
      if (finished) {
        db.execute(
            '''INSERT INTO chapter_meta(chapter,status_updated) VALUES(?,?)
               ON CONFLICT(chapter) DO UPDATE SET status_updated=excluded.status_updated''',
            [chapter, now]);
      }
      db.execute('COMMIT');
    } catch (_) {
      try {
        db.execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    }
    if (!_disposed && finished) {
      if (newlyFinished) {
        unawaited(_syncFinished([chapter], manual: false));
      }
      final mode = retentionMode;
      if (mode == 1) {
        scheduleAutoDeleteIfEligible(chapter);
      } else if (mode > 1) {
        final b = rows('SELECT book FROM chapters WHERE id=?', [chapter])
            .firstOrNull?['book'];
        if (b is int) {
          final list = chapters(b);
          final index = list.indexWhere((c) => c['id'] == chapter);
          if (index >= mode - 1) {
            scheduleAutoDeleteIfEligible(list[index - mode + 1]['id']);
          }
        }
      }
    }
  }

  String? get _runtime =>
      rows('SELECT jar FROM plugins WHERE runtime=1').firstOrNull?['jar'];
  Future<JsonMap> install(File file, {JsonMap? entry}) =>
      _install(file, entry: entry);

  Future<JsonMap> _install(File file,
          {JsonMap? entry, bool automatic = false}) =>
      _pluginLock.synchronized(() async {
        final old = entry == null ? null : package(entry);
        if (old != null && (old['code'] as int) >= (entry!['code'] as int)) {
          throw StateError('已安装相同或更新版本');
        }
        final previous = old?['jar'];
        final dir = Directory(p.join(home.path, 'extensions'))
          ..createSync(recursive: true);
        final temp = await dir.createTemp('check-');
        final target = p.join(temp.path, 'plugin.jar');
        try {
          final apk = p.extension(file.path).toLowerCase() == '.apk'
              ? p.join(temp.path, 'plugin.apk')
              : null;
          final staged = await file.copy(apk ?? target);
          final digest = (await sha256.bind(staged.openRead()).first).toString();
          if (entry?['sha256'] != null &&
              entry!['sha256'].toString().trim().toLowerCase() != digest) {
            throw const FormatException('插件校验失败');
          }
          final jar = p.join(dir.path, '$digest.jar');
          if (rows('SELECT 1 FROM plugins WHERE jar=?', [jar]).isNotEmpty) {
            throw StateError('已安装该插件');
          }
          final sig = entry == null ? null : await inspectSignature(staged);
          void checkAuthorization() {
            if (!automatic) return;
            final repo = entry!['repo'] as String;
            if (old == null || !repos.any((r) =>
                r['url'] == repo && r['automatic'] == 1)) {
              throw StateError('自动更新已停用或插件已卸载');
            }
            final repoPins = repoPinnedSigners(repo);
            final installed = packagePinnedSigners(repo, entry['pkg']);
            if (repoPins.isEmpty && installed.isEmpty) {
              throw StateError('无法确认已安装插件的发布者，请手动更新');
            }
            // Without an explicit repository allowlist, only accept the
            // verified publisher of the previously installed package.
            final check = checkAutoUpdateSignature(
              candidate: sig!,
              repoPinnedSigners: repoPins.isEmpty ? installed : repoPins,
              installedPinnedSigners: installed,
            );
            if (!check.allowed) throw StateError(check.reason);
          }

          checkAuthorization();
          JsonMap? inspectedMeta;
          try {
            inspectedMeta = await host.inspectMeta(staged.path);
          } catch (_) {
            inspectedMeta = null;
          }
          final runtime = _runtime == previous ? null : _runtime;
          final report = await host.inspect(target,
              apk: apk, runtime: runtime, entry: entry);
          final result = report['accepted'] as List<JsonMap>;
          if (result.any((s) => sources
                  .any((r) => s['id'] == r['id'] && r['jar'] != previous)) ||
              (result.isEmpty && runtime != null)) {
            throw StateError('图源 ID 冲突，请先移除旧插件。书架和进度将保留。');
          }
          if (previous != null &&
              (sources
                      .where((s) => s['jar'] == previous)
                      .any((s) => !result.any((v) => v['id'] == s['id'])) ||
                  (previous == _runtime) != result.isEmpty)) {
            throw StateError('更新将移除已有图源，已保留旧版本');
          }
          String firstNonEmpty(Iterable<dynamic> candidates) {
            for (final c in candidates) {
              final s = (c ?? '').toString().trim();
              if (s.isNotEmpty) return s;
            }
            return '';
          }

          final pkg = firstNonEmpty([entry?['pkg'], inspectedMeta?['pkg']]);
          final version =
              firstNonEmpty([entry?['version'], inspectedMeta?['version']]);
          int parseCode(dynamic raw) {
            if (raw is int && raw > 0) return raw;
            if (raw is num && raw.isFinite && raw.toInt() > 0) {
              return raw.toInt();
            }
            if (raw is String) {
              final parsed = int.tryParse(raw.trim());
              if (parsed != null && parsed > 0) return parsed;
            }
            return 0;
          }

          final entryCode = parseCode(entry?['code']);
          final metaCode = parseCode(inspectedMeta?['code']);
          final code = entryCode > 0 ? entryCode : metaCode;
          final nsfw = (entry?['nsfw'] == true || entry?['nsfw'] == 1) ||
              (inspectedMeta?['nsfw'] == true || inspectedMeta?['nsfw'] == 1);
          final sourceLangs = result
              .map((s) => (s['lang'] ?? '').toString().trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
          final lang = firstNonEmpty([
            entry?['lang'],
            inspectedMeta?['lang'],
            sourceLangs.join(', '),
          ]);
          final name = firstNonEmpty([
            _cleanExtensionName((entry?['name'] ?? '').toString()),
            _cleanExtensionName((inspectedMeta?['name'] ?? '').toString()),
            if (result.length == 1)
              _cleanExtensionName((result.first['name'] ?? '').toString()),
            p.basenameWithoutExtension(file.path),
            p.basename(file.path),
          ]);
          final iconUrl = (entry?['iconUrl'] ?? '').toString().trim();
          var iconPath = '';
          String? writtenIconPath;
          final rawIconBase64 =
              (inspectedMeta?['iconBase64'] ?? '').toString().trim();
          if (rawIconBase64.isNotEmpty) {
            try {
              final iconBytes = base64Decode(rawIconBase64);
              if (iconBytes.isNotEmpty) {
                final iconsDir = Directory(p.join(dir.path, 'icons'))
                  ..createSync(recursive: true);
                final ext = _detectImageExt(iconBytes);
                final candidateIcon = p.join(iconsDir.path, '$digest$ext');
                await File(candidateIcon).writeAsBytes(iconBytes, flush: true);
                iconPath = candidateIcon;
                writtenIconPath = candidateIcon;
              }
            } catch (_) {
              iconPath = '';
              writtenIconPath = null;
            }
          }
          final previousIconPath = previous == null
              ? ''
              : (pluginMeta(previous)['iconPath'] ?? '').toString().trim();
          await File(target).rename(jar);
          try {
            _transaction(() {
              checkAuthorization();
              if (previous != null) {
                db.execute('DELETE FROM plugins WHERE jar=?', [previous]);
                db.execute(
                    'DELETE FROM options WHERE key=?', ['plugin.meta.$previous']);
              }
              db.execute('INSERT INTO plugins VALUES(?,?,?)',
                  [jar, name, result.isEmpty ? 1 : 0]);
              setOption(
                'plugin.meta.$jar',
                jsonEncode({
                  'name': name,
                  'pkg': pkg,
                  'version': version,
                  'code': code,
                  'lang': lang,
                  'nsfw': nsfw,
                  'iconPath': iconPath,
                  'iconUrl': iconUrl,
                }),
              );
              if (entry != null) {
                db.execute('INSERT INTO packages VALUES(?,?,?,?)',
                    [entry['repo'], entry['pkg'], entry['code'], jar]);
                if (sig != null && sig.verified && sig.signers.isNotEmpty) {
                  setOption(
                    'pkg.signers.${entry['repo']}::${entry['pkg']}',
                    jsonEncode(sig.signers),
                  );
                } else {
                  db.execute('DELETE FROM options WHERE key=?',
                      ['pkg.signers.${entry['repo']}::${entry['pkg']}']);
                }
              }
              for (final s in result) {
                setOption('source.nsfw.${s['id']}', nsfw ? '1' : '0');
                db.execute('INSERT INTO sources VALUES(?,?,?,?)',
                    [s['id'], s['name'], s['lang'], jar]);
              }
            });
          } catch (_) {
            try {
              final moved = File(jar);
              if (moved.existsSync()) await moved.delete();
            } on FileSystemException {
              // Best-effort rollback cleanup.
            }
            if (writtenIconPath != null) {
              try {
                final iconFile = File(writtenIconPath);
                if (iconFile.existsSync()) await iconFile.delete();
              } on FileSystemException {
                // Best-effort rollback cleanup.
              }
            }
            rethrow;
          }
          if (previous != null && previous != jar) {
            try {
              final oldFile = File(previous);
              if (oldFile.existsSync()) await oldFile.delete();
            } on FileSystemException {
              // Old JAR may still be locked or already removed.
            }
            if (previousIconPath.isNotEmpty && previousIconPath != iconPath) {
              try {
                final oldIcon = File(previousIconPath);
                if (oldIcon.existsSync()) await oldIcon.delete();
              } on FileSystemException {
                // Best-effort old icon cleanup.
              }
            }
          }
          return report;
        } finally {
          try {
            await temp.delete(recursive: true);
          } catch (_) {}
        }
      });

  Future<void> uninstall(String jar) => _pluginLock.synchronized(() async {
        if (!plugins.any((e) => e['jar'] == jar) || !_stopping.add(jar)) return;
        try {
          await host.close();
          final oldIconPath =
              (pluginMeta(jar)['iconPath'] ?? '').toString().trim();
          final sourceIds = rows('SELECT id FROM sources WHERE jar=?', [jar])
              .map((r) => (r['id'] as String?) ?? '')
              .where((id) => id.isNotEmpty)
              .toSet();
          _transaction(() {
            db.execute('DELETE FROM plugins WHERE jar=?', [jar]);
            db.execute('DELETE FROM options WHERE key=?', ['plugin.meta.$jar']);
            if (sourceIds.isNotEmpty) {
              for (final id in sourceIds) {
                db.execute(
                    'DELETE FROM options WHERE key=?', ['secret.session.$id']);
              }
              for (final key in const ['sources.hidden', 'sources.pinned']) {
                final raw = option(key);
                if (raw.isEmpty) continue;
                try {
                  final decoded = jsonDecode(raw);
                  if (decoded is! List) continue;
                  final current = decoded.whereType<String>().toList();
                  final filtered = current
                      .where((id) => !sourceIds.contains(id))
                      .toList();
                  if (filtered.length != current.length) {
                    filtered.sort();
                    setOption(key, filtered.isEmpty ? '' : jsonEncode(filtered));
                  }
                } catch (_) {}
              }
            }
          });
          try {
            final jarFile = File(jar);
            if (jarFile.existsSync()) await jarFile.delete();
          } on FileSystemException {
            // JAR may still be locked or already removed.
          }
          if (oldIconPath.isNotEmpty) {
            try {
              final iconFile = File(oldIconPath);
              if (iconFile.existsSync()) await iconFile.delete();
            } on FileSystemException {
              // Best-effort icon cleanup.
            }
          }
        } finally {
          _stopping.remove(jar);
        }
      });

  Future<dynamic> _call(String source, JsonMap message, {Duration? timeout}) async {
    final resolved = await _pluginLock.synchronized(() async {
      final row =
          rows('SELECT jar FROM sources WHERE id=?', [source]).firstOrNull;
      if (row == null) throw StateError('原图源未安装，已下载的章节仍可阅读');
      final runtime = _runtime;
      final jar = row['jar'] as String;
      if (_stopping.contains(jar) || _stopping.contains(runtime)) {
        throw StateError('插件正在停用');
      }
      final state = message['op'] == 'site' ? '' : secret('session.$source');
      return (
        jar: jar,
        runtime: runtime,
        profileId: option('profile.$source', '0'),
        sessionState: state.isEmpty ? null : jsonDecode(state) as JsonMap,
      );
    });
    return host.requestWithTimeout(
      resolved.jar,
      source,
      message,
      profileId: resolved.profileId,
      runtime: resolved.runtime,
      timeout: timeout,
      session: message['op'] == 'site' ? null : () => resolved.sessionState,
    );
  }

  Future<void> warmUp() async {
    if (_disposed || plugins.isEmpty) return;
    final java = File(p.join(host.bundle, 'jre', 'bin', 'java.exe'));
    if (!java.existsSync()) return;
    try {
      await host.ping();
    } catch (_) {}
  }

  String _coverCacheKey(JsonMap book) {
    final String url = (book['cover'] as String?) ?? '';
    final String source = (book['source'] as String?) ?? '';
    return sha256.convert(utf8.encode(jsonEncode([source, url]))).toString();
  }

  Uint8List? cachedCoverBytes(JsonMap book) {
    final String url = (book['cover'] as String?) ?? '';
    if (url.isEmpty) return null;
    return _getCachedCover(_coverCacheKey(book));
  }

  int _coverEpoch = 0;
  // Serialize publication with invalidation. Disk I/O runs asynchronously
  // and stale requests can still serve their callers without refilling cache.
  final _coverWrites = Lock();
  Future<void> _publishCover(_CoverBatchReq req, Uint8List bytes) async {
    if (!_disposed && req.epoch == _coverEpoch) {
      _putCachedCover(req.key, bytes);
      await _coverWrites.synchronized(() async {
        if (_disposed || req.epoch != _coverEpoch) return;
        await _writeCacheFileAtomically(_coverCacheDir, '${req.key}.img', bytes,
            durable: false);
      });
    }
    if (!req.completer.isCompleted) req.completer.complete(bytes);
  }

  Future<void> _flushCoverBatch(String source) async {
    _scheduledCoverBatches.remove(source);
    final batch = _pendingCovers.remove(source);
    if (batch == null || batch.isEmpty) return;
    if (_disposed) {
      for (final req in batch) {
        if (!req.completer.isCompleted) {
          req.completer.completeError(StateError('Library disposed'));
        }
      }
      return;
    }

    Future<void> fetchSingle(_CoverBatchReq req) async {
      try {
        if (_disposed) throw StateError('Library disposed');
        final raw = await _call(source,
            {'op': 'image', 'url': req.url, 'image': req.url, 'index': 0});
        if (_disposed) throw StateError('Library disposed');
        if (raw is! String || raw.isEmpty) throw StateError('无封面');
        final Uint8List decoded;
        try {
          decoded = base64Decode(raw);
        } catch (_) {
          throw const FormatException('封面数据无效');
        }
        if (decoded.isEmpty) throw StateError('无封面');
        await _publishCover(req, decoded);
      } catch (e, st) {
        if (!req.completer.isCompleted) req.completer.completeError(e, st);
      }
    }

    if (batch.length == 1) {
      await fetchSingle(batch.single);
      return;
    }

    try {
      final raw = await _call(source, {
        'op': 'images',
        'items': [
          for (final req in batch) {'url': req.url, 'image': req.url, 'index': 0}
        ],
      });
      if (_disposed) {
        for (final req in batch) {
          if (!req.completer.isCompleted) {
            req.completer.completeError(StateError('Library disposed'));
          }
        }
        return;
      }
      if (raw is! List || raw.length != batch.length) {
        throw StateError('批量封面响应无效');
      }
      for (var i = 0; i < batch.length; i++) {
        final req = batch[i];
        final entry = raw[i];
        if (entry is! Map) {
          if (!req.completer.isCompleted) {
            req.completer.completeError(StateError('封面响应无效'));
          }
          continue;
        }
        final err = entry['error'];
        final data = entry['data'];
        if (err != null) {
          if (!req.completer.isCompleted) {
            req.completer.completeError(StateError(err.toString()));
          }
          continue;
        }
        if (data is! String || data.isEmpty) {
          if (!req.completer.isCompleted) {
            req.completer.completeError(StateError('无封面'));
          }
          continue;
        }
        try {
          final decoded = base64Decode(data);
          if (decoded.isEmpty) throw StateError('无封面');
          await _publishCover(req, decoded);
        } catch (e, st) {
          if (!req.completer.isCompleted) {
            req.completer.completeError(
              e is FormatException ? const FormatException('封面数据无效') : e,
              st,
            );
          }
        }
      }
    } catch (_) {
      if (_disposed) {
        for (final req in batch) {
          if (!req.completer.isCompleted) {
            req.completer.completeError(StateError('Library disposed'));
          }
        }
        return;
      }
      for (final req in batch) {
        await fetchSingle(req);
      }
    }
  }

  Future<Uint8List> coverBytes(JsonMap book) async {
    if (_disposed) throw StateError('Library disposed');
    final String url = (book['cover'] as String?) ?? '';
    if (url.isEmpty) throw StateError('无封面');
    final String source = (book['source'] as String?) ?? '';
    final key = _coverCacheKey(book);
    final epoch = _coverEpoch;
    final memHit = _getCachedCover(key);
    if (memHit != null) return memHit;
    final diskFile = File(p.join(_coverCacheDir, '$key.img'));
    if (diskFile.existsSync()) {
      try {
        final diskBytes = await diskFile.readAsBytes();
        if (diskBytes.isNotEmpty) {
          if (!_disposed && epoch == _coverEpoch) {
            _putCachedCover(key, diskBytes);
          }
          return diskBytes;
        }
      } catch (_) {}
    }
    return _inFlight.putIfAbsent('cover:$epoch:$key', () {
      final completer = Completer<Uint8List>();
      final queue =
          _pendingCovers.putIfAbsent(source, () => <_CoverBatchReq>[]);
      queue.add(_CoverBatchReq(
          key: key, url: url, completer: completer, epoch: epoch));
      if (queue.length >= 8) {
        _scheduledCoverBatches.remove(source);
        unawaited(_flushCoverBatch(source));
      } else if (_scheduledCoverBatches.add(source)) {
        scheduleMicrotask(() {
          if (_scheduledCoverBatches.remove(source)) {
            unawaited(_flushCoverBatch(source));
          }
        });
      }
      return completer.future.whenComplete(() {
        _inFlight.remove('cover:$epoch:$key');
      });
    });
  }

  Future<String> cover(JsonMap book) async =>
      base64Encode(await coverBytes(book));

  Future<String> refreshCover(JsonMap book) async {
    final String url = (book['cover'] as String?) ?? '';
    if (url.isEmpty) throw StateError('无封面');
    final String source = (book['source'] as String?) ?? '';
    final key =
        sha256.convert(utf8.encode(jsonEncode([source, url]))).toString();
    _coverEpoch++;
    _removeCachedCover(key);
    final diskFile = File(p.join(_coverCacheDir, '$key.img'));
    await _coverWrites.synchronized(() async {
      try {
        await diskFile.delete();
      } on FileSystemException {
        // A cold cache has no file to invalidate.
      }
    });
    return cover(book);
  }

  Future<int> clearAllSessions() => _pluginLock.synchronized(() async {
        final allSessionRows = rows(
          "SELECT key, value FROM options WHERE substr(key, 1, 15) = 'secret.session.'",
        );
        final profileRows = rows(
          "SELECT key FROM options WHERE substr(key, 1, 8) = 'profile.'",
        );
        final installedSourceRows = rows('SELECT id FROM sources');
        final sourcesToRotate = <String>{};
        var cleared = 0;
        for (final row in installedSourceRows) {
          final id = (row['id'] as String?) ?? '';
          if (id.isNotEmpty) sourcesToRotate.add(id);
        }
        for (final row in allSessionRows) {
          final key = (row['key'] as String?) ?? '';
          if (key.startsWith('secret.session.')) {
            final src = key.substring('secret.session.'.length);
            if (src.isNotEmpty) sourcesToRotate.add(src);
          }
          final value = (row['value'] as String?) ?? '';
          if (value.isNotEmpty) cleared++;
        }
        for (final row in profileRows) {
          final key = (row['key'] as String?) ?? '';
          if (key.startsWith('profile.')) {
            final src = key.substring('profile.'.length);
            if (src.isNotEmpty) sourcesToRotate.add(src);
          }
        }
        if (allSessionRows.isNotEmpty || sourcesToRotate.isNotEmpty) {
          _transaction(() {
            db.execute(
                "DELETE FROM options WHERE substr(key, 1, 15) = 'secret.session.'");
            for (final src in sourcesToRotate) {
              final current = int.tryParse(option('profile.$src', '0')) ?? 0;
              setOption('profile.$src', '${current + 1}');
            }
          });
        }
        await host.close();
        final webviewRoot = Directory(p.join(home.path, 'webview'));
        if (webviewRoot.existsSync()) {
          try {
            for (final entity in webviewRoot.listSync(followLinks: false)) {
              if (entity is Directory) {
                try {
                  await entity.delete(recursive: true);
                } catch (_) {
                  // Ignore locked WebView2 profile files on Windows.
                }
              }
            }
          } catch (_) {}
        }
        return cleared;
      });

  Future<JsonMap> search(String source, String text, int page,
          {JsonMap? filters, bool latest = false, Duration? timeout}) async =>
      await _call(
        source,
        {
          'op': 'search',
          'query': text,
          'page': page,
          'latest': latest,
          if (filters != null) 'filters': filters
        },
        timeout: timeout,
      ) as JsonMap;

  List<JsonMap> _resolveGlobalSearchTargets({
    List<String>? sourceIds,
    bool includeHidden = false,
  }) {
    if (sourceIds != null && sourceIds.isEmpty) return const [];
    final hidden = includeHidden ? const <String>{} : hiddenSources;
    final requested = sourceIds ?? searchSourceIds;
    if (requested.isNotEmpty) {
      final byId = <String, JsonMap>{
        for (final s in sources)
          if (s['id'] is String) s['id'] as String: s,
      };
      final seen = <String>{};
      return <JsonMap>[
        for (final id in requested)
          if (seen.add(id) && !hidden.contains(id) && byId.containsKey(id))
            byId[id]!,
      ];
    }
    return sources
        .where((s) => !hidden.contains(s['id'] as String? ?? ''))
        .toList();
  }

  Stream<({JsonMap source, List<JsonMap> items, String? error, int index})>
      globalSearchStream(
    String query, {
    List<String>? sourceIds,
    bool includeHidden = false,
    Duration perSourceTimeout = const Duration(seconds: 20),
    bool Function()? isCancelled,
  }) async* {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    if (isCancelled?.call() == true) return;
    final targets = _resolveGlobalSearchTargets(
      sourceIds: sourceIds,
      includeHidden: includeHidden,
    );
    for (var i = 0; i < targets.length; i++) {
      if (_disposed || isCancelled?.call() == true) return;
      final source = targets[i];
      final sourceId = source['id'] as String;
      var inFlight = true;
      try {
        final future = search(
          sourceId,
          trimmed,
          1,
          timeout: perSourceTimeout > Duration.zero ? perSourceTimeout : null,
        );
        final res = perSourceTimeout > Duration.zero
            ? await future.timeout(perSourceTimeout)
            : await future;
        inFlight = false;
        if (_disposed || isCancelled?.call() == true) return;
        final rawItems = res['items'];
        final items = rawItems is List
            ? rawItems.whereType<JsonMap>().toList()
            : const <JsonMap>[];
        yield (source: source, items: items, error: null, index: i);
      } on TimeoutException catch (e) {
        inFlight = false;
        host.abortInFlight();
        unawaited(host.close().catchError((_) {}));
        if (_disposed || isCancelled?.call() == true) return;
        yield (
          source: source,
          items: const <JsonMap>[],
          error: e.toString(),
          index: i,
        );
      } catch (e) {
        inFlight = false;
        if (_disposed || isCancelled?.call() == true) return;
        yield (
          source: source,
          items: const <JsonMap>[],
          error: e.toString(),
          index: i,
        );
      } finally {
        if (inFlight) {
          host.abortInFlight();
          unawaited(host.close().catchError((_) {}));
        }
      }
    }
  }

  Future<List<({JsonMap source, List<JsonMap> items, String? error})>>
      globalSearch(
    String query, {
    List<String>? sourceIds,
    bool includeHidden = false,
  }) async {
    final results = <({JsonMap source, List<JsonMap> items, String? error})>[];
    await for (final entry in globalSearchStream(
      query,
      sourceIds: sourceIds,
      includeHidden: includeHidden,
      perSourceTimeout: Duration.zero,
    )) {
      results.add(
          (source: entry.source, items: entry.items, error: entry.error));
    }
    return results;
  }

  static const _backupSyncIdToService = <int, String>{
    1: 'mal',
    2: 'anilist',
    3: 'kitsu',
    4: 'shikimori',
    5: 'bangumi',
    6: 'komga',
    7: 'mangaupdates',
    11: 'mangabaka',
  };

  static String _backupStatusToCanonical(dynamic raw) {
    if (raw is int) {
      return switch (raw) {
        1 => 'reading',
        2 => 'completed',
        3 => 'on_hold',
        4 => 'dropped',
        5 => 'plan_to_read',
        6 => 'reading',
        _ => '',
      };
    }
    if (raw is String) {
      return switch (raw.trim().toLowerCase()) {
        'completed' => 'completed',
        'paused' || 'on_hold' => 'on_hold',
        'dropped' => 'dropped',
        'planning' || 'plan_to_read' || 'planned' => 'plan_to_read',
        'reading' || 'current' || 'repeating' || 'rereading' => 'reading',
        _ => '',
      };
    }
    return '';
  }

  static String _backupEpochMsToIsoDate(dynamic raw) {
    final ms = raw is int
        ? raw
        : raw is num && raw.isFinite
            ? raw.toInt()
            : 0;
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    return '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  static ({String? service, String? skipReason}) _resolveBackupTrackService(
    JsonMap tr,
  ) {
    final rawSvc = tr['service'];
    if (rawSvc is String && rawSvc.trim().isNotEmpty) {
      final normalized = rawSvc.trim().toLowerCase();
      if (kTrackerServices.contains(normalized)) {
        return (service: normalized, skipReason: null);
      }
      final detail = tr['reason'] is String &&
              (tr['reason'] as String).trim().isNotEmpty
          ? (tr['reason'] as String).trim()
          : normalized;
      return (service: null, skipReason: detail);
    }
    if (tr['ambiguous'] == true) {
      final detail = tr['reason'] is String &&
              (tr['reason'] as String).trim().isNotEmpty
          ? (tr['reason'] as String).trim()
          : 'ambiguous';
      return (service: null, skipReason: detail);
    }
    final syncId = _asPositiveInt(tr['syncId']);
    if (syncId != null) {
      final mapped = _backupSyncIdToService[syncId];
      if (mapped != null && kTrackerServices.contains(mapped)) {
        return (service: mapped, skipReason: null);
      }
      return (
        service: null,
        skipReason: mapped != null
            ? '不支持的追踪平台 $mapped (syncId=$syncId)'
            : '未知追踪平台 syncId=$syncId',
      );
    }
    return (service: null, skipReason: '缺少追踪平台标识');
  }

  static ({String service, JsonMap data})? _parseBackupTrackingEntry(
    dynamic raw, {
    String bookTitle = '',
    List<String>? skippedReasons,
  }) {
    if (raw is! Map) {
      skippedReasons?.add('跳过追踪（记录格式无效）：$bookTitle');
      return null;
    }
    final tr = raw is JsonMap ? raw : Map<String, dynamic>.from(raw);
    final label = bookTitle.isNotEmpty
        ? bookTitle
        : (tr['title'] is String ? tr['title'] as String : '');
    final resolved = _resolveBackupTrackService(tr);
    final service = resolved.service;
    if (service == null) {
      skippedReasons?.add(
        '跳过追踪（歧义/未知平台）：$label — ${resolved.skipReason ?? 'unsupported'}',
      );
      return null;
    }
    final mediaId = _asPositiveInt(tr['mediaId']) ?? _asPositiveInt(tr['media']);
    if (mediaId == null) {
      skippedReasons?.add('跳过追踪（无效媒体编号，$service）：$label');
      return null;
    }
    final rawLast = tr['lastChapterRead'] ?? tr['syncedProgress'] ?? tr['synced'];
    final double syncedProgress = (rawLast is num && rawLast.isFinite && rawLast > 0)
        ? rawLast.toDouble()
        : 0.0;
    final synced = syncedProgress.floor().clamp(0, 1 << 30);
    final hasMeta = tr['hasMeta'] != false;
    final data = <String, dynamic>{
      'media': mediaId,
      'synced': synced,
      'syncedProgress': syncedProgress,
      'title': tr['title'] is String ? tr['title'] as String : '',
      'hasMeta': hasMeta,
    };
    if (hasMeta) {
      final canonicalStatus = _backupStatusToCanonical(tr['status']);
      if (canonicalStatus.isNotEmpty) {
        data['status'] = canonicalStatus;
      }
      if (tr.containsKey('score') && tr['score'] != null) {
        data['score'] = _asScore(tr['score']);
      }
      if (tr.containsKey('startedReadingDate')) {
        data['startDate'] = tr['startedReadingDate'] is String
            ? _normalizeDate(tr['startedReadingDate'])
            : _backupEpochMsToIsoDate(tr['startedReadingDate']);
      }
      if (tr.containsKey('finishedReadingDate')) {
        data['finishDate'] = tr['finishedReadingDate'] is String
            ? _normalizeDate(tr['finishedReadingDate'])
            : _backupEpochMsToIsoDate(tr['finishedReadingDate']);
      }
      if (tr.containsKey('private') && tr['private'] != null) {
        data['private'] = tr['private'] == true;
      }
    }
    return (service: service, data: data);
  }

  static String _extractBackupNote(JsonMap book) {
    final raw = book['note'];
    if (raw is String && raw.trim().isNotEmpty) return raw;
    return '';
  }

  Future<String> _sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Directory get _backupTmpDir => Directory(p.join(home.path, 'tmp'));

  JsonMap _previewBackupData(JsonMap data, {String? sha256Hex}) {
    final total = data['total'];
    final rawBooks = data['books'];
    if (total is! int || total < 0 || rawBooks is! List) {
      throw const FormatException('备份数据格式无效');
    }
    var newBooks = 0;
    var existingBooks = 0;
    var notesCount = 0;
    var tracksCount = 0;
    var skippedTrackers = 0;
    final conflicts = <JsonMap>[];
    final skippedReasons = <String>[];
    for (final b in rawBooks.cast<JsonMap>()) {
      final source = b['source'];
      final url = b['url'];
      final title = b['title'];
      if (source is! String ||
          source.isEmpty ||
          url is! String ||
          url.isEmpty ||
          title is! String ||
          b['chapters'] is! List) {
        throw const FormatException('备份中的漫画记录无效');
      }
      if (_extractBackupNote(b).isNotEmpty) notesCount++;
      final rawTracking = b['tracking'];
      if (rawTracking is List) {
        for (final entry in rawTracking) {
          final parsed = _parseBackupTrackingEntry(
            entry,
            bookTitle: title,
            skippedReasons: skippedReasons,
          );
          if (parsed != null) {
            tracksCount++;
          } else {
            skippedTrackers++;
          }
        }
      }
      final existing = rows(
        'SELECT id, title, favorite FROM books WHERE source=? AND url=?',
        [source, url],
      ).firstOrNull;
      if (existing != null) {
        existingBooks++;
        conflicts.add({
          'source': source,
          'url': url,
          'title': title,
          'localTitle': existing['title'],
          'reason': '本地已存在同源同路径漫画，可按选择合并（不覆盖现有备注/追踪）或跳过',
        });
      } else {
        newBooks++;
      }
    }
    final skippedFields = <String>[
      if (total > rawBooks.length) 'nonOnlineBooks',
      if (skippedTrackers > 0) 'unsupportedTrackers',
    ];
    if (total > rawBooks.length) {
      final nonOnline = total - rawBooks.length;
      skippedReasons.add('跳过 $nonOnline 本本地或不支持的漫画');
    }
    return {
      'total': total,
      'newBooks': newBooks,
      'existingBooks': existingBooks,
      'notesCount': notesCount,
      'tracksCount': tracksCount,
      'conflicts': conflicts,
      'skippedFields': skippedFields,
      'skippedReasons': skippedReasons,
      if (sha256Hex != null) 'sha256': sha256Hex,
      if (data['format'] != null) 'format': data['format'],
    };
  }

  JsonMap _applyBackupDataInTx(
    JsonMap data, {
    required bool mergeExisting,
    required bool importNotes,
    required bool importTracks,
    bool restoreFavorites = false,
    bool manualRestore = false,
  }) {
    final total = data['total'];
    final rawBooks = data['books'];
    if (total is! int || total < 0 || rawBooks is! List) {
      throw const FormatException('备份数据格式无效');
    }
    final localGlobalClearedAt =
        manualRestore ? 0 : _globalHistoryClearedAt();
    int added = 0;
    int merged = 0;
    int skipped = 0;
    int notesRestored = 0;
    int tracksRestored = 0;
    final skippedReasons = <String>[];
    for (final b in rawBooks.cast<JsonMap>()) {
      final source = b['source'];
      final url = b['url'];
      final title = b['title'];
      final chapters = b['chapters'];
      if (source is! String ||
          source.isEmpty ||
          url is! String ||
          url.isEmpty ||
          title is! String ||
          chapters is! List) {
        throw const FormatException('备份中的漫画记录无效');
      }
      final note = _extractBackupNote(b);
      final rawTracking = b['tracking'];
      final parsedTracks = <({String service, JsonMap data})>[];
      if (rawTracking is List) {
        for (final entry in rawTracking) {
          final parsed = _parseBackupTrackingEntry(
            entry,
            bookTitle: title,
            skippedReasons: skippedReasons,
          );
          if (parsed != null) parsedTracks.add(parsed);
        }
      }
      final existing = rows(
        'SELECT id, favorite, unfavorited FROM books WHERE source=? AND url=?',
        [source, url],
      );
      final isExisting = existing.isNotEmpty;
      if (isExisting && !mergeExisting) {
        skipped++;
        skippedReasons.add('已存在，跳过覆盖：$title ($source)');
        continue;
      }
      final int bookId;
      final now = _now;
      if (isExisting) {
        bookId = existing.first['id'] as int;
        final backupIsFav = b['favorite'] != 0 && b['favorite'] != false;
        final localFav = (existing.first['favorite'] as int?) ?? 1;
        final localUnfav = (existing.first['unfavorited'] as int?) ?? 0;
        if (backupIsFav && (localFav == 0 || localUnfav != 0)) {
          if (localUnfav != 0 && !restoreFavorites) {
            skippedReasons.add('跳过恢复收藏：$title（用户已手动取消收藏）');
          } else {
            db.execute(
              'UPDATE books SET favorite=1, unfavorited=0, favorite_updated=? WHERE id=?',
              [now, bookId],
            );
          }
        }
      } else {
        db.execute(
            'INSERT INTO books(source,url,title,cover,favorite,unfavorited,favorite_updated) VALUES (?,?,?,?,1,0,?)',
            [source, url, title, b['cover'] ?? '', now]);
        bookId = db.lastInsertRowId;
      }
      _mergeLabels(bookId, (b['labels'] as List?) ?? const []);
      final localBookClearedAt =
          manualRestore ? 0 : _bookHistoryClearedAt(source, url);
      final bookClearedAt = max(localGlobalClearedAt, localBookClearedAt);
      for (final (i, ch) in chapters.cast<JsonMap>().indexed) {
        if (ch['url'] is! String ||
            (ch['url'] as String).isEmpty ||
            ch['name'] is! String ||
            ch['page'] is! int ||
            (ch['page'] as int) < 1 ||
            ch['visited'] is! int ||
            (ch['visited'] as int) < 0 ||
            ![0, 1].contains(ch['finished']) ||
            ![0, 1].contains(ch['bookmark'])) {
          throw const FormatException('备份中的章节记录无效');
        }
        final chUrl = ch['url'] as String;
        final chPage = ch['page'] as int;
        final chVisited = ch['visited'] as int;
        final chFinished = ch['finished'] as int;
        final chBookmark = ch['bookmark'] as int;
        if (isExisting) {
          final localCh = rows(
            '''SELECT c.id, c.page, c.visited, c.finished, c.bookmark,
                      coalesce(m.history_cleared, 0) AS history_cleared
               FROM chapters c
               LEFT JOIN chapter_meta m ON m.chapter=c.id
               WHERE c.book=? AND c.url=?''',
            [bookId, chUrl],
          ).firstOrNull;
          if (localCh == null) {
            final effectiveVisited = (!manualRestore &&
                    bookClearedAt > 0 &&
                    chVisited > 0 &&
                    chVisited <= bookClearedAt)
                ? 0
                : chVisited;
            db.execute(
              '''INSERT INTO chapters(book,url,name,ordinal,added,page,visited,finished,bookmark)
                 VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(book,url) DO NOTHING''',
              [
                bookId,
                chUrl,
                ch['name'],
                i,
                0,
                chPage,
                effectiveVisited,
                chFinished,
                chBookmark,
              ],
            );
          } else {
            final localPage = (localCh['page'] as int?) ?? 1;
            final localVisited = (localCh['visited'] as int?) ?? 0;
            final localFinished = (localCh['finished'] as int?) ?? 0;
            final localBookmark = (localCh['bookmark'] as int?) ?? 0;
            final localChCleared =
                manualRestore ? 0 : ((localCh['history_cleared'] as int?) ?? 0);
            final chClearedAt = max(bookClearedAt, localChCleared);
            final effectiveChVisited = (!manualRestore &&
                    chClearedAt > 0 &&
                    chVisited > 0 &&
                    chVisited <= chClearedAt)
                ? 0
                : chVisited;
            final nextFinished = max(localFinished, chFinished);
            final nextBookmark = max(localBookmark, chBookmark);
            final nextVisited = max(localVisited, effectiveChVisited);
            final nextPage =
                effectiveChVisited > localVisited ? chPage : localPage;
            if (nextFinished != localFinished ||
                nextBookmark != localBookmark ||
                nextVisited != localVisited ||
                nextPage != localPage) {
              db.execute(
                'UPDATE chapters SET page=?, visited=?, finished=?, bookmark=? WHERE id=?',
                [nextPage, nextVisited, nextFinished, nextBookmark, localCh['id']],
              );
              if (nextFinished != localFinished) {
                db.execute(
                  '''INSERT INTO chapter_meta(chapter,status_updated) VALUES(?,?)
                     ON CONFLICT(chapter) DO UPDATE SET status_updated=max(status_updated,excluded.status_updated)''',
                  [localCh['id'], now],
                );
              }
            }
          }
        } else {
          final effectiveVisited = (!manualRestore &&
                  bookClearedAt > 0 &&
                  chVisited > 0 &&
                  chVisited <= bookClearedAt)
              ? 0
              : chVisited;
          db.execute(
            '''INSERT INTO chapters(book,url,name,ordinal,added,page,visited,finished,bookmark)
               VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(book,url) DO NOTHING''',
            [
              bookId,
              chUrl,
              ch['name'],
              i,
              0,
              chPage,
              effectiveVisited,
              chFinished,
              chBookmark,
            ],
          );
        }
      }
      if (importNotes && note.isNotEmpty) {
        if (isExisting) {
          final localNote = (rows(
                    'SELECT note FROM book_meta WHERE book=?',
                    [bookId],
                  ).firstOrNull?['note'] as String?) ??
              '';
          if (localNote.trim().isEmpty) {
            db.execute(
              '''INSERT INTO book_meta(book,note) VALUES(?,?)
                 ON CONFLICT(book) DO UPDATE SET note=excluded.note''',
              [bookId, note],
            );
            notesRestored++;
          } else if (localNote.trim() != note.trim()) {
            skippedReasons.add('保留本地备注（备份备注不同）：$title');
          }
        } else {
          db.execute(
            '''INSERT INTO book_meta(book,note) VALUES(?,?)
               ON CONFLICT(book) DO UPDATE SET note=excluded.note''',
            [bookId, note],
          );
          notesRestored++;
        }
      }
      if (importTracks && parsedTracks.isNotEmpty) {
        for (final tr in parsedTracks) {
          if (isExisting && serviceTrack(bookId, tr.service) != null) {
            skippedReasons.add('保留本地 ${tr.service} 追踪绑定：$title');
            continue;
          }
          _writeServiceTrackInTx(
            bookId,
            tr.service,
            tr.data,
            writeMeta: tr.data['hasMeta'] != false,
          );
          tracksRestored++;
        }
      }
      if (isExisting) {
        merged++;
      } else {
        added++;
      }
    }
    if (total > rawBooks.length) {
      final nonOnline = total - rawBooks.length;
      skipped += nonOnline;
      skippedReasons.add('跳过 $nonOnline 本本地或不支持的漫画');
    }
    return {
      'total': total,
      'added': added,
      'merged': merged,
      'skipped': skipped,
      'notesRestored': notesRestored,
      'tracksRestored': tracksRestored,
      'skippedReasons': skippedReasons,
    };
  }

  Future<BackupImportPlan> createBackupImportPlan(String path) async {
    final src = File(path);
    if (!await src.exists()) {
      throw FileSystemException('备份文件不存在', path);
    }
    await _backupTmpDir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final nonce = Random().nextInt(1 << 20);
    final snapshotFile = File(
      p.join(_backupTmpDir.path, 'backup_plan_${stamp}_$nonce.tachibk'),
    );
    try {
      await src.copy(snapshotFile.path);
      final hash = await _sha256File(snapshotFile);
      final data = await host.readBackup(snapshotFile.path);
      final preview = _previewBackupData(data, sha256Hex: hash);
      return BackupImportPlan(
        originalPath: path,
        snapshotFile: snapshotFile,
        sha256: hash,
        preview: preview,
      );
    } catch (_) {
      try {
        if (await snapshotFile.exists()) await snapshotFile.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<JsonMap> commitBackupImportPlan(
    BackupImportPlan plan, {
    bool mergeExisting = false,
    bool importNotes = true,
    bool importTracks = true,
    bool restoreFavorites = false,
    bool manualRestore = false,
    bool verifyOriginalUnchanged = true,
  }) async {
    if (!await plan.snapshotFile.exists()) {
      throw StateError('预览快照已失效，请重新预览后再导入');
    }
    final snapHash = await _sha256File(plan.snapshotFile);
    if (snapHash != plan.sha256) {
      throw StateError('预览快照校验失败（SHA-256 不匹配），请重新预览后再导入');
    }
    if (verifyOriginalUnchanged &&
        plan.originalPath != null &&
        !plan.isLegacyDav) {
      final orig = File(plan.originalPath!);
      if (!await orig.exists()) {
        throw StateError('备份文件在预览后已不存在，请重新预览后再导入');
      }
      final origHash = await _sha256File(orig);
      if (origHash != plan.sha256) {
        throw StateError('备份文件在预览后已发生变化，请重新预览后再导入');
      }
    }
    final localBackup = await backup(prune: true);
    final data = await host.readBackup(plan.snapshotFile.path);
    final result = _transaction(() => _applyBackupDataInTx(
          data,
          mergeExisting: mergeExisting,
          importNotes: importNotes,
          importTracks: importTracks,
          restoreFavorites: restoreFavorites,
          manualRestore: manualRestore,
        ));
    return {
      'backupPath': localBackup.path,
      ...result,
      'sha256': plan.sha256,
    };
  }

  Future<JsonMap> previewBackup(String path) async {
    if (await File(path).exists()) {
      final plan = await createBackupImportPlan(path);
      try {
        return plan.preview;
      } finally {
        await plan.dispose();
      }
    }
    final data = await host.readBackup(path);
    return _previewBackupData(data);
  }

  Future<JsonMap> importBackupDetailed(
    String path, {
    bool mergeExisting = false,
    bool importNotes = true,
    bool importTracks = true,
    bool restoreFavorites = false,
    bool manualRestore = false,
  }) async {
    if (await File(path).exists()) {
      final plan = await createBackupImportPlan(path);
      try {
        return await commitBackupImportPlan(
          plan,
          mergeExisting: mergeExisting,
          importNotes: importNotes,
          importTracks: importTracks,
          restoreFavorites: restoreFavorites,
          manualRestore: manualRestore,
          verifyOriginalUnchanged: true,
        );
      } finally {
        await plan.dispose();
      }
    }
    final data = await host.readBackup(path);
    return _transaction(() => _applyBackupDataInTx(
          data,
          mergeExisting: mergeExisting,
          importNotes: importNotes,
          importTracks: importTracks,
          restoreFavorites: restoreFavorites,
          manualRestore: manualRestore,
        ));
  }

  Future<({int added, int skipped})> importBackup(String path) async {
    final result = await importBackupDetailed(
      path,
      mergeExisting: false,
      importNotes: true,
      importTracks: true,
    );
    return (added: result['added'] as int, skipped: result['skipped'] as int);
  }

  bool updatePreference(String key) => option('updates.$key') == '1';

  bool shouldUpdateBook(int id) {
    if (isBookHidden(id) || !includedInUpdates(id)) return false;
    if (updatePreference('excludeCompleted') &&
        const [2, 4].contains(bookMeta(id)['status'])) {
      return false;
    }
    final skipUnread = updatePreference('excludeUnread');
    final requireStarted = updatePreference('excludeNotStarted');
    if (!skipUnread && !requireStarted) return true;
    final flags = rows('''SELECT max(finished=0) AS unread,
        max(finished=1 OR visited>0) AS started FROM chapters
        WHERE book=? AND (active=1 OR offline IS NOT NULL)''', [id]).single;
    return (!skipUnread || flags['unread'] != 1) &&
        (!requireStarted || flags['started'] == 1);
  }

  Future<int> updateBook(JsonMap book) async {
    final id = book['id'] as int;
    final before = book['source'] != 'local' && updatePreference('autoDownload')
        ? rows(
            '''SELECT c.finished, m.number FROM chapters c LEFT JOIN chapter_meta m ON m.chapter=c.id
            WHERE c.book=? AND (c.active=1 OR c.offline IS NOT NULL)''', [id])
        : const <JsonMap>[];
    final existing = rows('SELECT id FROM chapters WHERE book=?', [id])
        .map((r) => r['id'])
        .toSet();
    // A background refresh must not restore a book removed during the request.
    final updatedId = await add(book, favorite: false);
    if (_disposed ||
        updatedId != id ||
        isBookHidden(id) ||
        this.book(id)['favorite'] != 1) {
      return 0;
    }
    final added =
        chapters(id).where((c) => !existing.contains(c['id'])).toList();
    if (added.isEmpty ||
        book['source'] == 'local' ||
        !updatePreference('autoDownload') ||
        (updatePreference('skipUnread') &&
            before.any((c) => c['finished'] != 1))) {
      return added.length;
    }
    final numbers = before
        .map((c) => c['number'])
        .whereType<num>()
        .where((n) => n > 0)
        .toSet();
    final limit = int.tryParse(option('updates.limit')) ?? 0;
    var queued = 0;
    for (final c in added.reversed) {
      final number = c['number'];
      if (updatePreference('ignoreReuploads') &&
          number is num &&
          number > 0 &&
          !numbers.add(number)) {
        continue;
      }
      if (_enqueueSingle(book, c)) queued++;
      if (limit > 0 && queued >= limit) break;
    }
    if (queued > 0) {
      _changed();
      if (!_downloadsPaused) unawaited(_drainDownloadQueue());
    }
    return added.length;
  }

  Future<int> importLocal(String path) {
    final absolute = p.normalize(p.absolute(path));
    return add({
      'source': 'local',
      'url': absolute,
      'cover': '',
      'title': Directory(absolute).existsSync()
          ? p.basename(absolute)
          : p.basenameWithoutExtension(absolute)
    });
  }

  int _upsertBookWithChaptersInTx(
    JsonMap info,
    List<JsonMap> items, {
    bool favorite = true,
  }) {
    final String source = info['source'], url = info['url'];
    final existed = rows(
      'SELECT id FROM books WHERE source=? AND url=? AND favorite=1',
      [source, url],
    ).isNotEmpty;
    final now = _now;
    final fav = favorite ? 1 : 0;
    final favUpdated = favorite ? now : 0;
    db.execute(
        '''INSERT INTO books(source,url,title,cover,favorite,favorite_updated) VALUES(?,?,?,?,?,?)
      ON CONFLICT(source,url) DO UPDATE SET title=excluded.title,cover=excluded.cover,favorite=${favorite ? '1' : 'books.favorite'},unfavorited=${favorite ? '0' : 'books.unfavorited'},favorite_updated=${favorite ? 'CASE WHEN books.favorite=0 OR books.unfavorited!=0 THEN excluded.favorite_updated ELSE books.favorite_updated END' : 'books.favorite_updated'}''',
        [source, url, info['title'], info['cover'] ?? '', fav, favUpdated]);
    final int id =
        rows('SELECT id FROM books WHERE source=? AND url=?', [source, url])
            .single['id'];
    if (!existed && favorite) {
      _assignDefaultCategory(id);
    }
    db.execute('UPDATE chapters SET active=0 WHERE book=?', [id]);
    final time = _now;
    for (final (index, item) in items.indexed) {
      db.execute(
          '''INSERT INTO chapters(book,url,name,ordinal,added) VALUES(?,?,?,?,?)
        ON CONFLICT(book,url) DO UPDATE SET active=1,ordinal=excluded.ordinal,name=excluded.name''',
          [id, item['url'], item['name'], index, time]);
      final number = item['number'];
      final rawScanlator = item['scanlator'];
      final scanlator = rawScanlator is String ? rawScanlator : null;
      final rawUploaded = item['uploaded'];
      final uploaded = rawUploaded is int
          ? rawUploaded
          : rawUploaded is num
              ? rawUploaded.toInt()
              : null;
      if (number != null || scanlator != null || uploaded != null) {
        db.execute(
            '''INSERT INTO chapter_meta(chapter,number,scanlator,uploaded)
               SELECT id,?,coalesce(?,''),coalesce(?,0) FROM chapters WHERE book=? AND url=?
               ON CONFLICT(chapter) DO UPDATE SET
                 number=coalesce(excluded.number,chapter_meta.number),
                 scanlator=CASE WHEN ? IS NOT NULL THEN excluded.scanlator ELSE chapter_meta.scanlator END,
                 uploaded=CASE WHEN ? IS NOT NULL THEN excluded.uploaded ELSE chapter_meta.uploaded END''',
            [
              number,
              scanlator,
              uploaded,
              id,
              item['url'],
              scanlator,
              uploaded,
            ]);
      }
    }
    return id;
  }

  Future<int> add(JsonMap info, {bool favorite = true}) async {
    final String source = info['source'], url = info['url'];
    final List<JsonMap> items = source == 'local'
        ? await _scanAsync(url)
        : (await _call(source,
                {'op': 'chapters', 'url': url, 'title': info['title']}) as List)
            .cast<JsonMap>();
    if (items.isEmpty) throw StateError('没有找到章节，保留原有目录');
    return _transaction(
        () => _upsertBookWithChaptersInTx(info, items, favorite: favorite));
  }

  Future<List<JsonMap>> pages(JsonMap book, JsonMap ch) async {
    final String? offline = ch['offline'] as String?;
    if (offline != null) {
      final resolved = _resolveOfflineDir(offline);
      final count = resolved == null ? null : _readValidOfflineCount(resolved);
      if (resolved == null || count == null) {
        throw StateError('离线章节文件缺失或损坏，请重新下载');
      }
      final cbz = p.join(resolved, 'chapter.cbz');
      if (File(cbz).existsSync()) {
        return [
          for (final entry in await _pagesAsync(cbz))
            {'offline': cbz, 'entry': entry['url']}
        ];
      }
      return List.generate(
          count, (i) => {'offline': p.join(resolved, '$i.img')});
    }
    final String path = ch['url'] as String? ?? '';
    final pages = book['source'] == 'local'
        ? await _pagesAsync(path)
        : (await _call(book['source'],
                {'op': 'pages', 'url': path, 'name': ch['name']}) as List)
            .cast<JsonMap>();
    if (pages.isEmpty) throw StateError('没有可读页面');
    return pages;
  }

  Future<Uint8List> image(
      JsonMap book, JsonMap ch, JsonMap page, int index,
      {bool useCache = true}) async {
    if (page['offline'] != null) {
      final chapterId = ch['id'] is int ? ch['id'] as int : null;
      if (chapterId != null) beginChapterRead(chapterId);
      try {
        if (page['entry'] != null) {
          return await _readAsync(page['offline'], page['entry']);
        }
        final file = File(page['offline']);
        if (!file.existsSync()) {
          throw StateError('离线页面文件缺失：${p.basename(file.path)}');
        }
        return await file.readAsBytes();
      } finally {
        if (chapterId != null) endChapterRead(chapterId);
      }
    }
    final String path = ch['url'] as String? ?? '';
    final String name = page['url'] as String? ?? '';
    if (book['source'] == 'local') {
      if (path.isEmpty || name.isEmpty) {
        throw const FormatException('本地图片路径无效');
      }
      return _readAsync(path, name);
    }
    final key = _onlineImageKey(book, ch, page, index);
    if (useCache) {
      final memHit = _getCachedPage(key);
      if (memHit != null) return memHit;
    }
    final cachedFile = File(p.join(_imageCacheDir, '$key.img'));
    if (useCache && cachedFile.existsSync()) {
      try {
        final cached = await cachedFile.readAsBytes();
        if (cached.isNotEmpty) {
          _putCachedPage(key, cached);
          return cached;
        }
      } catch (_) {}
    }
    if (!useCache) {
      final data = await _call(
          book['source'], {'op': 'image', 'index': index, ...page});
      return base64Decode(data as String);
    }
    return _inFlight.putIfAbsent(key, () async {
      try {
        final data = await _call(
            book['source'], {'op': 'image', 'index': index, ...page});
        final bytes = base64Decode(data as String);
        _putCachedPage(key, bytes);
        await _writeCacheFileAtomically(_imageCacheDir, '$key.img', bytes);
        return bytes;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  Future<({Uint8List bytes, String filePath})> imageWithPath(
      JsonMap book, JsonMap ch, JsonMap page, int index,
      {bool useCache = true}) async {
    if (page['offline'] != null) {
      final chapterId = ch['id'] is int ? ch['id'] as int : null;
      if (chapterId != null) beginChapterRead(chapterId);
      try {
        if (page['entry'] != null) {
          return await imageWithPath(
            const {'source': 'local'},
            {'url': page['offline']},
            {'url': page['entry']},
            index,
            useCache: useCache,
          );
        }
        final String offlinePath = page['offline'] as String;
        final file = File(offlinePath);
        if (!file.existsSync()) {
          throw StateError('离线页面文件缺失：${p.basename(file.path)}');
        }
        return (bytes: await file.readAsBytes(), filePath: offlinePath);
      } finally {
        if (chapterId != null) endChapterRead(chapterId);
      }
    }
    final String path = ch['url'] as String? ?? '';
    final String name = page['url'] as String? ?? '';
    if (book['source'] == 'local') {
      if (path.isEmpty || name.isEmpty) {
        throw const FormatException('本地图片路径无效');
      }
      final bytes = await _readAsync(path, name);
      if (Directory(path).existsSync()) {
        return (bytes: bytes, filePath: name);
      }
      if (!useCache) {
        return (bytes: bytes, filePath: '');
      }
      final key = _localArchiveImageKey(path, name);
      final fileName = 'local-$key.img';
      final cachePath = p.join(_imageCacheDir, fileName);
      final cachedFile = File(cachePath);
      if (cachedFile.existsSync() && cachedFile.lengthSync() == bytes.length) {
        return (bytes: bytes, filePath: cachePath);
      }
      final cacheKey = 'local-cache:$key';
      await _inFlight.putIfAbsent(cacheKey, () async {
        try {
          if (cachedFile.existsSync() &&
              cachedFile.lengthSync() == bytes.length) {
            return bytes;
          }
          await _writeCacheFileAtomically(_imageCacheDir, fileName, bytes);
          return bytes;
        } finally {
          _inFlight.remove(cacheKey);
        }
      });
      final finalFile = File(cachePath);
      return (
        bytes: bytes,
        filePath:
            (finalFile.existsSync() && finalFile.lengthSync() == bytes.length)
                ? cachePath
                : '',
      );
    }
    if (!useCache) {
      final bytes = await image(book, ch, page, index, useCache: false);
      return (bytes: bytes, filePath: '');
    }
    final key = _onlineImageKey(book, ch, page, index);
    final bytes = await image(book, ch, page, index);
    final fileName = '$key.img';
    final cachePath = p.join(_imageCacheDir, fileName);
    final cacheFile = File(cachePath);
    if (cacheFile.existsSync() && cacheFile.lengthSync() > 0) {
      return (bytes: bytes, filePath: cachePath);
    }
    final written =
        await _writeCacheFileAtomically(_imageCacheDir, fileName, bytes);
    return (bytes: bytes, filePath: written ?? '');
  }

  Future<int> _sweepStaleWorkerHttpCaches() async {
    var deleted = 0;
    final root = Directory(p.join(home.path, 'http-cache'));
    if (!root.existsSync()) return 0;
    try {
      for (final entity in root.listSync(followLinks: false)) {
        if (entity is! Directory ||
            !p.basename(entity.path).startsWith('worker-')) {
          continue;
        }
        try {
          for (final child
              in entity.listSync(recursive: true, followLinks: false)) {
            if (child is File) {
              try {
                await child.delete();
                deleted++;
              } catch (_) {}
            }
          }
          await entity.delete(recursive: true);
        } catch (_) {
          // Active worker may hold files open on Windows; skip locked dirs.
        }
      }
    } catch (_) {}
    return deleted;
  }

  Future<int> _clearCacheDirectory(String dirPath) async {
    var deleted = 0;
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return 0;
    try {
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
            deleted++;
          } catch (_) {
            // Skip files currently open/written by readers or downloads.
          }
        }
      }
      await dir.delete(recursive: true);
    } catch (_) {
      // Directory may remain if an in-flight write holds a handle on Windows.
    }
    return deleted;
  }

  /// Clears only chapter page disk caches and stale worker HTTP caches,
  /// preserving covers, offline downloads, progress, and local files.
  Future<int> clearChapterImageCache() async {
    _clearPageMemoryCache();
    var deleted = await _clearCacheDirectory(_imageCacheDir);
    deleted += await _sweepStaleWorkerHttpCaches();
    _changed();
    return deleted;
  }

  /// Clears only cover/thumbnail disk caches and in-memory cover caches,
  /// preserving chapter page caches and offline downloads.
  Future<int> clearCoverCache() async {
    _coverEpoch++;
    final deleted = await _coverWrites
        .synchronized(() => _clearCacheDirectory(_coverCacheDir));
    _clearCoverMemoryCache();
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    _changed();
    return deleted;
  }

  Future<int> clearImageCache() async {
    _clearPageMemoryCache();
    var deleted = await _clearCacheDirectory(_imageCacheDir);
    _coverEpoch++;
    deleted += await _coverWrites
        .synchronized(() => _clearCacheDirectory(_coverCacheDir));
    deleted += await _sweepStaleWorkerHttpCaches();
    _clearCoverMemoryCache();
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    _changed();
    return deleted;
  }

  Future<void> deleteOffline(int chapterId) async {
    if (downloads.containsKey(chapterId) ||
        _downloadQueue.any((t) => t.chapterId == chapterId)) {
      _cancelledDownloads.add(chapterId);
    }
    final row = rows('SELECT offline FROM chapters WHERE id=?', [chapterId])
        .firstOrNull;
    if (row == null) return;
    final String? rawOffline = row['offline'] as String?;
    if (rawOffline == null) return;
    final dirsToDelete = <String>{};
    if (rawOffline.isNotEmpty) {
      dirsToDelete.add(rawOffline);
    }
    final resolved = _resolveOfflineDir(rawOffline);
    if (resolved != null && resolved.isNotEmpty) {
      dirsToDelete.add(resolved);
    }
    _transaction(() {
      db.execute('UPDATE chapters SET offline=NULL WHERE id=?', [chapterId]);
    });
    for (final dirPath in dirsToDelete) {
      await _removeDetachedDownload(dirPath);
    }
  }

  Future<void> batchDeleteOffline(Iterable<int> chapterIds) async {
    final ids = chapterIds.toSet().toList();
    if (ids.isEmpty) return;
    final dirsToDelete = <String>{};
    final toClear = <int>[];
    for (final chapterId in ids) {
      if (downloads.containsKey(chapterId) ||
          _downloadQueue.any((t) => t.chapterId == chapterId)) {
        _cancelledDownloads.add(chapterId);
      }
      final row = rows('SELECT offline FROM chapters WHERE id=?', [chapterId])
          .firstOrNull;
      if (row == null) continue;
      final String? rawOffline = row['offline'] as String?;
      if (rawOffline == null) continue;
      toClear.add(chapterId);
      if (rawOffline.isNotEmpty) {
        dirsToDelete.add(rawOffline);
      }
      final resolved = _resolveOfflineDir(rawOffline);
      if (resolved != null && resolved.isNotEmpty) {
        dirsToDelete.add(resolved);
      }
    }
    if (toClear.isNotEmpty) {
      _transaction(() {
        for (final chapterId in toClear) {
          db.execute(
              'UPDATE chapters SET offline=NULL WHERE id=?', [chapterId]);
        }
      });
    }
    for (final dirPath in dirsToDelete) {
      await _removeDetachedDownload(dirPath);
    }
  }

  static Duration? _extractRateLimitRetryDelay(Object error) {
    final msg = error.toString();
    if (!RegExp(r'\b429\b|too many requests|rate limit', caseSensitive: false)
        .hasMatch(msg)) {
      return null;
    }
    final retryAfterMatch =
        RegExp(r'retry-after\s*[:=]\s*(\d+(?:\.\d+)?)', caseSensitive: false)
            .firstMatch(msg);
    if (retryAfterMatch != null) {
      final seconds = double.tryParse(retryAfterMatch.group(1)!);
      if (seconds != null && seconds.isFinite && seconds >= 0) {
        final ms = (seconds * 1000).round().clamp(100, 30000);
        return Duration(milliseconds: ms);
      }
    }
    return const Duration(milliseconds: 1000);
  }

  static bool _isUnsupportedStreamingError(Object error) {
    if (error is UnsupportedError || error is UnimplementedError) return true;
    if (error is StateError) {
      final msg = error.message.toLowerCase();
      return msg.contains('不支持') ||
          msg.contains('unknown op') ||
          msg.contains('unsupported');
    }
    return false;
  }

  static int _asInt(Object? value, [int fallback = 0]) {
    if (value is int) return value;
    if (value is num && value.isFinite) return value.toInt();
    return fallback;
  }

  Future<void> _validateImageBytes(
    Uint8List data,
    JsonMap book,
    JsonMap ch,
    JsonMap page,
    int index,
  ) async {
    try {
      final codec = isAvifBytes(data)
          ? await decodeAvifToCodec(data)
          : await ui.instantiateImageCodec(
              data,
              targetWidth: 1,
              targetHeight: 1,
            );
      try {
        (await codec.getNextFrame()).image.dispose();
      } finally {
        codec.dispose();
      }
    } catch (_) {
      final badCache = File(
        p.join(_imageCacheDir, '${_onlineImageKey(book, ch, page, index)}.img'),
      );
      if (badCache.existsSync()) {
        try {
          await badCache.delete();
        } catch (_) {}
      }
      throw FormatException('第 ${index + 1} 页无法解码，下载未保存');
    }
  }

  final downloadProgress = ValueNotifier<int>(0);
  Timer? _progressTimer;

  void _updateDownloadProgress(int chapterId, double nextProgress) {
    final clamped = nextProgress.clamp(0.0, 1.0);
    downloads[chapterId] = clamped;
    for (final t in _downloadQueue) {
      if (t.chapterId == chapterId && t.status == 'downloading') {
        t.progress = clamped;
      }
    }
    // Only progress widgets need page updates. Queue state changes stay immediate.
    if (_disposed || _progressTimer != null) return;
    _progressTimer = Timer(const Duration(milliseconds: 150), () {
      _progressTimer = null;
      downloadProgress.value++;
    });
  }

  Future<bool> _tryStreamingDownload({
    required int chapterId,
    required JsonMap book,
    required JsonMap ch,
    required List<JsonMap> list,
    required Directory stage,
    required List<String?>? cbzExts,
  }) async {
    if (!LabsConfig.instance.unlocked ||
        !labsDownloadEnabled ||
        !host.supportsStreamingDownload ||
        (!p.isWithin(
                _canonicalPath(home.path), stage.resolveSymbolicLinksSync()) &&
            !p.isWithin(_canonicalPath(Directory.systemTemp.path),
                stage.resolveSymbolicLinksSync()))) {
      return false;
    }
    final sourceId = book['source'].toString();
    final resolved = await _pluginLock.synchronized(() async {
      final row =
          rows('SELECT jar FROM sources WHERE id=?', [sourceId]).firstOrNull;
      if (row == null) return null;
      final runtime = _runtime;
      final jar = row['jar'] as String;
      if (_stopping.contains(jar) || _stopping.contains(runtime)) {
        throw StateError('插件正在停用');
      }
      final state = secret('session.$sourceId');
      return (
        jar: jar,
        runtime: runtime,
        profileId: option('profile.$sourceId', '0'),
        sessionState: state.isEmpty ? null : jsonDecode(state) as JsonMap,
      );
    });
    final taskId =
        'ch-$chapterId-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 20)}';
    final pagesPayload = <JsonMap>[
      for (var i = 0; i < list.length; i++)
        {
          'index': i,
          'url': (list[i]['url'] ?? '').toString(),
          'image': (list[i]['image'] ?? list[i]['imageUrl'] ?? '').toString(),
        },
    ];
    try {
      await host.dlEnqueue(
        source: sourceId,
        taskId: taskId,
        outputDir: stage.path,
        pages: pagesPayload,
        maxChapters: effectiveDownloadChapters,
        maxGlobalImages: effectiveGlobalImageConcurrency,
        jar: resolved?.jar,
        runtime: resolved?.runtime,
        profileId: resolved?.profileId ?? '0',
        session: resolved == null ? null : () => resolved.sessionState,
      );
    } catch (e) {
      if (_isUnsupportedStreamingError(e) ||
          e.toString().contains('outputDir escapes allowed root directory')) {
        return false;
      }
      rethrow;
    }

    var lastReportedCompleted = -1;
    var streamingActive = true;
    _activeStreamingChapters++;
    try {
      while (true) {
        if (_disposed || _cancelledDownloads.contains(chapterId)) {
          throw const _DownloadCancelled();
        }
        final status = await host.dlStatus(taskId);
        final state = (status['state'] ?? '').toString();
        final completed = _asInt(status['completed']);
        final total = max(_asInt(status['total'], list.length), 1);
        final globalActive = _asInt(
          status['globalActiveRequests'] ?? status['activeRequests'],
        );
        final globalPeak = _asInt(
          status['globalPeakRequests'] ?? status['peakRequests'],
        );
        _activeStreamingImageRequests = globalActive;
        if (globalPeak > _peakStreamingImageRequests) {
          _peakStreamingImageRequests = globalPeak;
        }
        if (completed != lastReportedCompleted) {
          lastReportedCompleted = completed;
          _updateDownloadProgress(chapterId, .85 * completed / total);
        }
        if (state == 'not_found') {
          streamingActive = false;
          // The worker restarted or dropped this job. Retry via page requests.
          _updateDownloadProgress(chapterId, 0);
          return false;
        }
        if (state == 'completed') {
          streamingActive = false;
          break;
        }
        if (state == 'cancelled') {
          streamingActive = false;
          throw const _DownloadCancelled();
        }
        if (state == 'failed') {
          streamingActive = false;
          final rawErrors = status['errors'];
          final errors = switch (rawErrors) {
            List list => list
                .map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList(),
            Map map => map.entries
                .map((e) => '第 ${e.key} 页: ${e.value}')
                .where((s) => s.isNotEmpty)
                .toList(),
            _ => const <String>[],
          };
          throw StateError(
            errors.isNotEmpty ? errors.join('; ') : '章节下载失败',
          );
        }
        if (state != 'queued' && state != 'running') {
          throw StateError('下载器返回未知任务状态：$state');
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }

      for (var i = 0; i < list.length; i++) {
        if (_disposed || _cancelledDownloads.contains(chapterId)) {
          throw const _DownloadCancelled();
        }
        // Reserve a decode slot before loading a potentially large image.
        await _imageDecodeSemaphore.withPermit(() async {
          if (_disposed || _cancelledDownloads.contains(chapterId)) {
            throw const _DownloadCancelled();
          }
          final imgFile = File(p.join(stage.path, '$i.img'));
          if (!await imgFile.exists()) {
            throw FormatException('第 ${i + 1} 页文件缺失，下载未保存');
          }
          final data = await imgFile.readAsBytes();
          if (data.isEmpty) {
            throw FormatException('第 ${i + 1} 页文件为空，下载未保存');
          }
          await _validateImageBytes(data, book, ch, list[i], i);
          if (cbzExts != null) {
            final ext = _sniffImageExtension(data);
            if (ext == '.img') throw const FormatException('无法识别 CBZ 图片格式');
            cbzExts[i] = ext;
          }
        });
      }
      _completedPages += list.length;
      _updateDownloadProgress(chapterId, .90);
      return true;
    } finally {
      if (streamingActive && !_disposed && host.hasActiveWorker) {
        try {
          await host
              .dlCancel(taskId)
              .timeout(const Duration(seconds: 3))
              .catchError((_) => <String, dynamic>{});
        } catch (_) {}
      }
      _activeStreamingChapters = max(0, _activeStreamingChapters - 1);
      if (_activeStreamingChapters == 0) {
        _activeStreamingImageRequests = 0;
      }
    }
  }

  Future<void> download(JsonMap book, JsonMap ch) async {
    final int id = ch['id'];
    if (downloads.containsKey(id) ||
        book['source'] == 'local' ||
        _isOfflineComplete(ch['offline'] as String?)) {
      return;
    }
    if (_cancelledDownloads.contains(id)) {
      _cancelledDownloads.remove(id);
      throw const _DownloadCancelled();
    }
    downloads[id] = 0;
    _activeChapters++;
    if (_activeChapters > _peakChapters) {
      _peakChapters = _activeChapters;
    }
    if (!_disposed) notifyListeners();
    Directory? stage;
    String? journalPath;
    ZipFileEncoder? writer;
    final adapter = externalDownloader;
    final label = adapter?.label ?? '外部下载器';
    final useExternal = adapter != null && adapter.installed;
    final asCbz = downloadAsCbz || useExternal;
    var hasSlot = false;
    final withMetadata = embedComicInfo;
    try {
      final task = _downloadQueue.where((t) => t.chapterId == id).firstOrNull;
      void reportRoute(String route) {
        if (_disposed || task == null || task.route == route) return;
        task.route = route;
        notifyListeners();
      }

      reportRoute('正在获取分页');
      // Broken offline data must never be the input to its own repair.
      final list = await pages(book, {...ch, 'offline': null});
      if (_disposed || _cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      final dir = _chapterParent(book, ch);
      stage = await dir.createTemp('chapter-$id-');
      _registerStage(stage);
      journalPath = stage.resolveSymbolicLinksSync();
      _syncGlobalImageSemaphoreLimit();
      final cbzExts = asCbz ? List<String?>.filled(list.length, null) : null;

      final finalArchive = File(p.join(stage.path, 'chapter.cbz'));
      final archiveFile =
          useExternal ? File('${finalArchive.path}.tmp') : finalArchive;
      final staging = stage;
      var packed = 0;

      // Pages can finish out of order. Publish only the contiguous prefix.
      Future<void> packReady() async {
        while (packed < list.length && cbzExts![packed] != null) {
          if (_disposed || _cancelledDownloads.contains(id)) {
            throw const _DownloadCancelled();
          }
          final img = File(p.join(staging.path, '$packed.img'));
          final data = await img.readAsBytes();
          final name = '${(packed + 1).toString().padLeft(4, '0')}${cbzExts[packed]!}';
          writer!.addArchiveFile(ArchiveFile(name, data.length, data)..compress = false);
          await img.delete();
          packed++;
        }
      }

      reportRoute(
          adapter != null && !useExternal ? '未找到 $label，使用内置下载' : '正在下载图片');
      // Create one placeholder at a time per active chapter. Only verified
      // pages contribute to progress, and the stage stays private until commit.
      for (var i = 0; i < list.length; i++) {
        if (_disposed || _cancelledDownloads.contains(id)) {
          throw const _DownloadCancelled();
        }
        await File(p.join(staging.path, '$i.img')).create(exclusive: true);
      }
      if (_disposed || _cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      final handledByStreaming = await _tryStreamingDownload(
        chapterId: id,
        book: book,
        ch: ch,
        list: list,
        stage: stage,
        cbzExts: cbzExts,
      );

      if (!handledByStreaming) {
        final effectiveThreads = effectiveGlobalImageConcurrency;
        final workerCount =
            list.length < effectiveThreads ? list.length : effectiveThreads;
        var nextIndex = 0;
        var completed = 0;
        Object? firstError;
        StackTrace? firstStack;

        Future<void> runWorker() async {
          while (true) {
            if (firstError != null) return;
            if (_disposed || _cancelledDownloads.contains(id)) {
              firstError ??= const _DownloadCancelled();
              return;
            }
            final i = nextIndex++;
            if (i >= list.length) return;
            final page = list[i];
            try {
              var retries = 0;
              while (true) {
                await _globalImageSemaphore.acquire();
                Duration? retryDelay;
                try {
                  if (firstError != null) return;
                  if (_disposed || _cancelledDownloads.contains(id)) {
                    firstError ??= const _DownloadCancelled();
                    return;
                  }
                  // Keep the permit until the bytes are decoded and persisted.
                  // Otherwise 12 chapters can retain 12 times the global limit.
                  late Uint8List data;
                  try {
                    data = await image(book, ch, page, i, useCache: false);
                  } catch (e) {
                    retryDelay = _extractRateLimitRetryDelay(e);
                    if (retryDelay == null || retries >= 3) rethrow;
                    retries++;
                  }
                  if (retryDelay == null) {
                    if (firstError != null) return;
                    if (_disposed || _cancelledDownloads.contains(id)) {
                      firstError ??= const _DownloadCancelled();
                      return;
                    }
                    await _imageDecodeSemaphore.withPermit(
                        () => _validateImageBytes(data, book, ch, page, i));
                    if (firstError != null) return;
                    if (_disposed || _cancelledDownloads.contains(id)) {
                      firstError ??= const _DownloadCancelled();
                      return;
                    }
                    await File(p.join(staging.path, '$i.img')).writeAsBytes(data, flush: true);
                    if (cbzExts != null) {
                      final ext = _sniffImageExtension(data);
                      if (ext == '.img') throw const FormatException('无法识别 CBZ 图片格式');
                      cbzExts[i] = ext;
                    }
                    completed++;
                    _completedPages++;
                    _updateDownloadProgress(id, .90 * completed / list.length);
                    break;
                  }
                } finally {
                  _globalImageSemaphore.release();
                }
                if (firstError != null) return;
                if (_disposed || _cancelledDownloads.contains(id)) {
                  firstError ??= const _DownloadCancelled();
                  return;
                }
                await Future<void>.delayed(retryDelay);
              }
            } catch (e, st) {
              firstError ??= e;
              firstStack ??= st;
              return;
            }
          }
        }

        await Future.wait(List.generate(workerCount, (_) => runWorker()));
        if (firstError != null) {
          if (firstError is _DownloadCancelled) throw firstError!;
          Error.throwWithStackTrace(
              firstError!, firstStack ?? StackTrace.current);
        }
      }
      if (_disposed || _cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      final xml =
          withMetadata ? buildComicInfoXml(book, ch, list.length) : null;
      if (asCbz) {
        reportRoute("正在打包 CBZ");
        writer ??= ZipFileEncoder()..create(archiveFile.path);
        await packReady();
        if (xml != null) {
          final data = utf8.encode(xml);
          writer
              .addArchiveFile(ArchiveFile('ComicInfo.xml', data.length, data));
        }
        final archive = writer;
        writer = null;
        await archive.close();
        if (useExternal) {
          if (_localPages(archiveFile.path).length != list.length) {
            throw const FormatException('CBZ 页数校验失败');
          }
          reportRoute('等待 $label 章节任务');
          _updateDownloadProgress(id, .95);
          while (!_mdmSlots.tryAcquire()) {
            if (_disposed || _cancelledDownloads.contains(id)) {
              throw const _DownloadCancelled();
            }
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          hasSlot = true;
          final title = _sanitizeExportName("${book['title']} - ${ch['name']}",
              maxLength: 72);
          final verified = await adapter.receiveChapter(
            archive: archiveFile,
            fileName: '$title-$id.cbz',
            finished: () => true,
            cancelled: () => _disposed || _cancelledDownloads.contains(id),
            onSubmitted: () => reportRoute('$label · 整话 CBZ（${list.length} 页）'),
          );
          if (verified && adapter.expectsFile) {
            await archiveFile.delete();
          } else {
            await archiveFile.rename(finalArchive.path);
          }
          reportRoute(verified
              ? (adapter.expectsFile
                  ? '$label 整话校验完成'
                  : '$label 已接收整话，保留本地 CBZ')
              : '$label 未完成，保留本地 CBZ');
        }
        if (_readValidOfflineCount(stage.path) != list.length) {
          throw const FormatException('CBZ 页数校验失败');
        }
      } else {
        if (xml != null) {
          await File(p.join(stage.path, 'ComicInfo.xml'))
              .writeAsString(xml, flush: true);
        }
        final indexTmp = await File(p.join(stage.path, 'index.json.tmp'))
            .writeAsString(jsonEncode(list.length), flush: true);
        await indexTmp.rename(p.join(stage.path, 'index.json'));
      }
      if (_disposed || _cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      final previousOffline = rows(
        'SELECT offline FROM chapters WHERE id=?',
        [id],
      ).firstOrNull?['offline'] as String?;
      _transaction(() {
        db.execute(
            'UPDATE chapters SET offline=? WHERE id=?', [staging.path, id]);
        db.execute('DELETE FROM pending_downloads WHERE path=?', [journalPath]);
      });
      try {
        File(p.join(staging.path, _pendingMarker)).deleteSync();
      } on FileSystemException {
        // The database reference protects a committed chapter.
      }
      stage = null;
      _updateDownloadProgress(id, 1.0);
      if (!isBookHidden(book['id'])) {
        HimeEventBus.emitAppEvent(HimeEventBus.downloadCompleted);
      }
      if (notifyEnabled && !isBookHidden(book['id'])) {
        try {
          onDownloaded?.call(book['title'] ?? '', ch['name'] ?? '');
        } catch (_) {
          // A notification failure must not invalidate a committed download.
        }
      }
      if (previousOffline != null) {
        await _removeDetachedDownload(previousOffline);
      }
    } on _DownloadCancelled {
      rethrow;
    } catch (_) {
      if (_cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      rethrow;
    } finally {
      if (hasSlot) _mdmSlots.release();
      if (_activeChapters > 0) _activeChapters--;
      downloads.remove(id);
      _cancelledDownloads.remove(id);
      if (!_disposed) notifyListeners();
      if (writer != null) {
        try {
          await writer.close();
        } catch (_) {}
      }
      if (stage != null) {
        try {
          await stage.delete(recursive: true);
          if (!_disposed && journalPath != null) {
            db.execute(
                'DELETE FROM pending_downloads WHERE path=?', [journalPath]);
          }
        } catch (_) {}
      }
    }
  }

  void checkpoint() {
    if (_disposed) return;
    db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _unregisterLabsResetHook?.call();
    _unregisterLabsResetHook = null;
    _timer?.cancel();
    _progressTimer?.cancel();
    downloadProgress.dispose();
    _scheduledCoverBatches.clear();
    for (final queue in _pendingCovers.values) {
      for (final req in queue) {
        if (!req.completer.isCompleted) {
          req.completer.completeError(StateError('Library disposed'));
        }
      }
    }
    _pendingCovers.clear();
    _pluginOpQueue.clear();
    _pluginOps.clear();
    _pluginOpFutures.clear();
    for (final completer in _pluginOpCompleters.values.toList()) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('已关闭'));
      }
    }
    _pluginOpCompleters.clear();
    _clearCoverMemoryCache();
    _clearPageMemoryCache();
    unawaited(host.close());
    try {
      db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    } catch (_) {}
    db.dispose();
    super.dispose();
  }
}

class _CoverBatchReq {
  final int epoch;
  _CoverBatchReq({
    required this.epoch,
    required this.key,
    required this.url,
    required this.completer,
  });
  final String key;
  final String url;
  final Completer<Uint8List> completer;
}
