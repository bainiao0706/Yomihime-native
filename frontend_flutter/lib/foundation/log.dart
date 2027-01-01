import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pica_comic/utils/extensions.dart';

void log(String content,
    [String title = "debug", LogLevel level = LogLevel.info]) {
  LogManager.addLog(level, title, content);
}

class LogManager {
  static final List<Log> _logs = <Log>[];

  static List<Log> get logs => _logs;

  static final changes = ValueNotifier<int>(0);

  static const maxLogLength = 3000;

  static const maxLogNumber = 500;

  static bool ignoreLimitation = false;

  static bool verboseNetwork = false;

  /// Log verbosity filter (cycle-free; wired by SuwayomiService):
  /// - `0`: errors only
  /// - `1`: error + warning + info (default)
  /// - `2`: verbose / all
  static int logLevelFilter = 1;

  static bool _shouldRecord(LogLevel level) {
    final filter = logLevelFilter.clamp(0, 2);
    if (filter == 0) {
      return level == LogLevel.error;
    }
    return true;
  }

  static void syncVerboseNetwork(bool value) => verboseNetwork = value;

  static void printWarning(String text) {
    debugPrint('\x1B[33m$text\x1B[0m');
  }

  static void printError(String text) {
    debugPrint('\x1B[31m$text\x1B[0m');
  }

  static void addLog(LogLevel level, String title, String content) {
    if (!_shouldRecord(level)) {
      return;
    }

    if (!ignoreLimitation && content.length > maxLogLength) {
      content = "${content.substring(0, maxLogLength)}...";
    }

    final newLog = Log(level, title, content);
    title = newLog.title;
    content = newLog.content;
    if (kDebugMode) {
      switch (level) {
        case LogLevel.error:
          printError("$title: $content");
        case LogLevel.warning:
          printWarning("$title: $content");
        case LogLevel.info:
          debugPrint("$title: $content");
      }
    }

    if (newLog == _logs.lastOrNull) {
      return;
    }

    _logs.add(newLog);
    writeLog(newLog);
    if (_logs.length > maxLogNumber) {
      var res = _logs.remove(
          _logs.firstWhereOrNull((element) => element.level == LogLevel.info));
      if (!res) {
        _logs.removeAt(0);
      }
    }
    changes.value++;
  }

  static void clear() {
    flush();
    _logs.clear();
    changes.value++;
  }

  @override
  String toString() {
    var res = "Logs\n\n";
    for (var log in _logs) {
      res += log.toString();
    }
    return res;
  }

  static File? logFile;
  static File? previousLogFile;
  static final List<String> _buffer = <String>[];
  static Timer? _flushTimer;
  static Future<void> _flushChain = Future<void>.value();
  static const int _maxLogFileBytes = 5 * 1024 * 1024;

  static void rotateLogFile(File? file) {
    flush();
    logFile = file;
    previousLogFile = null;
    if (file == null) return;
    _flushChain = _flushChain.then((_) async {
      final previous = File('${file.path}.previous');
      try {
        if (await previous.exists()) await previous.delete();
        if (await file.exists()) {
          await file.rename(previous.path);
          previousLogFile = previous;
        }
      } catch (e) {
        debugPrint('Failed to keep previous logs: $e');
      }
    }).catchError((Object e) {
      debugPrint('Failed to keep previous logs: $e');
    });
  }

  static void writeLog(Log log) {
    if (logFile == null) return;
    _buffer.add(log.toString());
    if (log.level == LogLevel.error || _buffer.length >= 64) {
      flush();
      return;
    }
    _flushTimer ??= Timer(const Duration(milliseconds: 500), flush);
  }

  static void flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final file = logFile;
    if (_buffer.isEmpty || file == null) return;
    final data = _buffer.join();
    _buffer.clear();
    _flushChain = _flushChain.then((_) async {
      try {
        if (await file.exists()) {
          final size = await file.length();
          if (size > _maxLogFileBytes) {
            final previous = File('${file.path}.previous');
            if (await previous.exists()) {
              await previous.delete();
            }
            await file.rename(previous.path);
            previousLogFile = previous;
          }
        }
        await file.writeAsString(data, mode: FileMode.append, flush: true);
      } catch (e) {
        debugPrint('Failed to write logs: $e');
      }
    }).catchError((Object e) {
      debugPrint('Failed to write logs: $e');
    });
  }

  static const _previousTailBytes = 1 << 20;

  static Future<List<Log>> loadPreviousSession() async {
    await _flushChain;
    final file = previousLogFile;
    if (file == null || !await file.exists()) return const [];
    final raf = await file.open();
    Uint8List bytes;
    try {
      final length = await raf.length();
      final start =
          length > _previousTailBytes ? length - _previousTailBytes : 0;
      await raf.setPosition(start);
      bytes = await raf.read(length - start);
    } finally {
      await raf.close();
    }
    return compute(_parseBytes, bytes);
  }

  static List<Log> _parseBytes(Uint8List bytes) =>
      parse(utf8.decode(bytes, allowMalformed: true));

  static final _header = RegExp(
    r'^(error|warning|info) (.*) (\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+) $',
    multiLine: true,
  );

  static List<Log> parse(String text) {
    final matches = _header.allMatches(text).toList();
    final items = <Log>[];
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      final start = match.end < end ? match.end + 1 : end;
      final content = text.substring(start, end);
      var trimmed = content.length;
      while (trimmed > 0 && content.codeUnitAt(trimmed - 1) == 0x0A) {
        trimmed--;
      }
      items.add(Log(
        LogLevel.values.byName(match[1]!),
        match[2]!,
        content.substring(0, trimmed),
        DateTime.tryParse(match[3]!),
      ));
    }
    return items;
  }

  static String exportText(Iterable<Log> items, {String title = 'Logs'}) {
    final buffer = StringBuffer()
      ..writeln(title)
      ..writeln(
        'Platform: ${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion}',
      )
      ..writeln('Exported at: ${DateTime.now()}')
      ..writeln();
    for (final item in items) {
      buffer.write(item);
    }
    return buffer.toString();
  }

  static String exportFileName([DateTime? time]) {
    final value = time ?? DateTime.now();
    String two(int number) => number.toString().padLeft(2, '0');
    return 'logs-${value.year}${two(value.month)}${two(value.day)}'
        '-${two(value.hour)}${two(value.minute)}${two(value.second)}.txt';
  }
}

class Log {
  final LogLevel level;
  final String title;
  final String content;
  final DateTime time;

  @override
  toString() => "${level.name} $title $time \n$content\n\n";

  // Apply the same policy to current entries and parsed previous sessions.
  static final _sensitiveHeader = RegExp(
    r'\b(authorization|proxy-authorization|cookie|set-cookie|x-api-key|x-auth-token)[ \t]*[:=][^\r\n]*',
    caseSensitive: false,
  );
  static final _url = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);

  static String _sanitize(String text) => text
      .replaceAllMapped(_sensitiveHeader, (m) => '${m[1]}: <redacted>')
      .replaceAllMapped(_url, (m) {
        final uri = Uri.tryParse(m[0]!);
        if (uri == null || uri.host.isEmpty) return '<url>';
        if (uri.userInfo.isEmpty && !uri.hasQuery && !uri.hasFragment) {
          return m[0]!;
        }
        return '${uri.scheme}://${uri.host}/<redacted>';
      });

  Log(this.level, String title, String content, [DateTime? time])
      : title = _sanitize(title).replaceAll(RegExp(r'[\r\n]+'), ' '),
        content = _sanitize(content),
        time = time ?? DateTime.now();

  static void info(String title, String message) {
    LogManager.addLog(LogLevel.info, title, message);
  }

  static void warning(String title, String message) {
    LogManager.addLog(LogLevel.warning, title, message);
  }

  static void error(String title, Object message, [Object? stackTrace]) {
    var content = message.toString();
    if (stackTrace != null) content += '\n$stackTrace';
    LogManager.addLog(LogLevel.error, title, content);
  }

  static List<Log> get logs => LogManager.logs;

  static ValueNotifier<int> get changes => LogManager.changes;

  static bool get ignoreLimitation => LogManager.ignoreLimitation;

  static set ignoreLimitation(bool value) =>
      LogManager.ignoreLimitation = value;

  static bool get verboseNetwork => LogManager.verboseNetwork;

  static int get logLevelFilter => LogManager.logLevelFilter;

  static set logLevelFilter(int value) => LogManager.logLevelFilter = value;

  static void syncVerboseNetwork(bool value) =>
      LogManager.syncVerboseNetwork(value);

  static void flush() => LogManager.flush();

  static void clear() => LogManager.clear();

  static Future<List<Log>> loadPreviousSession() =>
      LogManager.loadPreviousSession();

  static String exportText(Iterable<Log> items, {String title = 'Logs'}) =>
      LogManager.exportText(items, title: title);

  static String exportFileName() => LogManager.exportFileName();

  @override
  bool operator ==(Object other) {
    if (other is! Log) return false;
    return other.level == level &&
        other.title == title &&
        other.content == content;
  }

  @override
  int get hashCode => level.hashCode ^ title.hashCode ^ content.hashCode;
}

typedef LogItem = Log;

enum LogLevel { error, warning, info }
