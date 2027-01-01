import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:pica_comic/foundation/sqlite_connection.dart';
import 'package:sqlite3/sqlite3.dart';

const _createCookiesTableSql = '''
  CREATE TABLE IF NOT EXISTS cookies (
    name TEXT NOT NULL,
    value TEXT NOT NULL,
    domain TEXT NOT NULL,
    path TEXT,
    expires INTEGER,
    secure INTEGER,
    httpOnly INTEGER,
    PRIMARY KEY (name, domain, path)
  );
''';

class CookieJarSql {
  final String path;

  late final Future<void> _ready;

  CookieJarSql(this.path) {
    _ready = init();
  }

  Future<void> init() async {
    try {
      await DatabaseGateway.instance.isolateOp(path, (db) {
        db.execute(_createCookiesTableSql);
      });
    } on SqliteException catch (e) {
      if (e.extendedResultCode != 26 &&
          e.extendedResultCode != 11 &&
          !e.message.contains('file is not a database') &&
          !e.message.contains('database disk image is malformed')) {
        rethrow;
      }
      for (final suffix in const ['', '-wal', '-shm']) {
        final broken = File('$path$suffix');
        if (await broken.exists()) {
          await broken.delete();
        }
      }
      await DatabaseGateway.instance.isolateOp(path, (db) {
        db.execute(_createCookiesTableSql);
      });
    }
  }

  Future<void> saveFromResponse(Uri uri, List<Cookie> cookies) async {
    await _ready;
    final uriString = uri.toString();
    final items = [
      for (final cookie in cookies)
        <String, dynamic>{
          'name': cookie.name,
          'value': cookie.value,
          'domain': cookie.domain,
          'path': cookie.path,
          'expires': cookie.expires?.millisecondsSinceEpoch,
          'maxAge': cookie.maxAge,
          'secure': cookie.secure,
          'httpOnly': cookie.httpOnly,
        },
    ];
    await DatabaseGateway.instance.isolateOp(path, (db) {
      _saveFromResponse(db, Uri.parse(uriString), [
        for (final item in items)
          Cookie(item['name'] as String, item['value'] as String)
            ..domain = item['domain'] as String?
            ..path = item['path'] as String?
            ..expires = item['expires'] == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(item['expires'] as int)
            ..maxAge = item['maxAge'] as int?
            ..secure = item['secure'] as bool
            ..httpOnly = item['httpOnly'] as bool,
      ]);
    });
  }

  Future<List<Cookie>> loadForRequest(Uri uri) async {
    await _ready;
    final uriString = uri.toString();
    return DatabaseGateway.instance.isolateOp(path, (db) {
      return _loadForRequest(db, Uri.parse(uriString));
    });
  }

  Future<void> saveFromResponseCookieHeader(
      Uri uri, List<String> cookieHeader) {
    final cookies = <Cookie>[];
    for (final header in cookieHeader) {
      try {
        cookies.add(Cookie.fromSetCookieValue(header));
      } catch (_) {
        // Skip malformed Set-Cookie header safely.
      }
    }
    if (cookies.isEmpty) {
      return Future.value();
    }
    return saveFromResponse(uri, cookies);
  }

  Future<String> loadForRequestCookieHeader(Uri uri) async {
    final cookies = await loadForRequest(uri);
    final map = <String, Cookie>{};
    for (final cookie in cookies) {
      final existing = map[cookie.name];
      if (existing != null) {
        final newPath = cookie.path ?? '/';
        final existingPath = existing.path ?? '/';
        if (newPath.length > existingPath.length) {
          map[cookie.name] = cookie;
        } else if (newPath.length == existingPath.length) {
          final newDomain = cookie.domain ?? '';
          final existingDomain = existing.domain ?? '';
          final newIsHostOnly =
              newDomain.isNotEmpty && !newDomain.startsWith('.');
          final existingIsWildcard = existingDomain.startsWith('.');
          final newIsWildcard = newDomain.startsWith('.');
          if (newIsHostOnly && existingIsWildcard) {
            map[cookie.name] = cookie;
          } else if (newIsHostOnly == !existingIsWildcard &&
              newIsWildcard == existingIsWildcard) {
            final newLen =
                newIsWildcard ? newDomain.length - 1 : newDomain.length;
            final existingLen = existingIsWildcard
                ? existingDomain.length - 1
                : existingDomain.length;
            if (newLen > existingLen) {
              map[cookie.name] = cookie;
            }
          }
        }
      } else {
        map[cookie.name] = cookie;
      }
    }
    return map.entries
        .map((cookie) => '${cookie.value.name}=${cookie.value.value}')
        .join('; ');
  }

  Future<void> delete(Uri uri, String name, {String? path}) async {
    await _ready;
    final domains = _getAcceptedDomains(uri.host.toLowerCase());
    final uriPath = _normalizeCookiePath(path ?? uri.path);
    await DatabaseGateway.instance.isolateOp(this.path, (db) {
      for (final domain in domains) {
        db.execute('''
          DELETE FROM cookies
          WHERE name = ? AND domain = ? AND path = ?;
        ''', [name, domain, uriPath]);
      }
    });
  }

  Future<void> deleteUri(Uri uri, {bool includeParentDomains = false}) async {
    await _ready;
    final host = uri.host.toLowerCase();
    final domains = includeParentDomains
        ? _getAcceptedDomains(host)
        : <String>[host, '.$host'];
    await DatabaseGateway.instance.isolateOp(path, (db) {
      for (final domain in domains) {
        db.execute('DELETE FROM cookies WHERE domain = ?;', [domain]);
      }
    });
  }

  Future<void> deleteAll() async {
    await _ready;
    await DatabaseGateway.instance.isolateOp(path, (db) {
      db.execute('DELETE FROM cookies;');
    });
  }

  void dispose() {
    // 数据库连接由各次后台任务自行关闭。
  }
}

const Set<String> _multiLabelPublicSuffixes = {
  'co.uk', 'org.uk', 'gov.uk', 'ac.uk', 'me.uk', 'net.uk', 'sch.uk', 'ltd.uk', 'plc.uk',
  'com.cn', 'net.cn', 'org.cn', 'gov.cn', 'edu.cn', 'ac.cn', 'mil.cn',
  'bj.cn', 'sh.cn', 'tj.cn', 'cq.cn', 'gd.cn', 'zj.cn', 'js.cn', 'sc.cn', 'hb.cn',
  'co.jp', 'ne.jp', 'or.jp', 'go.jp', 'ac.jp', 'ad.jp', 'ed.jp', 'gr.jp', 'lg.jp',
  'com.au', 'net.au', 'org.au', 'edu.au', 'gov.au', 'asn.au', 'id.au',
  'co.kr', 'or.kr', 'go.kr', 'ac.kr', 'ne.kr', 're.kr', 'pe.kr',
  'com.tw', 'net.tw', 'org.tw', 'edu.tw', 'gov.tw', 'idv.tw',
  'com.hk', 'net.hk', 'org.hk', 'edu.hk', 'gov.hk', 'idv.hk',
  'com.sg', 'net.sg', 'org.sg', 'edu.sg', 'gov.sg', 'per.sg',
  'com.br', 'net.br', 'org.br', 'gov.br', 'edu.br',
  'com.mx', 'net.mx', 'org.mx', 'gov.mx', 'edu.mx',
  'co.in', 'net.in', 'org.in', 'gov.in', 'ac.in', 'edu.in',
  'co.nz', 'net.nz', 'org.nz', 'govt.nz', 'ac.nz', 'edu.nz',
  'co.za', 'net.za', 'org.za', 'gov.za', 'ac.za',
  'com.ru', 'net.ru', 'org.ru', 'gov.ru', 'ac.ru',
  'co.id', 'or.id', 'go.id', 'ac.id', 'web.id',
  'com.my', 'net.my', 'org.my', 'gov.my', 'edu.my',
  'com.ph', 'net.ph', 'org.ph', 'gov.ph', 'edu.ph',
  'co.th', 'in.th', 'or.th', 'go.th', 'ac.th',
  'com.vn', 'net.vn', 'org.vn', 'gov.vn', 'edu.vn',
  'com.tr', 'net.tr', 'org.tr', 'gov.tr', 'edu.tr',
  'com.pl', 'net.pl', 'org.pl', 'gov.pl', 'edu.pl',
  'com.ar', 'net.ar', 'org.ar', 'gov.ar', 'edu.ar',
  'eu.org', 'github.io', 'gitlab.io', 'pages.dev', 'workers.dev', 'vercel.app', 'netlify.app',
  'appspot.com', 'cloudfront.net', 'amazonaws.com', 'azurewebsites.net',
};

bool _isPublicSuffix(String domain) {
  final cleaned = domain.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
  if (cleaned.isEmpty || !cleaned.contains('.')) return true;
  if (_multiLabelPublicSuffixes.contains(cleaned)) return true;
  return false;
}

String _normalizeCookiePath(String? rawPath) {
  if (rawPath == null || rawPath.isEmpty || !rawPath.startsWith('/')) {
    return '/';
  }
  return rawPath;
}

bool _isValidCookieDomain(String cookieDomain, String requestHost) {
  final host = requestHost.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
  final domain =
      cookieDomain.trim().toLowerCase().replaceAll(RegExp(r'\.+$'), '');
  if (domain.isEmpty || host.isEmpty) {
    return false;
  }
  final normalizedDomain = domain.startsWith('.') ? domain.substring(1) : domain;
  if (normalizedDomain.isEmpty) {
    return false;
  }
  if (host == normalizedDomain) {
    return true;
  }
  if (InternetAddress.tryParse(host) != null) {
    return false;
  }
  if (_isPublicSuffix(normalizedDomain)) {
    return false;
  }
  return host.endsWith('.$normalizedDomain');
}

void _saveFromResponse(Database db, Uri uri, List<Cookie> cookies) {
  final host = uri.host.toLowerCase();
  final now = DateTime.now();
  db.execute('BEGIN');
  try {
    for (final cookie in cookies) {
      String effectiveDomain;
      final rawDomain = cookie.domain?.trim();
      if (rawDomain == null || rawDomain.isEmpty) {
        effectiveDomain = host;
      } else {
        if (!_isValidCookieDomain(rawDomain, host)) {
          continue;
        }
        if (InternetAddress.tryParse(host) != null) {
          effectiveDomain = host;
        } else {
          final lower =
              rawDomain.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
          effectiveDomain = lower.startsWith('.') ? lower : '.$lower';
        }
      }
      final effectivePath = _normalizeCookiePath(cookie.path);
      int? expiresMs;
      bool shouldDelete = false;
      if (cookie.maxAge != null) {
        if (cookie.maxAge! <= 0) {
          shouldDelete = true;
        } else {
          expiresMs = now
              .add(Duration(seconds: cookie.maxAge!))
              .millisecondsSinceEpoch;
        }
      } else if (cookie.expires != null) {
        if (!cookie.expires!.isAfter(now)) {
          shouldDelete = true;
        } else {
          expiresMs = cookie.expires!.millisecondsSinceEpoch;
        }
      }
      if (shouldDelete) {
        db.execute('''
          DELETE FROM cookies
          WHERE name = ? AND domain = ? AND path = ?;
        ''', [cookie.name, effectiveDomain, effectivePath]);
        continue;
      }
      db.execute('''
        INSERT OR REPLACE INTO cookies (name, value, domain, path, expires, secure, httpOnly)
        VALUES (?, ?, ?, ?, ?, ?, ?);
      ''', [
        cookie.name,
        cookie.value,
        effectiveDomain,
        effectivePath,
        expiresMs,
        cookie.secure ? 1 : 0,
        cookie.httpOnly ? 1 : 0,
      ]);
    }
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

List<Cookie> _loadForRequest(Database db, Uri uri) {
  final cookies = <Cookie>[];
  for (final domain in _getAcceptedDomains(uri.host.toLowerCase())) {
    cookies.addAll(_loadWithDomain(db, domain));
  }

  final now = DateTime.now();
  final expired = cookies
      .where(
          (cookie) => cookie.expires != null && cookie.expires!.isBefore(now))
      .toList();
  for (final cookie in expired) {
    db.execute('''
      DELETE FROM cookies
      WHERE name = ? AND domain = ? AND path = ?;
    ''', [cookie.name, cookie.domain, cookie.path]);
  }

  final isHttps = uri.scheme.toLowerCase() == 'https';
  return cookies
      .where((cookie) =>
          !expired.contains(cookie) &&
          (!cookie.secure || isHttps) &&
          _checkPathMatch(uri, cookie.path))
      .toList();
}

List<Cookie> _loadWithDomain(Database db, String domain) {
  final rows = db.select('''
    SELECT name, value, domain, path, expires, secure, httpOnly
    FROM cookies
    WHERE domain = ?;
  ''', [domain]);
  return rows
      .map((row) => Cookie(row['name'] as String, row['value'] as String)
        ..domain = row['domain'] as String
        ..path = row['path'] as String? ?? '/'
        ..expires = row['expires'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(row['expires'] as int)
        ..secure = row['secure'] == 1
        ..httpOnly = row['httpOnly'] == 1)
      .toList();
}

List<String> _getAcceptedDomains(String host) {
  final normalized = host.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
  if (normalized.isEmpty) return const [];
  final acceptedDomains = <String>[normalized];
  if (InternetAddress.tryParse(normalized) != null) {
    return acceptedDomains;
  }
  final hostParts = normalized.split('.');
  for (var i = 0; i < hostParts.length - 1; i++) {
    final suffix = hostParts.sublist(i).join('.');
    if (!_isPublicSuffix(suffix)) {
      acceptedDomains.add('.$suffix');
    }
  }
  return acceptedDomains;
}

bool _checkPathMatch(Uri uri, String? cookiePath) {
  if (cookiePath == null || cookiePath.isEmpty || cookiePath == '/') {
    return true;
  }
  final requestPath = uri.path.isEmpty ? '/' : uri.path;
  if (requestPath == cookiePath) {
    return true;
  }
  if (cookiePath.endsWith('/')) {
    return requestPath.startsWith(cookiePath);
  }
  return requestPath.startsWith('$cookiePath/');
}

class SingleInstanceCookieJar extends CookieJarSql {
  factory SingleInstanceCookieJar(String path) =>
      instance ??= SingleInstanceCookieJar._create(path);

  SingleInstanceCookieJar._create(super.path);

  static SingleInstanceCookieJar? instance;
}

class CookieManagerSql extends Interceptor {
  final CookieJarSql cookieJar;

  CookieManagerSql(this.cookieJar);

  @override
  Future<void> onRequest(
      RequestOptions options, RequestInterceptorHandler handler) async {
    final cookies = await cookieJar.loadForRequestCookieHeader(options.uri);
    if (cookies.isNotEmpty) {
      String? existingKey;
      for (final key in options.headers.keys) {
        if (key.toLowerCase() == 'cookie') {
          existingKey = key;
          break;
        }
      }
      final existingValue = existingKey != null
          ? options.headers[existingKey]?.toString().trim()
          : null;
      if (existingValue != null && existingValue.isNotEmpty) {
        final merged = <String, String>{};
        for (final part in cookies.split(';')) {
          final idx = part.indexOf('=');
          if (idx > 0) {
            merged[part.substring(0, idx).trim()] =
                part.substring(idx + 1).trim();
          }
        }
        for (final part in existingValue.split(';')) {
          final idx = part.indexOf('=');
          if (idx > 0) {
            merged[part.substring(0, idx).trim()] =
                part.substring(idx + 1).trim();
          }
        }
        options.headers[existingKey!] =
            merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
      } else {
        options.headers[existingKey ?? 'cookie'] = cookies;
      }
    }
    handler.next(options);
  }

  @override
  Future<void> onResponse(
      Response response, ResponseInterceptorHandler handler) async {
    await cookieJar.saveFromResponseCookieHeader(
        response.realUri, response.headers['set-cookie'] ?? []);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    handler.next(err);
  }
}
