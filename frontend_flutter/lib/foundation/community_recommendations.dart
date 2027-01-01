import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'bangumi.dart';
import 'rating_title.dart';

/// Komikku-style community recommendation entry sourced from Bangumi and AniList.
class CommunityRecommendation {
  const CommunityRecommendation({
    required this.title,
    this.nativeTitle,
    this.coverUrl,
    required this.sourcePlatform,
    required this.reason,
    this.siteUrl,
    required this.score,
    this.votes = 0,
    this.isRelation = false,
    this.bgmId,
    this.aniListId,
    this.rating,
    this.genres = const [],
  });

  final String title;
  final String? nativeTitle;
  final String? coverUrl;
  final String sourcePlatform;
  final String reason;
  final String? siteUrl;
  final double score;
  final int votes;
  final bool isRelation;
  final int? bgmId;
  final int? aniListId;
  final double? rating;
  final List<String> genres;

  CommunityRecommendation mergeWith(CommunityRecommendation other) {
    final preferSelfTitle =
        sourcePlatform == 'Bangumi' || other.sourcePlatform != 'Bangumi';
    final mergedTitle = preferSelfTitle ? title : other.title;
    final mergedNative = nativeTitle ?? other.nativeTitle;
    final mergedCover =
        (sourcePlatform == 'Bangumi' ? coverUrl : other.coverUrl) ??
            coverUrl ??
            other.coverUrl;
    final mergedPlatform = sourcePlatform == other.sourcePlatform
        ? sourcePlatform
        : 'AniList · Bangumi';
    final parts = {...reason.split(' · '), ...other.reason.split(' · ')}
        .where((s) => s.trim().isNotEmpty);
    double bonus(String platform) => platform == 'AniList · Bangumi' ? 15 : 0;
    final base = math.max(score - bonus(sourcePlatform),
        other.score - bonus(other.sourcePlatform));
    return CommunityRecommendation(
      title: mergedTitle,
      nativeTitle: mergedNative,
      coverUrl: mergedCover,
      sourcePlatform: mergedPlatform,
      reason: parts.join(' · '),
      siteUrl: siteUrl ?? other.siteUrl,
      // Consensus boost when both Bangumi and AniList recommend the same work.
      score: base + bonus(mergedPlatform),
      votes: math.max(votes, other.votes),
      isRelation: isRelation || other.isRelation,
      bgmId: bgmId ?? other.bgmId,
      aniListId: aniListId ?? other.aniListId,
      rating: rating ?? other.rating,
      genres: {...genres, ...other.genres}.take(4).toList(),
    );
  }
}

const _communityNoiseTags = <String>{
  '系列',
  '漫画系列',
  '日漫',
  '一般向漫画',
  '原创',
  '长篇',
  '全一卷',
  '日本',
  '漫画',
  '日本漫画',
  '单行本',
  '连载中',
  '连载',
  '已完结',
  '完结',
  '轻改',
  '轻改漫画',
  '漫改',
  '改编',
  '已动画化',
  '动画化',
  'web',
  '全彩',
  '短篇',
  '未知',
  '其他',
  'manga',
  'comic',
  'one_shot',
  'oneshot',
  'japan',
};

const _aniListRelationLabels = <String, String>{
  'SEQUEL': '续篇',
  'PREQUEL': '前传',
  'SIDE_STORY': '番外',
  'SPIN_OFF': '衍生',
  'ALTERNATIVE': '平行篇',
  'ADAPTATION': '改编',
  'PARENT': '本篇',
  'OTHER': '相关',
};

Future<BgmJson> _defaultCommunityRequest(String path, BgmJson? body) async {
  final client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..userAgent =
        'Yomihime/0.0.2 (https://github.com/bainiao0706/Yomihime-native)';
  Future<BgmJson> send() async {
    final req = await client.openUrl(
      body == null ? 'GET' : 'POST',
      path == 'anilist'
          ? Uri.https('graphql.anilist.co', '/')
          : Uri.parse('https://api.bgm.tv/v0/$path'),
    );
    req.followRedirects = false;
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close();
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode} for $path');
    }
    final decoded = jsonDecode(await utf8.decodeStream(res));
    if (decoded is List) return {'data': decoded};
    return decoded as BgmJson;
  }

  try {
    return await send().timeout(const Duration(seconds: 7));
  } finally {
    client.close(force: true);
  }
}

/// Fetches Komikku-style recommendations combining:
/// 1. AniList community-voted `recommendations` & `relations` (GraphQL)
/// 2. Bangumi `subjects/{id}/subjects` relations & top-ranked shared-tag manga
///
/// Both providers are fault-tolerant and gracefully merge/deduplicate results.
class CommunityRecommendations {
  CommunityRecommendations({
    BgmRequest? request,
    this.adult = false,
  }) : _request = request ?? _defaultCommunityRequest;

  final BgmRequest _request;
  final bool adult;
  final Map<String, List<CommunityRecommendation>> _cache = {};

  static const String _aniListQuery = r'''
query ($search: String, $id: Int, $adultFilter: Boolean) {
  Page(perPage: 5) {
    media(id: $id, type: MANGA, format_in: [MANGA, ONE_SHOT], search: $search, isAdult: $adultFilter) {
      id
      isAdult
      title { native romaji english }
      genres
      popularity
      synonyms
      relations {
        edges {
          relationType
          node {
            id
            type
            format
            isAdult
            title { native romaji english }
            coverImage { large medium }
            averageScore
            genres
            siteUrl
          }
        }
      }
      recommendations(sort: [RATING_DESC, ID], perPage: 20) {
        nodes {
          rating
          mediaRecommendation {
            id
            type
            format
            isAdult
            title { native romaji english }
            coverImage { large medium }
            averageScore
            genres
            siteUrl
          }
        }
      }
    }
  }
}
''';

  Future<List<CommunityRecommendation>> fetch(
    String seedTitle, {
    int? bgmSubjectId,
    int? aniListId,
    bool forceRefresh = false,
    int limit = 24,
  }) async {
    final cleaned = cleanBgmTitle(seedTitle);
    if (limit <= 0 ||
        (cleaned.isEmpty && bgmSubjectId == null && aniListId == null)) {
      return const [];
    }
    final cacheKey = '$cleaned|$bgmSubjectId|$aniListId|$adult';
    if (!forceRefresh && _cache.containsKey(cacheKey)) {
      return _cache[cacheKey]!.take(limit).toList();
    }

    // Step 1: Quickly resolve Bangumi seed metadata so its native Japanese title
    // boosts AniList lookup accuracy for Chinese-translated manga titles.
    BgmJson? bgmSeed;
    String? nativeTitle;
    try {
      bgmSeed = await _resolveBangumiSeed(cleaned, subjectId: bgmSubjectId);
      final name = bgmSeed?['name'];
      if (name is String && name.trim().isNotEmpty) {
        nativeTitle = name.trim();
      }
    } catch (_) {
      // Keep going with AniList even if Bangumi is unavailable.
    }

    // Step 2: Query Bangumi (relations + top shared-tag manga) and AniList
    // (community-voted recommendations + relations) in parallel.
    final excludedTitles = <String>{};
    final results = await Future.wait([
      _safe(() => _fetchFromBangumi(bgmSeed, excludedTitles)),
      _safe(() => _fetchFromAniList(cleaned,
          preferredQuery: nativeTitle, subjectId: aniListId)),
    ]);

    final bgmItems = results[0];
    final aniItems = results[1];

    // Step 3: Merge & deduplicate by normalized title / native title.
    final merged = <CommunityRecommendation>[];
    final indexByKey = <String, int>{};

    void addItem(CommunityRecommendation item) {
      if (item.aniListId != null && item.aniListId == aniListId) return;
      final keys = <String>{
        if (item.bgmId != null) 'bgm:${item.bgmId}',
        if (item.aniListId != null) 'ani:${item.aniListId}',
        RatingTitle(item.title).key,
        if (item.nativeTitle != null && item.nativeTitle!.trim().isNotEmpty)
          RatingTitle(item.nativeTitle!).key,
      }..removeWhere((k) => k.isEmpty);
      int? existingIdx;
      for (final k in keys) {
        if (indexByKey.containsKey(k)) {
          existingIdx = indexByKey[k];
          break;
        }
      }
      if (existingIdx != null) {
        final combined = merged[existingIdx].mergeWith(item);
        merged[existingIdx] = combined;
        for (final k in keys) {
          indexByKey[k] = existingIdx;
        }
      } else {
        final idx = merged.length;
        merged.add(item);
        for (final k in keys) {
          indexByKey[k] = idx;
        }
      }
    }

    // Add AniList first so vote counts are captured before merging Bangumi metadata.
    for (final item in aniItems) {
      addItem(item);
    }
    for (final item in bgmItems) {
      addItem(item);
    }

    final seedKeys = <String>{
      if (cleaned.isNotEmpty) RatingTitle(cleaned).key,
      if (nativeTitle != null) RatingTitle(nativeTitle).key,
    }..removeWhere((k) => k.isEmpty);
    final seedBgmId = bgmSeed?['id'] as int?;

    final filtered = merged.where((item) {
      if (seedBgmId != null && item.bgmId == seedBgmId) return false;
      final itemKey = RatingTitle(item.title).key;
      final nativeKey =
          item.nativeTitle != null ? RatingTitle(item.nativeTitle!).key : '';
      if (excludedTitles.contains(itemKey) ||
          excludedTitles.contains(nativeKey)) {
        return false;
      }
      if (itemKey.isNotEmpty && seedKeys.contains(itemKey)) return false;
      if (nativeKey.isNotEmpty && seedKeys.contains(nativeKey)) return false;
      return true;
    }).toList()
      ..sort((a, b) {
        final scoreCmp = b.score.compareTo(a.score);
        if (scoreCmp != 0) return scoreCmp;
        final votes = b.votes.compareTo(a.votes);
        return votes != 0 ? votes : a.title.compareTo(b.title);
      });

    if (filtered.isNotEmpty) {
      _cache[cacheKey] = filtered;
    }
    return filtered.take(limit).toList();
  }

  Future<List<CommunityRecommendation>> _safe(
    Future<List<CommunityRecommendation>> Function() work,
  ) async {
    try {
      return await work();
    } catch (_) {
      return const [];
    }
  }

  Future<BgmJson?> _resolveBangumiSeed(String title, {int? subjectId}) async {
    if (subjectId != null) {
      final detail = await _request('subjects/$subjectId', null);
      return detail['id'] == subjectId && _isComic(detail) ? detail : null;
    }
    if (title.isEmpty) return null;
    final res = await _request('search/subjects?limit=10', {
      'keyword': RatingTitle(title).query.isNotEmpty
          ? RatingTitle(title).query
          : title,
      'filter': {
        'type': [1],
        if (!adult) 'nsfw': false,
      },
    });
    final list =
        (res['data'] as List? ?? const []).whereType<BgmJson>().toList();
    if (list.isEmpty) return null;
    final rt = RatingTitle(title);
    BgmJson? best;
    var bestScore = -1.0;
    for (final item in list) {
      if (item['id'] is! int) continue;
      if (!_isComic(item)) continue;
      final names = [
        if (item['name_cn'] is String) item['name_cn'] as String,
        if (item['name'] is String) item['name'] as String,
      ];
      final s = rt.best(names);
      if (s > bestScore) {
        bestScore = s;
        best = item;
      }
    }
    if (best == null || bestScore < 0.70) return null;
    final id = best['id'] as int;
    // Fetch full subject detail if tags/infobox aren't included in search response.
    if (best['tags'] == null) {
      try {
        final full = await _request('subjects/$id', null);
        if (full['id'] == id) return _isComic(full) ? full : null;
      } catch (_) {}
    }
    return best;
  }

  bool _isComic(Map item) =>
      (adult || item['nsfw'] != true) &&
      (item['type'] == null || item['type'] == 1) &&
      !const {'小说', '轻小说', '画集', '公式书', '杂志', '绘本'}.contains(item['platform']);

  List<String> _extractMeaningfulBgmTags(BgmJson seed) {
    final staff = <String>{
      for (final title in [seed['name'], seed['name_cn']])
        if (title is String) title.trim().toLowerCase(),
    };
    for (final field
        in (seed['infobox'] as List? ?? const []).whereType<Map>()) {
      if (const {'作者', '作画', '原作', '插图', '出版社', '连载杂志'}
          .contains(field['key'])) {
        staff.addAll(field['value']
            .toString()
            .split(RegExp(r'[、,，/・]'))
            .map((s) => s.trim().toLowerCase()));
      }
    }
    final out = <String>[];
    final seen = <String>{};
    for (final item in (seed['tags'] as List? ?? const []).whereType<Map>()) {
      final name = (item['name'] ?? '').toString().trim();
      final lower = name.toLowerCase();
      if (name.length < 2) continue;
      if (RegExp(r'^\d{4}$').hasMatch(name)) continue;
      if (_communityNoiseTags.contains(lower)) continue;
      if (staff.contains(lower)) continue;
      if (seen.add(lower)) out.add(name);
    }
    return out;
  }

  String? _bgmCover(dynamic images) {
    if (images is! Map) return null;
    for (final key in const ['large', 'common', 'medium', 'grid', 'small']) {
      final v = images[key];
      if (v is String && v.startsWith('http')) return v;
    }
    return null;
  }

  Future<List<CommunityRecommendation>> _fetchFromBangumi(
      BgmJson? seed, Set<String> excludedTitles) async {
    if (seed == null || seed['id'] is! int) return const [];
    final id = seed['id'] as int;
    final out = <CommunityRecommendation>[];

    final tags = _extractMeaningfulBgmTags(seed).take(8).toList();
    final searches = [
      if (tags.isNotEmpty)
        _safe(() => _tagMatches(id, tags, tags.take(2).toList())),
      if (tags.length > 2)
        _safe(() => _tagMatches(id, tags, [tags[1], tags[2]])),
      if (tags.length > 2)
        _safe(() => _tagMatches(id, tags, [tags[0], tags[2]])),
    ];

    // 1. Related manga entries (sequels, prequels, spin-offs, side-stories).
    try {
      final relRes = await _request('subjects/$id/subjects', null);
      final rawList = (relRes['data'] ?? relRes['subjects'] ?? const []);
      // Note: api.bgm.tv/v0/subjects/{id}/subjects returns a JSON array directly,
      // while mock/proxy layers may wrap it under `data`.
      final items = rawList is List ? rawList : const [];
      for (final r in items.whereType<Map>()) {
        if (r['type'] == 1 &&
            (const {'画集', '公式书', '单行本'}.contains(r['relation']) ||
                (!adult && r['nsfw'] == true))) {
          for (final name in [r['name'], r['name_cn']].whereType<String>()) {
            final key = RatingTitle.fold(name);
            if (key.isNotEmpty) excludedTitles.add(key);
          }
        }
        if (r['type'] != 1 ||
            r['id'] is! int ||
            !_isComic(r) ||
            const {'单行本', '画集', '公式书', '其他', '小说', '文库版'}
                .contains(r['relation'])) {
          continue;
        }
        final cn = (r['name_cn'] ?? '').toString().trim();
        final jp = (r['name'] ?? '').toString().trim();
        final title = cn.isNotEmpty ? cn : jp;
        if (title.isEmpty) continue;
        final relation = (r['relation'] ?? '相关作品').toString().trim();
        out.add(CommunityRecommendation(
          title: title,
          nativeTitle: jp.isNotEmpty ? jp : null,
          coverUrl: _bgmCover(r['images']),
          sourcePlatform: 'Bangumi',
          reason: 'Bangumi · $relation',
          siteUrl: 'https://bgm.tv/subject/${r['id']}',
          score: 82.0,
          isRelation: true,
          bgmId: r['id'] as int,
        ));
      }
    } catch (_) {}

    for (final result in await Future.wait(searches)) {
      out.addAll(result);
    }
    return out;
  }

  Future<List<CommunityRecommendation>> _tagMatches(
      int id, List<String> tags, List<String> topTags) async {
    final out = <CommunityRecommendation>[];
    final tagRes = await _request('search/subjects?limit=16', {
      'keyword': '',
      'sort': 'rank',
      'filter': {
        'type': [1],
        'tag': topTags,
        if (!adult) 'nsfw': false,
      },
    });
    for (final item in (tagRes['data'] as List? ?? const []).whereType<Map>()) {
      if (item['id'] is! int || item['id'] == id) continue;
      if (!_isComic(item)) continue;
      final cn = (item['name_cn'] ?? '').toString().trim();
      final jp = (item['name'] ?? '').toString().trim();
      final title = cn.isNotEmpty ? cn : jp;
      if (title.isEmpty ||
          (item['series'] != true &&
              RegExp(r'[（(]\s*\d+\s*[）)]$')
                  .hasMatch(jp.isEmpty ? title : jp))) {
        continue;
      }
      final ratingMap = item['rating'];
      final ratingVal =
          ratingMap is Map ? (ratingMap['score'] as num?)?.toDouble() : null;
      final candidateTags =
          _extractMeaningfulBgmTags(Map<String, dynamic>.from(item)).toSet();
      final shared = tags.where(candidateTags.contains).toList();
      if (candidateTags.isNotEmpty && shared.isEmpty) continue;
      final matches = candidateTags.isEmpty ? topTags : shared;
      final tagLabel = matches.take(3).join('/');
      final count = ratingMap is Map ? (ratingMap['total'] as num? ?? 0) : 0;
      final quality = ((ratingVal ?? 6.5) - 6.5) * count / (count + 30);
      final reason = ratingVal != null && ratingVal > 0
          ? 'Bangumi · ${ratingVal.toStringAsFixed(1)}分 · $tagLabel'
          : 'Bangumi · $tagLabel';
      out.add(CommunityRecommendation(
        title: title,
        nativeTitle: jp.isNotEmpty ? jp : null,
        coverUrl: _bgmCover(item['images']),
        sourcePlatform: 'Bangumi',
        reason: reason,
        siteUrl: 'https://bgm.tv/subject/${item['id']}',
        score: 50.0 + math.min(5, matches.length) * 5 + quality * 3,
        bgmId: item['id'] as int,
        rating: ratingVal,
        genres: matches,
      ));
    }
    return out;
  }

  String _pickAniListTitle(Map titleMap) {
    for (final k in const ['native', 'english', 'romaji']) {
      final v = titleMap[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return '';
  }

  Future<List<CommunityRecommendation>> _fetchFromAniList(
    String seedTitle, {
    String? preferredQuery,
    int? subjectId,
  }) async {
    final queries = <String>{
      if (preferredQuery != null && preferredQuery.trim().isNotEmpty)
        preferredQuery.trim(),
      if (RatingTitle(seedTitle).query.isNotEmpty) RatingTitle(seedTitle).query,
      if (seedTitle.isNotEmpty) seedTitle,
    };
    BgmJson? best;
    final matchTargets = <RatingTitle>[
      if (preferredQuery != null && preferredQuery.trim().isNotEmpty)
        RatingTitle(preferredQuery),
      if (seedTitle.isNotEmpty) RatingTitle(seedTitle),
    ];
    for (final q in subjectId == null ? queries : {''}) {
      final res = await _request('anilist', {
        'query': _aniListQuery,
        'variables': {
          if (subjectId != null) 'id': subjectId else 'search': q,
          'adultFilter': adult ? null : false,
        },
      });
      final mediaList = ((res['data'] as Map?)?['Page'] as Map?)?['media'];
      if (mediaList is! List) continue;
      var bestScore = 0.70;
      for (final c in mediaList.whereType<BgmJson>()) {
        if (!adult && c['isAdult'] == true) continue;
        if (subjectId != null) {
          if (c['id'] == subjectId) best = c;
          continue;
        }
        final titleMap = (c['title'] as Map?) ?? const {};
        final names = [
          ...titleMap.values.whereType<String>(),
          ...(c['synonyms'] as List? ?? const []).whereType<String>(),
        ];
        var s = 0.0;
        for (final rt in matchTargets) {
          s = math.max(s, rt.best(names));
        }
        // Distinct manga can share every title, including the native one.
        if (s > bestScore ||
            (s == bestScore &&
                best != null &&
                (c['popularity'] as num? ?? 0) >
                    (best['popularity'] as num? ?? 0))) {
          bestScore = s;
          best = c;
        }
      }
      if (best != null) break;
    }
    if (best == null) return const [];
    final seedGenres =
        (best['genres'] as List? ?? const []).whereType<String>().toSet();
    bool eligible(Map entry) =>
        entry['id'] is int &&
        entry['id'] != best!['id'] &&
        entry['type'] == 'MANGA' &&
        entry['format'] != 'NOVEL' &&
        (adult || entry['isAdult'] != true);

    final out = <CommunityRecommendation>[];

    // 1. Relations (sequel / prequel / side-story / spin-off).
    final relEdges =
        ((best['relations'] as Map?)?['edges'] as List? ?? const [])
            .whereType<Map>();
    for (final edge in relEdges) {
      final node = edge['node'];
      if (node is! Map) continue;
      if (!eligible(node)) continue;
      final titleMap = (node['title'] as Map?) ?? const {};
      final title = _pickAniListTitle(titleMap);
      if (title.isEmpty) continue;
      final relType = (edge['relationType'] ?? '').toString();
      final relLabel = _aniListRelationLabels[relType] ?? '相关';
      final coverMap = node['coverImage'] as Map?;
      final coverUrl = (coverMap?['large'] ?? coverMap?['medium'])?.toString();
      final avg = (node['averageScore'] as num?)?.toDouble();
      out.add(CommunityRecommendation(
        title: title,
        nativeTitle: titleMap['native']?.toString(),
        coverUrl: coverUrl,
        sourcePlatform: 'AniList',
        reason: 'AniList · $relLabel',
        siteUrl: node['siteUrl']?.toString(),
        score: 85.0 + (avg != null ? avg / 20.0 : 0.0),
        isRelation: true,
        aniListId: node['id'] as int,
        rating: avg != null ? avg / 10.0 : null,
        genres: (node['genres'] as List? ?? const [])
            .whereType<String>()
            .take(3)
            .toList(),
      ));
    }

    // 2. Community-voted recommendations (signature Komikku / AniList feed).
    final recNodes =
        ((best['recommendations'] as Map?)?['nodes'] as List? ?? const [])
            .whereType<Map>();
    for (final rec in recNodes) {
      final votes = (rec['rating'] as num?)?.toInt() ?? 0;
      if (votes <= 0) continue;
      final media = rec['mediaRecommendation'];
      if (media is! Map) continue;
      if (!eligible(media)) continue;
      final genres =
          (media['genres'] as List? ?? const []).whereType<String>().toSet();
      final shared = genres.intersection(seedGenres);
      final similarity = shared.isEmpty
          ? 0.0
          : 2 * shared.length / (genres.length + seedGenres.length);
      final titleMap = (media['title'] as Map?) ?? const {};
      final title = _pickAniListTitle(titleMap);
      if (title.isEmpty) continue;
      final coverMap = media['coverImage'] as Map?;
      final coverUrl = (coverMap?['large'] ?? coverMap?['medium'])?.toString();
      final avg = (media['averageScore'] as num?)?.toDouble();
      out.add(CommunityRecommendation(
        title: title,
        nativeTitle: titleMap['native']?.toString(),
        coverUrl: coverUrl,
        sourcePlatform: 'AniList',
        reason:
            'AniList · $votes人推荐${shared.isEmpty ? '' : ' · ${shared.take(2).join('/')}'}',
        siteUrl: media['siteUrl']?.toString(),
        score: 50.0 +
            math.min(32.0, 7 * math.log(1 + votes)) +
            18 * similarity +
            (avg ?? 65) / 12,
        votes: votes,
        aniListId: media['id'] as int,
        rating: avg != null ? avg / 10.0 : null,
        genres: (media['genres'] as List? ?? const [])
            .whereType<String>()
            .take(3)
            .toList(),
      ));
    }

    return out;
  }
}
