import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

import 'anilist_rating.dart';
import 'rating_title.dart';

typedef BgmJson = Map<String, dynamic>;
typedef BgmRequest = Future<BgmJson> Function(String path, BgmJson? body);

String cleanBgmTitle(String title) => title
    .trim()
    .replaceFirst(RegExp(r'^[\[【](?:完结|连载中?|汉化|全彩|高清|繁体|简体)[\]】]\s*'), '')
    .replaceAll(
        RegExp(
            r'\s*(?:[（(【\[]?(?:完结|连载中?|汉化|全彩|高清|繁体|简体|第\s*\d+\s*[话話卷巻]|vol\.?\s*\d+)[）)】\]]?\s*)+$',
            caseSensitive: false),
        '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Future<BgmJson> _direct(String path, BgmJson? body) async {
  final client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..userAgent =
        'Yomihime/0.0.2 (https://github.com/bainiao0706/Yomihime-native)';
  Future<BgmJson> send() async {
    final request = await client.openUrl(
        body == null ? 'GET' : 'POST',
        path == 'anilist'
            ? Uri.https('graphql.anilist.co', '/')
            : Uri.parse('https://api.bgm.tv/v0/$path'));
    request.followRedirects = false;
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close();
    if (response.statusCode != 200) {
      throw HttpException('Bangumi ${response.statusCode}');
    }
    return jsonDecode(await utf8.decodeStream(response)) as BgmJson;
  }

  try {
    return await send().timeout(const Duration(seconds: 7));
  } finally {
    client.close(force: true);
  }
}

List<String> _tags(BgmJson data) => [
      for (final item in (data['tags'] as List? ?? const []).whereType<Map>())
        if (item['name'] is String) item['name'] as String
    ];
// Bangumi mixes genre votes with publication years, media and staff names.
List<String> _genreTags(BgmJson data) {
  final staff = <String>{};
  for (final field in (data['infobox'] as List? ?? const []).whereType<Map>()) {
    if (const {'作者', '作画', '原作', '插图', '出版社', '连载杂志'}.contains(field['key'])) {
      staff.addAll(field['value']
          .toString()
          .split(RegExp(r'[、,，/・]'))
          .map((s) => s.trim()));
    }
  }
  const metadata = {
    '漫画',
    '漫畫',
    '日本',
    '中国',
    '韩国',
    '日本漫画',
    '国漫',
    '韩漫',
    '日漫',
    '漫画系列',
    '小说',
    '轻小说',
    '小说改',
    '轻小说改',
    '轻改',
    '轻改漫画',
    '单行本',
    '连载中',
    '已完结',
    '完结',
    '连载',
    '系列',
    'manga',
    'web',
    'web漫画',
    '其他'
  };
  final votes = <String, int>{};
  for (final tag in (data['tags'] as List? ?? const []).whereType<Map>()) {
    final name = tag['name']?.toString().trim() ?? '';
    if (name.isEmpty ||
        metadata.contains(name.toLowerCase()) ||
        staff.contains(name) ||
        RegExp(r'^[0-9.]+年?$').hasMatch(name)) {
      continue;
    }
    votes.putIfAbsent(name, () => (tag['count'] as num?)?.toInt() ?? 0);
  }
  final names = votes.keys.toList();
  final order = {for (final pair in names.indexed) pair.$2: pair.$1};
  names.sort((a, b) => votes[a] == votes[b]
      ? order[a]!.compareTo(order[b]!)
      : votes[b]!.compareTo(votes[a]!));
  return names.take(3).toList();
}

String _name(BgmJson data) => [data['name_cn'], data['name']]
    .whereType<String>()
    .firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
bool _publicBook(BgmJson item, bool adult) =>
    item['type'] == 1 &&
    (adult || item['nsfw'] != true) &&
    item['id'] is int &&
    item['id'] > 0 &&
    _name(item).isNotEmpty;

class BgmRating {
  const BgmRating(this.id, this.name, this.score, this.rank, this.total,
      this.count, this.tags,
      {this.anilist = false, this.adult = false});
  final bool anilist, adult;
  String get platform => anilist ? 'AniList' : 'Bangumi';
  final int id, rank, total;
  final String name;
  final double score;
  final List<int> count;
  final List<String> tags;
  factory BgmRating.parse(BgmJson data, bool adult) {
    if (data['platform'] == 'AniList') {
      if (!adult && data['adult'] != false) throw const FormatException();
      final counts = List<int>.from(data['counts']);
      if (counts.length != 10) throw const FormatException();
      return BgmRating(
          data['id'],
          data['name'],
          (data['score'] as num?)?.toDouble() ?? 0,
          0,
          counts.reduce((a, b) => a + b),
          counts,
          List<String>.from(data['genres']),
          anilist: true,
          adult: data['adult'] == true);
    }
    if (!_publicBook(data, adult)) throw const FormatException();
    final rating = data['rating'] as Map;
    final counts = rating['count'] as Map;
    return BgmRating(
        data['id'],
        _name(data),
        (rating['score'] as num).toDouble(),
        rating['rank'] ?? data['rank'] ?? 0,
        rating['total'],
        [for (int i = 1; i <= 10; i++) counts['$i'] as int? ?? 0],
        _genreTags(data),
        adult: data['nsfw'] == true);
  }
}

class Bangumi {
  Bangumi(
      {this.request = _direct,
      this.adult = false,
      this.cacheDirectory,
      DateTime Function()? now})
      : now = now ?? DateTime.now;
  final bool adult;
  final Directory? cacheDirectory;
  // Source visibility is a library preference. It does not classify a book.
  static final _services = Expando<Bangumi>();
  static Bangumi forLibrary(Directory home) => _services[home] ??=
      Bangumi(adult: true, cacheDirectory: Directory('${home.path}/ratings'));

  late final ani = AniListRatings((body) => request('anilist', body), adult);
  File _file(String key, {String? prefix}) {
    final hash = sha256.convert(utf8.encode(key));
    return File(
        '${cacheDirectory!.path}/${prefix ?? (adult ? 'all' : 'safe')}-$hash.json');
  }

  Future<BgmJson> _read(String key, {String? prefix}) async {
    try {
      return jsonDecode(await _file(key, prefix: prefix).readAsString())
          as BgmJson;
    } catch (_) {
      return {};
    }
  }

  Future<BgmJson> _cached(String key) async {
    final current = await _read(key);
    if (!adult || current['matcher'] == 3) return current;
    // Previous releases kept separate bindings by source visibility.
    final previous = [
      current,
      await _read(key, prefix: 'adult'),
      await _read(key, prefix: 'safe')
    ];
    final manual = previous
        .where((entry) =>
            entry['manual'] == true &&
            entry['updated'] is int &&
            (entry['bgmSubjectId'] is int || entry['aniListId'] is int))
        .toList();
    manual.sort((a, b) => (b['updated'] as int).compareTo(a['updated'] as int));
    return manual.firstOrNull ?? current;
  }

  final _memory = <String, BgmJson>{};
  final BgmRequest request;
  final DateTime Function() now;
  final _jobs = <String, Future<BgmRating?>>{};
  static String cacheKey(String source, String url) =>
      'bgm.v1.${sha256.convert(utf8.encode(jsonEncode([source, url])))}';
  Future<List<BgmJson>> _books(String title) async {
    if (title.isEmpty) return [];
    final data = await request('search/subjects?limit=20', {
      'keyword': title,
      'filter': {
        'type': [1],
        // A source may carry both general and adult titles.
        if (!adult) 'nsfw': false
      }
    });
    return (data['data'] as List)
        .whereType<BgmJson>()
        .where((b) => _publicBook(b, adult))
        .toList();
  }

  Iterable<String> _names(BgmJson book) sync* {
    yield* [book['name'], book['name_cn']]
        .whereType<String>()
        .where((s) => s.isNotEmpty);
    for (final info
        in (book['infobox'] as List? ?? const []).whereType<Map>()) {
      if (!const {'别名', '別名', '中文名', '英文名', '日文名', '韩文名', '其他名称'}
          .contains(info['key'])) {
        continue;
      }
      final value = info['value'];
      for (final alias in value is List ? value : [value]) {
        final name = alias is Map ? alias['v'] : alias;
        if (name is String && name.trim().isNotEmpty) yield name;
      }
    }
  }

  bool _novel(BgmJson book) {
    if (book['platform'] == '漫画') return false;
    return book['platform'] == '小说' ||
        RegExp('小说|小說|小説|ライトノベル|novel', caseSensitive: false)
            .hasMatch([..._tags(book), _name(book)].join(' '));
  }

  bool _comic(BgmJson book) =>
      !_novel(book) &&
      (book['platform'] == '漫画' ||
          _tags(book).any((t) => const {'漫画', '漫畫', 'マンガ', '만화', 'manga'}
              .contains(t.toLowerCase())));

  Future<({int? id, Map<String, String> choices})> _lookup(String text,
      {bool manual = false}) async {
    final title = RatingTitle(text);
    final books = <int, BgmJson>{};
    final queries = <String>{};
    String? canonical;
    final ranks = <int, double>{};
    Future<void> collect(String? query) async {
      if (query == null || query.isEmpty || !queries.add(query)) return;
      List<BgmJson> response;
      try {
        response = await _books(query);
      } catch (_) {
        if (books.isEmpty) rethrow;
        return;
      }
      for (final b in response) {
        final id = b['id'] as int;
        books[id] = b;
        ranks[id] = title.best(_names(b));
      }
    }

    await collect(title.query);
    if (!ranks.containsValue(1) && title.original != title.query) {
      await collect(title.original);
    }
    if (!ranks.containsValue(1)) await collect(title.keyword);

    // A translated alias may only exist on the source novel, whereas the
    // manga adaptation is indexed solely under the original title.
    final exact = books.values.where((b) => ranks[b['id']] == 1).toList();
    if (!exact.any(_comic)) {
      final originals = exact
          .where(_novel)
          .map((b) => b['name'])
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toSet();
      if (originals.length == 1) {
        canonical = originals.single;
      } else if (manual && exact.isEmpty) {
        // Use a unique native title from AniList for English/Korean aliases.
        try {
          canonical = await ani.nativeTitle(text);
        } catch (_) {/* Keep the Bangumi results if AniList is unavailable. */}
      }
    }
    if (canonical != null) {
      final original = canonical;
      await collect(original);
      final native = RatingTitle(original);
      for (final b in books.values) {
        if (_comic(b) && native.exact(_names(b))) ranks[b['id']] = 1;
      }
    }
    final candidates =
        books.values.where((b) => ranks[b['id']] == 1 && !_novel(b)).toList();
    final comics = candidates.where(_comic).toList();
    final series = comics.where((b) => b['series'] == true).toList();
    final preferred = series.isNotEmpty
        ? series
        : comics.isNotEmpty
            ? comics
            : candidates;
    double order(BgmJson b) =>
        ranks[b['id']]! +
        (_comic(b) ? .05 : 0) +
        (b['series'] == true ? .02 : 0);
    final ordered = books.values.toList()
      ..sort((a, b) => order(b).compareTo(order(a)));
    return (
      id: preferred.length == 1 ? preferred.single['id'] as int : null,
      choices: {
        for (final book in ordered
            .where((b) => manual || ranks[b['id']]! >= .36)
            .take(manual ? 20 : 5))
          '${book['id']}': [
            if (book['nsfw'] == true) '18+',
            if (book['platform'] != null)
              '${book['platform']}${book['series'] == true ? '系列' : ''}',
            _name(book),
            if (book['name'] != _name(book)) book['name'],
            book['date'],
            '#${book['id']}'
          ].whereType<String>().where((s) => s.isNotEmpty).join(' · ')
      }
    );
  }

  Future<Map<String, String>> search(String query) async {
    final input = query.trim();
    final match = RegExp(
            r'^(?:https?://(?:bgm\.tv|bangumi\.tv|chii\.in)/subject/|#)([1-9]\d*)/?(?:[?#].*)?$',
            caseSensitive: false)
        .firstMatch(input);
    if (match == null) return (await _lookup(input, manual: true)).choices;
    final id = int.tryParse(match.group(1)!);
    if (id == null) return {};
    final data = await request('subjects/$id', null);
    if (data['id'] != id || !_publicBook(data, adult)) return {};
    return {
      '$id': [
        if (data['nsfw'] == true) '18+',
        data['platform'],
        _name(data),
        '#$id'
      ].whereType<String>().join(' · ')
    };
  }

  // Reuse explicit detail-page bindings without starting another rating lookup.
  Future<BgmRating?> manualRating(String key) async {
    final entry = _memory[key] ?? (cacheDirectory == null ? null : await _cached(key));
    if (entry?['manual'] != true) return null;
    try {
      return BgmRating.parse(entry!['snapshot'], adult);
    } catch (_) {
      return null;
    }
  }

  Map<String, String> suggestions(String key, {bool anilist = false}) =>
      Map<String, String>.from(
          _memory[key]?[anilist ? 'aniChoices' : 'bgmChoices'] ?? {});

  Future<BgmRating?> load(String key, String title,
      {int? bind, bool anilist = false, bool refresh = false}) {
    final pending = _jobs[key];
    if (pending != null) {
      if (bind == null) return pending;
      Future<BgmRating?> next(Object? _) =>
          load(key, title, bind: bind, anilist: anilist);
      return pending.then(next, onError: next);
    }
    final job = _load(key, title, bind, anilist, refresh).whenComplete(() {
      _jobs.remove(key);
    });
    _jobs[key] = job;
    return job;
  }

  Future<BgmRating?> _load(
      String key, String title, int? bind, bool anilist, bool refresh) async {
    BgmJson cached = _memory[key] ?? {};
    if (cached.isEmpty && cacheDirectory != null) {
      cached = await _cached(key);
    }
    final manual = bind != null || cached['manual'] == true;
    if (bind == null && manual) anilist = cached['aniListId'] is int;
    int? id = bind ??
        (manual
            ? cached[anilist ? 'aniListId' : 'bgmSubjectId'] as int?
            : null);
    if (bind == null &&
        !refresh &&
        cached['updated'] is int &&
        cached['matcher'] == 3) {
      final age = now()
          .difference(DateTime.fromMillisecondsSinceEpoch(cached['updated']));
      if (!age.isNegative && age < const Duration(hours: 48)) {
        try {
          _remember(key, cached);
          return cached['snapshot'] == null
              ? null
              : BgmRating.parse(cached['snapshot'], adult);
        } catch (_) {/* Repair invalid snapshots. */}
      }
    }
    final query = cleanBgmTitle(title);
    BgmJson? snapshot;
    final bgmChoices = <String, String>{}, aniChoices = <String, String>{};
    // Prefer the book's own Bangumi entry, independent of source metadata.
    if (!anilist) {
      if (id == null) {
        final lookup = await _lookup(query);
        id = lookup.id;
        bgmChoices.addAll(lookup.choices);
      }
      if (id != null) {
        final data = await request('subjects/$id', null);
        if (data['id'] != id) throw const FormatException();
        snapshot = {
          for (final field in [
            'id',
            'type',
            'name',
            'name_cn',
            'rating',
            'rank',
            'nsfw'
          ])
            field: data[field],
          'tags': [
            for (final name in _genreTags(data)) {'name': name}
          ]
        };
      }
    }
    if (snapshot == null && (anilist || (!manual && id == null))) {
      try {
        snapshot = await ani.find(query, id: id, choices: aniChoices);
      } catch (_) {
        if (manual || bgmChoices.isEmpty) rethrow;
        // Preserve useful Bangumi suggestions when the second service is down.
      }
      anilist = true;
    }
    final result = snapshot == null ? null : BgmRating.parse(snapshot, adult);
    final entry = {
      'matcher': 3,
      if (result == null) 'bgmChoices': bgmChoices,
      if (result == null) 'aniChoices': aniChoices,
      'manual': manual,
      if (anilist) 'aniListId': result?.id else 'bgmSubjectId': result?.id,
      'updated': now().millisecondsSinceEpoch,
      'snapshot': snapshot
    };
    if (cacheDirectory != null) {
      try {
        final file = _file(key);
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(jsonEncode(entry), flush: true);
        await tmp.rename(file.path);
      } catch (_) {
        if (bind != null) rethrow;
      }
    }
    _remember(key, entry);
    return result;
  }

  void _remember(String key, BgmJson entry) {
    if (_memory.length >= 64) _memory.remove(_memory.keys.first);
    _memory[key] = entry;
  }
}
