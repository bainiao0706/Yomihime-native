part of 'library.dart';

Uri checkedEndpoint(String input) {
  final uri = Uri.parse(input.trim());
  if (uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      (uri.scheme != 'https' &&
          !(uri.scheme == 'http' &&
              ['localhost', '127.0.0.1', '::1'].contains(uri.host)))) {
    throw const FormatException('请输入 HTTPS 地址，账号请单独填写');
  }
  return uri;
}

typedef Reply = ({
  int status,
  String? etag,
  Uint8List bytes,
  String? retryAfter,
});
Future<Reply> exchange(Uri url,
    {String method = 'GET',
    Map<String, String> headers = const {},
    List<int>? body,
    int limit = 16777216,
    bool followRedirects = false}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    Future<Reply> send() async {
      var current = checkedEndpoint(url.toString());
      var currentMethod = method.toUpperCase();
      var currentHeaders = Map<String, String>.from(headers);
      var currentBody = body;
      for (var hop = 0; hop <= 5; hop++) {
        final req = await client.openUrl(currentMethod, current);
        req.followRedirects = false;
        currentHeaders.forEach((k, v) => req.headers.set(k, v));
        if (currentBody != null) {
          req.contentLength = currentBody.length;
          req.add(currentBody);
        }
        final res = await req.close();
        final isRedirect = const {301, 302, 303, 307, 308}.contains(res.statusCode);
        final location = res.headers.value(HttpHeaders.locationHeader);
        if (followRedirects &&
            isRedirect &&
            location != null &&
            location.trim().isNotEmpty &&
            (currentMethod == 'GET' ||
                currentMethod == 'HEAD' ||
                res.statusCode == 303) &&
            hop < 5) {
          await res.drain<void>();
          final next = checkedEndpoint(current.resolve(location.trim()).toString());
          if (next.host.toLowerCase() != current.host.toLowerCase() ||
              next.port != current.port ||
              next.scheme != current.scheme) {
            currentHeaders.removeWhere((k, _) {
              final lower = k.toLowerCase();
              return lower == 'authorization' || lower == 'cookie';
            });
          }
          if (res.statusCode == 303 && currentMethod != 'HEAD') {
            currentMethod = 'GET';
            currentBody = null;
          }
          current = next;
          continue;
        }
        final buf = BytesBuilder(copy: false);
        await for (final part in res) {
          if (buf.length + part.length > limit) {
            throw const FormatException('响应超出容量限制');
          }
          buf.add(part);
        }
        return (
          status: res.statusCode,
          etag: res.headers.value('etag'),
          bytes: buf.takeBytes(),
          retryAfter: res.headers.value('retry-after'),
        );
      }
      throw const FormatException('重定向次数过多');
    }

    return await send().timeout(const Duration(seconds: 90));
  } finally {
    client.close(force: true);
  }
}

/// Normalizes a SHA-256 certificate fingerprint to lowercase 64-char hex,
/// or returns `''` if malformed.
String normalizeSignerFingerprint(String raw) {
  final cleaned = raw.trim().toLowerCase().replaceAll(':', '');
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(cleaned) ? cleaned : '';
}

/// Result returned by `ExtensionHost.signature(...)` / worker `op: "signature"`.
class PluginSignature {
  const PluginSignature({
    required this.signers,
    required this.verified,
    required this.scheme,
    this.apkV2Present = false,
    this.apkV3Present = false,
    this.hasUnsignedEntry = false,
    this.error,
  });

  factory PluginSignature.fromJson(JsonMap json) {
    final rawSigners = json['signers'];
    final signers = rawSigners is List
        ? (rawSigners
            .whereType<String>()
            .map(normalizeSignerFingerprint)
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList()
          ..sort())
        : const <String>[];
    return PluginSignature(
      signers: List.unmodifiable(signers),
      verified: json['signatureVerified'] == true,
      scheme: (json['scheme'] as String?) ?? 'none',
      apkV2Present: json['apkV2Present'] == true,
      apkV3Present: json['apkV3Present'] == true,
      hasUnsignedEntry: json['hasUnsignedEntry'] == true,
      error: json['error'] as String?,
    );
  }

  final List<String> signers;
  final bool verified;
  final String scheme;
  final bool apkV2Present;
  final bool apkV3Present;
  final bool hasUnsignedEntry;
  final String? error;
}

class PinCheckResult {
  const PinCheckResult({required this.allowed, required this.reason});
  final bool allowed;
  final String reason;
}

const _verifiedSignatureSchemes = {
  'v1',
  'apk-v1',
  'apk-v2',
  'apk-v3',
  'apk-v3.1',
};

/// Enforces fail-closed publisher pinning for unattended auto-updates.
///
/// Unattended auto-update is blocked when:
/// - the candidate package is unsigned or signature verification failed,
/// - the candidate scheme is not a cryptographically verified JAR v1 or
///   APK v1/v2/v3/v3.1 scheme,
/// - the candidate reports any unsigned entry,
/// - the repository has no locally pinned trusted publisher fingerprint,
/// - the candidate signer does not match the installed package's pinned signer,
/// - or the candidate signer is not in the repository's pinned signer set.
PinCheckResult checkAutoUpdateSignature({
  required PluginSignature candidate,
  Iterable<String> repoPinnedSigners = const [],
  Iterable<String> installedPinnedSigners = const [],
}) {
  if (!candidate.verified || candidate.signers.isEmpty) {
    if (candidate.apkV2Present || candidate.apkV3Present) {
      return PinCheckResult(
        allowed: false,
        reason: candidate.error?.isNotEmpty == true
            ? 'APK v2/v3 签名校验失败，已阻止自动更新：${candidate.error}'
            : 'APK v2/v3 签名未通过校验，已阻止自动更新',
      );
    }
    return PinCheckResult(
      allowed: false,
      reason: candidate.error?.isNotEmpty == true
          ? '插件签名校验失败，已阻止自动更新：${candidate.error}'
          : '插件未签名或签名不完整，已阻止自动更新',
    );
  }
  if (candidate.hasUnsignedEntry) {
    return const PinCheckResult(
      allowed: false,
      reason: '插件包含未签名条目，已阻止自动更新',
    );
  }
  if (!_verifiedSignatureSchemes.contains(candidate.scheme)) {
    return PinCheckResult(
      allowed: false,
      reason: '签名方案未通过校验或不受支持（${candidate.scheme}），已阻止自动更新',
    );
  }
  final repoPins = repoPinnedSigners
      .map(normalizeSignerFingerprint)
      .where((s) => s.isNotEmpty)
      .toSet();
  if (repoPins.isEmpty) {
    return const PinCheckResult(
      allowed: false,
      reason: '仓库尚未固定可信发布者签名，已阻止自动更新',
    );
  }
  final candidateSet = candidate.signers
      .map(normalizeSignerFingerprint)
      .where((s) => s.isNotEmpty)
      .toSet();
  if (candidateSet.isEmpty) {
    return const PinCheckResult(
      allowed: false,
      reason: '插件签名指纹格式无效，已阻止自动更新',
    );
  }
  final installedPins = installedPinnedSigners
      .map(normalizeSignerFingerprint)
      .where((s) => s.isNotEmpty)
      .toSet();
  if (installedPins.isNotEmpty &&
      installedPins.intersection(candidateSet).isEmpty) {
    return const PinCheckResult(
      allowed: false,
      reason: '候选版本签名与已安装版本不一致，已阻止自动更新',
    );
  }
  if (repoPins.intersection(candidateSet).isEmpty) {
    return const PinCheckResult(
      allowed: false,
      reason: '候选版本签名不在仓库可信发布者列表中，已阻止自动更新',
    );
  }
  return const PinCheckResult(allowed: true, reason: '签名校验通过且匹配已固定发布者');
}

List<String> _parsePinnedSigners(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<String>()
        .map(normalizeSignerFingerprint)
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  } catch (_) {
    return const [];
  }
}

List<String> _validatedPinnedSigners(Iterable<String> signers) {
  final result = <String>{};
  for (final raw in signers) {
    final normalized = normalizeSignerFingerprint(raw);
    if (normalized.isEmpty) {
      throw FormatException('无效的 SHA-256 签名指纹：$raw');
    }
    result.add(normalized);
  }
  return result.toList()..sort();
}

extension Catalog on Library {
  List<JsonMap> get repos => rows('SELECT * FROM repositories ORDER BY url');
  String addRepo(String input) {
    var trimmed = input.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('tachiyomi://add-repo') ||
        lower.startsWith('aniyomi://add-repo')) {
      final deepUrl = Uri.tryParse(trimmed)?.queryParameters['url']?.trim();
      if (deepUrl != null && deepUrl.isNotEmpty) {
        trimmed = deepUrl;
      }
    }
    var url = checkedEndpoint(trimmed);
    if (url.hasQuery) throw const FormatException('仓库地址不能包含查询参数');
    final lowerPath = url.path.toLowerCase();
    if (!lowerPath.endsWith('.json') &&
        !lowerPath.endsWith('.pb') &&
        !lowerPath.endsWith('.bin') &&
        !lowerPath.endsWith('.proto')) {
      url = url.replace(
          path: '${url.path.replaceFirst(RegExp(r"/+$"), "")}/index.min.json');
    }
    _transaction(() => db.execute(
        'INSERT OR IGNORE INTO repositories(url) VALUES(?)', [url.toString()]));
    return url.toString();
  }

  void removeRepo(String url) => _transaction(() {
        db.execute('DELETE FROM repositories WHERE url=?', [url]);
        db.execute('DELETE FROM options WHERE key=?', ['repo.signers.$url']);
        final prefix = 'pkg.signers.$url::';
        db.execute(
          'DELETE FROM options WHERE substr(key, 1, length(?)) = ?',
          [prefix, prefix],
        );
      });
  void autoUpdate(String url, bool enabled) => _transaction(() => db.execute(
      'UPDATE repositories SET automatic=? WHERE url=?',
      [enabled ? 1 : 0, url]));
  List<String> repoPinnedSigners(String url) =>
      _parsePinnedSigners(option('repo.signers.$url'));
  void pinRepoSigners(String url, Iterable<String> signers) {
    final normalized = _validatedPinnedSigners(signers);
    setOption(
        'repo.signers.$url', normalized.isEmpty ? '' : jsonEncode(normalized));
  }

  List<String> packagePinnedSigners(String repo, String pkg) =>
      _parsePinnedSigners(option('pkg.signers.$repo::$pkg'));
  void pinPackageSigners(String repo, String pkg, Iterable<String> signers) {
    final normalized = _validatedPinnedSigners(signers);
    setOption('pkg.signers.$repo::$pkg',
        normalized.isEmpty ? '' : jsonEncode(normalized));
  }

  Future<PluginSignature> inspectSignature(File file) async =>
      PluginSignature.fromJson(await host.signature(file.path));
  JsonMap? package(JsonMap e) => rows(
      'SELECT * FROM packages WHERE repo=? AND pkg=?',
      [e['repo'], e['pkg']]).firstOrNull;
  bool upgrade(JsonMap entry) {
    final old = package(entry);
    return old != null && old['code'] < entry['code'];
  }

  Future<Uint8List> _decodeMaybeGzip(Uint8List bytes,
      {int limit = 16 * 1024 * 1024}) async {
    if (bytes.length < 2 || bytes[0] != 0x1F || bytes[1] != 0x8B) {
      return bytes;
    }
    final out = BytesBuilder(copy: false);
    await for (final chunk
        in Stream<List<int>>.value(bytes).transform(gzip.decoder)) {
      if (out.length + chunk.length > limit) {
        throw const FormatException('索引解压后超出容量限制');
      }
      out.add(chunk);
    }
    return out.takeBytes();
  }

  Uri? _resolveExtensionUrl(Uri base, dynamic raw, Set<String> extensions) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final resolved = checkedEndpoint(base.resolve(trimmed).toString());
      final lowerPath = resolved.path.toLowerCase();
      if (!extensions.any(lowerPath.endsWith)) return null;
      return resolved;
    } on FormatException {
      return null;
    }
  }

  /// Controls whether NSFW repository entries and flagged books are visible.
  /// Defaults to `true` so existing callers and tests are not filtered unexpectedly.
  bool get showNsfw => option('ui.showNsfw', '1') != '0';

  void setShowNsfw(bool v) {
    setOption('ui.showNsfw', v ? '1' : '0');
    _changed();
  }

  Future<({int status, Uint8List bytes, String? contentType, Uri finalUri})>
      _fetchRepoReply(Uri url, {int limit = 16 * 1024 * 1024}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final configuredUa = option('net.ua').trim();
      final userAgent =
          configuredUa.isNotEmpty ? configuredUa : 'Yomihime/2.4.1';
      Future<({int status, Uint8List bytes, String? contentType, Uri finalUri})>
          send() async {
        var current = checkedEndpoint(url.toString());
        for (var hop = 0; hop <= 5; hop++) {
          final req = await client.openUrl('GET', current);
          req.followRedirects = false;
          req.headers.set(HttpHeaders.userAgentHeader, userAgent);
          req.headers.set(HttpHeaders.acceptHeader,
              'application/json, application/octet-stream, */*');
          final res = await req.close();
          final isRedirect =
              const {301, 302, 303, 307, 308}.contains(res.statusCode);
          final location = res.headers.value(HttpHeaders.locationHeader);
          if (isRedirect &&
              location != null &&
              location.trim().isNotEmpty &&
              hop < 5) {
            await res.drain<void>();
            current =
                checkedEndpoint(current.resolve(location.trim()).toString());
            continue;
          }
          final buf = BytesBuilder(copy: false);
          await for (final part in res) {
            if (buf.length + part.length > limit) {
              throw const FormatException('响应超出容量限制');
            }
            buf.add(part);
          }
          return (
            status: res.statusCode,
            bytes: buf.takeBytes(),
            contentType: res.headers.contentType?.mimeType.toLowerCase(),
            finalUri: current,
          );
        }
        throw const FormatException('重定向次数过多');
      }

      return await send().timeout(const Duration(seconds: 90));
    } finally {
      client.close(force: true);
    }
  }

  Future<List<JsonMap>> _readProtoRepoFallback(
      String repo, Uri baseUri, Uint8List bytes) async {
    const maxBytes = 16 * 1024 * 1024;
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('索引超出容量限制或为空');
    }
    final temp = await home.createTemp('proto-repo-');
    try {
      final tmpFile = File(p.join(temp.path, 'index.pb'));
      await tmpFile.writeAsBytes(bytes, flush: true);
      final rawEntries = await host.readProtoRepo(tmpFile.path);
      final entries = <JsonMap>[];
      for (final x in rawEntries) {
        final pkg = x['pkg'] ?? x['packageName'];
        final rawCode = x['code'] ?? x['versionCode'];
        final code = rawCode is int
            ? rawCode
            : (rawCode is num && rawCode.isFinite)
                ? rawCode.toInt()
                : null;
        if (pkg is! String || pkg.isEmpty || code == null) continue;
        final rawUrl = x['url'] ?? x['jarUrl'] ?? x['apkUrl'];
        final url = _resolveExtensionUrl(baseUri, rawUrl, const {'.jar', '.apk'});
        if (url == null) continue;
        entries.add({
          'repo': repo,
          'pkg': pkg,
          'code': code,
          'url': url.toString(),
          'name': x['name'] ?? pkg,
          'lang': x['lang'] ?? '',
          'version': x['version'] ?? x['versionName'] ?? code.toString(),
          'sha256': x['sha256'],
          'iconUrl': _parseRepoIconUrl(baseUri, x),
          'nsfw': _parseRepoNsfw(x),
        });
      }
      return entries;
    } finally {
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<List<JsonMap>> catalog(String repo) async {
    var uri = checkedEndpoint(repo);
    Future<({dynamic data, List<JsonMap>? protoEntries})> fetch() async {
      final reply = await _fetchRepoReply(uri);
      if (reply.status != 200) throw StateError('获取索引失败 HTTP ${reply.status}');
      uri = reply.finalUri;
      if (_isProtoPath(uri)) {
        final entries = await _readProtoRepoFallback(repo, uri, reply.bytes);
        return (data: null, protoEntries: entries);
      }
      final bytes = await _decodeMaybeGzip(reply.bytes);
      try {
        return (data: jsonDecode(utf8.decode(bytes)), protoEntries: null);
      } on FormatException {
        final entries = await _readProtoRepoFallback(repo, uri, bytes);
        return (data: null, protoEntries: entries);
      }
    }

    var fetched = await fetch();
    if (fetched.protoEntries != null) return fetched.protoEntries!;
    dynamic data = fetched.data;
    if (data is Map && data['extensionListUrl'] is String) {
      uri = checkedEndpoint(uri.resolve(data['extensionListUrl']).toString());
      fetched = await fetch();
      if (fetched.protoEntries != null) return fetched.protoEntries!;
      data = fetched.data;
    } else if (data is Map &&
        data['extensionList'] == null &&
        data['extensions'] == null &&
        uri.path.endsWith('/repo.json')) {
      uri = checkedEndpoint(uri.resolve('index.min.json').toString());
      fetched = await fetch();
      if (fetched.protoEntries != null) return fetched.protoEntries!;
      data = fetched.data;
    }
    if (data is Map) {
      final extList = data['extensionList'];
      data = extList is Map ? extList['extensions'] : data['extensions'];
    }
    if (data is! List) throw const FormatException('无法识别图源索引');
    final entries = <JsonMap>[];
    for (final x in data.whereType<JsonMap>()) {
      final pkg = x['pkg'] ?? x['packageName'];
      final rawCode = x['code'] ?? x['versionCode'];
      final code = rawCode is int
          ? rawCode
          : (rawCode is num && rawCode.isFinite)
              ? rawCode.toInt()
              : (rawCode is String ? int.tryParse(rawCode.trim()) : null);
      if (pkg is! String || pkg.isEmpty || code == null) {
        continue;
      }
      final resources = x['resources'];
      final rawJar = x['jarUrl'] ?? (resources is Map ? resources['jarUrl'] : null);
      Uri? url = _resolveExtensionUrl(uri, rawJar, const {'.jar'});
      if (url == null) {
        final legacy = x['apk'];
        String? fallbackPath;
        if (legacy is String && legacy.trim().isNotEmpty) {
          final trimmedLegacy = legacy.trim();
          final lowerLegacy = trimmedLegacy.toLowerCase();
          if (lowerLegacy.startsWith('http://') ||
              lowerLegacy.startsWith('https://') ||
              trimmedLegacy.startsWith('/') ||
              lowerLegacy.startsWith('apk/')) {
            fallbackPath = trimmedLegacy;
          } else {
            fallbackPath = 'apk/$trimmedLegacy';
          }
        } else {
          final rawApk =
              x['apkUrl'] ?? (resources is Map ? resources['apkUrl'] : null);
          fallbackPath = rawApk is String ? rawApk : null;
        }
        url = _resolveExtensionUrl(uri, fallbackPath, const {'.apk', '.jar'});
      }
      if (url == null) continue;
      final cleanedName = _cleanExtensionName((x['name'] ?? pkg).toString());
      entries.add({
        'repo': repo,
        'pkg': pkg,
        'code': code,
        'url': url.toString(),
        'name': cleanedName.isNotEmpty ? cleanedName : pkg,
        'lang': x['lang'] ??
            (x['sources'] is List
                ? (x['sources'] as List)
                    .whereType<Map>()
                    .map((s) => s['language'])
                    .whereType<String>()
                    .toSet()
                    .join(', ')
                : null) ??
            '',
        'version': x['version'] ?? x['versionName'] ?? code.toString(),
        'sha256': x['sha256'],
        'iconUrl': _parseRepoIconUrl(uri, x, allowPkgFallback: true),
        'nsfw': _parseRepoNsfw(x),
      });
    }
    return entries;
  }

  Future<JsonMap> installEntry(JsonMap entry, {bool automatic = false}) async {
    final url = checkedEndpoint(entry['url']);
    final res = await exchange(
      url,
      limit: 64 * 1024 * 1024,
      followRedirects: true,
    );
    if (res.status != 200) throw StateError('插件下载失败 HTTP ${res.status}');
    if (entry['sha256'] != null &&
        sha256.convert(res.bytes).toString() !=
            entry['sha256'].toString().trim().toLowerCase()) {
      throw const FormatException('插件校验失败');
    }
    final temp = await home.createTemp('repo-');
    try {
      final pkg =
          entry['pkg'].toString().replaceAll(RegExp('[^a-zA-Z0-9._-]'), '_');
      final ext = p.extension(url.path).toLowerCase() == '.jar' ? '.jar' : '.apk';
      final file = File(p.join(temp.path, '$pkg$ext'));
      await file.writeAsBytes(res.bytes, flush: true);
      return await _install(file, entry: entry, automatic: automatic);
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<JsonMap> site(String id) async =>
      await _call(id, {'op': 'site'}) as JsonMap;
  Future<List<JsonMap>> options(String id, {bool settings = false}) async =>
      (await _call(id, {'op': settings ? 'settings' : 'filters'}) as List)
          .cast<JsonMap>();
  Future<JsonMap?> savePreference(
      String id, JsonMap pref, dynamic value) async {
    await _call(id, {
      'op': 'settings',
      'edit': {'key': pref['key'], 'class': pref['class'], 'value': value}
    });
    final jar = rows('SELECT jar FROM sources WHERE id=?', [id])
        .firstOrNull?['jar'] as String?;
    if (jar != null && jar.isNotEmpty) {
      return await host.reloadJar(jar);
    } else {
      await host.close();
      return null;
    }
  }

  Future<void> setSession(String id, JsonMap? data) =>
      _pluginLock.synchronized(() async {
        if (data != null) {
          final count = await host.request(
              rows('SELECT jar FROM sources WHERE id=?', [id]).single['jar'],
              id,
              {'op': 'session', ...data},
              runtime: _runtime);
          if (count == 0) throw StateError('登录信息已过期');
        }
        setSecret('session.$id', data == null ? '' : jsonEncode(data));
        await host.close();
      });

  List<String> _readStringListOption(String key) {
    final raw = option(key);
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.whereType<String>().toList();
    } catch (_) {
      return const [];
    }
  }

  Set<String> get pinnedSources =>
      _readStringListOption('sources.pinned').toSet();

  void togglePinSource(String id) {
    final next = pinnedSources.toSet();
    if (!next.remove(id)) {
      next.add(id);
    }
    final sorted = next.toList()..sort();
    setOption('sources.pinned', sorted.isEmpty ? '' : jsonEncode(sorted));
    _changed();
  }

  Set<String> get hiddenSources =>
      _readStringListOption('sources.hidden').toSet();

  void toggleHideSource(String id) {
    final next = hiddenSources.toSet();
    if (!next.remove(id)) {
      next.add(id);
    }
    final sorted = next.toList()..sort();
    setOption('sources.hidden', sorted.isEmpty ? '' : jsonEncode(sorted));
    _changed();
  }

  String get defaultCategory => option('cat.default');

  void setDefaultCategory(String name) {
    setOption('cat.default', name.trim());
    _changed();
  }

  List<String> get orderedCategories {
    final existing = categories;
    final existingSet = existing.toSet();
    final persisted = _readStringListOption('cat.order');
    final result = <String>[];
    final seen = <String>{};
    for (final name in persisted) {
      if (existingSet.contains(name) && seen.add(name)) {
        result.add(name);
      }
    }
    for (final name in existing) {
      if (seen.add(name)) {
        result.add(name);
      }
    }
    return result;
  }

  void reorderCategory(String name, int delta) {
    if (delta == 0) return;
    final list = orderedCategories;
    final index = list.indexOf(name);
    if (index < 0) return;
    final target = (index + delta).clamp(0, list.length - 1);
    if (target == index) return;
    list.removeAt(index);
    list.insert(target, name);
    setOption('cat.order', jsonEncode(list));
    _changed();
  }

  List<String> get categories =>
      rows('SELECT name FROM categories ORDER BY name')
          .map((r) => r['name'] as String)
          .toList();
  List<String> labels(int id) =>
      rows('SELECT category FROM membership WHERE book=?', [id])
          .map((r) => r['category'] as String)
          .toList();
  void createCategory(String name) => _transaction(() {
        if (name.trim().isEmpty) throw const FormatException('分类名不能为空');
        db.execute('INSERT OR IGNORE INTO categories VALUES(?)', [name.trim()]);
      });
  void renameCategory(String from, String to) => _transaction(() {
        final nextName = to.trim();
        if (nextName.isEmpty || categories.contains(nextName)) {
          throw const FormatException('分类名为空或已存在');
        }
        db.execute(
            'UPDATE categories SET name=? WHERE name=?', [nextName, from]);
        if (option('cat.default') == from) {
          setOption('cat.default', nextName);
        }
        final order = _readStringListOption('cat.order');
        if (order.contains(from)) {
          setOption(
            'cat.order',
            jsonEncode(order.map((e) => e == from ? nextName : e).toList()),
          );
        }
      });
  void removeCategory(String name) => _transaction(() {
        db.execute('DELETE FROM categories WHERE name=?', [name]);
        if (option('cat.default') == name) {
          setOption('cat.default', '');
        }
        final order = _readStringListOption('cat.order');
        if (order.contains(name)) {
          setOption(
            'cat.order',
            jsonEncode(order.where((e) => e != name).toList()),
          );
        }
      });
  void assign(int id, String label, bool add) => _transaction(() => db.execute(
      add
          ? 'INSERT OR IGNORE INTO membership VALUES(?,?)'
          : 'DELETE FROM membership WHERE book=? AND category=?',
      [id, label]));
  List<JsonMap> filtered(
      {String? label,
      bool visibleOnly = false,
      String? source,
      Set<String> flags = const {},
      String order = '新增',
      String term = ''}) {
    final where = <String>['b.favorite=1'];
    if (visibleOnly && !hiddenCategoriesUnlocked) {
      where.add('b.id IN ($visibleBookIdsSql)');
    }
    final params = <Object?>[];
    if (label != null) {
      where.add(label.isEmpty
          ? 'NOT EXISTS(SELECT 1 FROM membership WHERE book=b.id)'
          : 'EXISTS(SELECT 1 FROM membership WHERE book=b.id AND category=?)');
      if (label.isNotEmpty) params.add(label);
    }
    if (source != null) {
      where.add('b.source=?');
      params.add(source);
    }
    if (downloadedOnly) {
      where.add(
          'EXISTS (SELECT 1 FROM chapters c WHERE c.book=b.id AND c.offline IS NOT NULL)');
    }
    for (final pair in {
      '未读': 'finished=0',
      '已下载': 'offline IS NOT NULL',
      '有书签': 'bookmark=1',
      '读过': 'visited>0'
    }.entries) {
      if (flags.contains(pair.key)) {
        where.add(
            'EXISTS(SELECT 1 FROM chapters WHERE book=b.id AND (active=1 OR offline IS NOT NULL) AND ${pair.value})');
      }
    }
    final sort = {
          '书名': 'b.title COLLATE NOCASE',
          '阅读': '(SELECT MAX(visited) FROM chapters WHERE book=b.id) DESC',
          '更新': '(SELECT MAX(added) FROM chapters WHERE book=b.id) DESC'
        }[order] ??
        'b.id DESC';
    final result = rows(
        "SELECT b.* FROM books b WHERE ${where.join(' AND ')} ORDER BY $sort,b.id DESC",
        params);
    final needle = term.trim().toLowerCase();
    if (needle.isEmpty) return result;
    return result
        .where((b) => b['title'].toString().toLowerCase().contains(needle))
        .toList();
  }

  List<JsonMap> parseCookieHeader(String rawHeader) {
    var cleaned = rawHeader.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
    cleaned = cleaned.replaceFirst(
      RegExp(r'^cookie\s*:', caseSensitive: false),
      '',
    );
    final cookies = <JsonMap>[];
    for (final part in cleaned.split(';')) {
      final entry = part.trim();
      if (entry.isEmpty) continue;
      final eq = entry.indexOf('=');
      if (eq <= 0) continue;
      final name = entry.substring(0, eq).trim();
      final value = entry.substring(eq + 1).trim();
      if (name.isEmpty || value.isEmpty) continue;
      cookies.add({'name': name, 'value': value, 'path': '/'});
    }
    return cookies;
  }

  Future<File> exportPluginJar(String jarPath, String targetDir,
      {String? label}) async {
    final source = File(jarPath);
    if (!source.existsSync()) {
      throw FileSystemException('插件文件不存在', jarPath);
    }
    final rawBase = (label != null && label.trim().isNotEmpty)
        ? label.trim()
        : p.basename(jarPath);
    final withoutExt =
        rawBase.replaceFirst(RegExp(r'\.jar$', caseSensitive: false), '');
    final outDir = Directory(targetDir)..createSync(recursive: true);
    final base =
        _fitExportStem(outDir.path, withoutExt, '.jar', fallback: 'extension');
    final target = File(p.join(outDir.path, '$base.jar'));
    final tmp = _uniqueTempFile(target.path);
    try {
      await source.copy(tmp.path);
      return await _publishExport(tmp, target);
    } catch (_) {
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<int> cleanupUnusedPluginJars() => _pluginLock.synchronized(() async {
        await host.close();
        final extDir = Directory(p.join(home.path, 'extensions'));
        if (!extDir.existsSync()) return 0;
        final active = plugins
            .map((row) => _normalizedFsPath(row['jar'] as String))
            .toSet();
        var deleted = 0;
        for (final entity in extDir.listSync(followLinks: false)) {
          if (entity is! File) continue;
          if (p.extension(entity.path).toLowerCase() != '.jar') continue;
          if (active.contains(_normalizedFsPath(entity.path))) continue;
          try {
            await entity.delete();
            deleted++;
          } catch (_) {}
        }
        return deleted;
      });

  Future<({int checked, int available, List<JsonMap> updates, List<String> errors})>
      checkAllRepoUpdates({String? repoUrl}) async {
    final targets = repoUrl != null
        ? repos.where((r) => r['url'] == repoUrl).toList()
        : repos;
    var checked = 0;
    final updates = <JsonMap>[];
    final errors = <String>[];
    for (final repo in targets) {
      final url = repo['url'] as String;
      checked++;
      try {
        final entries = await catalog(url);
        for (final entry in entries) {
          if (upgrade(entry)) updates.add(entry);
        }
      } catch (e) {
        errors.add('$url: $e');
      }
    }
    return (
      checked: checked,
      available: updates.length,
      updates: updates,
      errors: errors,
    );
  }

  Future<({int checked, int updated, List<String> errors})> updateAllRepos({
    String? repoUrl,
    bool automatic = false,
  }) async {
    final targets = repoUrl != null
        ? repos.where((r) => r['url'] == repoUrl).toList()
        : automatic
            ? repos.where((r) => r['automatic'] == 1).toList()
            : repos;
    var checked = 0;
    var updated = 0;
    final errors = <String>[];
    for (final repo in targets) {
      final url = repo['url'] as String;
      checked++;
      final List<JsonMap> entries;
      try {
        entries = await catalog(url);
      } catch (e) {
        errors.add('$url: $e');
        continue;
      }
      for (final entry in entries) {
        if (!upgrade(entry)) continue;
        try {
          await installEntry(entry, automatic: automatic);
          updated++;
        } catch (e) {
          errors.add('${entry['pkg']}: $e');
        }
      }
    }
    return (checked: checked, updated: updated, errors: errors);
  }

  List<String> get searchSourceIds => _readStringListOption('search.sources');

  void setSearchSourceConfig(List<String> ids) {
    final deduped = <String>[];
    final seen = <String>{};
    for (final raw in ids) {
      final cleaned = raw.trim();
      if (cleaned.isEmpty) continue;
      if (seen.add(cleaned)) {
        deduped.add(cleaned);
      }
    }
    setOption('search.sources', deduped.isEmpty ? '' : jsonEncode(deduped));
    _changed();
  }

  ({String order, bool ascending})? categorySort(String cat) {
    final meta = categoryMeta(cat);
    final key = (meta['sortKey'] as String?)?.trim() ?? '';
    if (key.isEmpty) return null;
    return (order: key, ascending: meta['sortAsc'] == true);
  }

  void setCategorySort(String cat, String order, bool ascending) {
    setCategoryMeta(cat, sortKey: order.trim(), sortAsc: ascending);
  }

  Map<int, Set<String>> _loadMembershipByBook() {
    final map = <int, Set<String>>{};
    for (final row in rows(
      'SELECT book, category FROM membership ORDER BY book, category',
    )) {
      final bookId = row['book'];
      final category = row['category'];
      if (bookId is int && category is String) {
        map.putIfAbsent(bookId, () => <String>{}).add(category);
      }
    }
    return map;
  }

  Set<String> _hiddenCategories() => rows(
        'SELECT category FROM category_meta WHERE is_hidden != 0',
      ).map((r) => r['category'] as String).toSet();

  bool _isBookHidden(
    int bookId,
    Set<String> hiddenCats,
    Map<int, Set<String>> memberships,
  ) {
    if (hiddenCats.isEmpty) return false;
    final cats = memberships[bookId];
    return cats != null && cats.isNotEmpty && cats.any(hiddenCats.contains);
  }

  Map<int, JsonMap> _loadChapterStatsByBook() {
    final map = <int, JsonMap>{};
    for (final row in rows('''
      SELECT book,
             COUNT(*) AS chapterCount,
             SUM(CASE WHEN finished=0 THEN 1 ELSE 0 END) AS unreadCount,
             SUM(CASE WHEN offline IS NOT NULL THEN 1 ELSE 0 END) AS downloadedCount,
             SUM(CASE WHEN bookmark=1 THEN 1 ELSE 0 END) AS bookmarkedCount,
             SUM(CASE WHEN visited>0 THEN 1 ELSE 0 END) AS historyCount,
             MAX(visited) AS lastVisited,
             MAX(added) AS lastAdded
      FROM chapters
      WHERE active=1 OR offline IS NOT NULL
      GROUP BY book
    ''')) {
      final bookId = row['book'];
      if (bookId is int) {
        map[bookId] = row;
      }
    }
    return map;
  }

  Set<String> _adultSourceIds() => rows(
          "SELECT key FROM options WHERE key GLOB 'source.nsfw.*' AND value='1'")
      .map((r) => (r['key'] as String).substring('source.nsfw.'.length))
      .toSet();

  bool _isBookNsfw(
      JsonMap book, Map<int, List<String>> genresByBook, Set<String> sources) {
    if (sources.contains(book['source'])) return true;
    bool matches(Object? genre) {
      final text = genre.toString().toLowerCase();
      return const [
        'nsfw',
        '18+',
        'r18',
        'hentai',
        'adult',
        'smut',
        'ecchi',
        '色情',
        '成人',
        '工口'
      ].any(text.contains);
    }

    final raw = book['nsfw'];
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    if (raw is String) {
      final lower = raw.trim().toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    final directGenres = book['genres'];
    if (directGenres is List && directGenres.any(matches)) {
      return true;
    }
    final bookId = book['id'];
    if (bookId is int) {
      final genres = genresByBook[bookId];
      if (genres != null && genres.any(matches)) {
        return true;
      }
    }
    return false;
  }

  Map<int, List<String>> _loadGenresByBook() {
    final map = <int, List<String>>{};
    for (final row in rows("SELECT book, genres FROM book_meta WHERE genres != '[]' AND genres != ''")) {
      final bookId = row['book'];
      final raw = row['genres'];
      if (bookId is! int || raw is! String) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          map[bookId] = decoded.whereType<String>().toList();
        }
      } catch (_) {}
    }
    return map;
  }

  // Read the two binding stores once per operation, including only valid
  // service bindings. A malformed option must not hide valid tracked titles.
  Set<int> _trackedBookIds() {
    final ids =
        rows('SELECT book FROM tracks').map((r) => r['book'] as int).toSet();
    for (final r in rows(
        "SELECT key,value FROM options WHERE key GLOB 'track.*.[0-9]*'")) {
      final parts = (r['key'] as String).split('.');
      if (parts.length != 3 ||
          parts[1] == 'anilist' ||
          !kTrackerServices.contains(parts[1])) {
        continue;
      }
      final id = int.tryParse(parts.last);
      if (id == null || id.toString() != parts.last) continue;
      try {
        final value = jsonDecode(r['value']);
        if (value is Map && _asPositiveInt(value['media']) != null) ids.add(id);
      } on FormatException {
        continue;
      }
    }
    return ids;
  }

  ({int total, int unread, int downloaded}) shelfCounts(int id) {
    final r = rows(
        '''SELECT count(*) AS total, count(*) FILTER (WHERE finished=0) AS unread,
          count(offline) AS downloaded FROM chapters
          WHERE book=? AND (active=1 OR offline IS NOT NULL)''', [id]).single;
    return (
      total: r['total'] as int,
      unread: r['unread'] as int,
      downloaded: r['downloaded'] as int
    );
  }

  Map<int, ({int total, int unread, int downloaded})> shelfCountsMap() {
    final stats = _loadChapterStatsByBook();
    return {
      for (final e in stats.entries)
        e.key: (
          total: (e.value['chapterCount'] as int?) ?? 0,
          unread: (e.value['unreadCount'] as int?) ?? 0,
          downloaded: (e.value['downloadedCount'] as int?) ?? 0,
        ),
    };
  }

  Map<int, List<String>> bookLabelsMap() {
    final raw = _loadMembershipByBook();
    return {
      for (final e in raw.entries) e.key: e.value.toList(),
    };
  }

  List<JsonMap> filterAndSortBooks(
    List<JsonMap> sourceBooks, {
    Set<String> includeCategories = const {},
    Set<String> excludeCategories = const {},
    Set<String> flags = const {},
    String order = 'added',
    bool ascending = false,
  }) {
    if (sourceBooks.isEmpty) return const [];
    final normalizedFlags = flags
        .map((f) => _normalizeBookFlag(f))
        .where((f) => f.isNotEmpty)
        .toSet();
    final normalizedOrder = _normalizeSortOrder(order);
    final tracked =
        normalizedFlags.contains('tracked') ? _trackedBookIds() : const <int>{};
    final published = normalizedFlags.contains('published')
        ? rows('SELECT book FROM book_meta WHERE status IN (2,4)')
            .map((r) => r['book'])
            .toSet()
        : const <int>{};
    final custom = normalizedFlags.contains('customUpdate')
        ? rows('SELECT m.book FROM membership m JOIN category_meta cm ON cm.category=m.category WHERE cm.include_in_update=0')
            .map((r) => r['book'])
            .toSet()
        : const <int>{};
    final needsCategories =
        includeCategories.isNotEmpty || excludeCategories.isNotEmpty;
    final memberships =
        needsCategories ? _loadMembershipByBook() : const <int, Set<String>>{};
    final needsStats = normalizedFlags.any(const {
          'unread',
          'downloaded',
          'bookmarked',
          'completed',
          'hasHistory',
        }.contains) ||
        const {
          'visited',
          'chapterCount',
          'unreadCount',
          'updated',
        }.contains(normalizedOrder);
    final statsByBook =
        needsStats ? _loadChapterStatsByBook() : const <int, JsonMap>{};
    final needsGenres = normalizedFlags.contains('nsfw') || !showNsfw;
    final genresByBook =
        needsGenres ? _loadGenresByBook() : const <int, List<String>>{};
    final adultSources = needsGenres ? _adultSourceIds() : const <String>{};
    final wantsNsfw = normalizedFlags.contains('nsfw');
    final hideNsfw = !showNsfw && !wantsNsfw;

    int statInt(JsonMap b, String mapKey, String statKey) {
      final direct = b[mapKey];
      if (direct is int) return direct;
      if (direct is num && direct.isFinite) return direct.toInt();
      final id = b['id'];
      if (id is int) {
        final val = statsByBook[id]?[statKey];
        if (val is int) return val;
        if (val is num && val.isFinite) return val.toInt();
      }
      return 0;
    }

    final result = <JsonMap>[];
    for (final b in sourceBooks) {
      final id = b['id'];
      if (needsCategories) {
        final cats = id is int ? (memberships[id] ?? const <String>{}) : const <String>{};
        bool matchesCategorySet(Set<String> target) {
          if (cats.isEmpty) return target.contains('');
          return cats.any(target.contains);
        }

        if (includeCategories.isNotEmpty &&
            !matchesCategorySet(includeCategories)) {
          continue;
        }
        if (excludeCategories.isNotEmpty &&
            matchesCategorySet(excludeCategories)) {
          continue;
        }
      }

      final isNsfw =
          needsGenres ? _isBookNsfw(b, genresByBook, adultSources) : false;
      if (hideNsfw && isNsfw) continue;

      final chapterCount = statInt(b, 'chapterCount', 'chapterCount');
      final unreadCount = statInt(b, 'unreadCount', 'unreadCount');
      final downloadedCount = statInt(b, 'downloadedCount', 'downloadedCount');
      final bookmarkedCount = statInt(b, 'bookmarkedCount', 'bookmarkedCount');
      final lastVisited = statInt(b, 'visited', 'lastVisited');

      var matched = true;
      for (final flag in normalizedFlags) {
        switch (flag) {
          case 'unread':
            if (unreadCount <= 0) matched = false;
            break;
          case 'downloaded':
            if (downloadedCount <= 0 && b['downloaded'] != true) matched = false;
            break;
          case 'bookmarked':
            if (bookmarkedCount <= 0 && b['bookmarked'] != true) matched = false;
            break;
          case 'completed':
            if (chapterCount <= 0 || unreadCount != 0) matched = false;
            break;
          case 'published':
            if (id is! int || !published.contains(id)) {
              matched = false;
            }
            break;
          case 'customUpdate':
            if (id is! int || !custom.contains(id)) {
              matched = false;
            }
            break;
          case 'tracked':
            if (id is! int || !tracked.contains(id)) {
              matched = false;
            }
            break;
          case 'hasHistory':
            if (lastVisited <= 0 && b['hasHistory'] != true) matched = false;
            break;
          case 'nsfw':
            if (!isNsfw) matched = false;
            break;
        }
        if (!matched) break;
      }
      if (!matched) continue;
      result.add(b);
    }

    if (normalizedOrder == 'random') {
      result.shuffle(Random());
      return result;
    }

    int compareNum(int a, int b) => ascending ? a.compareTo(b) : b.compareTo(a);
    int tieBreakId(JsonMap a, JsonMap b) {
      final aId = (a['id'] as int?) ?? 0;
      final bId = (b['id'] as int?) ?? 0;
      return compareNum(aId, bId);
    }

    result.sort((a, b) {
      int cmp;
      switch (normalizedOrder) {
        case 'title':
          final aTitle = ((a['title'] as String?) ?? '').toLowerCase();
          final bTitle = ((b['title'] as String?) ?? '').toLowerCase();
          cmp = ascending ? aTitle.compareTo(bTitle) : bTitle.compareTo(aTitle);
          break;
        case 'visited':
          cmp = compareNum(
            statInt(a, 'visited', 'lastVisited'),
            statInt(b, 'visited', 'lastVisited'),
          );
          break;
        case 'chapterCount':
          cmp = compareNum(
            statInt(a, 'chapterCount', 'chapterCount'),
            statInt(b, 'chapterCount', 'chapterCount'),
          );
          break;
        case 'unreadCount':
          cmp = compareNum(
            statInt(a, 'unreadCount', 'unreadCount'),
            statInt(b, 'unreadCount', 'unreadCount'),
          );
          break;
        case 'updated':
          cmp = compareNum(
            statInt(a, 'updated', 'lastAdded'),
            statInt(b, 'updated', 'lastAdded'),
          );
          break;
        case 'added':
        default:
          cmp = compareNum(
            (a['added'] is int)
                ? a['added'] as int
                : ((a['id'] as int?) ?? 0),
            (b['added'] is int)
                ? b['added'] as int
                : ((b['id'] as int?) ?? 0),
          );
          break;
      }
      return cmp != 0 ? cmp : tieBreakId(a, b);
    });
    return result;
  }

  List<MapEntry<String, List<JsonMap>>> groupBooks(
    List<JsonMap> bookList,
    String groupBy,
  ) {
    if (bookList.isEmpty) return const [];
    final key = groupBy.trim().toLowerCase();
    if (key.isEmpty || key == 'none' || key == '无') {
      return [MapEntry('', List<JsonMap>.from(bookList))];
    }
    final groups = <String, List<JsonMap>>{};
    if (key == 'category' || key == '分类') {
      final memberships = _loadMembershipByBook();
      for (final b in bookList) {
        final id = b['id'];
        final cats = id is int ? memberships[id] : null;
        final label = (cats == null || cats.isEmpty) ? '未分类' : cats.first;
        groups.putIfAbsent(label, () => <JsonMap>[]).add(b);
      }
      return groups.entries.toList();
    }
    if (key == 'source' || key == '来源') {
      final names = <String, String>{
        for (final s in sources)
          if (s['id'] is String)
            s['id'] as String: (s['name'] as String?) ?? (s['id'] as String),
      };
      for (final b in bookList) {
        final src = (b['source'] as String?) ?? '';
        final label = src == 'local' ? '本地' : (names[src] ?? src);
        groups.putIfAbsent(label, () => <JsonMap>[]).add(b);
      }
      return groups.entries.toList();
    }
    if (key == 'tracked') {
      final ids = _trackedBookIds();
      for (final b in bookList) {
        final tracked = ids.contains(b['id']);
        (groups[tracked ? '已追踪' : '未追踪'] ??= []).add(b);
      }
      return groups.entries.toList();
    }
    if (key == 'status' || key == '状态') {
      final stats = _loadChapterStatsByBook();
      int asSafeInt(Object? v) =>
          v is int ? v : (v is num && v.isFinite) ? v.toInt() : 0;
      for (final b in bookList) {
        final id = b['id'];
        final st = id is int ? stats[id] : null;
        final chapterCount = b['chapterCount'] != null
            ? asSafeInt(b['chapterCount'])
            : asSafeInt(st?['chapterCount']);
        final unreadCount = b['unreadCount'] != null
            ? asSafeInt(b['unreadCount'])
            : asSafeInt(st?['unreadCount']);
        final lastVisited = b['visited'] != null
            ? asSafeInt(b['visited'])
            : asSafeInt(st?['lastVisited']);
        final String label;
        if (chapterCount > 0 && unreadCount == 0) {
          label = '已读完';
        } else if (lastVisited > 0 || (chapterCount > 0 && unreadCount < chapterCount)) {
          label = '阅读中';
        } else {
          label = '未开始';
        }
        groups.putIfAbsent(label, () => <JsonMap>[]).add(b);
      }
      final ordered = <MapEntry<String, List<JsonMap>>>[];
      for (final statusLabel in const ['阅读中', '未开始', '已读完']) {
        final list = groups[statusLabel];
        if (list != null && list.isNotEmpty) {
          ordered.add(MapEntry(statusLabel, list));
        }
      }
      return ordered;
    }
    return [MapEntry('', List<JsonMap>.from(bookList))];
  }

  List<JsonMap> updateCalendar({int days = 14}) {
    final safeDays = days < 1 ? 1 : days;
    final now = _clockNow();
    final cutoffDate = DateTime(now.year, now.month, now.day - (safeDays - 1));
    final data = rows('''
      SELECT c.id AS chapterId, c.book AS bookId, c.added,
             b.id, b.source, b.url, b.title, b.cover, b.favorite
      FROM chapters c
      JOIN books b ON c.book = b.id
      WHERE (b.favorite=1 OR b.source!='local')
        AND (c.active=1 OR c.offline IS NOT NULL)
        AND c.added > 0
      ORDER BY c.added DESC, c.id DESC
    ''');
    final hiddenCats =
        hiddenCategoriesUnlocked ? const <String>{} : _hiddenCategories();
    final memberships = hiddenCats.isEmpty
        ? const <int, Set<String>>{}
        : _loadMembershipByBook();
    final grouped = <String, ({JsonMap entry, int latestAdded})>{};
    for (final row in data) {
      final rawAdded = row['added'];
      if (rawAdded is! int) continue;
      final dt = _epochToDateTime(rawAdded);
      if (dt == null) continue;
      final day = DateTime(dt.year, dt.month, dt.day);
      if (day.isBefore(cutoffDate)) continue;
      final bookId = row['bookId'] as int;
      if (hiddenCats.isNotEmpty &&
          _isBookHidden(bookId, hiddenCats, memberships)) {
        continue;
      }
      final addedMicros = dt.microsecondsSinceEpoch;
      final dateStr = _dayKey(day);
      final key = '$dateStr|$bookId';
      final existing = grouped[key];
      if (existing != null) {
        existing.entry['chapters'] = (existing.entry['chapters'] as int) + 1;
        if (addedMicros > existing.latestAdded) {
          grouped[key] = (entry: existing.entry, latestAdded: addedMicros);
        }
      } else {
        final bookMap = <String, dynamic>{
          'id': bookId,
          'source': row['source'],
          'url': row['url'],
          'title': row['title'],
          'cover': row['cover'],
          'favorite': row['favorite'],
        };
        grouped[key] = (
          entry: <String, dynamic>{
            'date': dateStr,
            'bookId': bookId,
            'title': row['title'] ?? '',
            'cover': row['cover'] ?? '',
            'source': row['source'] ?? '',
            'chapters': 1,
            'book': bookMap,
          },
          latestAdded: addedMicros,
        );
      }
    }
    final list = grouped.values.toList()
      ..sort((a, b) {
        final dateCmp = (b.entry['date'] as String)
            .compareTo(a.entry['date'] as String);
        if (dateCmp != 0) return dateCmp;
        return b.latestAdded.compareTo(a.latestAdded);
      });
    return list.map((e) => e.entry).toList();
  }

  Future<List<JsonMap>> recommendations(JsonMap book, {int limit = 12}) async {
    if (limit <= 0) return const [];
    final targetId = book['id'] as int?;
    final targetSource = ((book['source'] as String?) ?? '').trim();
    final targetUrl = ((book['url'] as String?) ?? '').trim();
    final targetTitle = (book['title'] as String?) ?? '';
    final targetTitleTokens = _meaningfulRecTokens(targetTitle);
    final targetTitleWords = _significantRecWords(targetTitle);
    final memberships = _loadMembershipByBook();
    final hiddenCats =
        hiddenCategoriesUnlocked ? const <String>{} : _hiddenCategories();
    final targetCats = targetId != null
        ? (memberships[targetId] ?? const <String>{})
        : const <String>{};
    final targetMeta =
        targetId != null ? bookMeta(targetId) : const <String, dynamic>{};

    final rawTargetAuthor = (book['author'] ?? targetMeta['author'] ?? '').toString();
    final rawTargetArtist = (book['artist'] ?? targetMeta['artist'] ?? '').toString();
    final targetCreators = {
      ..._splitCreators(rawTargetAuthor),
      ..._splitCreators(rawTargetArtist),
    };
    final targetDesc = (book['description'] ?? targetMeta['description'] ?? '').toString();
    final targetDescTokens = _meaningfulRecTokens(targetDesc);
    final rawTargetGenres = book['genres'] is List
        ? (book['genres'] as List).map((e) => e.toString())
        : _parseRecGenres(targetMeta['genres']);
    final targetTags = <String, String>{};
    for (final g in rawTargetGenres) {
      final norm = _normalizeRecTag(g);
      if (norm != null) targetTags.putIfAbsent(norm, () => g.trim());
    }

    final hideNsfw = !showNsfw;
    final adultSources = hideNsfw ? _adultSourceIds() : const <String>{};
    final genresByBook =
        hideNsfw ? _loadGenresByBook() : const <int, List<String>>{};

    final metaByBook = <int, JsonMap>{};
    final normTagsByBook = <int, Set<String>>{};
    final tagDocFreq = <String, int>{};
    for (final row in rows(
        'SELECT book, author, artist, genres, description, status FROM book_meta')) {
      final bookId = row['book'];
      if (bookId is! int) continue;
      metaByBook[bookId] = row;
      final parsed = _parseRecGenres(row['genres']);
      final normSet = <String>{};
      for (final g in parsed) {
        final norm = _normalizeRecTag(g);
        if (norm != null) normSet.add(norm);
      }
      if (normSet.isNotEmpty) {
        normTagsByBook[bookId] = normSet;
        for (final t in normSet) {
          tagDocFreq[t] = (tagDocFreq[t] ?? 0) + 1;
        }
      }
    }

    // Read chapter counts so unread works get a light discovery tie-breaker.
    final readByBook = <int, int>{};
    for (final row in rows(
        'SELECT book, SUM(CASE WHEN finished=1 OR page>0 THEN 1 ELSE 0 END) AS read_n FROM chapters GROUP BY book')) {
      final bId = row['book'];
      final n = row['read_n'];
      if (bId is int && n is int) readByBook[bId] = n;
    }

    // Compute category sizes to skip catch-all default categories in real libraries.
    final allBooksCount = books.length;
    final catDocFreq = <String, int>{};
    for (final m in memberships.values) {
      for (final cat in m) {
        catDocFreq[cat] = (catDocFreq[cat] ?? 0) + 1;
      }
    }
    final skipCatchAllCats = allBooksCount >= 12;
    final idfDenom = max(1, normTagsByBook.length);
    double tagIdf(String tag) {
      final df = tagDocFreq[tag] ?? 0;
      return log((idfDenom + 1) / (df + 1)) + 1.0;
    }

    var targetTagNormSq = 0.0;
    for (final t in targetTags.keys) {
      final w = tagIdf(t);
      targetTagNormSq += w * w;
    }
    final targetTagNorm = sqrt(targetTagNormSq);

    final scored = <JsonMap>[];
    final fallbackSameSource = <JsonMap>[];
    for (final candidate in books) {
      if (hideNsfw && _isBookNsfw(candidate, genresByBook, adultSources)) {
        continue;
      }
      final cId = candidate['id'] as int?;
      if (cId != null &&
          hiddenCats.isNotEmpty &&
          _isBookHidden(cId, hiddenCats, memberships)) {
        continue;
      }
      final cSource = ((candidate['source'] as String?) ?? '').trim();
      final cUrl = ((candidate['url'] as String?) ?? '').trim();
      if (targetId != null && cId == targetId) continue;
      if (targetId == null &&
          targetSource.isNotEmpty &&
          targetUrl.isNotEmpty &&
          cSource == targetSource &&
          cUrl == targetUrl) {
        continue;
      }

      var contentScore = 0.0;
      final reasons = <String>[];
      final cMeta = cId != null ? metaByBook[cId] : null;
      final cTitle = (candidate['title'] as String?) ?? '';

      // 1. Author / artist overlap (strongest signal).
      if (targetCreators.isNotEmpty && cMeta != null) {
        final cCreators = {
          ..._splitCreators((cMeta['author'] ?? '').toString()),
          ..._splitCreators((cMeta['artist'] ?? '').toString()),
        };
        if (targetCreators.intersection(cCreators).isNotEmpty) {
          contentScore += 10.0;
          reasons.add('同作者/画师');
        }
      }

      // 2. IDF-weighted genre/tag cosine similarity.
      if (targetTags.isNotEmpty && cId != null) {
        final cTags = normTagsByBook[cId];
        if (cTags != null && cTags.isNotEmpty) {
          final sharedTags = targetTags.keys.where(cTags.contains).toList();
          if (sharedTags.isNotEmpty) {
            var dot = 0.0;
            var cNormSq = 0.0;
            for (final t in cTags) {
              final w = tagIdf(t);
              cNormSq += w * w;
              if (targetTags.containsKey(t)) dot += w * w;
            }
            final cNorm = sqrt(cNormSq);
            final cosine = (targetTagNorm > 0 && cNorm > 0)
                ? (dot / (targetTagNorm * cNorm)).clamp(0.0, 1.0)
                : 0.0;
            sharedTags.sort((a, b) => tagIdf(b).compareTo(tagIdf(a)));
            final overlapBonus = min(4.0, sharedTags.length * 1.2);
            contentScore += cosine * 12.0 + overlapBonus;
            final labels =
                sharedTags.take(2).map((t) => targetTags[t] ?? t).join('、');
            reasons.add('题材：$labels');
          }
        }
      }

      // 3. Synopsis / description meaningful keyword overlap.
      if (targetDescTokens.length >= 3 && cMeta != null) {
        final cDescTokens =
            _meaningfulRecTokens((cMeta['description'] ?? '').toString());
        if (cDescTokens.length >= 3) {
          final descOverlap = targetDescTokens.intersection(cDescTokens).length;
          if (descOverlap >= 3) {
            final dice =
                (2.0 * descOverlap) / (targetDescTokens.length + cDescTokens.length);
            if (dice >= 0.08) {
              contentScore += min(5.0, dice * 18.0);
              reasons.add('简介相似');
            }
          }
        }
      }

      // 4. Stricter title similarity (rejects weak single generic bigram hits).
      if (targetTitleTokens.isNotEmpty) {
        final cTitleTokens = _meaningfulRecTokens(cTitle);
        final cTitleWords = _significantRecWords(cTitle);
        final overlap = targetTitleTokens.intersection(cTitleTokens).length;
        final sharedWord =
            targetTitleWords.intersection(cTitleWords).isNotEmpty;
        if (overlap >= 2 || sharedWord) {
          final denom = targetTitleTokens.length + cTitleTokens.length;
          final dice = denom > 0 ? (2.0 * overlap) / denom : 0.0;
          if (dice >= 0.14 || sharedWord) {
            contentScore += min(4.5, max(1.2, dice * 6.5));
            reasons.add('标题相似');
          }
        }
      }

      // 5. Shared user category (skip catch-all categories in real libraries).
      if (targetCats.isNotEmpty && cId != null) {
        final cCats = memberships[cId] ?? const <String>{};
        final shared = targetCats
            .intersection(cCats)
            .where((cat) =>
                !hiddenCats.contains(cat) &&
                (!skipCatchAllCats ||
                    (catDocFreq[cat] ?? 0) <= allBooksCount * 0.6))
            .toList()
          ..sort();
        if (shared.isNotEmpty) {
          contentScore += shared.length * 2.5;
          reasons.add('同分类：${shared.join('、')}');
        }
      }

      final sameSource = targetSource.isNotEmpty && cSource == targetSource;
      final unread = cId != null && (readByBook[cId] ?? 0) == 0;

      if (contentScore > 0) {
        var finalScore = contentScore;
        if (sameSource) {
          finalScore += 0.4;
          reasons.add('同图源');
        }
        if (unread) {
          finalScore += 0.5;
        }
        scored.add({
          'id': cId,
          'title': cTitle,
          'cover': candidate['cover'] ?? '',
          'source': cSource,
          'reason': reasons.join(' · '),
          'score': finalScore,
          'fallback': false,
          'book': candidate,
        });
      } else if (sameSource && unread && allBooksCount >= 8) {
        fallbackSameSource.add({
          'id': cId,
          'title': cTitle,
          'cover': candidate['cover'] ?? '',
          'source': cSource,
          'reason': '同图源补充',
          'score': 0.2,
          'fallback': true,
          'book': candidate,
        });
      }
    }

    scored.sort((a, b) {
      final scoreCmp = (b['score'] as double).compareTo(a['score'] as double);
      if (scoreCmp != 0) return scoreCmp;
      return ((b['id'] as int?) ?? 0).compareTo((a['id'] as int?) ?? 0);
    });

    // Only append a tiny same-source fallback when real content matches are sparse.
    if (scored.length < 3 && fallbackSameSource.isNotEmpty && allBooksCount >= 8) {
      fallbackSameSource.sort(
          (a, b) => ((b['id'] as int?) ?? 0).compareTo((a['id'] as int?) ?? 0));
      scored.addAll(fallbackSameSource.take(min(4, max(0, limit - scored.length))));
    }
    return scored.take(limit).toList();
  }

  Future<File> exportChapterCbz(JsonMap book, JsonMap ch,
      {String? targetDir}) async {
    final dir = _resolveOfflineDir(ch['offline'] as String?);
    final count = dir == null ? null : _readValidOfflineCount(dir);
    if (dir == null || count == null) {
      throw StateError('章节尚未下载完成或离线文件已损坏');
    }
    final padWidth = count < 10000 ? 4 : count.toString().length;
    final entries = await pages(book, ch);
    final archive = Archive();
    for (var i = 0; i < count; i++) {
      final bytes = await image(book, ch, entries[i], i);
      final ext = _sniffImageExtension(bytes);
      if (ext == '.img') {
        throw FormatException('第 ${i + 1} 页图片格式无法识别，已停止导出');
      }
      final name = '${(i + 1).toString().padLeft(padWidth, '0')}$ext';
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    if (embedComicInfo) {
      final xmlBytes = utf8.encode(buildComicInfoXml(book, ch, count));
      archive.addFile(ArchiveFile('ComicInfo.xml', xmlBytes.length, xmlBytes));
    }
    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      throw StateError('CBZ 打包失败');
    }
    final outDir = Directory(targetDir ?? p.join(home.path, 'exports'))
      ..createSync(recursive: true);
    final title = (book['title'] as String?)?.trim() ?? '';
    final chapterName = (ch['name'] as String?)?.trim() ?? '';
    final combined = title.isEmpty
        ? chapterName
        : chapterName.isEmpty
            ? title
            : '$title - $chapterName';
    final fileStem =
        _fitExportStem(outDir.path, combined, '.cbz', fallback: 'chapter');
    final target = File(p.join(outDir.path, '$fileStem.cbz'));
    final tmp = _uniqueTempFile(target.path);
    try {
      await tmp.writeAsBytes(encoded, flush: true);
      return await _publishExport(tmp, target);
    } catch (_) {
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<File> exportChapterPdf(
    JsonMap book,
    JsonMap ch, {
    String? targetDir,
  }) async {
    final doc = pw.Document();
    var addedPages = 0;

    final entries = await pages(book, ch);
    for (var i = 0; i < entries.length; i++) {
      var bytes = await image(book, ch, entries[i], i, useCache: false);
      if (isAvifBytes(bytes)) {
        final codec = await decodeAvifToCodec(bytes);
        try {
          final frame = await codec.getNextFrame();
          try {
            final png =
                await frame.image.toByteData(format: ui.ImageByteFormat.png);
            if (png == null) throw StateError('无法转换第 ${i + 1} 页');
            bytes =
                png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      }
      if (_sniffImageExtension(bytes) == '.img') {
        throw StateError('第 ${i + 1} 页格式无效，已停止导出');
      }
      pw.MemoryImage memImage;
      try {
        memImage = pw.MemoryImage(bytes);
        // Validate image header/bytes can be decoded before adding to document.
        if (memImage.width == null || memImage.height == null) {
          throw StateError('第 ${i + 1} 页无法解码，已停止导出');
        }
      } catch (e) {
        if (e is StateError) rethrow;
        throw StateError('第 ${i + 1} 页无法解码，已停止导出：$e');
      }
      final w = memImage.width!;
      final h = memImage.height!;
      final format = (w > 0 && h > 0)
          ? PdfPageFormat(w.toDouble(), h.toDouble(), marginAll: 0)
          : PdfPageFormat.a4.copyWith(
              marginLeft: 0,
              marginTop: 0,
              marginRight: 0,
              marginBottom: 0,
            );
      try {
        doc.addPage(
          pw.Page(
            pageFormat: format,
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Center(
              child: pw.Image(memImage, fit: pw.BoxFit.contain),
            ),
          ),
        );
        addedPages++;
      } catch (e) {
        throw StateError('第 ${i + 1} 页无法加入 PDF，已停止导出：$e');
      }
    }

    if (addedPages == 0 || addedPages != entries.length) {
      throw StateError('部分页面无法导出，未保存不完整的 PDF');
    }

    final pdfBytes = await doc.save();
    final outDir = Directory(targetDir ?? p.join(home.path, 'exports'))
      ..createSync(recursive: true);
    final title = (book['title'] as String?)?.trim() ?? '';
    final chapterName = (ch['name'] as String?)?.trim() ?? '';
    final combined = (title.isNotEmpty && chapterName.isNotEmpty)
        ? '$title-$chapterName'
        : (title.isNotEmpty ? title : chapterName);
    final fileStem = _fitExportStem(
      outDir.path,
      combined,
      '.pdf',
      fallback: 'chapter',
      maxLength: 120,
    );
    final target = File(p.join(outDir.path, '$fileStem.pdf'));
    final tmp = _uniqueTempFile(target.path);
    try {
      await tmp.writeAsBytes(pdfBytes, flush: true);
      return await _publishExport(tmp, target);
    } catch (_) {
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static String _exportStatusCode(int status) => switch (status) {
        1 => 'ONGOING',
        2 => 'COMPLETED',
        3 => 'LICENSED',
        4 => 'PUBLISHING_FINISHED',
        5 => 'CANCELLED',
        6 => 'ON_HIATUS',
        _ => 'UNKNOWN',
      };

  /// Returns visible favorite library records using the original Yomihime
  /// 8-field export schema (`id, title, author, status, sourceName,
  /// unreadCount, downloadCount, categories`).
  ///
  /// When hidden categories are locked, books belonging to any hidden category
  /// (including books also in normal categories) and hidden category names are
  /// strictly excluded.
  List<JsonMap> visibleLibraryExportRecords({
    bool Function()? stillAuthorized,
  }) {
    if (stillAuthorized != null && !stillAuthorized()) {
      throw StateError('导出已取消：隐藏分类状态已变化');
    }
    final unlocked = hiddenCategoriesUnlocked;
    final hiddenCats = unlocked ? const <String>{} : _hiddenCategories();
    final sourceNames = <String, String>{
      'local': '本地',
      for (final s in sources)
        (s['id'] ?? '').toString(): (s['name'] ?? s['id'] ?? '').toString(),
    };
    final memberships = _loadMembershipByBook();
    final visibleBooks = rows('''
      SELECT b.id,b.title,b.source,m.author,m.status,
             count(c.id) FILTER (WHERE c.finished=0) AS unread,
             count(c.offline) AS downloads
      FROM books b LEFT JOIN book_meta m ON m.book=b.id
      LEFT JOIN chapters c ON c.book=b.id AND (c.active=1 OR c.offline IS NOT NULL)
      WHERE b.favorite=1 AND b.id IN ($visibleBookIdsSql)
      GROUP BY b.id ORDER BY b.title COLLATE NOCASE,b.id
    ''');
    final result = <JsonMap>[];
    for (final b in visibleBooks) {
      final id = b['id'] as int;
      final meta = b;
      final unreadCount = b['unread'];
      final downloadCount = b['downloads'];
      final cats = (memberships[id] ?? const <String>{})
          .where((name) => name.isNotEmpty && !hiddenCats.contains(name))
          .toList();
      final sourceId = (b['source'] ?? '').toString();
      final statusRaw = meta['status'] ?? 0;
      final status = statusRaw is int
          ? _exportStatusCode(statusRaw)
          : (statusRaw?.toString() ?? 'UNKNOWN');
      result.add({
        'id': id,
        'title': (b['title'] ?? '').toString(),
        'author': (meta['author'] as String?) ?? '',
        'status': status,
        'sourceName': sourceNames[sourceId] ?? sourceId,
        'unreadCount': unreadCount,
        'downloadCount': downloadCount,
        'categories': cats,
      });
    }
    return result;
  }

  Future<File> _writeLibraryExportFile({
    required Uint8List bytes,
    required String ext,
    String? targetDir,
    String? targetFile,
    bool Function()? stillAuthorized,
    bool? expectedUnlocked,
  }) async {
    if (stillAuthorized != null && !stillAuthorized()) {
      throw StateError('导出已取消：隐藏分类状态已变化');
    }
    if (expectedUnlocked != null &&
        expectedUnlocked &&
        !hiddenCategoriesUnlocked) {
      throw StateError('导出已取消：隐藏分类已重新锁定');
    }
    final File target;
    if (targetFile != null && targetFile.trim().isNotEmpty) {
      target = File(targetFile.trim());
      await target.parent.create(recursive: true);
    } else {
      final outDir = Directory(targetDir ?? p.join(home.path, 'exports'))
        ..createSync(recursive: true);
      target = File(p.join(outDir.path, 'yomihime_library_$_now.$ext'));
    }
    final tmp = _uniqueTempFile(target.path);
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      if (stillAuthorized != null && !stillAuthorized()) {
        throw StateError('导出已取消：隐藏分类状态已变化');
      }
      if (expectedUnlocked != null &&
          expectedUnlocked &&
          !hiddenCategoriesUnlocked) {
        throw StateError('导出已取消：隐藏分类已重新锁定');
      }
      return await _publishExport(tmp, target);
    } catch (_) {
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// Exports visible favorite books as CSV.
  ///
  /// Defaults to the classic Yomihime 8-column schema
  /// (`id,title,author,status,sourceName,unreadCount,downloadCount,categories`)
  /// written under `exports/` (or exact [targetFile]). Pass
  /// `classicFormat: false` for the extended 7-column embedded sheet
  /// (`书名,来源,网址,分类,总章数,已读章数,备注`). Hidden-category books are
  /// strictly excluded whenever hidden categories are locked.
  Future<File> exportLibraryCsv({
    String? targetDir,
    String? targetFile,
    bool classicFormat = true,
    bool Function()? stillAuthorized,
  }) async {
    final expectedUnlocked = hiddenCategoriesUnlocked;
    final hiddenCats =
        expectedUnlocked ? const <String>{} : _hiddenCategories();
    final buf = StringBuffer();
    if (classicFormat) {
      final records = visibleLibraryExportRecords(
        stillAuthorized: stillAuthorized,
      );
      buf.write(
        'id,title,author,status,sourceName,unreadCount,downloadCount,categories\r\n',
      );
      for (final r in records) {
        final cats = (r['categories'] as List<String>).join('|');
        buf
          ..write([
            r['id'],
            r['title'],
            r['author'],
            r['status'],
            r['sourceName'],
            r['unreadCount'],
            r['downloadCount'],
            cats,
          ].map(_csvField).join(','))
          ..write('\r\n');
      }
    } else {
      if (stillAuthorized != null && !stillAuthorized()) {
        throw StateError('导出已取消：隐藏分类状态已变化');
      }
      final visibleBooks = rows(
        'SELECT * FROM books WHERE favorite=1 AND id IN ($visibleBookIdsSql) '
        'ORDER BY id DESC',
      );
      buf.write('书名,来源,网址,分类,总章数,已读章数,备注\r\n');
      for (final b in visibleBooks) {
        final id = b['id'] as int;
        if (!expectedUnlocked && isBookHidden(id)) continue;
        final chs = chapters(id);
        final total = chs.length;
        final read = chs.where((c) => c['finished'] == 1).length;
        final cats = labels(id)
            .where((name) => name.isNotEmpty && !hiddenCats.contains(name))
            .join(' | ');
        final note = (bookMeta(id)['note'] as String?) ?? '';
        buf
          ..write([
            b['title'],
            b['source'],
            b['url'],
            cats,
            total,
            read,
            note,
          ].map(_csvField).join(','))
          ..write('\r\n');
      }
    }
    final bytes = BytesBuilder(copy: false)
      ..add(const [0xEF, 0xBB, 0xBF])
      ..add(utf8.encode(buf.toString()));
    return _writeLibraryExportFile(
      bytes: bytes.takeBytes(),
      ext: 'csv',
      targetDir: targetDir,
      targetFile: targetFile,
      stillAuthorized: stillAuthorized,
      expectedUnlocked: expectedUnlocked,
    );
  }

  /// Exports visible favorite books as a standalone JSON array using the
  /// original Yomihime 8-field schema (`categories` is a JSON string array).
  /// Does not affect full-library backup snapshots (`snapshot()` / `backup()`).
  Future<File> exportLibraryJson({
    String? targetDir,
    String? targetFile,
    bool Function()? stillAuthorized,
  }) async {
    final expectedUnlocked = hiddenCategoriesUnlocked;
    final records = visibleLibraryExportRecords(
      stillAuthorized: stillAuthorized,
    );
    final jsonText = const JsonEncoder.withIndent('  ').convert(records);
    return _writeLibraryExportFile(
      bytes: Uint8List.fromList(utf8.encode(jsonText)),
      ext: 'json',
      targetDir: targetDir,
      targetFile: targetFile,
      stillAuthorized: stillAuthorized,
      expectedUnlocked: expectedUnlocked,
    );
  }

  JsonMap readingStats() {
    int count(String sql, [List<Object?> args = const []]) =>
        (rows(sql, args).firstOrNull?['n'] as int?) ?? 0;

    final totalBooks = count(
        'SELECT COUNT(*) AS n FROM books WHERE favorite=1 AND id IN ($visibleBookIdsSql)');
    final localBooks = count(
        "SELECT COUNT(*) AS n FROM books WHERE favorite=1 AND id IN ($visibleBookIdsSql) AND source='local'");
    final onlineBooks = totalBooks - localBooks;
    final totals = rows('''SELECT count(*) AS total,
        count(*) FILTER (WHERE finished=1) AS read,
        count(*) FILTER (WHERE bookmark=1) AS bookmarked
        FROM chapters WHERE (active=1 OR offline IS NOT NULL)
        AND book IN (SELECT id FROM books WHERE favorite=1 AND id IN ($visibleBookIdsSql))''')
        .single;
    final totalChapters = totals['total'] as int;
    final readChapters = totals['read'] as int;
    final bookmarkedChapters = totals['bookmarked'] as int;
    final offlineChapters = count(
        'SELECT COUNT(*) AS n FROM chapters WHERE book IN ($visibleBookIdsSql) AND offline IS NOT NULL');
    final categoriesCount = count(hiddenCategoriesUnlocked
        ? 'SELECT COUNT(*) AS n FROM categories'
        : 'SELECT COUNT(*) AS n FROM categories WHERE name NOT IN (SELECT category FROM category_meta WHERE is_hidden!=0)');
    final sourcesCount = count('SELECT COUNT(*) AS n FROM sources');

    final now = _clockNow();
    final dailyReads = <String, int>{};
    for (var i = 13; i >= 0; i--) {
      final day = DateTime(now.year, now.month, now.day - i);
      dailyReads[_dayKey(day)] = 0;
    }
    final cutoff =
        DateTime(now.year, now.month, now.day - 13).microsecondsSinceEpoch;
    for (final row in rows(
        'SELECT visited FROM chapters WHERE book IN ($visibleBookIdsSql) AND visited >= ?',
        [cutoff])) {
      final visited = (row['visited'] as int?) ?? 0;
      final dt = _epochToDateTime(visited);
      if (dt == null) continue;
      final key = _dayKey(dt);
      if (dailyReads.containsKey(key)) {
        dailyReads[key] = dailyReads[key]! + 1;
      }
    }

    return {
      'totalBooks': totalBooks,
      'localBooks': localBooks,
      'onlineBooks': onlineBooks,
      'totalChapters': totalChapters,
      'readChapters': readChapters,
      'bookmarkedChapters': bookmarkedChapters,
      'offlineChapters': offlineChapters,
      'categoriesCount': categoriesCount,
      'sourcesCount': sourcesCount,
      'dailyReads': dailyReads,
    };
  }

  List<List<JsonMap>> findDuplicateBooks() {
    final groups = <String, List<JsonMap>>{};
    for (final b in rows(
        'SELECT * FROM books WHERE favorite=1 AND id IN ($visibleBookIdsSql) ORDER BY id DESC')) {
      final key = _normalizeTitle((b['title'] as String?) ?? '');
      if (key.isEmpty) continue;
      groups.putIfAbsent(key, () => <JsonMap>[]).add(b);
    }
    return groups.values.where((g) => g.length >= 2).toList();
  }

  JsonMap? pickRandomBook() {
    var pool = downloadedOnly ? filtered() : books;
    if (!hiddenCategoriesUnlocked && pool.isNotEmpty) {
      final hiddenCats = _hiddenCategories();
      if (hiddenCats.isNotEmpty) {
        final memberships = _loadMembershipByBook();
        pool = pool.where((b) {
          final id = b['id'];
          return id is! int || !_isBookHidden(id, hiddenCats, memberships);
        }).toList();
      }
    }
    if (pool.isEmpty) return null;
    return pool[Random().nextInt(pool.length)];
  }

  void _writeServiceTrackInTx(
    int bookId,
    String service,
    JsonMap trackData, {
    bool? writeMeta,
  }) {
    final media = trackData['media'] as int;
    final rawProgress = _asDouble(trackData['syncedProgress']);
    final int synced;
    final double? syncedProgress;
    if (rawProgress != null && rawProgress.isFinite && rawProgress >= 0) {
      synced = rawProgress.floor().clamp(0, 1 << 30);
      syncedProgress = rawProgress;
    } else {
      synced = ((trackData['synced'] as num?)?.floor() ?? 0).clamp(0, 1 << 30);
      syncedProgress = null;
    }
    final hasMeta = writeMeta ?? (trackData['hasMeta'] != false);
    final title = (trackData['title'] as String?) ?? '';
    final isFractional =
        syncedProgress != null && syncedProgress != synced.toDouble();

    if (service == 'anilist') {
      db.execute(
        'INSERT OR REPLACE INTO tracks(book,media,synced) VALUES(?,?,?)',
        [bookId, media, synced],
      );
      if (!hasMeta) {
        if (title.isEmpty && !isFractional) {
          db.execute(
            'DELETE FROM options WHERE key=?',
            ['track.anilist.meta.$bookId'],
          );
        } else {
          setOption(
            'track.anilist.meta.$bookId',
            jsonEncode({
              if (title.isNotEmpty) 'title': title,
              if (isFractional) 'syncedProgress': syncedProgress,
            }),
          );
        }
        return;
      }
      final meta = <String, dynamic>{
        'title': title,
        if (isFractional) 'syncedProgress': syncedProgress,
      };
      if (trackData.containsKey('status')) {
        final st = _normalizeOptionalStatus(trackData['status']);
        if (st.isNotEmpty) meta['status'] = st;
      }
      if (trackData.containsKey('score')) {
        meta['score'] = (trackData['score'] as num?)?.toDouble() ?? 0.0;
      }
      if (trackData.containsKey('startDate')) {
        meta['startDate'] = _normalizeDate(trackData['startDate']);
      }
      if (trackData.containsKey('finishDate')) {
        meta['finishDate'] = _normalizeDate(trackData['finishDate']);
      }
      if (trackData.containsKey('private')) {
        meta['private'] = trackData['private'] == true;
      }
      setOption('track.anilist.meta.$bookId', jsonEncode(meta));
      return;
    }

    final payload = <String, dynamic>{
      'media': media,
      'synced': synced,
      if (syncedProgress != null && (service == 'mangabaka' || isFractional))
        'syncedProgress': syncedProgress,
      'title': title,
    };
    if (hasMeta) {
      if (trackData.containsKey('status')) {
        final st = _normalizeOptionalStatus(trackData['status']);
        if (st.isNotEmpty) payload['status'] = st;
      }
      if (trackData.containsKey('score')) {
        payload['score'] = (trackData['score'] as num?)?.toDouble() ?? 0.0;
      }
      if (trackData.containsKey('startDate')) {
        payload['startDate'] = _normalizeDate(trackData['startDate']);
      }
      if (trackData.containsKey('finishDate')) {
        payload['finishDate'] = _normalizeDate(trackData['finishDate']);
      }
      if (trackData.containsKey('private')) {
        payload['private'] = trackData['private'] == true;
      }
    }
    setOption('track.$service.$bookId', jsonEncode(payload));
  }

  void _deleteServiceTrackInTx(int bookId, String service) {
    if (service == 'anilist') {
      db.execute('DELETE FROM tracks WHERE book=?', [bookId]);
      db.execute('DELETE FROM options WHERE key=?', ['track.anilist.meta.$bookId']);
      return;
    }
    db.execute('DELETE FROM options WHERE key=?', ['track.$service.$bookId']);
  }

  Future<int> migrateBook(
    int oldBookId,
    JsonMap newBookInfo, {
    bool migrateCategories = true,
    bool migrateProgress = true,
    bool migrateBookmarks = true,
    bool migrateNotes = true,
    bool migrateTrackers = true,
    bool removeOriginal = true,
    bool keepTargetProgressOnConflict = true,
  }) async {
    final oldBook = rows(
      'SELECT id, favorite, unfavorited, favorite_updated FROM books WHERE id=?',
      [oldBookId],
    ).firstOrNull;
    if (oldBook == null) {
      throw StateError('原漫画不存在：$oldBookId');
    }
    final targetSource = newBookInfo['source'] as String;
    final targetUrl = newBookInfo['url'] as String;
    final List<JsonMap> targetChapters = targetSource == 'local'
        ? await _scanAsync(targetUrl)
        : (await _call(targetSource, {
            'op': 'chapters',
            'url': targetUrl,
            'title': newBookInfo['title'],
          }) as List)
            .cast<JsonMap>();
    if (targetChapters.isEmpty) throw StateError('没有找到章节，保留原有目录');
    if (_disposed) throw StateError('Library disposed');

    JsonMap? snapshotTrack(int bookId, String svc) {
      final t = serviceTrack(bookId, svc);
      if (t == null) return null;
      final hasMeta = _hasStoredMeta(bookId, svc);
      final progress = serviceTrackProgress(bookId, svc);
      final entry = <String, dynamic>{
        'media': t['media'],
        'synced': t['synced'],
        'syncedProgress': progress,
        'title': t['title'] ?? '',
        'hasMeta': hasMeta,
      };
      if (hasMeta) {
        final rawMeta = svc == 'anilist'
            ? _readJsonOption('track.anilist.meta.$bookId')
            : _readJsonOption('track.$svc.$bookId');
        if (rawMeta.containsKey('status')) {
          final st = _normalizeOptionalStatus(rawMeta['status']);
          if (st.isNotEmpty) entry['status'] = st;
        }
        if (rawMeta.containsKey('score')) {
          entry['score'] = _asScore(rawMeta['score']);
        }
        if (rawMeta.containsKey('startDate')) {
          entry['startDate'] = _normalizeDate(rawMeta['startDate']);
        }
        if (rawMeta.containsKey('finishDate')) {
          entry['finishDate'] = _normalizeDate(rawMeta['finishDate']);
        }
        if (rawMeta.containsKey('private')) {
          entry['private'] = rawMeta['private'] == true;
        }
      }
      return entry;
    }

    return _transaction(() {
      final existingTarget = rows(
        'SELECT id FROM books WHERE source=? AND url=?',
        [targetSource, targetUrl],
      ).firstOrNull;
      final defCatBeforeAdd = defaultCategory;
      final addedDefaultCategory = (existingTarget == null &&
              defCatBeforeAdd.isNotEmpty &&
              categories.contains(defCatBeforeAdd))
          ? defCatBeforeAdd
          : '';

      final newBookId = _upsertBookWithChaptersInTx(
        newBookInfo,
        targetChapters,
        favorite: true,
      );
      if (newBookId == oldBookId) return newBookId;

      final oldTrackSnapshot = <String, JsonMap?>{
        for (final svc in kTrackerServices) svc: snapshotTrack(oldBookId, svc),
      };
      final targetTrackSnapshot = <String, JsonMap?>{
        for (final svc in kTrackerServices) svc: snapshotTrack(newBookId, svc),
      };

      if (migrateCategories) {
          final oldCats = rows(
            'SELECT category FROM membership WHERE book=?',
            [oldBookId],
          );
          final copiedCats = <String>{};
          for (final row in oldCats) {
            final cat = row['category'] as String?;
            if (cat == null || cat.isEmpty) continue;
            copiedCats.add(cat);
            db.execute(
              'INSERT OR IGNORE INTO membership(book,category) VALUES(?,?)',
              [newBookId, cat],
            );
          }
          if (addedDefaultCategory.isNotEmpty &&
              copiedCats.isNotEmpty &&
              !copiedCats.contains(addedDefaultCategory)) {
            db.execute(
              'DELETE FROM membership WHERE book=? AND category=?',
              [newBookId, addedDefaultCategory],
            );
          }
        }

        if (migrateNotes) {
          final oldNote =
              (rows('SELECT note FROM book_meta WHERE book=?', [oldBookId])
                      .firstOrNull?['note'] as String?) ??
                  '';
          final newNote =
              (rows('SELECT note FROM book_meta WHERE book=?', [newBookId])
                      .firstOrNull?['note'] as String?) ??
                  '';
          if (oldNote.isNotEmpty &&
              (!keepTargetProgressOnConflict || newNote.isEmpty)) {
            db.execute(
              '''INSERT INTO book_meta(book,note) VALUES(?,?)
                 ON CONFLICT(book) DO UPDATE SET note=excluded.note''',
              [newBookId, oldNote],
            );
          }
        }

        if (migrateProgress || migrateBookmarks) {
          final oldChapters = rows('''
            SELECT c.id, c.name, c.active, c.ordinal, c.page, c.total, c.visited,
                   c.finished, c.bookmark, m.number,
                   coalesce(m.marked, 0) AS marked,
                   coalesce(m.scanlator, '') AS scanlator
            FROM chapters c
            LEFT JOIN chapter_meta m ON m.chapter=c.id
            WHERE c.book=?
            ORDER BY c.active DESC, c.ordinal ASC, c.id ASC
          ''', [oldBookId]);
          final newChapters = rows('''
            SELECT c.id, c.name, c.ordinal, c.page, c.total, c.visited,
                   c.finished, c.bookmark, m.number,
                   coalesce(m.marked, 0) AS marked,
                   coalesce(m.scanlator, '') AS scanlator
            FROM chapters c
            LEFT JOIN chapter_meta m ON m.chapter=c.id
            WHERE c.book=? AND c.active=1
            ORDER BY c.ordinal ASC, c.id ASC
          ''', [newBookId]);

          double? posNumber(JsonMap row) {
            final raw = row['number'];
            return (raw is num && raw.isFinite && raw > 0) ? raw.toDouble() : null;
          }

          String normScanlator(JsonMap row) =>
              ((row['scanlator'] as String?) ?? '').trim().toLowerCase();

          String normName(JsonMap row) {
            final raw = (row['name'] as String?) ?? '';
            final normalized = _normalizeTitle(raw);
            return normalized.isNotEmpty ? normalized : raw.trim().toLowerCase();
          }

          bool hasProgress(JsonMap row) =>
              ((row['finished'] as int?) ?? 0) != 0 ||
              ((row['visited'] as int?) ?? 0) > 0 ||
              ((row['page'] as int?) ?? 1) > 1;

          bool hasBookmark(JsonMap row) =>
              ((row['bookmark'] as int?) ?? 0) != 0;

          final byNumber = <double, List<JsonMap>>{};
          final byNormName = <String, List<JsonMap>>{};
          for (final ch in newChapters) {
            final numVal = posNumber(ch);
            if (numVal != null) {
              byNumber.putIfAbsent(numVal, () => <JsonMap>[]).add(ch);
            }
            final nameKey = normName(ch);
            if (nameKey.isNotEmpty) {
              byNormName.putIfAbsent(nameKey, () => <JsonMap>[]).add(ch);
            }
          }

          final matchedTargetIds = <int>{};
          final matchedOldIds = <int>{};

          void applyMatch(JsonMap oldCh, JsonMap target) {
            final oldId = oldCh['id'] as int;
            final targetId = target['id'] as int;
            matchedOldIds.add(oldId);
            matchedTargetIds.add(targetId);

            if (migrateProgress && hasProgress(oldCh)) {
              if (!keepTargetProgressOnConflict || !hasProgress(target)) {
                final oldPage = ((oldCh['page'] as int?) ?? 1).clamp(1, 1 << 30);
                final oldTotal = ((oldCh['total'] as int?) ?? 0).clamp(0, 1 << 30);
                final oldVisited = ((oldCh['visited'] as int?) ?? 0);
                final oldFinished = ((oldCh['finished'] as int?) ?? 0) != 0 ? 1 : 0;
                final targetFinished =
                    ((target['finished'] as int?) ?? 0) != 0 ? 1 : 0;
                db.execute(
                  'UPDATE chapters SET page=?, total=?, visited=?, finished=? WHERE id=?',
                  [
                    oldPage,
                    oldTotal,
                    oldVisited < 0 ? 0 : oldVisited,
                    oldFinished,
                    targetId,
                  ],
                );
                if (oldFinished != 0 || oldFinished != targetFinished) {
                  db.execute(
                    '''INSERT INTO chapter_meta(chapter,status_updated) VALUES(?,?)
                       ON CONFLICT(chapter) DO UPDATE SET status_updated=max(status_updated,excluded.status_updated)''',
                    [targetId, _now],
                  );
                }
              }
            }

            if (migrateBookmarks && hasBookmark(oldCh)) {
              if (!keepTargetProgressOnConflict || !hasBookmark(target)) {
                db.execute(
                  'UPDATE chapters SET bookmark=1 WHERE id=?',
                  [targetId],
                );
                final oldMarked = (oldCh['marked'] as int?) ?? 0;
                if (oldMarked > 0) {
                  db.execute(
                    '''INSERT INTO chapter_meta(chapter,marked) VALUES(?,?)
                       ON CONFLICT(chapter) DO UPDATE SET marked=excluded.marked''',
                    [targetId, oldMarked],
                  );
                }
              }
            }
          }

          int compareOldPriority(JsonMap a, JsonMap b) {
            final finCmp =
                (((b['finished'] as int?) ?? 0) != 0 ? 1 : 0) -
                (((a['finished'] as int?) ?? 0) != 0 ? 1 : 0);
            if (finCmp != 0) return finCmp;
            final visCmp = ((b['visited'] as int?) ?? 0)
                .compareTo((a['visited'] as int?) ?? 0);
            if (visCmp != 0) return visCmp;
            final pageCmp =
                ((b['page'] as int?) ?? 1).compareTo((a['page'] as int?) ?? 1);
            if (pageCmp != 0) return pageCmp;
            final ordCmp = ((a['ordinal'] as int?) ?? 0)
                .compareTo((b['ordinal'] as int?) ?? 0);
            if (ordCmp != 0) return ordCmp;
            return (a['id'] as int).compareTo(b['id'] as int);
          }

          void matchTier(List<JsonMap> tier) {
            if (tier.isEmpty) return;
            tier.sort(compareOldPriority);

            // Pass 1: positive number + exact case-insensitive trimmed scanlator
            for (final oldCh in tier) {
              if (matchedOldIds.contains(oldCh['id'] as int)) continue;
              final numVal = posNumber(oldCh);
              final oldScan = normScanlator(oldCh);
              if (numVal == null || oldScan.isEmpty) continue;
              final candidates = byNumber[numVal];
              if (candidates == null) continue;
              for (final target in candidates) {
                if (matchedTargetIds.contains(target['id'] as int)) continue;
                if (normScanlator(target) == oldScan) {
                  applyMatch(oldCh, target);
                  break;
                }
              }
            }

            // Pass 2: positive number + matching normalized name
            for (final oldCh in tier) {
              if (matchedOldIds.contains(oldCh['id'] as int)) continue;
              final numVal = posNumber(oldCh);
              final oldName = normName(oldCh);
              if (numVal == null || oldName.isEmpty) continue;
              final candidates = byNumber[numVal];
              if (candidates == null) continue;
              for (final target in candidates) {
                if (matchedTargetIds.contains(target['id'] as int)) continue;
                if (normName(target) == oldName) {
                  applyMatch(oldCh, target);
                  break;
                }
              }
            }

            // Pass 3: positive number -> first unmatched active chapter
            for (final oldCh in tier) {
              if (matchedOldIds.contains(oldCh['id'] as int)) continue;
              final numVal = posNumber(oldCh);
              if (numVal == null) continue;
              final candidates = byNumber[numVal];
              if (candidates == null) continue;
              for (final target in candidates) {
                if (matchedTargetIds.contains(target['id'] as int)) continue;
                applyMatch(oldCh, target);
                break;
              }
            }

            // Pass 4: fallback by normalized name (prefer exact scanlator)
            for (final oldCh in tier) {
              if (matchedOldIds.contains(oldCh['id'] as int)) continue;
              final oldName = normName(oldCh);
              if (oldName.isEmpty) continue;
              final candidates = byNormName[oldName];
              if (candidates == null) continue;
              final oldScan = normScanlator(oldCh);
              JsonMap? chosen;
              if (oldScan.isNotEmpty) {
                for (final target in candidates) {
                  if (matchedTargetIds.contains(target['id'] as int)) continue;
                  if (normScanlator(target) == oldScan) {
                    chosen = target;
                    break;
                  }
                }
              }
              chosen ??= candidates
                  .where((t) => !matchedTargetIds.contains(t['id'] as int))
                  .firstOrNull;
              if (chosen != null) {
                applyMatch(oldCh, chosen);
              }
            }
          }

          final relevantOld = oldChapters
              .where((ch) =>
                  (migrateProgress && hasProgress(ch)) ||
                  (migrateBookmarks && hasBookmark(ch)))
              .toList();
          final activeOld =
              relevantOld.where((ch) => ((ch['active'] as int?) ?? 1) == 1).toList();
          final inactiveOld =
              relevantOld.where((ch) => ((ch['active'] as int?) ?? 1) != 1).toList();

          matchTier(activeOld);
          matchTier(inactiveOld);
        }

        if (migrateTrackers) {
          for (final svc in kTrackerServices) {
            final oldTrack = oldTrackSnapshot[svc];
            if (oldTrack == null) continue;
            final targetTrack = targetTrackSnapshot[svc];
            final migratedToTarget =
                targetTrack == null || !keepTargetProgressOnConflict;
            if (migratedToTarget) {
              _writeServiceTrackInTx(newBookId, svc, oldTrack);
            }
            if (removeOriginal) {
              var preserveOldTrack = false;
              if (targetTrack != null && keepTargetProgressOnConflict) {
                final oldMedia = oldTrack['media'];
                final targetMedia = targetTrack['media'];
                final oldProgress = _asDouble(oldTrack['syncedProgress']) ??
                    ((oldTrack['synced'] as num?)?.toDouble() ?? 0.0);
                final targetProgress =
                    _asDouble(targetTrack['syncedProgress']) ??
                        ((targetTrack['synced'] as num?)?.toDouble() ?? 0.0);
                preserveOldTrack =
                    oldMedia != targetMedia || oldProgress > targetProgress;
              }
              if (!preserveOldTrack) {
                _deleteServiceTrackInTx(oldBookId, svc);
              }
            }
          }
        }

        if (removeOriginal) {
          db.execute(
              'UPDATE books SET favorite=0, unfavorited=1, favorite_updated=? WHERE id=?',
              [_now, oldBookId]);
        }
        return newBookId;
      });
  }
}

String _dayKey(DateTime dt) =>
    '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

final _titlePunctuation = RegExp(
  r'''[\s\-_:：;；,，.。!！?？~～·•/\\|()（）\[\]【】{}《》〈〉「」『』"'`“”‘’]+''',
);

String _normalizeTitle(String raw) =>
    raw.trim().toLowerCase().replaceAll(_titlePunctuation, '');

final _windowsReservedName = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);

String _sanitizeExportName(String raw,
    {String fallback = 'export', int maxLength = 120}) {
  var name = raw
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F]'), '_')
      .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  if (name.runes.length > maxLength) {
    name = String.fromCharCodes(name.runes.take(maxLength))
        .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  }
  if (name.isEmpty) return fallback;
  if (_windowsReservedName.hasMatch(name)) {
    name = '_$name';
  }
  return name;
}

// Reserve the final name after writing the temporary file. Exclusive
// creation also protects concurrent exports from a second app instance.
Future<File> _publishExport(File tmp, File proposed) async {
  final stem = p.withoutExtension(proposed.path);
  final extension = p.extension(proposed.path);
  for (var i = 0; ; i++) {
    final target = i == 0 ? proposed : File('$stem-$i$extension');
    try {
      await target.create(exclusive: true);
    } on PathExistsException {
      continue;
    }
    try {
      return await tmp.rename(target.path);
    } on FileSystemException {
      try {
        if (await target.length() == 0) await target.delete();
      } on FileSystemException {
        // Keep the original export error.
      }
      rethrow;
    }
  }
}

const _exportTempSuffixLength = 13; // '.xxxxxxxx.tmp'

String _fitExportStem(
  String outDirPath,
  String rawStem,
  String ext, {
  String fallback = 'export',
  int maxLength = 120,
}) {
  var limit = maxLength;
  if (Platform.isWindows) {
    final sepLen =
        outDirPath.endsWith(r'\') || outDirPath.endsWith('/') ? 0 : 1;
    final budget = 240 -
        outDirPath.length -
        sepLen -
        ext.length -
        _exportTempSuffixLength;
    if (budget < 1) {
      throw FileSystemException('导出目录路径过长', outDirPath);
    }
    if (budget < limit) limit = budget;
  }
  var stem = _sanitizeExportName(rawStem, fallback: fallback, maxLength: limit);
  if (Platform.isWindows && stem.length > limit) {
    final buf = StringBuffer();
    var used = 0;
    for (final rune in stem.runes) {
      final chunk = String.fromCharCode(rune);
      if (used + chunk.length > limit) break;
      buf.write(chunk);
      used += chunk.length;
    }
    stem = buf.toString().replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
    if (stem.isEmpty) {
      stem = fallback.length <= limit ? fallback : fallback.substring(0, limit);
    }
    if (_windowsReservedName.hasMatch(stem)) {
      if (stem.length + 1 <= limit) {
        stem = '_$stem';
      } else {
        stem = limit > 1 ? '_${stem.substring(0, limit - 1)}' : '_';
      }
    }
  }
  return stem;
}

File _uniqueTempFile(String targetPath) => File(
      '$targetPath.${Random().nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}.tmp',
    );

String _normalizedFsPath(String path) {
  final norm = p.normalize(p.absolute(path));
  return Platform.isWindows ? norm.toLowerCase() : norm;
}

String _sniffImageExtension(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    return '.jpg';
  }
  if (bytes.length >= 4 &&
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
  if (bytes.length >= 4 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38) {
    return '.gif';
  }
  if (isAvifBytes(bytes)) {
    return '.avif';
  }
  if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
    return '.bmp';
  }
  return '.img';
}

String _csvField(Object? value) {
  final text = value?.toString() ?? '';
  if (text.contains(',') ||
      text.contains('"') ||
      text.contains('\r') ||
      text.contains('\n')) {
    return '"${text.replaceAll('"', '""')}"';
  }
  return text;
}

bool _isProtoPath(Uri uri) {
  final path = uri.path.toLowerCase();
  return path.endsWith('.pb') || path.endsWith('.bin') || path.endsWith('.proto');
}

String _parseRepoIconUrl(Uri base, JsonMap x, {bool allowPkgFallback = false}) {
  final resources = x['resources'];
  final raw = x['iconUrl'] ??
      x['icon'] ??
      (resources is Map ? resources['iconUrl'] : null);
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty) {
      try {
        return checkedEndpoint(base.resolve(trimmed).toString()).toString();
      } on FormatException {
        return '';
      }
    }
  }
  if (!allowPkgFallback) return '';
  final pkg = x['pkg'] ?? x['packageName'];
  if (pkg is String) {
    final trimmedPkg = pkg.trim();
    if (trimmedPkg.isNotEmpty &&
        !trimmedPkg.contains('/') &&
        !trimmedPkg.contains('\\') &&
        !trimmedPkg.contains('..')) {
      try {
        return checkedEndpoint(base.resolve('icon/$trimmedPkg.png').toString())
            .toString();
      } on FormatException {
        return '';
      }
    }
  }
  return '';
}

bool _parseRepoNsfw(JsonMap x) {
  final raw = x['nsfw'];
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  if (raw is String) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'true' || lower == '1') return true;
    if (lower == 'false' || lower == '0') return false;
  }
  final cw = x['contentWarning'];
  if (cw is num && cw.isFinite) return cw.toInt() == 2 || cw.toInt() == 3;
  if (cw is String) {
    final upper = cw.trim().toUpperCase();
    return upper.endsWith('NSFW') || upper.endsWith('MIXED');
  }
  return false;
}

String _normalizeBookFlag(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'unread':
    case '未读':
      return 'unread';
    case 'downloaded':
    case '已下载':
      return 'downloaded';
    case 'bookmarked':
    case '已书签':
    case '有书签':
      return 'bookmarked';
    case 'completed':
    case '已读完':
      return 'completed';
    case '已完结':
      return 'published';
    case '自定义更新频率':
      return 'customUpdate';
    case '已追踪':
      return 'tracked';
    case 'hashistory':
    case '有历史':
    case '读过':
      return 'hasHistory';
    case 'nsfw':
      return 'nsfw';
    default:
      return '';
  }
}

String _normalizeSortOrder(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'title':
    case '标题':
    case '书名':
      return 'title';
    case 'visited':
    case '最近阅读':
    case '阅读':
      return 'visited';
    case 'chaptercount':
    case '章节数':
      return 'chapterCount';
    case 'unreadcount':
    case '未读数':
      return 'unreadCount';
    case 'updated':
    case '更新时间':
    case '更新':
      return 'updated';
    case 'random':
    case '随机':
      return 'random';
    case 'added':
    case '新增':
    default:
      return 'added';
  }
}

DateTime? _epochToDateTime(int raw) {
  if (raw <= 0 || raw > 8640000000000000000) return null;
  if (raw >= 100000000000000) {
    return DateTime.fromMicrosecondsSinceEpoch(raw);
  }
  if (raw >= 100000000000) {
    return DateTime.fromMillisecondsSinceEpoch(raw);
  }
  if (raw >= 1000000000) {
    return DateTime.fromMillisecondsSinceEpoch(raw * 1000);
  }
  return null;
}

const _recNoiseTags = <String>{
  '日本',
  '漫画',
  '日本漫画',
  '连载中',
  '已完结',
  '未知',
  '其他',
  '全彩',
  '彩色',
  '长条',
  'manga',
  'comic',
  'unknown',
  'ongoing',
  'completed',
  'jp',
  'cn',
  'kr',
};

const _recTradToSimp = <String, String>{
  '冒險': '冒险',
  '愛情': '爱情',
  '校園': '校园',
  '輕小說': '轻小说',
  '輕改': '轻改',
  '輕改漫畫': '轻改漫画',
  '戰鬥': '战斗',
  '戰鬥熱血': '战斗热血',
  '熱血': '热血',
  '格鬥': '格斗',
  '漫畫': '漫画',
  '日本漫畫': '日本漫画',
  '連載': '连载',
  '連載中': '连载中',
  '完結': '完结',
  '已完結': '已完结',
  '動畫': '动画',
  '已動畫化': '已动画化',
  '戀愛': '恋爱',
  '歡樂': '欢乐',
  '歡樂向': '欢乐向',
  '懸疑': '悬疑',
  '驚悚': '惊悚',
  '後宮': '后宫',
  '異世界': '异世界',
  '轉生': '转生',
  '偵探': '侦探',
  '機戰': '机战',
  '運動': '运动',
  '歷史': '历史',
  '治癒': '治愈',
  '動作': '动作',
  '戲劇': '戏剧',
};

const _recStopWords = <String>{
  '的',
  '了',
  '在',
  '是',
  '我',
  '你',
  '他',
  '她',
  '们',
  '与',
  '和',
  '也',
  '都',
  '就',
  '不',
  '人',
  '有',
  '会',
  '这',
  '那',
  '个',
  '一',
  '之',
  '为',
  '中',
  '上',
  '下',
  '第',
  '话',
  '卷',
  '问题',
  '故事',
  '漫画',
  'the',
  'and',
  'for',
  'with',
  'this',
  'that',
  'from',
  'your',
};

final _recCreatorSep = RegExp(r'[,，、/&·;；+]+');
final _recLatinWord = RegExp(r'[a-z0-9]{3,}');

String? _normalizeRecTag(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final mapped = _recTradToSimp[trimmed] ?? trimmed;
  final lower = mapped.toLowerCase();
  if (_recNoiseTags.contains(lower)) return null;
  return lower;
}

List<String> _parseRecGenres(dynamic raw) {
  if (raw is List) {
    return raw.map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList();
  }
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList();
      }
    } catch (_) {
      return raw
          .split(_recCreatorSep)
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
  }
  return const [];
}

Set<String> _splitCreators(String raw) {
  final cleaned = raw.trim().toLowerCase();
  if (cleaned.isEmpty) return const {};
  return cleaned
      .split(_recCreatorSep)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet();
}

Set<String> _significantRecWords(String text) {
  final lower = text.trim().toLowerCase();
  if (lower.isEmpty) return const {};
  return _recLatinWord
      .allMatches(lower)
      .map((m) => m.group(0)!)
      .where((w) => !_recStopWords.contains(w))
      .toSet();
}

Set<String> _meaningfulRecTokens(String text) {
  final out = <String>{};
  final lower = text.trim().toLowerCase();
  if (lower.isEmpty) return out;
  for (final m in _recLatinWord.allMatches(lower)) {
    final w = m.group(0)!;
    if (!_recStopWords.contains(w)) out.add(w);
  }
  final compact = _normalizeTitle(lower);
  for (var i = 0; i < compact.length - 1; i++) {
    final bg = compact.substring(i, i + 2);
    if (_recStopWords.contains(bg)) continue;
    final c0 = bg[0];
    final c1 = bg[1];
    if (_recStopWords.contains(c0) && _recStopWords.contains(c1)) continue;
    out.add(bg);
  }
  return out;
}
