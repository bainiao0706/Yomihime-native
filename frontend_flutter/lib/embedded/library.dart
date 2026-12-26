import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random;
import 'dart:ui' as ui;
import 'dart:typed_data' show BytesBuilder;

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:synchronized/synchronized.dart';
import 'secrets.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show Database;
import 'package:pica_comic/foundation/sqlite_connection.dart';
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';
import 'package:pica_comic/foundation/log.dart' show LogLevel, LogManager;
import 'package:pica_comic/network/http_client.dart';
import 'extension_host.dart';
part 'catalog.dart';
part 'sync.dart';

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
}

class Library extends ChangeNotifier {
  Library(this.home, {String? bundle, ExtensionHost? host}) {
    home.createSync(recursive: true);
    db = openSqliteDatabase(p.join(home.path, 'library.sqlite3'));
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
      CREATE TABLE IF NOT EXISTS options(key TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS categories(name TEXT PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS membership(book INTEGER REFERENCES books(id), category TEXT REFERENCES categories(name) ON DELETE CASCADE ON UPDATE CASCADE, PRIMARY KEY(book,category));
      CREATE TABLE IF NOT EXISTS packages(repo TEXT, pkg TEXT, code INTEGER NOT NULL, jar TEXT UNIQUE REFERENCES plugins(jar) ON DELETE CASCADE, PRIMARY KEY(repo,pkg));
      CREATE TABLE IF NOT EXISTS tracks(book INTEGER PRIMARY KEY REFERENCES books(id), media INTEGER NOT NULL, synced INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS repositories(url TEXT PRIMARY KEY, automatic INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS chapter_meta(chapter INTEGER PRIMARY KEY REFERENCES chapters(id), number REAL, marked INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS category_meta(
        category TEXT PRIMARY KEY REFERENCES categories(name) ON DELETE CASCADE ON UPDATE CASCADE,
        is_hidden INTEGER NOT NULL DEFAULT 0,
        include_in_update INTEGER NOT NULL DEFAULT 1,
        sort_key TEXT NOT NULL DEFAULT '',
        sort_asc INTEGER NOT NULL DEFAULT 0
      );
    ''');
    _ensureColumn('chapter_meta', 'scanlator', "TEXT NOT NULL DEFAULT ''");
    _ensureColumn('chapter_meta', 'uploaded', 'INTEGER NOT NULL DEFAULT 0');
    _cleanupStaleOfflineDirs();
  }

  void _ensureColumn(String table, String column, String definition) {
    final cols = db.select('PRAGMA table_info($table)');
    if (cols.any((row) => row['name'] == column)) return;
    db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  final Directory home;
  late final ExtensionHost host;
  late final Database db;
  final downloads = <int, double>{};
  final _downloadQueue = <DownloadTask>[];
  bool _downloadsPaused = false;
  bool _drainingQueue = false;
  final _cancelledDownloads = <int>{};
  final _stopping = <String>{};
  final _pluginLock = Lock();
  final _syncLock = Lock();
  Timer? _timer;
  bool _running = false;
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
    _changed();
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
      enqueueDownload(book, ch);
      queued++;
    }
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
  void setCustomDownloadDir(String dir) {
    final trimmed = dir.trim();
    if (trimmed.isEmpty) {
      setOption('dl.dir', '');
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
    setOption('dl.dir', trimmed);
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

  List<JsonMap> get updateErrors {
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

  void recordUpdateError(String bookTitle, String message) {
    final current = List<JsonMap>.from(updateErrors);
    current.insert(0, {
      'book': bookTitle,
      'message': message,
      'time': DateTime.now().toIso8601String(),
    });
    if (current.length > 100) {
      current.removeRange(100, current.length);
    }
    setOption('updates.errors', jsonEncode(current));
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

  Future<int> exportTachibk(String path) => host.writeBackup(path, snapshot());

  List<DownloadTask> get downloadQueue => List.unmodifiable(_downloadQueue);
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
    if (!_enqueueSingle(book, ch)) return;
    _changed();
    if (!_downloadsPaused) {
      unawaited(_drainDownloadQueue());
    }
  }

  int enqueueUnreadDownloads(int bookId, {int? limit}) {
    final bookRow = rows('SELECT * FROM books WHERE id=?', [bookId]).firstOrNull;
    if (bookRow == null || bookRow['source'] == 'local') return 0;
    final candidates = <JsonMap>[];
    for (final ch in chapters(bookId)) {
      if (ch['active'] != 1 || ((ch['finished'] as int?) ?? 0) != 0) continue;
      if (_isOfflineComplete(ch['offline'] as String?)) continue;
      final int id = ch['id'] as int;
      if (downloads.containsKey(id)) continue;
      final existing =
          _downloadQueue.where((t) => t.chapterId == id).firstOrNull;
      if (existing != null && existing.status != 'failed') continue;
      candidates.add(ch);
      if (limit != null && limit > 0 && candidates.length >= limit) break;
    }
    var added = 0;
    for (final ch in candidates) {
      if (_enqueueSingle(bookRow, ch)) added++;
    }
    if (added > 0) {
      _changed();
      if (!_downloadsPaused) {
        unawaited(_drainDownloadQueue());
      }
    }
    return added;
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
    final downloadingIdx =
        _downloadQueue.indexWhere((t) => t.status == 'downloading');
    final minIndex = downloadingIdx >= 0 ? downloadingIdx + 1 : 0;
    if (minIndex >= _downloadQueue.length) return;
    final target = (index + delta).clamp(minIndex, _downloadQueue.length - 1);
    if (target == index) return;
    final task = _downloadQueue.removeAt(index);
    _downloadQueue.insert(target, task);
    _changed();
  }

  int rebuildDownloadAll() {
    final eligibleBooks = rows('''
      SELECT b.* FROM books b
      WHERE b.favorite=1 AND b.source!='local'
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

  Future<void> _drainDownloadQueue() async {
    if (_drainingQueue || _downloadsPaused || _disposed) return;
    _drainingQueue = true;
    try {
      while (!_downloadsPaused && !_disposed) {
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
          }
        } finally {
          _cancelledDownloads.remove(id);
          _changed();
        }
      }
    } finally {
      _drainingQueue = false;
    }
  }
  static const _maxCoverCacheEntries = 64;
  final _inFlight = <String, Future<Uint8List>>{};
  final _coverCache = <String, Uint8List>{};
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

  void _putCachedCover(String key, Uint8List bytes) {
    _coverCache.remove(key);
    _coverCache[key] = bytes;
    while (_coverCache.length > _maxCoverCacheEntries) {
      _coverCache.remove(_coverCache.keys.first);
    }
  }

  Future<String?> _writeCacheFileAtomically(
      String dirPath, String fileName, Uint8List bytes) async {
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
      await tmpFile.writeAsBytes(bytes, flush: true);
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
    if (!_disposed) notifyListeners();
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
        if (p.isWithin(_canonicalPath(root), resolved)) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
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

  int? _readValidOfflineCount(String dir) {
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

  void _cleanupStaleOfflineDirs() {
    final roots = <String>[
      p.join(home.path, 'offline'),
      if (customDownloadDir.trim().isNotEmpty) customDownloadDir.trim(),
    ];
    final live = rows('SELECT offline FROM chapters WHERE offline IS NOT NULL')
        .map((r) => _normalizedFsPath(r['offline'] as String))
        .toSet();
    final liveNames = live
        .map((path) => Platform.isWindows
            ? p.basename(path).toLowerCase()
            : p.basename(path))
        .toSet();
    final visitedRoots = <String>{};
    for (final rootPath in roots) {
      final normRoot = _normalizedFsPath(rootPath);
      if (!visitedRoots.add(normRoot)) continue;
      final root = Directory(rootPath);
      if (!root.existsSync()) continue;
      try {
        for (final entity
            in root.listSync(followLinks: false).whereType<Directory>()) {
          final name = p.basename(entity.path);
          if (!name.startsWith('chapter-')) continue;
          final normName = Platform.isWindows ? name.toLowerCase() : name;
          if (live.contains(_normalizedFsPath(entity.path)) ||
              liveNames.contains(normName)) {
            continue;
          }
          if (!_isManagedOfflineDir(entity.path)) continue;
          try {
            entity.deleteSync(recursive: true);
          } catch (_) {}
        }
      } catch (_) {}
    }
  }

  List<JsonMap> get books =>
      rows('SELECT * FROM books WHERE favorite=1 ORDER BY id DESC');
  List<JsonMap> get sources => rows('SELECT * FROM sources ORDER BY name');
  List<JsonMap> get plugins =>
      rows('SELECT * FROM plugins ORDER BY runtime DESC,label');
  List<JsonMap> chapters(int book) => rows('''
    SELECT c.*, m.number, coalesce(m.scanlator,'') AS scanlator, coalesce(m.uploaded,0) AS uploaded
    FROM chapters c
    LEFT JOIN chapter_meta m ON m.chapter=c.id
    WHERE c.book=? AND (c.active=1 OR c.offline IS NOT NULL)
    ORDER BY c.ordinal, c.id
  ''', [book]);
  JsonMap book(int id) => rows('SELECT * FROM books WHERE id=?', [id]).single;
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
    List<String> genres = <String>[];
    final rawGenres = row['genres'];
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

  List<JsonMap> recent({
    bool history = false,
    bool offline = false,
    bool deduplicateBooks = false,
  }) {
    if (history && !offline && deduplicateBooks) {
      return rows('''
        SELECT c.*, b.title FROM chapters c JOIN books b ON c.book=b.id
        WHERE c.visited>0 AND NOT EXISTS (
          SELECT 1 FROM chapters c2
          WHERE c2.book=c.book AND c2.visited>0
            AND (c2.visited>c.visited OR (c2.visited=c.visited AND c2.id>c.id))
        )
        ORDER BY c.visited DESC, c.id DESC LIMIT 1000
      ''');
    }
    return rows('''
      SELECT c.*, b.title FROM chapters c JOIN books b ON c.book=b.id
      WHERE ${offline ? 'c.offline IS NOT NULL' : history ? 'c.visited>0' : 'b.favorite=1 AND c.active=1'}
      ORDER BY ${history ? 'c.visited' : 'c.added'} DESC,c.id DESC LIMIT 1000
    ''');
  }

  void clearHistory({int? bookId, int? chapterId}) => _transaction(() {
        if (chapterId != null) {
          db.execute('UPDATE chapters SET visited=0 WHERE id=?', [chapterId]);
        } else if (bookId != null) {
          db.execute('UPDATE chapters SET visited=0 WHERE book=?', [bookId]);
        } else {
          db.execute('UPDATE chapters SET visited=0 WHERE visited>0');
        }
      });

  void favorite(int id, bool value) => _transaction(() => db
      .execute('UPDATE books SET favorite=? WHERE id=?', [value ? 1 : 0, id]));
  void batchFavorite(Iterable<int> bookIds, bool value) {
    final ids = bookIds.toSet().toList();
    if (ids.isEmpty) return;
    final fav = value ? 1 : 0;
    _transaction(() {
      for (final id in ids) {
        db.execute('UPDATE books SET favorite=? WHERE id=?', [fav, id]);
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

  void markChaptersRead(Iterable<int> chapterIds, bool read) {
    final ids = chapterIds.toSet().toList();
    if (ids.isEmpty) return;
    _transaction(() {
      final now = _now;
      for (final id in ids) {
        if (read) {
          db.execute(
              'UPDATE chapters SET finished=1, visited=max(visited,?) WHERE id=?',
              [now, id]);
        } else {
          db.execute('UPDATE chapters SET finished=0 WHERE id=?', [id]);
        }
      }
    });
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
  void bookmark(int id, bool value) => _transaction(() {
        db.execute(
            'UPDATE chapters SET bookmark=? WHERE id=?', [value ? 1 : 0, id]);
        db.execute(
            'INSERT INTO chapter_meta(chapter,marked) VALUES(?,?) ON CONFLICT(chapter) DO UPDATE SET marked=excluded.marked',
            [id, _now]);
      });
  void progress(int chapter, int page, int total, {bool finished = false}) {
    if (total < 1 || page < 1 || page > total) return;
    db.execute(
        'UPDATE chapters SET page=?, total=?, visited=?, finished=max(finished,?) WHERE id=?',
        [page, total, _now, finished ? 1 : 0, chapter]);
    if (!_disposed && finished && autoDeleteReadOffline) {
      final ch = rows('SELECT offline FROM chapters WHERE id=?', [chapter])
          .firstOrNull;
      if (ch != null && ch['offline'] != null) {
        unawaited(deleteOffline(chapter));
      }
    }
  }

  String? get _runtime =>
      rows('SELECT jar FROM plugins WHERE runtime=1').firstOrNull?['jar'];
  Future<void> install(File file, {JsonMap? entry}) =>
      _pluginLock.synchronized(() async {
        final old = entry == null ? null : package(entry);
        if (old != null && (old['code'] as int) >= (entry!['code'] as int)) {
          throw StateError('已安装相同或更新版本');
        }
        final previous = old?['jar'];
        final digest = (await sha256.bind(file.openRead()).first).toString();
        final dir = Directory(p.join(home.path, 'extensions'))
          ..createSync(recursive: true);
        final jar = p.join(dir.path, '$digest.jar');
        if (rows('SELECT 1 FROM plugins WHERE jar=?', [jar]).isNotEmpty) {
          throw StateError('已安装该插件');
        }
        PluginSignature? sig;
        if (entry != null) {
          sig = PluginSignature.fromJson(await host.signature(file.path));
        }
        final temp = await dir.createTemp('check-');
        final target = p.join(temp.path, 'plugin.jar');
        try {
          final apk = p.extension(file.path).toLowerCase() == '.apk'
              ? p.join(temp.path, 'plugin.apk')
              : null;
          await file.copy(apk ?? target);
          final runtime = _runtime == previous ? null : _runtime;
          final result = await host.inspect(target,
              apk: apk, runtime: runtime, entry: entry);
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
          await File(target).rename(jar);
          _transaction(() {
            if (previous != null) {
              db.execute('DELETE FROM plugins WHERE jar=?', [previous]);
            }
            db.execute('INSERT INTO plugins VALUES(?,?,?)',
                [jar, p.basename(file.path), result.isEmpty ? 1 : 0]);
            if (entry != null) {
              db.execute('INSERT INTO packages VALUES(?,?,?,?)',
                  [entry['repo'], entry['pkg'], entry['code'], jar]);
              if (sig != null && sig.verified && sig.signers.isNotEmpty) {
                setOption(
                  'pkg.signers.${entry['repo']}::${entry['pkg']}',
                  jsonEncode(sig.signers),
                );
              }
            }
            for (final s in result) {
              db.execute('INSERT INTO sources VALUES(?,?,?,?)',
                  [s['id'], s['name'], s['lang'], jar]);
            }
          });
        } finally {
          await temp.delete(recursive: true);
        }
      });

  Future<void> uninstall(String jar) => _pluginLock.synchronized(() async {
        if (!plugins.any((e) => e['jar'] == jar) || !_stopping.add(jar)) return;
        try {
          await host.close();
          _transaction(
              () => db.execute('DELETE FROM plugins WHERE jar=?', [jar]));
        } finally {
          _stopping.remove(jar);
        }
      });

  Future<dynamic> _call(String source, JsonMap message) =>
      _pluginLock.synchronized(() async {
        final row =
            rows('SELECT jar FROM sources WHERE id=?', [source]).firstOrNull;
        if (row == null) throw StateError('原图源未安装，已下载的章节仍可阅读');
        final runtime = _runtime;
        if (_stopping.contains(row['jar']) || _stopping.contains(runtime)) {
          throw StateError('插件正在停用');
        }
        return host.request(row['jar'], source, message,
            profileId: option('profile.$source', '0'),
            runtime: runtime,
            session: message['op'] == 'site'
                ? null
                : () {
                    final state = secret('session.$source');
                    return state.isEmpty ? null : jsonDecode(state) as JsonMap;
                  });
      });

  Future<String> cover(JsonMap book) async {
    final String url = (book['cover'] as String?) ?? '';
    if (url.isEmpty) throw StateError('无封面');
    final String source = (book['source'] as String?) ?? '';
    final key =
        sha256.convert(utf8.encode(jsonEncode([source, url]))).toString();
    final memHit = _getCachedCover(key);
    if (memHit != null) return base64Encode(memHit);
    final diskFile = File(p.join(_coverCacheDir, '$key.img'));
    if (diskFile.existsSync()) {
      try {
        final diskBytes = await diskFile.readAsBytes();
        if (diskBytes.isNotEmpty) {
          _putCachedCover(key, diskBytes);
          return base64Encode(diskBytes);
        }
      } catch (_) {}
    }
    final bytes = await _inFlight.putIfAbsent('cover:$key', () async {
      try {
        final raw = await _call(
                source, {'op': 'image', 'url': url, 'image': url, 'index': 0})
            as String;
        if (raw.isEmpty) throw StateError('无封面');
        final Uint8List decoded;
        try {
          decoded = base64Decode(raw);
        } catch (_) {
          throw const FormatException('封面数据无效');
        }
        if (decoded.isEmpty) throw StateError('无封面');
        _putCachedCover(key, decoded);
        await _writeCacheFileAtomically(_coverCacheDir, '$key.img', decoded);
        return decoded;
      } finally {
        _inFlight.remove('cover:$key');
      }
    });
    return base64Encode(bytes);
  }

  Future<String> refreshCover(JsonMap book) async {
    final String url = (book['cover'] as String?) ?? '';
    if (url.isEmpty) throw StateError('无封面');
    final String source = (book['source'] as String?) ?? '';
    final key =
        sha256.convert(utf8.encode(jsonEncode([source, url]))).toString();
    _coverCache.remove(key);
    final diskFile = File(p.join(_coverCacheDir, '$key.img'));
    if (diskFile.existsSync()) {
      try {
        await diskFile.delete();
      } catch (_) {}
    }
    return cover(book);
  }

  Future<int> clearAllSessions() => _pluginLock.synchronized(() async {
        final allSessionRows = rows(
          "SELECT key, value FROM options WHERE key LIKE 'secret.session.%'",
        );
        final profileRows = rows(
          "SELECT key FROM options WHERE key LIKE 'profile.%'",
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
            db.execute("DELETE FROM options WHERE key LIKE 'secret.session.%'");
            for (final src in sourcesToRotate) {
              final current = int.tryParse(option('profile.$src', '0')) ?? 0;
              setOption('profile.$src', '${current + 1}');
            }
          });
        }
        await host.close();
        return cleared;
      });

  Future<JsonMap> search(String source, String text, int page,
          {JsonMap? filters, bool latest = false}) async =>
      await _call(source, {
        'op': 'search',
        'query': text,
        'page': page,
        'latest': latest,
        if (filters != null) 'filters': filters
      }) as JsonMap;

  Future<List<({JsonMap source, List<JsonMap> items, String? error})>>
      globalSearch(
    String query, {
    List<String>? sourceIds,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    if (sourceIds != null && sourceIds.isEmpty) return const [];
    final requested = sourceIds ?? searchSourceIds;
    final List<JsonMap> targets;
    if (requested.isNotEmpty) {
      final byId = <String, JsonMap>{
        for (final s in sources)
          if (s['id'] is String) s['id'] as String: s,
      };
      final seen = <String>{};
      targets = <JsonMap>[
        for (final id in requested)
          if (seen.add(id) && byId.containsKey(id)) byId[id]!,
      ];
    } else {
      final hidden = hiddenSources;
      targets = sources
          .where((s) => !hidden.contains(s['id'] as String? ?? ''))
          .toList();
    }
    final results = <({JsonMap source, List<JsonMap> items, String? error})>[];
    for (final source in targets) {
      final sourceId = source['id'] as String;
      try {
        final res = await search(sourceId, trimmed, 1);
        final rawItems = res['items'];
        final items = rawItems is List
            ? rawItems.whereType<JsonMap>().toList()
            : const <JsonMap>[];
        results.add((source: source, items: items, error: null));
      } catch (e) {
        results.add(
            (source: source, items: const <JsonMap>[], error: e.toString()));
      }
    }
    return results;
  }
  Future<({int added, int skipped})> importBackup(String path) async {
    final data = await host.readBackup(path);
    final total = data['total'];
    final rawBooks = data['books'];
    if (total is! int || total < 0 || rawBooks is! List) {
      throw const FormatException('备份数据格式无效');
    }
    return _transaction(() {
      int added = 0;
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
        final existing = rows('SELECT id FROM books WHERE source=? AND url=?',
            [source, url]);
        if (existing.isNotEmpty) continue;
        db.execute('INSERT INTO books(source,url,title,cover) VALUES (?,?,?,?)',
            [source, url, title, b['cover'] ?? '']);
        final bookId = db.lastInsertRowId;
        _mergeLabels(bookId, b['labels'] ?? []);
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
          db.execute(
              '''INSERT INTO chapters(book,url,name,ordinal,added,page,visited,finished,bookmark)
            VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(book,url) DO NOTHING''',
              [
                bookId,
                ch['url'],
                ch['name'],
                i,
                0,
                ch['page'],
                ch['visited'],
                ch['finished'],
                ch['bookmark']
              ]);
        }
        added++;
      }
      return (added: added, skipped: total - added);
    });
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

  Future<int> add(JsonMap info, {bool favorite = true}) async {
    final String source = info['source'], url = info['url'];
    final List<JsonMap> items = source == 'local'
        ? await _scanAsync(url)
        : (await _call(source,
                {'op': 'chapters', 'url': url, 'title': info['title']}) as List)
            .cast<JsonMap>();
    if (items.isEmpty) throw StateError('没有找到章节，保留原有目录');
    return _transaction(() {
      final existed = rows(
        'SELECT id FROM books WHERE source=? AND url=?',
        [source, url],
      ).isNotEmpty;
      final fav = favorite ? 1 : 0;
      db.execute(
          '''INSERT INTO books(source,url,title,cover,favorite) VALUES(?,?,?,?,?)
        ON CONFLICT(source,url) DO UPDATE SET title=excluded.title,cover=excluded.cover,favorite=${favorite ? '1' : 'books.favorite'}''',
          [source, url, info['title'], info['cover'] ?? '', fav]);
      final int id =
          rows('SELECT id FROM books WHERE source=? AND url=?', [source, url])
              .single['id'];
      if (!existed && favorite) {
        final defCat = defaultCategory;
        if (defCat.isNotEmpty && categories.contains(defCat)) {
          db.execute(
            'INSERT OR IGNORE INTO membership(book,category) VALUES(?,?)',
            [id, defCat],
          );
        }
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
    });
  }

  Future<List<JsonMap>> pages(JsonMap book, JsonMap ch) async {
    final String? offline = ch['offline'] as String?;
    if (offline != null) {
      final resolved = _resolveOfflineDir(offline);
      final count = resolved == null ? null : _readValidOfflineCount(resolved);
      if (resolved == null || count == null) {
        throw StateError('离线章节文件缺失或损坏，请重新下载');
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
      final file = File(page['offline']);
      if (!file.existsSync()) {
        throw StateError('离线页面文件缺失：${p.basename(file.path)}');
      }
      return file.readAsBytes();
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
    final cachedFile = File(p.join(_imageCacheDir, '$key.img'));
    if (useCache && cachedFile.existsSync()) {
      try {
        final cached = await cachedFile.readAsBytes();
        if (cached.isNotEmpty) return cached;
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
        await _writeCacheFileAtomically(_imageCacheDir, '$key.img', bytes);
        return bytes;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  Future<({Uint8List bytes, String filePath})> imageWithPath(
      JsonMap book, JsonMap ch, JsonMap page, int index) async {
    if (page['offline'] != null) {
      final String offlinePath = page['offline'] as String;
      final file = File(offlinePath);
      if (!file.existsSync()) {
        throw StateError('离线页面文件缺失：${p.basename(file.path)}');
      }
      return (bytes: await file.readAsBytes(), filePath: offlinePath);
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

  Future<int> clearImageCache() async {
    var deleted = 0;
    for (final dirPath in [_imageCacheDir, _coverCacheDir]) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      try {
        for (final entity
            in dir.listSync(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              await entity.delete();
              deleted++;
            } catch (_) {}
          }
        }
        await dir.delete(recursive: true);
      } catch (_) {}
    }
    _coverCache.clear();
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
      if (!_isManagedOfflineDir(dirPath)) continue;
      final dir = Directory(dirPath);
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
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
      if (!_isManagedOfflineDir(dirPath)) continue;
      final dir = Directory(dirPath);
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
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
    if (!_disposed) notifyListeners();
    Directory? stage;
    try {
      final list = await pages(book, ch);
      if (_disposed || _cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      final dir = _offlineRootDir();
      stage = await dir.createTemp('chapter-$id-');
      for (final (i, page) in list.indexed) {
        if (_disposed || _cancelledDownloads.contains(id)) {
          throw const _DownloadCancelled();
        }
        final data = await image(book, ch, page, i, useCache: false);
        if (_disposed || _cancelledDownloads.contains(id)) {
          throw const _DownloadCancelled();
        }
        try {
          final codec = isAvifBytes(data)
              ? await decodeAvifToCodec(data)
              : await ui.instantiateImageCodec(data,
                  targetWidth: 1, targetHeight: 1);
          try {
            (await codec.getNextFrame()).image.dispose();
          } finally {
            codec.dispose();
          }
        } catch (_) {
          final badCache = File(p.join(
              _imageCacheDir, '${_onlineImageKey(book, ch, page, i)}.img'));
          if (badCache.existsSync()) {
            try {
              await badCache.delete();
            } catch (_) {}
          }
          throw FormatException('第 ${i + 1} 页无法解码，下载未保存');
        }
        await File(p.join(stage.path, '$i.img'))
            .writeAsBytes(data, flush: true);
        final nextProgress = (i + 1) / list.length;
        downloads[id] = nextProgress;
        for (final t in _downloadQueue) {
          if (t.chapterId == id && t.status == 'downloading') {
            t.progress = nextProgress;
          }
        }
        if (!_disposed) notifyListeners();
      }
      if (_disposed || _cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      if (embedComicInfo) {
        final xml = buildComicInfoXml(book, ch, list.length);
        await File(p.join(stage.path, 'ComicInfo.xml'))
            .writeAsString(xml, flush: true);
      }
      final indexTmp = await File(p.join(stage.path, 'index.json.tmp'))
          .writeAsString(jsonEncode(list.length), flush: true);
      await indexTmp.rename(p.join(stage.path, 'index.json'));
      if (_disposed || _cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      final previousOffline = rows(
        'SELECT offline FROM chapters WHERE id=?',
        [id],
      ).firstOrNull?['offline'] as String?;
      db.execute('UPDATE chapters SET offline=? WHERE id=?', [stage.path, id]);
      stage = null;
      if (previousOffline != null && _isManagedOfflineDir(previousOffline)) {
        try {
          await Directory(previousOffline).delete(recursive: true);
        } catch (_) {}
      }
    } on _DownloadCancelled {
      rethrow;
    } catch (_) {
      if (_cancelledDownloads.contains(id)) {
        throw const _DownloadCancelled();
      }
      rethrow;
    } finally {
      downloads.remove(id);
      _cancelledDownloads.remove(id);
      if (!_disposed) notifyListeners();
      if (stage != null) {
        try {
          await stage.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    unawaited(host.close());
    db.dispose();
    super.dispose();
  }
}
