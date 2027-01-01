part of 'library.dart';

const kTrackerServices = <String>[
  'anilist',
  'bangumi',
  'mal',
  'kitsu',
  'mangaupdates',
  'shikimori',
  'mangabaka',
];

const remoteTrackDeletionServices = {
  'anilist',
  'mal',
  'kitsu',
  'mangaupdates',
  'shikimori',
  'mangabaka',
};

String trackerSecretKey(String service) =>
    service == 'anilist' ? 'ani' : 'tracker.$service';

class TrackerCapabilities {
  const TrackerCapabilities({
    required this.service,
    required this.label,
    required this.supportsScore,
    required this.scoreMax,
    required this.scoreStep,
    required this.scoreLabel,
    required this.supportsDecimalChapters,
    required this.supportsReadingDates,
    required this.supportsPrivateTracking,
    required this.supportsRemoteDeletion,
    required this.remoteDeletionNote,
    required this.supportsPasswordLogin,
    required this.supportsAuthCodeExchange,
    required this.supportsImplicitOAuth,
    required this.supportsPkce,
    required this.authSetupNote,
  });

  final String service;
  final String label;
  final bool supportsScore;
  final double scoreMax;
  final double scoreStep;
  final String scoreLabel;
  final bool supportsDecimalChapters;
  final bool supportsReadingDates;
  final bool supportsPrivateTracking;
  final bool supportsRemoteDeletion;
  final String remoteDeletionNote;
  final bool supportsPasswordLogin;
  final bool supportsAuthCodeExchange;
  final bool supportsImplicitOAuth;
  final bool supportsPkce;
  final String authSetupNote;

  /// Returns selectable scores mapped to internal 0–10 storage values.
  List<({double value, String label})> scoreOptions() {
    if (!supportsScore) return const [(value: 0.0, label: '不支持评分')];
    final items = <({double value, String label})>[
      (value: 0.0, label: '未评分'),
    ];
    final steps = (scoreMax / scoreStep).round();
    final factor = 10.0 / scoreMax;
    for (var i = 1; i <= steps; i++) {
      final display = double.parse((i * scoreStep).toStringAsFixed(2));
      final internal = double.parse((display * factor).toStringAsFixed(2));
      final displayText = display == display.truncateToDouble()
          ? display.toInt().toString()
          : display.toStringAsFixed(scoreStep < 0.5 ? 1 : 1);
      final suffix = scoreMax == 5.0 ? ' ★' : '';
      items.add((value: internal, label: '$displayText$suffix'));
    }
    return items;
  }

  String formatScore(double internalScore) {
    if (!supportsScore) return '不支持';
    if (!internalScore.isFinite || internalScore <= 0) return '未评分';
    final display = internalScore * (scoreMax / 10.0);
    if (scoreStep >= 1.0) {
      return '${display.round().clamp(1, scoreMax.round())}';
    }
    if (scoreStep >= 0.5) {
      final rounded = (display * 2).round() / 2.0;
      final text = rounded == rounded.truncateToDouble()
          ? rounded.toInt().toString()
          : rounded.toStringAsFixed(1);
      return scoreMax == 5.0 ? '$text ★' : text;
    }
    final rounded = (display * 10).round() / 10.0;
    return rounded == rounded.truncateToDouble()
        ? rounded.toInt().toString()
        : rounded.toStringAsFixed(1);
  }
}

TrackerCapabilities trackerCapabilities(String service) {
  _validateTrackerService(service);
  return switch (service) {
    'anilist' => const TrackerCapabilities(
        service: 'anilist',
        label: 'AniList',
        supportsScore: true,
        scoreMax: 10.0,
        scoreStep: 0.1,
        scoreLabel: '评分 (0–10，0.1 精度)',
        supportsDecimalChapters: false,
        supportsReadingDates: true,
        supportsPrivateTracking: true,
        supportsRemoteDeletion: true,
        remoteDeletionNote: '支持通过 GraphQL DeleteMediaListEntry 删除远程记录',
        supportsPasswordLogin: false,
        supportsAuthCodeExchange: true,
        supportsImplicitOAuth: true,
        supportsPkce: true,
        authSetupNote:
            '需在 AniList Developer Settings 注册应用并填写 Client ID；无内置私钥，隐式授权或 PKCE 换码均可用。',
      ),
    'bangumi' => const TrackerCapabilities(
        service: 'bangumi',
        label: 'Bangumi',
        supportsScore: true,
        scoreMax: 10.0,
        scoreStep: 1.0,
        scoreLabel: '评分 (0–10 整数)',
        supportsDecimalChapters: false,
        supportsReadingDates: false,
        supportsPrivateTracking: true,
        supportsRemoteDeletion: false,
        remoteDeletionNote: 'Bangumi v0 收藏接口未提供 DELETE 端点，仅支持本地解绑',
        supportsPasswordLogin: false,
        supportsAuthCodeExchange: true,
        supportsImplicitOAuth: false,
        supportsPkce: false,
        authSetupNote:
            '建议使用 Bangumi 个人访问令牌（Personal Access Token）。OAuth 授权码换取令牌需自备应用配置（Bangumi 通常要求 client_secret，客户端不内置私钥）。',
      ),
    'mal' => const TrackerCapabilities(
        service: 'mal',
        label: 'MyAnimeList',
        supportsScore: true,
        scoreMax: 10.0,
        scoreStep: 1.0,
        scoreLabel: '评分 (0–10 整数)',
        supportsDecimalChapters: false,
        supportsReadingDates: true,
        supportsPrivateTracking: false,
        supportsRemoteDeletion: true,
        remoteDeletionNote: '支持通过 DELETE /v2/manga/{id}/my_list_status 删除远程记录',
        supportsPasswordLogin: false,
        supportsAuthCodeExchange: true,
        supportsImplicitOAuth: false,
        supportsPkce: true,
        authSetupNote:
            '需在 MyAnimeList API Config 注册桌面客户端并填写 Client ID，使用 PKCE 授权码换取令牌，无内置私钥。',
      ),
    'kitsu' => const TrackerCapabilities(
        service: 'kitsu',
        label: 'Kitsu',
        supportsScore: true,
        scoreMax: 5.0,
        scoreStep: 0.5,
        scoreLabel: '评分 (0–5 星，0.5 步进)',
        supportsDecimalChapters: false,
        supportsReadingDates: true,
        supportsPrivateTracking: true,
        supportsRemoteDeletion: true,
        remoteDeletionNote:
            '支持通过 DELETE /api/edge/library-entries/{id} 删除远程记录',
        supportsPasswordLogin: true,
        supportsAuthCodeExchange: false,
        supportsImplicitOAuth: false,
        supportsPkce: false,
        authSetupNote:
            'Kitsu 官方支持 OAuth password grant 账号密码登录获取令牌，不保存明文密码，仅以 DPAPI 加密存储访问令牌。',
      ),
    'mangaupdates' => const TrackerCapabilities(
        service: 'mangaupdates',
        label: 'MangaUpdates',
        supportsScore: false,
        scoreMax: 0.0,
        scoreStep: 1.0,
        scoreLabel: '列表接口不支持评分',
        supportsDecimalChapters: false,
        supportsReadingDates: false,
        supportsPrivateTracking: false,
        supportsRemoteDeletion: true,
        remoteDeletionNote: '支持通过 POST /v1/lists/series/delete 从远端列表移除记录',
        supportsPasswordLogin: true,
        supportsAuthCodeExchange: false,
        supportsImplicitOAuth: false,
        supportsPkce: false,
        authSetupNote:
            'MangaUpdates 官方支持 PUT /v1/account/login 账号密码换取 session_token，不保存明文密码。',
      ),
    'shikimori' => const TrackerCapabilities(
        service: 'shikimori',
        label: 'Shikimori',
        supportsScore: true,
        scoreMax: 10.0,
        scoreStep: 1.0,
        scoreLabel: '评分 (0–10 整数)',
        supportsDecimalChapters: false,
        supportsReadingDates: false,
        supportsPrivateTracking: false,
        supportsRemoteDeletion: true,
        remoteDeletionNote: '支持通过 DELETE /api/v2/user_rates/{id} 删除远程记录',
        supportsPasswordLogin: false,
        supportsAuthCodeExchange: true,
        supportsImplicitOAuth: false,
        supportsPkce: true,
        authSetupNote:
            '需在 Shikimori OAuth Applications 注册应用并填写 Client ID；若平台要求 client_secret，请改用已签发的访问令牌。',
      ),
    'mangabaka' => const TrackerCapabilities(
        service: 'mangabaka',
        label: 'MangaBaka',
        supportsScore: true,
        scoreMax: 10.0,
        scoreStep: 0.5,
        scoreLabel: '评分 (0–10，0.5 步进)',
        supportsDecimalChapters: true,
        supportsReadingDates: true,
        supportsPrivateTracking: true,
        supportsRemoteDeletion: true,
        remoteDeletionNote: '支持通过 DELETE /v1/my/library/{id} 删除远程记录',
        supportsPasswordLogin: false,
        supportsAuthCodeExchange: true,
        supportsImplicitOAuth: false,
        supportsPkce: true,
        authSetupNote:
            '可在 MangaBaka 个人资料申请访问令牌，或填入自建应用的 Client ID 使用 PKCE 授权码换取令牌。',
      ),
    _ => throw ArgumentError.value(service, 'service', '不支持的追踪服务'),
  };
}

double parseTrackerChapterProgress(String service, String raw) {
  final caps = trackerCapabilities(service);
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('请输入章节进度');
  }
  final value = double.tryParse(trimmed);
  if (value == null || !value.isFinite || value < 0) {
    throw const FormatException('请输入大于或等于 0 的有效章节数字');
  }
  final isWhole = (value - value.roundToDouble()).abs() < 1e-9;
  if (!caps.supportsDecimalChapters && !isWhole) {
    throw FormatException('${caps.label} 仅支持整数章节进度，不支持小数（例如 $trimmed）');
  }
  return isWhole ? value.roundToDouble() : value;
}

String _base64UrlNoPad(List<int> bytes) =>
    base64UrlEncode(bytes).replaceAll('=', '');

String generateOAuthState() {
  final rng = Random.secure();
  final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
  return _base64UrlNoPad(bytes);
}

({String verifier, String challenge}) generatePkcePair() {
  final rng = Random.secure();
  final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  final verifier = _base64UrlNoPad(bytes);
  final challenge = _base64UrlNoPad(sha256.convert(ascii.encode(verifier)).bytes);
  return (verifier: verifier, challenge: challenge);
}

bool _constantTimeEquals(String a, String b) {
  final ab = utf8.encode(a);
  final bb = utf8.encode(b);
  var diff = ab.length ^ bb.length;
  final maxLen = ab.length > bb.length ? ab.length : bb.length;
  for (var i = 0; i < maxLen; i++) {
    final x = i < ab.length ? ab[i] : 0;
    final y = i < bb.length ? bb[i] : 0;
    diff |= x ^ y;
  }
  return diff == 0;
}

bool isTrackerOAuthCallback(String url, Uri expectedRedirect) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return false;
  return uri.scheme == expectedRedirect.scheme &&
      uri.host.toLowerCase() == expectedRedirect.host.toLowerCase() &&
      uri.port == expectedRedirect.port &&
      uri.path == expectedRedirect.path;
}

({String? accessToken, String? code, String? error}) parseOAuthCallback(
  String rawUrl, {
  required Uri expectedRedirect,
  required String expectedState,
}) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || !isTrackerOAuthCallback(rawUrl, expectedRedirect)) {
    throw const FormatException('回调地址与预期不符，已拒绝处理');
  }
  final queryParams = uri.queryParameters;
  final fragParams = uri.fragment.isEmpty
      ? const <String, String>{}
      : Uri.splitQueryString(uri.fragment);
  final state = (queryParams['state'] ?? fragParams['state'] ?? '').trim();
  if (expectedState.isEmpty ||
      state.isEmpty ||
      !_constantTimeEquals(state, expectedState)) {
    throw const FormatException('授权状态校验失败（state 不匹配），已拒绝处理');
  }
  final err = (queryParams['error'] ?? fragParams['error'] ?? '').trim();
  if (err.isNotEmpty) {
    final cleaned = err.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '');
    final safeErr =
        cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
    return (
      accessToken: null,
      code: null,
      error: safeErr.isEmpty ? 'access_denied' : safeErr,
    );
  }
  final token =
      (queryParams['access_token'] ?? fragParams['access_token'] ?? '').trim();
  if (token.isNotEmpty) {
    return (accessToken: token, code: null, error: null);
  }
  final code = (queryParams['code'] ?? fragParams['code'] ?? '').trim();
  if (code.isNotEmpty) {
    return (accessToken: null, code: code, error: null);
  }
  throw const FormatException('回调地址缺少访问令牌或授权码');
}

String trackerTokenFromInput(String input) {
  final raw = input.trim();
  if (!raw.contains('://')) return raw;
  try {
    final uri = Uri.parse(raw);
    final token = (uri.queryParameters['access_token'] ??
            Uri.splitQueryString(uri.fragment)['access_token'])
        ?.trim();
    if (token != null && token.isNotEmpty) return token;
  } on FormatException {
    // Do not echo a callback URL in an error message.
  }
  throw const FormatException('回调地址不含访问令牌。请使用已授权的访问令牌，不能直接使用授权码。');
}

String trackerLabel(String service) => switch (service) {
      'anilist' => 'AniList',
      'bangumi' => 'Bangumi',
      'mal' => 'MyAnimeList',
      'kitsu' => 'Kitsu',
      'mangaupdates' => 'MangaUpdates',
      'shikimori' => 'Shikimori',
      'mangabaka' => 'MangaBaka',
      _ => service,
    };

String _trackerOAuthUrl(String service) {
  _validateTrackerService(service);
  return switch (service) {
    'anilist' => 'https://anilist.co/settings/developer',
    'bangumi' => 'https://next.bgm.tv/demo/access-token',
    'mal' => 'https://myanimelist.net/apiconfig',
    'kitsu' => 'https://kitsu.app/settings/account',
    'mangaupdates' => 'https://www.mangaupdates.com/members.html',
    'shikimori' => 'https://shikimori.one/oauth/applications',
    'mangabaka' => 'https://mangabaka.org/my/profile',
    _ => throw ArgumentError.value(service, 'service', '不支持的追踪服务'),
  };
}

String trackerOAuthUrl(String service) => _trackerOAuthUrl(service);

const _koPolicies = {'ask', 'keep_local', 'use_remote', 'disabled'};
const _koChecksumModes = {'filename', 'content'};
const _trackerStatuses = {
  'reading',
  'completed',
  'on_hold',
  'dropped',
  'plan_to_read',
};
final _isoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

double _asScore(dynamic v) {
  if (v is num && v.isFinite) return v < 0 ? 0.0 : v.toDouble();
  if (v is String) {
    final parsed = double.tryParse(v.trim());
    if (parsed != null && parsed.isFinite) {
      return parsed < 0 ? 0.0 : parsed;
    }
  }
  return 0.0;
}

String _normalizeStatus(dynamic raw) {
  if (raw is String && _trackerStatuses.contains(raw)) return raw;
  return 'reading';
}

String _normalizeOptionalStatus(dynamic raw) {
  if (raw is String) {
    final s = raw.trim().toLowerCase();
    if (_trackerStatuses.contains(s)) return s;
  }
  return '';
}

String _normalizeDate(dynamic raw) {
  if (raw is String) {
    final s = raw.trim();
    if (_isoDatePattern.hasMatch(s)) return s;
    if (s.length >= 10 && _isoDatePattern.hasMatch(s.substring(0, 10))) {
      return s.substring(0, 10);
    }
  }
  return '';
}

String _formatFuzzyDate(dynamic raw) {
  if (raw is! Map) return '';
  final y = _asPositiveInt(raw['year']);
  final m = _asPositiveInt(raw['month']);
  final d = _asPositiveInt(raw['day']);
  if (y == null || m == null || d == null) return '';
  return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
}

JsonMap? _parseFuzzyDate(String date) {
  if (!_isoDatePattern.hasMatch(date)) return null;
  final parts = date.split('-');
  return {
    'year': int.parse(parts[0]),
    'month': int.parse(parts[1]),
    'day': int.parse(parts[2]),
  };
}

String _toAniListStatus(String s) => switch (s) {
      'completed' => 'COMPLETED',
      'on_hold' => 'PAUSED',
      'dropped' => 'DROPPED',
      'plan_to_read' => 'PLANNING',
      _ => 'CURRENT',
    };

String? _fromAniListStatus(dynamic raw) => switch (raw) {
      'CURRENT' || 'REPEATING' => 'reading',
      'COMPLETED' => 'completed',
      'PAUSED' => 'on_hold',
      'DROPPED' => 'dropped',
      'PLANNING' => 'plan_to_read',
      _ => null,
    };

int _toBangumiType(String s) => switch (s) {
      'plan_to_read' => 1,
      'completed' => 2,
      'on_hold' => 4,
      'dropped' => 5,
      _ => 3,
    };

String? _fromBangumiType(dynamic raw) => switch (_asInt(raw)) {
      1 => 'plan_to_read',
      2 => 'completed',
      3 => 'reading',
      4 => 'on_hold',
      5 => 'dropped',
      _ => null,
    };

String? _fromMalStatus(dynamic raw) =>
    (raw is String && _trackerStatuses.contains(raw)) ? raw : null;

String _toKitsuStatus(String s) => switch (s) {
      'completed' => 'completed',
      'on_hold' => 'on_hold',
      'dropped' => 'dropped',
      'plan_to_read' => 'planned',
      _ => 'current',
    };

String? _fromKitsuStatus(dynamic raw) => switch (raw) {
      'current' => 'reading',
      'completed' => 'completed',
      'on_hold' => 'on_hold',
      'dropped' => 'dropped',
      'planned' => 'plan_to_read',
      _ => null,
    };

int _toMangaUpdatesListId(String s) => switch (s) {
      'plan_to_read' => 1,
      'completed' => 2,
      'dropped' => 3,
      'on_hold' => 4,
      _ => 0,
    };

String? _fromMangaUpdatesListId(dynamic raw) => switch (_asInt(raw)) {
      0 => 'reading',
      1 => 'plan_to_read',
      2 => 'completed',
      3 => 'dropped',
      4 => 'on_hold',
      _ => null,
    };

String _toShikimoriStatus(String s) => switch (s) {
      'completed' => 'completed',
      'on_hold' => 'on_hold',
      'dropped' => 'dropped',
      'plan_to_read' => 'planned',
      _ => 'watching',
    };

String? _fromShikimoriStatus(dynamic raw) => switch (raw) {
      'watching' || 'rewatching' => 'reading',
      'completed' => 'completed',
      'on_hold' => 'on_hold',
      'dropped' => 'dropped',
      'planned' => 'plan_to_read',
      _ => null,
    };

String _toMangaBakaStatus(String s) => switch (s) {
      'completed' => 'completed',
      'on_hold' => 'paused',
      'dropped' => 'dropped',
      'plan_to_read' => 'plan_to_read',
      _ => 'reading',
    };

String? _fromMangaBakaStatus(dynamic raw) {
  if (raw is! String) return null;
  return switch (raw.toLowerCase().trim()) {
    'reading' || 'rereading' => 'reading',
    'completed' => 'completed',
    'paused' || 'on_hold' => 'on_hold',
    'dropped' => 'dropped',
    'plan_to_read' || 'planning' || 'considering' => 'plan_to_read',
    _ => null,
  };
}

void _validateTrackerService(String service) {
  if (!kTrackerServices.contains(service)) {
    throw ArgumentError.value(service, 'service', '不支持的追踪服务');
  }
}

int? _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num && v.isFinite) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

int? _asPositiveInt(dynamic v) {
  final n = _asInt(v);
  return (n != null && n > 0) ? n : null;
}

double? _asDouble(dynamic v) {
  if (v is num && v.isFinite) return v.toDouble();
  if (v is String) {
    final parsed = double.tryParse(v.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return null;
}

dynamic _jsonProgressValue(String service, double value) {
  if (!trackerCapabilities(service).supportsDecimalChapters) {
    return value.round();
  }
  return (value - value.roundToDouble()).abs() < 1e-9 ? value.round() : value;
}

double _validateTrackerProgressValue(String service, num progress) {
  final value = progress.toDouble();
  if (!value.isFinite || value < 0) {
    throw const FormatException('章节进度必须为大于或等于 0 的数字');
  }
  final isWhole = (value - value.roundToDouble()).abs() < 1e-9;
  if (!trackerCapabilities(service).supportsDecimalChapters && !isWhole) {
    throw FormatException(
        '${trackerLabel(service)} 仅支持整数章节进度，不支持小数（例如 $progress）');
  }
  return isWhole ? value.roundToDouble() : value;
}

String _pickAniTitle(dynamic raw) {
  if (raw is Map) {
    final native = raw['native'];
    if (native is String && native.trim().isNotEmpty) return native.trim();
    final romaji = raw['romaji'];
    if (romaji is String && romaji.trim().isNotEmpty) return romaji.trim();
  }
  return raw is String ? raw.trim() : '';
}

final _clocks = Expando<DateTime Function()>('libraryClock');

int _retryBackoffUs(int fails, int cycleUs) {
  final shift = (fails - 1).clamp(0, 4);
  final minutes = (5 * (1 << shift)).clamp(5, 60);
  final backoff = Duration(minutes: minutes).inMicroseconds;
  return backoff < cycleUs ? backoff : cycleUs;
}

class MergeReport {
  const MergeReport({
    required this.added,
    required this.updated,
    required this.skipped,
    this.restoredFavorites = 0,
    this.skippedReasons = const <String>[],
    this.restoredFields = const <String>[],
  });

  final int added;
  final int updated;
  final int skipped;
  final int restoredFavorites;
  final List<String> skippedReasons;
  final List<String> restoredFields;

  int get total => added + updated + restoredFavorites;
}

extension LocalSync on Library {
  DateTime _clockNow([DateTime Function()? override]) =>
      (override ?? _clocks[this] ?? DateTime.now)();

  void setClockForTesting(DateTime Function()? clock) {
    _clocks[this] = clock;
  }

  int _globalHistoryClearedAt() {
    final v = int.tryParse(option('history.clearedAt')) ?? 0;
    return v > 0 ? v : 0;
  }

  int _bookHistoryClearedAt(String source, String url) {
    final v = int.tryParse(option('history.cleared.$source::$url')) ?? 0;
    return v > 0 ? v : 0;
  }

  bool _mergeLabels(int book, List names) {
    var changed = false;
    for (final s in names.cast<String>().toSet()) {
      if (s.trim().isEmpty) continue;
      db.execute('INSERT OR IGNORE INTO categories VALUES(?)', [s]);
      db.execute('INSERT OR IGNORE INTO membership VALUES(?,?)', [book, s]);
      if (db.getUpdatedRows() > 0) changed = true;
    }
    return changed;
  }

  JsonMap _bookTracksForSnapshot(int bookId) {
    final result = <String, dynamic>{};
    for (final svc in kTrackerServices) {
      final binding = serviceTrack(bookId, svc);
      if (binding == null) continue;
      final hasMeta = _hasStoredMeta(bookId, svc);
      final progress = serviceTrackProgress(bookId, svc);
      final synced = progress.floor().clamp(0, 1 << 30);
      final entry = <String, dynamic>{
        'media': binding['media'],
        'synced': synced,
        'syncedProgress': progress,
        'title': binding['title'] ?? '',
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
      result[svc] = entry;
    }
    return result;
  }

  // Online identifiers only. No local paths, executable files or credentials.
  JsonMap snapshot({
    Set<(String, String)> preserve = const {},
    bool? includeHidden,
    bool includeUnfavorited = true,
  }) {
    final showHidden = includeHidden ?? true;
    final hiddenCategories = showHidden
        ? const <String>{}
        : rows('SELECT category FROM category_meta WHERE is_hidden!=0')
            .map((r) => r['category'] as String)
            .toSet();
    final hiddenBookIds = showHidden
        ? const <int>{}
        : rows(
            'SELECT DISTINCT m.book FROM membership m JOIN category_meta cm ON cm.category=m.category WHERE cm.is_hidden!=0 AND m.book IS NOT NULL',
          ).map((r) => r['book'] as int).toSet();
    final categoryMetaMap = <String, dynamic>{};
    for (final row in rows(
      'SELECT category, is_hidden, include_in_update, sort_key, sort_asc FROM category_meta ORDER BY category',
    )) {
      final isHidden = ((row['is_hidden'] as int?) ?? 0) != 0;
      if (!showHidden && isHidden) continue;
      categoryMetaMap[row['category'] as String] = <String, dynamic>{
        'isHidden': isHidden,
        'includeInUpdate': ((row['include_in_update'] as int?) ?? 1) != 0,
        'sortKey': (row['sort_key'] as String?) ?? '',
        'sortAsc': ((row['sort_asc'] as int?) ?? 0) != 0,
      };
    }
    return {
      'format': 'yomihime/1',
      'clearedAt': _globalHistoryClearedAt(),
      'categoryMeta': categoryMetaMap,
      'books': [
        for (final b in rows(
                "SELECT * FROM books WHERE source!='local' ORDER BY id DESC")
            .where((b) {
          final bookId = b['id'] as int;
          if (!showHidden && hiddenBookIds.contains(bookId)) return false;
          return b['favorite'] == 1 ||
              (includeUnfavorited && ((b['unfavorited'] as int?) ?? 0) != 0) ||
              preserve.contains((b['source'] as String, b['url'] as String));
        }))
          () {
            final int bookId = b['id'] as int;
            final String source = b['source'] as String;
            final String url = b['url'] as String;
            final note = (rows(
                      'SELECT note FROM book_meta WHERE book=?',
                      [bookId],
                    ).firstOrNull?['note'] as String?) ??
                '';
            final bookLabels = showHidden
                ? labels(bookId)
                : labels(bookId)
                    .where((name) => !hiddenCategories.contains(name))
                    .toList();
            return <String, dynamic>{
              'title': b['title'],
              'source': source,
              'url': url,
              'cover': b['cover'],
              'favorite': b['favorite'],
              'unfavorited': (b['unfavorited'] as int?) ?? 0,
              'favoriteUpdated': (b['favorite_updated'] as int?) ?? 0,
              'clearedAt': _bookHistoryClearedAt(source, url),
              'note': note,
              'tracks': _bookTracksForSnapshot(bookId),
              'labels': bookLabels,
              'chapters': [
                for (final c in rows(
                    '''SELECT c.url,c.name,c.ordinal,c.added,c.active,c.page,c.total,c.visited,c.finished,c.bookmark,
        coalesce(m.marked,0) marked,m.number,coalesce(m.status_updated,0) status_updated,
        coalesce(m.history_cleared,0) history_cleared
        FROM chapters c LEFT JOIN chapter_meta m ON m.chapter=c.id
        WHERE c.book=? ORDER BY c.ordinal''', [bookId]))
                  <String, dynamic>{
                    'url': c['url'],
                    'name': c['name'],
                    'ordinal': c['ordinal'],
                    'added': c['added'],
                    'active': c['active'],
                    'page': c['page'],
                    'total': c['total'],
                    'visited': c['visited'],
                    'finished': c['finished'],
                    'bookmark': c['bookmark'],
                    'marked': c['marked'],
                    'number': c['number'],
                    'statusUpdated': c['status_updated'] ?? 0,
                    'historyCleared': c['history_cleared'] ?? 0,
                  },
              ],
            };
          }()
      ],
    };
  }

  MergeReport mergeDetailed(
    JsonMap data, {
    bool restoreFavorites = false,
    bool manualRestore = false,
  }) {
    final purgeTargets = <String>[];
    final report = _transaction(
      () => _mergeRows(
        data,
        restoreFavorites: restoreFavorites,
        manualRestore: manualRestore,
        nativeHistoryPurgeTargets: purgeTargets,
      ),
    );
    if (purgeTargets.isNotEmpty) {
      _purgeNativeHistorySync(targets: purgeTargets);
    }
    return report;
  }

  int merge(
    JsonMap data, {
    bool restoreFavorites = false,
    bool manualRestore = false,
  }) =>
      mergeDetailed(
        data,
        restoreFavorites: restoreFavorites,
        manualRestore: manualRestore,
      ).total;

  // Build a consistent upload without publishing provisional rows to the UI.
  // No transaction spans network I/O. Failed PUTs cannot undo local edits.
  JsonMap _previewMerge(JsonMap data, Set<(String, String)> preserve) {
    db.execute('SAVEPOINT dav_preview');
    try {
      _mergeRows(data);
      return snapshot(preserve: preserve, includeHidden: hiddenCategoriesUnlocked);
    } finally {
      try {
        db.execute('ROLLBACK TO dav_preview');
      } catch (_) {}
      try {
        db.execute('RELEASE dav_preview');
      } catch (_) {}
    }
  }

  MergeReport _mergeRows(
    JsonMap data, {
    bool restoreFavorites = false,
    bool manualRestore = false,
    List<String>? nativeHistoryPurgeTargets,
  }) {
    if (data['format'] != 'yomihime/1' || data['books'] is! List) {
      throw const FormatException('未知的同步文件');
    }
    var added = 0;
    var updated = 0;
    var skipped = 0;
    var restoredFavorites = 0;
    final skippedReasons = <String>[];
    final restoredFields = <String>{};
    final affectedHistoryBookIds = <int>{};

    final rawCategoryMeta = data['categoryMeta'];
    if (rawCategoryMeta is Map) {
      for (final entry in rawCategoryMeta.entries) {
        final rawName = entry.key;
        final val = entry.value;
        if (rawName is! String || rawName.trim().isEmpty || val is! Map) {
          continue;
        }
        final name = rawName.trim();
        db.execute('INSERT OR IGNORE INTO categories(name) VALUES(?)', [name]);
        final existing = rows(
          'SELECT is_hidden, include_in_update, sort_key, sort_asc FROM category_meta WHERE category=?',
          [name],
        ).firstOrNull;
        final remoteHidden = val['isHidden'] == true || val['is_hidden'] == 1;
        final remoteInclude = val.containsKey('includeInUpdate')
            ? val['includeInUpdate'] != false
            : (val.containsKey('include_in_update')
                ? val['include_in_update'] != 0
                : true);
        final remoteSortKey =
            ((val['sortKey'] ?? val['sort_key']) as String?)?.trim() ?? '';
        final remoteSortAsc = val['sortAsc'] == true || val['sort_asc'] == 1;
        final nextHidden =
            (existing != null && ((existing['is_hidden'] as int?) ?? 0) != 0) ||
                    remoteHidden
                ? 1
                : 0;
        final nextInclude = existing == null
            ? (remoteInclude ? 1 : 0)
            : ((((existing['include_in_update'] as int?) ?? 1) != 0 &&
                    remoteInclude)
                ? 1
                : 0);
        final localSortKey = (existing?['sort_key'] as String?) ?? '';
        final nextSortKey =
            localSortKey.isNotEmpty ? localSortKey : remoteSortKey;
        final nextSortAsc = existing != null && localSortKey.isNotEmpty
            ? (((existing['sort_asc'] as int?) ?? 0) != 0 ? 1 : 0)
            : (remoteSortAsc ? 1 : 0);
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
        if (existing == null ||
            ((existing['is_hidden'] as int?) ?? 0) != nextHidden ||
            ((existing['include_in_update'] as int?) ?? 1) != nextInclude ||
            localSortKey != nextSortKey ||
            ((existing['sort_asc'] as int?) ?? 0) != nextSortAsc) {
          restoredFields.add('categories');
        }
      }
    }

    final rawRemoteGlobalCleared = _asInt(data['clearedAt']) ?? 0;
    final remoteGlobalClearedAt =
        rawRemoteGlobalCleared > 0 ? rawRemoteGlobalCleared : 0;
    final localGlobalClearedAt = _globalHistoryClearedAt();
    if (!manualRestore && remoteGlobalClearedAt > localGlobalClearedAt) {
      setOption('history.clearedAt', '$remoteGlobalClearedAt');
      if (nativeHistoryPurgeTargets != null) {
        for (final row in rows(
          '''SELECT DISTINCT book FROM chapters
             WHERE visited>0 AND visited<=?
               AND book IN (SELECT id FROM books WHERE source!='local')''',
          [remoteGlobalClearedAt],
        )) {
          final bId = row['book'];
          if (bId is int) affectedHistoryBookIds.add(bId);
        }
      }
      db.execute(
        '''UPDATE chapters SET visited=0
           WHERE visited>0 AND visited<=?
             AND book IN (SELECT id FROM books WHERE source!='local')''',
        [remoteGlobalClearedAt],
      );
      restoredFields.add('historyTombstones');
    }

    for (final b in (data['books'] as List).cast<JsonMap>()) {
      final source = b['source'] as String, url = b['url'] as String;
      if (int.tryParse(source) == null || url.isEmpty || source == '0') {
        throw const FormatException('无效的在线漫画标识');
      }
      final title = b['title'] as String;
      final cover = b['cover'] as String;
      final remoteIsFav = b['favorite'] != 0 && b['favorite'] != false;
      final parsedFavUpdated =
          _asInt(b['favoriteUpdated'] ?? b['favorite_updated']) ?? 0;
      final remoteFavUpdated = parsedFavUpdated > 0 ? parsedFavUpdated : 0;
      final remoteUnfav = b.containsKey('unfavorited')
          ? (b['unfavorited'] == 1 || b['unfavorited'] == true ? 1 : 0)
          : ((!remoteIsFav && remoteFavUpdated > 0) ? 1 : 0);

      final existingBook = rows(
        'SELECT id, favorite, unfavorited, favorite_updated FROM books WHERE source=? AND url=?',
        [source, url],
      ).firstOrNull;

      final int id;
      if (existingBook == null) {
        db.execute(
          'INSERT INTO books(source,url,title,cover,favorite,unfavorited,favorite_updated) VALUES(?,?,?,?,?,?,?)',
          [
            source,
            url,
            title,
            cover,
            remoteIsFav ? 1 : 0,
            remoteUnfav,
            remoteFavUpdated,
          ],
        );
        id = db.lastInsertRowId;
        added++;
        restoredFields.add('books');
      } else {
        id = existingBook['id'] as int;
        final localFav = (existingBook['favorite'] as int?) ?? 1;
        final localUnfav = (existingBook['unfavorited'] as int?) ?? 0;
        final localFavUpdated =
            (existingBook['favorite_updated'] as int?) ?? 0;
        if (localFav == 0 && localUnfav == 0) {
          if (remoteIsFav) {
            db.execute(
              'UPDATE books SET favorite=1, unfavorited=0, favorite_updated=? WHERE id=?',
              [max(localFavUpdated, remoteFavUpdated), id],
            );
            restoredFavorites++;
            restoredFields.add('books');
          } else if (remoteUnfav == 1 && remoteFavUpdated > localFavUpdated) {
            db.execute(
              'UPDATE books SET favorite=0, unfavorited=1, favorite_updated=? WHERE id=?',
              [remoteFavUpdated, id],
            );
            updated++;
            restoredFields.add('books');
          } else {
            updated++;
          }
        } else if (localFav == 0 && localUnfav == 1) {
          if (restoreFavorites && remoteIsFav) {
            db.execute(
              'UPDATE books SET favorite=1, unfavorited=0, favorite_updated=? WHERE id=?',
              [max(localFavUpdated, max(remoteFavUpdated, _now)), id],
            );
            restoredFavorites++;
            restoredFields.add('books');
          } else if (remoteIsFav && remoteFavUpdated > localFavUpdated) {
            db.execute(
              'UPDATE books SET favorite=1, unfavorited=0, favorite_updated=? WHERE id=?',
              [remoteFavUpdated, id],
            );
            restoredFavorites++;
            restoredFields.add('books');
          } else if (!remoteIsFav &&
              remoteUnfav == 1 &&
              remoteFavUpdated > localFavUpdated) {
            db.execute(
              'UPDATE books SET favorite_updated=? WHERE id=?',
              [remoteFavUpdated, id],
            );
            updated++;
          } else if (remoteIsFav) {
            skipped++;
            skippedReasons.add('跳过恢复收藏：$title（用户已手动取消收藏）');
          } else {
            updated++;
          }
        } else {
          if (!remoteIsFav &&
              remoteUnfav == 1 &&
              remoteFavUpdated > localFavUpdated) {
            db.execute(
              'UPDATE books SET favorite=0, unfavorited=1, favorite_updated=? WHERE id=?',
              [remoteFavUpdated, id],
            );
            updated++;
            restoredFields.add('books');
          } else {
            if (remoteIsFav && remoteFavUpdated > localFavUpdated) {
              db.execute(
                'UPDATE books SET favorite_updated=? WHERE id=?',
                [remoteFavUpdated, id],
              );
            }
            updated++;
          }
        }
      }

      if (_mergeLabels(id, (b['labels'] as List?) ?? const [])) {
        restoredFields.add('categories');
      }

      // A1: per-book & global history clear tombstones
      final rawRemoteBookCleared = _asInt(b['clearedAt']) ?? 0;
      final remoteBookClearedAt =
          rawRemoteBookCleared > 0 ? rawRemoteBookCleared : 0;
      final localBookClearedAt = _bookHistoryClearedAt(source, url);
      if (!manualRestore && remoteBookClearedAt > localBookClearedAt) {
        setOption('history.cleared.$source::$url', '$remoteBookClearedAt');
        restoredFields.add('historyTombstones');
      }
      final remoteClearedAt = manualRestore
          ? 0
          : (remoteGlobalClearedAt > remoteBookClearedAt
              ? remoteGlobalClearedAt
              : remoteBookClearedAt);
      var effectiveClearedAt = 0;
      if (!manualRestore) {
        for (final ts in [
          localGlobalClearedAt,
          remoteGlobalClearedAt,
          localBookClearedAt,
          remoteBookClearedAt,
        ]) {
          if (ts > effectiveClearedAt) effectiveClearedAt = ts;
        }
      }
      if (!manualRestore && remoteClearedAt > 0) {
        db.execute(
          'UPDATE chapters SET visited=0 WHERE book=? AND visited>0 AND visited<=?',
          [id, remoteClearedAt],
        );
        if (db.getUpdatedRows() > 0) {
          restoredFields.add('historyTombstones');
          affectedHistoryBookIds.add(id);
        }
      }

      // M6: merge book note (fill empty local note, report conflict otherwise)
      final rawRemoteNote = b['note'];
      if (rawRemoteNote is String && rawRemoteNote.trim().isNotEmpty) {
        final localNote = (rows(
                  'SELECT note FROM book_meta WHERE book=?',
                  [id],
                ).firstOrNull?['note'] as String?) ??
            '';
        if (localNote.trim().isEmpty) {
          db.execute(
            '''INSERT INTO book_meta(book,note) VALUES(?,?)
               ON CONFLICT(book) DO UPDATE SET note=excluded.note''',
            [id, rawRemoteNote],
          );
          restoredFields.add('notes');
        } else if (localNote.trim() != rawRemoteNote.trim()) {
          skippedReasons.add('保留本地备注（远端备注不同）：$title');
        }
      }

      // M6: merge 7-tracker bindings (non-regressive synced, fill unbound)
      final rawTracks = b['tracks'];
      if (rawTracks is Map) {
        for (final entry in rawTracks.entries) {
          final svc = entry.key;
          if (svc is! String || !kTrackerServices.contains(svc)) {
            skippedReasons.add('跳过未知追踪服务：$svc');
            continue;
          }
          final val = entry.value;
          if (val is! Map) continue;
          final remoteMedia = _asPositiveInt(val['media']);
          if (remoteMedia == null) continue;
          final rawProgress = _asDouble(val['syncedProgress']);
          final parsedSynced = _asInt(val['synced']) ?? 0;
          final remoteProgress = (rawProgress != null && rawProgress >= 0)
              ? rawProgress
              : (parsedSynced < 0 ? 0.0 : parsedSynced.toDouble());
          final remoteSynced = remoteProgress.floor().clamp(0, 1 << 30);
          final remoteTitle = val['title'] is String ? val['title'] as String : '';
          final remoteHasMeta = val.containsKey('hasMeta')
              ? val['hasMeta'] == true
              : (val.containsKey('status') ||
                  val.containsKey('score') ||
                  val.containsKey('startDate') ||
                  val.containsKey('finishDate') ||
                  val.containsKey('private'));
          final remoteIsFractional = remoteProgress != remoteSynced.toDouble();
          final localTrack = serviceTrack(id, svc);
          if (localTrack == null) {
            if (svc == 'anilist') {
              db.execute(
                'INSERT OR REPLACE INTO tracks(book,media,synced) VALUES(?,?,?)',
                [id, remoteMedia, remoteSynced],
              );
              if (remoteHasMeta || remoteTitle.isNotEmpty || remoteIsFractional) {
                final meta = <String, dynamic>{
                  if (remoteTitle.isNotEmpty) 'title': remoteTitle,
                  if (remoteIsFractional) 'syncedProgress': remoteProgress,
                  if (remoteHasMeta) ...{
                    if (val.containsKey('status') &&
                        _normalizeOptionalStatus(val['status']).isNotEmpty)
                      'status': _normalizeOptionalStatus(val['status']),
                    if (val.containsKey('score')) 'score': _asScore(val['score']),
                    if (val.containsKey('startDate'))
                      'startDate': _normalizeDate(val['startDate']),
                    if (val.containsKey('finishDate'))
                      'finishDate': _normalizeDate(val['finishDate']),
                    if (val.containsKey('private'))
                      'private': val['private'] == true,
                  },
                };
                setOption('track.anilist.meta.$id', jsonEncode(meta));
              }
            } else {
              final payload = <String, dynamic>{
                'media': remoteMedia,
                'synced': remoteSynced,
                if (svc == 'mangabaka' || remoteIsFractional)
                  'syncedProgress': remoteProgress,
                'title': remoteTitle,
                if (remoteHasMeta) ...{
                  if (val.containsKey('status') &&
                      _normalizeOptionalStatus(val['status']).isNotEmpty)
                    'status': _normalizeOptionalStatus(val['status']),
                  if (val.containsKey('score')) 'score': _asScore(val['score']),
                  if (val.containsKey('startDate'))
                    'startDate': _normalizeDate(val['startDate']),
                  if (val.containsKey('finishDate'))
                    'finishDate': _normalizeDate(val['finishDate']),
                  if (val.containsKey('private'))
                    'private': val['private'] == true,
                },
              };
              setOption('track.$svc.$id', jsonEncode(payload));
            }
            restoredFields.add('tracks');
          } else if (localTrack['media'] == remoteMedia) {
            final localSynced = localTrack['synced'] as int;
            final localProgress = serviceTrackProgress(id, svc);
            final mergedProgress =
                remoteProgress > localProgress ? remoteProgress : localProgress;
            final mergedSynced = max(
              localSynced,
              mergedProgress.floor().clamp(0, 1 << 30),
            );
            final mergedIsFractional =
                mergedProgress != mergedSynced.toDouble();
            final localTitle = localTrack['title'] as String;
            final mergedTitle =
                (localTitle.isEmpty && remoteTitle.isNotEmpty)
                    ? remoteTitle
                    : localTitle;
            final localHasMeta = _hasStoredMeta(id, svc);
            final fillMeta = !localHasMeta && remoteHasMeta;
            final trackChanged = mergedSynced != localSynced ||
                mergedProgress != localProgress ||
                mergedTitle != localTitle ||
                fillMeta;
            if (trackChanged) {
              if (svc == 'anilist') {
                db.execute(
                  'UPDATE tracks SET synced=? WHERE book=? AND media=?',
                  [mergedSynced, id, remoteMedia],
                );
                if (fillMeta) {
                  setOption(
                    'track.anilist.meta.$id',
                    jsonEncode({
                      'title': mergedTitle,
                      if (mergedIsFractional) 'syncedProgress': mergedProgress,
                      if (val.containsKey('status') &&
                          _normalizeOptionalStatus(val['status']).isNotEmpty)
                        'status': _normalizeOptionalStatus(val['status']),
                      if (val.containsKey('score'))
                        'score': _asScore(val['score']),
                      if (val.containsKey('startDate'))
                        'startDate': _normalizeDate(val['startDate']),
                      if (val.containsKey('finishDate'))
                        'finishDate': _normalizeDate(val['finishDate']),
                      if (val.containsKey('private'))
                        'private': val['private'] == true,
                    }),
                  );
                } else if (mergedTitle != localTitle || mergedIsFractional) {
                  final meta = _readJsonOption('track.anilist.meta.$id');
                  if (mergedTitle.isNotEmpty) meta['title'] = mergedTitle;
                  if (mergedIsFractional) {
                    meta['syncedProgress'] = mergedProgress;
                  }
                  setOption('track.anilist.meta.$id', jsonEncode(meta));
                }
              } else {
                final prevRaw = _readJsonOption('track.$svc.$id');
                final payload = <String, dynamic>{
                  'media': remoteMedia,
                  'synced': mergedSynced,
                  if (svc == 'mangabaka' || mergedIsFractional)
                    'syncedProgress': mergedProgress,
                  'title': mergedTitle,
                };
                if (fillMeta) {
                  if (val.containsKey('status') &&
                      _normalizeOptionalStatus(val['status']).isNotEmpty) {
                    payload['status'] = _normalizeOptionalStatus(val['status']);
                  }
                  if (val.containsKey('score')) {
                    payload['score'] = _asScore(val['score']);
                  }
                  if (val.containsKey('startDate')) {
                    payload['startDate'] = _normalizeDate(val['startDate']);
                  }
                  if (val.containsKey('finishDate')) {
                    payload['finishDate'] = _normalizeDate(val['finishDate']);
                  }
                  if (val.containsKey('private')) {
                    payload['private'] = val['private'] == true;
                  }
                } else if (localHasMeta) {
                  if (prevRaw.containsKey('status')) {
                    payload['status'] = prevRaw['status'];
                  }
                  if (prevRaw.containsKey('score')) {
                    payload['score'] = prevRaw['score'];
                  }
                  if (prevRaw.containsKey('startDate')) {
                    payload['startDate'] = prevRaw['startDate'];
                  }
                  if (prevRaw.containsKey('finishDate')) {
                    payload['finishDate'] = prevRaw['finishDate'];
                  }
                  if (prevRaw.containsKey('private')) {
                    payload['private'] = prevRaw['private'];
                  }
                }
                setOption('track.$svc.$id', jsonEncode(payload));
              }
              restoredFields.add('tracks');
            }
          } else {
            skippedReasons.add(
                '保留本地 ${trackerLabel(svc)} 绑定（远端编号 $remoteMedia 不同）：$title');
          }
        }
      }

      for (final c in (b['chapters'] as List).cast<JsonMap>()) {
        if ((c['page'] as int) < 1 ||
            (c['total'] as int) < 0 ||
            (c['visited'] as int) < 0 ||
            ![0, 1].contains(c['finished']) ||
            ![0, 1].contains(c['bookmark'])) {
          throw const FormatException('阅读记录无效');
        }
        final chUrl = c['url'] as String;
        final chName = c['name'] as String;
        final chOrdinal = c['ordinal'] as int;
        final chAdded = c['added'] as int;
        final chPage = c['page'] as int;
        final chTotal = c['total'] as int;
        final rawRemoteVisited = c['visited'] as int;
        final remoteFinished = c['finished'] as int;
        final remoteBookmark = c['bookmark'] as int;
        final mark = (c['marked'] as int?) ?? 0;
        final hasExplicitActive = c.containsKey('active');
        final remoteActive = hasExplicitActive
            ? (c['active'] == 0 || c['active'] == false ? 0 : 1)
            : 1;
        final parsedStatusUpdated =
            _asInt(c['statusUpdated'] ?? c['status_updated']) ?? 0;
        final remoteStatusUpdated =
            parsedStatusUpdated > 0 ? parsedStatusUpdated : 0;
        final parsedHistoryCleared =
            _asInt(c['historyCleared'] ?? c['history_cleared']) ?? 0;
        final remoteChapterClearedAt =
            parsedHistoryCleared > 0 ? parsedHistoryCleared : 0;

        final localCh = rows(
          '''SELECT c.id, c.added, c.active, c.page, c.total, c.visited, c.finished, c.bookmark,
             coalesce(m.marked, 0) marked, coalesce(m.status_updated, 0) status_updated,
             coalesce(m.history_cleared, 0) history_cleared
             FROM chapters c LEFT JOIN chapter_meta m ON m.chapter=c.id
             WHERE c.book=? AND c.url=?''',
          [id, chUrl],
        ).firstOrNull;
        final localChapterClearedAt =
            (localCh?['history_cleared'] as int?) ?? 0;
        var chapterEffectiveClearedAt = effectiveClearedAt;
        if (!manualRestore) {
          if (remoteChapterClearedAt > chapterEffectiveClearedAt) {
            chapterEffectiveClearedAt = remoteChapterClearedAt;
          }
          if (localChapterClearedAt > chapterEffectiveClearedAt) {
            chapterEffectiveClearedAt = localChapterClearedAt;
          }
        }
        final nextHistoryCleared =
            max(localChapterClearedAt, remoteChapterClearedAt);

        final effectiveRemoteVisited = (!manualRestore &&
                rawRemoteVisited > 0 &&
                rawRemoteVisited <= chapterEffectiveClearedAt)
            ? 0
            : rawRemoteVisited;

        final int ch;
        if (localCh == null) {
          db.execute(
            '''INSERT INTO chapters(book,url,name,ordinal,added,active,page,total,visited,finished,bookmark)
               VALUES(?,?,?,?,?,?,?,?,?,?,?)''',
            [
              id,
              chUrl,
              chName,
              chOrdinal,
              chAdded,
              remoteActive,
              chPage,
              chTotal,
              effectiveRemoteVisited,
              remoteFinished,
              remoteBookmark,
            ],
          );
          ch = db.lastInsertRowId;
          restoredFields.add('chapters');
          if (effectiveRemoteVisited > 0 || remoteFinished == 1) {
            restoredFields.add('progress');
          }
          if (remoteBookmark == 1) {
            restoredFields.add('bookmarks');
          }
          if (hasExplicitActive && remoteActive == 0) {
            restoredFields.add('activeState');
          }
          db.execute(
            '''INSERT INTO chapter_meta(chapter,number,marked,status_updated,history_cleared)
               VALUES(?,?,?,?,?)
               ON CONFLICT(chapter) DO UPDATE SET
                 marked=max(marked,excluded.marked),
                 number=coalesce(number,excluded.number),
                 status_updated=max(status_updated,excluded.status_updated),
                 history_cleared=max(history_cleared,excluded.history_cleared)''',
            [
              ch,
              c['number'] as num?,
              mark,
              remoteStatusUpdated,
              remoteChapterClearedAt,
            ],
          );
        } else {
          ch = localCh['id'] as int;
          var localVisited = (localCh['visited'] as int?) ?? 0;
          if (!manualRestore &&
              localVisited > 0 &&
              localVisited <= chapterEffectiveClearedAt) {
            db.execute('UPDATE chapters SET visited=0 WHERE id=?', [ch]);
            localVisited = 0;
            restoredFields.add('historyTombstones');
            affectedHistoryBookIds.add(id);
          }
          final localFinished = (localCh['finished'] as int?) ?? 0;
          final localStatusUpdated = (localCh['status_updated'] as int?) ?? 0;
          final localActive = (localCh['active'] as int?) ?? 1;
          final localAdded = (localCh['added'] as int?) ?? 0;
          final localBookmark = (localCh['bookmark'] as int?) ?? 0;
          final localMarked = (localCh['marked'] as int?) ?? 0;

          // A1: progress update only when effectiveRemoteVisited > localVisited
          if (effectiveRemoteVisited > localVisited) {
            db.execute(
              'UPDATE chapters SET page=?, total=?, visited=? WHERE id=?',
              [chPage, chTotal, effectiveRemoteVisited, ch],
            );
            restoredFields.add('progress');
          }

          // A2: bidirectional read/unread convergence independent of visited
          int nextFinished = localFinished;
          int nextStatusUpdated = localStatusUpdated;
          if (remoteStatusUpdated > localStatusUpdated) {
            nextFinished = remoteFinished;
            nextStatusUpdated = remoteStatusUpdated;
          } else if (remoteStatusUpdated == 0 && localStatusUpdated == 0) {
            nextFinished =
                (localFinished == 1 || remoteFinished == 1) ? 1 : 0;
          }
          if (nextFinished != localFinished) {
            db.execute(
              'UPDATE chapters SET finished=? WHERE id=?',
              [nextFinished, ch],
            );
            restoredFields.add('progress');
          }

          // A8: preserve/update chapter active state
          if (hasExplicitActive && remoteActive != localActive) {
            final shouldUpdateActive = chAdded > localAdded ||
                effectiveRemoteVisited > localVisited ||
                remoteStatusUpdated > localStatusUpdated ||
                (remoteActive == 0 && chAdded >= localAdded);
            if (shouldUpdateActive) {
              db.execute(
                'UPDATE chapters SET active=? WHERE id=?',
                [remoteActive, ch],
              );
              restoredFields.add('activeState');
            }
          }

          // Bookmark convergence
          if (mark > localMarked ||
              (mark == 0 && remoteBookmark == 1 && localMarked == 0)) {
            if (remoteBookmark != localBookmark) {
              db.execute(
                'UPDATE chapters SET bookmark=? WHERE id=?',
                [remoteBookmark, ch],
              );
              restoredFields.add('bookmarks');
            }
          }

          db.execute(
            '''INSERT INTO chapter_meta(chapter,number,marked,status_updated,history_cleared)
               VALUES(?,?,?,?,?)
               ON CONFLICT(chapter) DO UPDATE SET
                 marked=max(marked,excluded.marked),
                 number=coalesce(number,excluded.number),
                 status_updated=max(status_updated,excluded.status_updated),
                 history_cleared=max(history_cleared,excluded.history_cleared)''',
            [
              ch,
              c['number'] as num?,
              mark,
              nextStatusUpdated,
              nextHistoryCleared,
            ],
          );
        }
      }
    }
    if (nativeHistoryPurgeTargets != null &&
        affectedHistoryBookIds.isNotEmpty) {
      for (final bId in affectedHistoryBookIds) {
        final remaining = rows(
          'SELECT 1 FROM chapters WHERE book=? AND visited>0 LIMIT 1',
          [bId],
        );
        if (remaining.isEmpty) {
          nativeHistoryPurgeTargets.add('native-$bId');
        }
      }
    }
    return MergeReport(
      added: added,
      updated: updated,
      skipped: skipped,
      restoredFavorites: restoredFavorites,
      skippedReasons: skippedReasons,
      restoredFields: restoredFields.toList(),
    );
  }

  int pruneAutoBackups({int? keep}) {
    final limit = (keep ?? (int.tryParse(option('backup.keep', '10')) ?? 10))
        .clamp(1, 500);
    final dir = Directory(p.join(home.path, 'backups'));
    if (!dir.existsSync()) return 0;
    final pattern = RegExp(r'^auto-online-\d{16}\.json$');
    final entries = dir
        .listSync(followLinks: false)
        .whereType<File>()
        .where((f) => pattern.hasMatch(p.basename(f.path)))
        .toList()
      ..sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    if (entries.length <= limit) return 0;
    var deleted = 0;
    for (final file in entries.skip(limit)) {
      try {
        file.deleteSync();
        deleted++;
      } catch (_) {}
    }
    return deleted;
  }

  Future<File> backup({DateTime Function()? now, bool prune = false}) async {
    final dir =
        await Directory(p.join(home.path, 'backups')).create(recursive: true);
    final stamp = _clockNow(now).microsecondsSinceEpoch;
    // Older online-* files may be manual backups. Never prune them.
    final prefix = prune ? 'auto-online' : 'online';
    final file = File(p.join(dir.path, '$prefix-$stamp.json'));
    final tmp = await File('${file.path}.tmp')
        .writeAsString(
            jsonEncode(snapshot(includeHidden: hiddenCategoriesUnlocked)),
            flush: true);
    final result = await tmp.rename(file.path);
    if (prune) pruneAutoBackups();
    return result;
  }

  static String sanitizeDavFolder(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.contains('?') ||
        trimmed.contains('#') ||
        trimmed.contains('://') ||
        trimmed.contains(':') ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
      throw const FormatException('数据文件夹只能填写安全的相对路径，不能包含查询参数、冒号或控制字符');
    }
    final normalized = <String>[];
    for (final segment in trimmed.split(RegExp(r'[/\\]+'))) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        throw const FormatException('数据文件夹不能包含 ".."，以防越出根目录');
      }
      normalized.add(segment);
    }
    return normalized.join('/');
  }

  String get davFolder => option('dav.folder');

  void setDavFolder(String folder) {
    setOption('dav.folder', sanitizeDavFolder(folder));
    _changed();
  }

  bool get showDavProgress => option('dav.showProgress', '1') != '0';

  void setShowDavProgress(bool value) {
    setOption('dav.showProgress', value ? '1' : '0');
    _changed();
  }

  Uri resolveDavFolderUri({String? baseUrl, String? folder}) {
    final base = checkedEndpoint(baseUrl ?? option('dav'));
    if (base.hasQuery || base.hasFragment) {
      throw const FormatException('请填写现有 WebDAV 文件夹');
    }
    final cleanFolder = sanitizeDavFolder(folder ?? option('dav.folder'));
    final baseSegments = base.pathSegments.where((s) => s.isNotEmpty).toList();
    final folderSegments =
        cleanFolder.isEmpty ? const <String>[] : cleanFolder.split('/');
    final merged = [...baseSegments, ...folderSegments];
    return base.replace(
      pathSegments: merged.isEmpty ? const [''] : [...merged, ''],
    );
  }

  Uri _davFileUri(String fileName, {String? baseUrl, String? folder}) {
    final dir = resolveDavFolderUri(baseUrl: baseUrl, folder: folder);
    final segments = dir.pathSegments.where((s) => s.isNotEmpty).toList();
    return dir.replace(pathSegments: [...segments, fileName]);
  }

  Future<int> syncDav({
    DateTime Function()? now,
    void Function(double progress, String stage)? onProgress,
    bool forceOverwrite = false,
    bool restoreOnly = false,
  }) =>
      _syncLock.synchronized(() async {
        final clockNow = _clockNow(now);
        final nowUs = clockNow.microsecondsSinceEpoch;
        setOption('lastDavAttempt', clockNow.toString());
        try {
          if (restoreOnly && forceOverwrite) throw ArgumentError('不能同时恢复和覆盖远端');
          final uri = _davFileUri('yomihime-embedded.json');
          final user = option('davUser');
          final headers = <String, String>{
            if (user.isNotEmpty)
              'Authorization':
                  'Basic ${base64Encode(utf8.encode("$user:${secret('dav')}"))}'
          };
          onProgress?.call(0.1, 'backing up');
          await backup(now: () => clockNow, prune: true);
          onProgress?.call(0.3, 'downloading');
          final Reply remote;
          try {
            remote =
                await exchange(uri, headers: headers, limit: 48 * 1024 * 1024);
          } on TimeoutException {
            throw StateError('WebDAV 读取超时，请稍后重试');
          }
          int count = 0;
          final preserve = <(String, String)>{};
          JsonMap? pending;
          var clockSkew = false;
          if (remote.status == 200) {
            final tag = remote.etag?.trim();
            if (!restoreOnly &&
                (tag == null ||
                    !RegExp(r'^"[^"\x00-\x20\x7f]*"$').hasMatch(tag))) {
              throw StateError('WebDAV 未返回强 ETag，已停止以保护远端文件');
            }
            if (!restoreOnly) headers['If-Match'] = tag!;
            onProgress?.call(0.6, 'merging');
            if (!forceOverwrite) {
              final dynamic decoded;
              try {
                decoded = jsonDecode(utf8.decode(remote.bytes));
              } catch (_) {
                throw const FormatException('远端同步文件格式无效');
              }
              if (decoded is! JsonMap ||
                  decoded['format'] != 'yomihime/1' ||
                  decoded['books'] is! List) {
                throw const FormatException('未知的同步文件');
              }
              final data = decoded;
              final skewLimit =
                  nowUs + const Duration(minutes: 5).inMicroseconds;
              if (data['books'] is List) {
                for (final b in (data['books'] as List).whereType<JsonMap>()) {
                  for (final c in (b['chapters'] as List? ?? const [])
                      .whereType<JsonMap>()) {
                    final v = c['visited'];
                    if (v is int && v > skewLimit) {
                      clockSkew = true;
                      break;
                    }
                  }
                  if (clockSkew) break;
                }
              }
              pending = data;
              for (final entry in data['books'] as List) {
                if (entry is! JsonMap ||
                    entry['source'] is! String ||
                    entry['url'] is! String) {
                  throw const FormatException('未知的同步文件');
                }
                preserve.add((entry['source'] as String, entry['url'] as String));
              }
            }
          } else if (remote.status == 404) {
            headers['If-None-Match'] = '*';
            onProgress?.call(0.6, 'merging');
          } else if (remote.status == 401) {
            throw StateError('WebDAV 身份验证失败（HTTP 401），请检查用户名和密码');
          } else if (remote.status == 403 || remote.status == 405) {
            throw StateError('WebDAV 服务器拒绝访问或为只读（HTTP ${remote.status}）');
          } else {
            throw StateError('读取同步文件失败 HTTP ${remote.status}');
          }
          if (_disposed) return 0;
          if (restoreOnly) {
            if (pending == null) throw StateError('远端没有可恢复的同步文件');
            count = merge(pending);
            setOption('lastDavError', '');
            onProgress?.call(1.0, 'done');
            return count;
          }
          onProgress?.call(0.85, 'uploading');
          final outgoing = pending == null
              ? snapshot(includeHidden: hiddenCategoriesUnlocked)
              : _previewMerge(pending, preserve);
          final payload = utf8.encode(jsonEncode(outgoing));
          if (payload.length > 48 * 1024 * 1024) {
            throw StateError('同步文件超过 48 MiB');
          }
          final Reply put;
          try {
            put = await exchange(uri,
                method: 'PUT',
                headers: {...headers, 'Content-Type': 'application/json'},
                body: payload);
          } on TimeoutException {
            throw StateError('WebDAV 上传超时，已回滚本次合并');
          }
          if (_disposed) return 0;
          if (put.status == 412) {
            throw StateError('其他设备已更新远端文件（HTTP 412），已回滚本次合并，请重新同步');
          }
          if (put.status == 401) {
            throw StateError('WebDAV 身份验证失败（HTTP 401），请检查用户名和密码');
          }
          if (put.status == 403 || put.status == 405) {
            throw StateError('WebDAV 服务器拒绝写入或为只读（HTTP ${put.status}），已回滚本次合并');
          }
          if (put.status < 200 || put.status >= 300) {
            throw StateError('上传同步文件失败 HTTP ${put.status}');
          }
          if (pending != null) count = merge(pending);
          setOption('lastDav', clockNow.toString());
          setOption('lastDavError', '');
          setOption(
              'lastDavSkew', clockSkew ? '检测到远端时间戳超前本机超过 5 分钟，请检查设备时钟' : '');
          _changed();
          onProgress?.call(1.0, 'done');
          return count;
        } catch (e) {
          if (!_disposed) {
            setOption('lastDavError', e.toString());
            _changed();
          }
          rethrow;
        }
      });

  ({Uri uri, Map<String, String> headers}) _legacyDavTarget() {
    final uri = _davFileUri('yomihime_sync.tachibk');
    final user = option('davUser');
    final headers = <String, String>{
      if (user.isNotEmpty)
        'Authorization':
            'Basic ${base64Encode(utf8.encode("$user:${secret('dav')}"))}',
    };
    return (uri: uri, headers: headers);
  }

  Future<JsonMap?> detectLegacyDavSync() async {
    final target = _legacyDavTarget();
    Future<({int status, String? etag, int? size, String? lastModified})>
        probe(String method) async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        Future<({int status, String? etag, int? size, String? lastModified})>
            send() async {
          final req = await client.openUrl(
              method, checkedEndpoint(target.uri.toString()));
          req.followRedirects = false;
          target.headers.forEach((k, v) => req.headers.set(k, v));
          final res = await req.close();
          int? bodySize;
          if (method == 'GET') {
            var total = 0;
            await for (final chunk in res) {
              total += chunk.length;
              if (total > 48 * 1024 * 1024) {
                throw const FormatException('响应超出容量限制');
              }
            }
            bodySize = total;
          } else {
            await res.drain<void>();
          }
          final cl = res.contentLength >= 0
              ? res.contentLength
              : int.tryParse(res.headers.value('content-length') ?? '');
          return (
            status: res.statusCode,
            etag: res.headers.value('etag')?.trim(),
            size: cl ?? bodySize,
            lastModified: res.headers.value('last-modified')?.trim(),
          );
        }

        return await send().timeout(const Duration(seconds: 90));
      } finally {
        client.close(force: true);
      }
    }

    ({int status, String? etag, int? size, String? lastModified}) res;
    try {
      res = await probe('HEAD');
      if (res.status == 405 || res.status == 501) {
        res = await probe('GET');
      }
    } on TimeoutException {
      throw StateError('WebDAV 检测超时，请稍后重试');
    }
    if (res.status == 404) return null;
    if (res.status == 401) {
      throw StateError('WebDAV 身份验证失败（HTTP 401），请检查用户名和密码');
    }
    if (res.status == 403) {
      throw StateError('WebDAV 服务器拒绝访问（HTTP 403）');
    }
    if (res.status < 200 || res.status >= 300) {
      throw StateError('检测旧版 WebDAV 同步文件失败 HTTP ${res.status}');
    }
    return {
      'url': target.uri.toString(),
      'etag': res.etag,
      'size': res.size,
      'lastModified': res.lastModified,
    };
  }

  Future<Reply> _downloadLegacyDavBytes() async {
    final target = _legacyDavTarget();
    final Reply remote;
    try {
      remote = await exchange(
        target.uri,
        headers: target.headers,
        limit: 48 * 1024 * 1024,
      );
    } on TimeoutException {
      throw StateError('WebDAV 读取超时，请稍后重试');
    }
    if (remote.status == 404) {
      throw StateError('未找到旧版 WebDAV 同步文件 yomihime_sync.tachibk');
    }
    if (remote.status == 401) {
      throw StateError('WebDAV 身份验证失败（HTTP 401），请检查用户名和密码');
    }
    if (remote.status == 403 || remote.status == 405) {
      throw StateError('WebDAV 服务器拒绝访问（HTTP ${remote.status}）');
    }
    if (remote.status != 200) {
      throw StateError('读取旧版 WebDAV 同步文件失败 HTTP ${remote.status}');
    }
    return remote;
  }

  Future<({Reply reply, JsonMap data, File snapshotFile, String sha256})>
      _downloadAndReadLegacyDavSnapshot() async {
    final remote = await _downloadLegacyDavBytes();
    await _backupTmpDir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final nonce = Random().nextInt(1 << 20);
    final tmp = File(
      p.join(_backupTmpDir.path, 'legacy_dav_plan_${stamp}_$nonce.tachibk'),
    );
    try {
      await tmp.writeAsBytes(remote.bytes, flush: true);
      final hash = sha256.convert(remote.bytes).toString();
      final data = await host.readBackup(tmp.path);
      final total = data['total'];
      final rawBooks = data['books'];
      if (total is! int || total < 0 || rawBooks is! List) {
        throw const FormatException('备份数据格式无效');
      }
      return (reply: remote, data: data, snapshotFile: tmp, sha256: hash);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<JsonMap> previewLegacyDavMigration() async {
    final fetched = await _downloadAndReadLegacyDavSnapshot();
    final preview = _previewBackupData(fetched.data, sha256Hex: fetched.sha256);
    final etag = fetched.reply.etag?.trim();
    final plan = BackupImportPlan(
      originalPath: 'webdav:yomihime_sync.tachibk',
      snapshotFile: fetched.snapshotFile,
      sha256: fetched.sha256,
      etag: etag,
      preview: preview,
      isLegacyDav: true,
    );
    return {
      ...preview,
      'etag': etag,
      'sha256': fetched.sha256,
      'backupFile': 'yomihime_sync.tachibk',
      'plan': plan,
    };
  }

  Future<JsonMap> migrateLegacyDavSync({
    required bool confirmed,
    BackupImportPlan? plan,
    bool mergeExisting = false,
    bool importNotes = true,
    bool importTracks = true,
  }) =>
      _syncLock.synchronized(() async {
        if (!confirmed) {
          throw StateError('请先确认迁移');
        }
        if (plan != null) {
          if (!await plan.snapshotFile.exists()) {
            throw StateError('预览快照已失效，请重新预览后再迁移');
          }
          final snapHash = await _sha256File(plan.snapshotFile);
          if (snapHash != plan.sha256) {
            throw StateError('预览快照校验失败（SHA-256 不匹配），请重新预览后再迁移');
          }
          final remote = await _downloadLegacyDavBytes();
          final remoteEtag = remote.etag?.trim();
          if (plan.etag != null &&
              plan.etag!.isNotEmpty &&
              remoteEtag != null &&
              remoteEtag.isNotEmpty &&
              remoteEtag != plan.etag) {
            throw StateError(
                '远端 yomihime_sync.tachibk 在预览后已发生变化（ETag 不匹配），请重新预览后再迁移');
          }
          final remoteHash = sha256.convert(remote.bytes).toString();
          if (remoteHash != plan.sha256) {
            throw StateError(
                '远端 yomihime_sync.tachibk 在预览后已发生变化（SHA-256 不匹配），请重新预览后再迁移');
          }
          final result = await commitBackupImportPlan(
            plan,
            mergeExisting: mergeExisting,
            importNotes: importNotes,
            importTracks: importTracks,
            verifyOriginalUnchanged: false,
          );
          return {
            ...result,
            'etag': remoteEtag ?? plan.etag,
            'sha256': plan.sha256,
            'backupFile': 'yomihime_sync.tachibk',
          };
        }
        final fetched = await _downloadAndReadLegacyDavSnapshot();
        final tempPlan = BackupImportPlan(
          originalPath: 'webdav:yomihime_sync.tachibk',
          snapshotFile: fetched.snapshotFile,
          sha256: fetched.sha256,
          etag: fetched.reply.etag?.trim(),
          preview: _previewBackupData(fetched.data, sha256Hex: fetched.sha256),
          isLegacyDav: true,
        );
        try {
          final result = await commitBackupImportPlan(
            tempPlan,
            mergeExisting: mergeExisting,
            importNotes: importNotes,
            importTracks: importTracks,
            verifyOriginalUnchanged: false,
          );
          return {
            ...result,
            'etag': fetched.reply.etag?.trim(),
            'sha256': fetched.sha256,
            'backupFile': 'yomihime_sync.tachibk',
          };
        } finally {
          await tempPlan.dispose();
        }
      });

  Future<JsonMap> _ani(String query, JsonMap variables) async {
    final token = secret('ani');
    if (token.isEmpty) throw StateError('请先在更多中配置 AniList 访问令牌');
    final Reply r;
    try {
      r = await exchange(Uri.parse('https://graphql.anilist.co/'),
          method: 'POST',
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json'
          },
          body: utf8
              .encode(jsonEncode({'query': query, 'variables': variables})));
    } on TimeoutException {
      throw StateError('AniList 请求超时，进度未同步，请稍后重试');
    }
    if (r.status == 401) {
      throw StateError('AniList 访问令牌无效或已过期（HTTP 401），请重新配置');
    }
    if (r.status == 429) {
      final retry = r.retryAfter?.trim();
      final wait = (retry != null && retry.isNotEmpty) ? '（建议等待 $retry 秒）' : '';
      throw StateError('AniList 请求过于频繁（HTTP 429）$wait，请稍后再试');
    }
    if (r.status == 404) {
      throw StateError('AniList 未找到对应漫画（HTTP 404），请检查漫画编号');
    }
    if (r.status != 200) throw StateError('AniList 请求失败 HTTP ${r.status}');
    final dynamic data;
    try {
      data = jsonDecode(utf8.decode(r.bytes));
    } catch (_) {
      throw StateError('AniList 返回的数据格式无效');
    }
    if (data is! Map) throw StateError('AniList 返回的数据格式无效');
    if (data['errors'] != null) {
      throw StateError('AniList 未接受请求，请检查漫画编号和令牌');
    }
    final payload = data['data'];
    if (payload is! JsonMap) throw StateError('AniList 返回的数据格式无效');
    return payload;
  }

  Future<List<JsonMap>> findMedia(String name) async {
    final data = await _ani(
        r'query ($q:String){Page(page:1,perPage:15){media(search:$q,type:MANGA){id title{native romaji}}}}',
        {'q': name});
    final page = data['Page'];
    if (page is! Map || page['media'] is! List) {
      throw StateError('AniList 搜索结果格式无效');
    }
    return (page['media'] as List).cast<JsonMap>();
  }

  JsonMap? track(int id) =>
      rows('SELECT * FROM tracks WHERE book=?', [id]).firstOrNull;
  void bindTrack(int id, int? media) => _transaction(() {
        if (media == null) {
          db.execute('DELETE FROM tracks WHERE book=?', [id]);
          db.execute('DELETE FROM options WHERE key=?', ['track.anilist.meta.$id']);
        } else {
          if (media <= 0) throw const FormatException('漫画编号必须为正数');
          final existing = track(id);
          if (existing != null && existing['media'] == media) return;
          db.execute('INSERT OR REPLACE INTO tracks(book,media) VALUES(?,?)',
              [id, media]);
          db.execute('DELETE FROM options WHERE key=?', ['track.anilist.meta.$id']);
        }
      });
  int completed(int id) => rows(
      '''SELECT coalesce(max(CAST(number AS INTEGER)),0) n FROM chapters c
    JOIN chapter_meta m ON c.id=m.chapter WHERE c.book=? AND finished=1 AND m.number IS NOT NULL AND m.number>=1''',
      [id]).single['n'] as int;
  Future<int> pushTrack(int id, {int? progress}) =>
      _syncLock.synchronized(() async {
        final binding = track(id);
        if (binding == null) throw StateError('尚未绑定');
        final media = binding['media'], target = progress ?? completed(id);
        if (target < 1 && progress == null) {
          throw StateError('未找到读完的章节编号，请手动指定进度');
        }
        final hasMeta = _hasStoredMeta(id, 'anilist');
        final meta = serviceTrack(id, 'anilist')!;
        final existing = await _ani(
            r'query ($id:Int){Media(id:$id,type:MANGA){mediaListEntry{progress}}}',
            {'id': media});
        final mediaNode = existing['Media'];
        if (mediaNode is! Map) {
          throw StateError('AniList 未找到已绑定的漫画，请重新绑定');
        }
        final current = mediaNode['mediaListEntry']?['progress'] ?? 0;
        if (current is! int) throw StateError('AniList 返回的进度无效');
        var actual = current;
        if (actual < target || hasMeta) {
          final desired = actual < target ? target : actual;
          if (track(id)?['media'] != media) throw StateError('追踪绑定已变更');
          final JsonMap result;
          if (!hasMeta) {
            result = await _ani(
                r'mutation ($id:Int,$p:Int){SaveMediaListEntry(mediaId:$id,progress:$p){progress}}',
                {'id': media, 'p': desired});
          } else {
            final rawMeta = _readJsonOption('track.anilist.meta.$id');
            final storedStatus = rawMeta.containsKey('status')
                ? _normalizeOptionalStatus(rawMeta['status'])
                : '';
            final hasStatus = storedStatus.isNotEmpty;
            final hasScore = rawMeta.containsKey('score');
            final hasPrivate = rawMeta.containsKey('private');
            final startFuzzy = rawMeta.containsKey('startDate')
                ? _parseFuzzyDate(meta['startDate'] as String)
                : null;
            final finishFuzzy = rawMeta.containsKey('finishDate')
                ? _parseFuzzyDate(meta['finishDate'] as String)
                : null;
            final vars = <String, dynamic>{
              'id': media,
              'p': desired,
              if (hasStatus) 'status': _toAniListStatus(storedStatus),
              if (hasScore) 'score': meta['score'] as double,
              if (hasPrivate) 'private': meta['private'] as bool,
              if (startFuzzy != null) 'startedAt': startFuzzy,
              if (finishFuzzy != null) 'completedAt': finishFuzzy,
            };
            final mutation = StringBuffer(r'mutation ($id:Int,$p:Int');
            if (hasStatus) mutation.write(r',$status:MediaListStatus');
            if (hasScore) mutation.write(r',$score:Float');
            if (hasPrivate) mutation.write(r',$private:Boolean');
            if (startFuzzy != null) {
              mutation.write(r',$startedAt:FuzzyDateInput');
            }
            if (finishFuzzy != null) {
              mutation.write(r',$completedAt:FuzzyDateInput');
            }
            mutation.write(r'){SaveMediaListEntry(mediaId:$id,progress:$p');
            if (hasStatus) mutation.write(r',status:$status');
            if (hasScore) mutation.write(r',score:$score');
            if (hasPrivate) mutation.write(r',private:$private');
            if (startFuzzy != null) mutation.write(r',startedAt:$startedAt');
            if (finishFuzzy != null) {
              mutation.write(r',completedAt:$completedAt');
            }
            mutation.write('){progress}}');
            result = await _ani(mutation.toString(), vars);
          }
          final saved = result['SaveMediaListEntry']?['progress'];
          if (saved is! int) throw StateError('AniList 返回的进度无效');
          actual = saved >= actual ? saved : actual;
        }
        if (_disposed) return actual;
        db.execute('UPDATE tracks SET synced=? WHERE book=? AND media=?',
            [actual, id, media]);
        _changed();
        return actual;
      });

  Future<Reply> _trackerSend(
    String service,
    Uri uri, {
    String method = 'GET',
    Map<String, String> headers = const {},
    List<int>? body,
    bool allow404 = false,
  }) async {
    final label = trackerLabel(service);
    final Reply r;
    try {
      r = await exchange(uri, method: method, headers: headers, body: body);
    } on TimeoutException {
      throw StateError('$label 请求超时，进度未同步，请稍后重试');
    }
    if (r.status == 401) {
      throw StateError('$label 访问令牌无效或已过期（HTTP 401），请重新配置');
    }
    if (r.status == 403) {
      throw StateError('$label 拒绝访问（HTTP 403），请检查令牌权限');
    }
    if (r.status == 429) {
      final retry = r.retryAfter?.trim();
      final wait = (retry != null && retry.isNotEmpty) ? '（建议等待 $retry 秒）' : '';
      throw StateError('$label 请求过于频繁（HTTP 429）$wait，请稍后再试');
    }
    if (r.status == 404) {
      if (allow404) return r;
      throw StateError('$label 未找到对应漫画（HTTP 404），请检查漫画编号');
    }
    if (r.status < 200 || r.status >= 300) {
      throw StateError('$label 请求失败 HTTP ${r.status}');
    }
    return r;
  }

  dynamic _decodeTrackerJson(Reply r, String service) {
    final label = trackerLabel(service);
    try {
      return jsonDecode(utf8.decode(r.bytes));
    } catch (_) {
      throw StateError('$label 返回的数据格式无效');
    }
  }

  Future<List<JsonMap>> searchTracker(String service, String query) async {
    _validateTrackerService(service);
    final q = query.trim();
    if (q.isEmpty) return const [];
    if (service == 'anilist') {
      final items = await findMedia(q);
      return [
        for (final m in items)
          if (_asPositiveInt(m['id']) != null)
            {
              'id': _asPositiveInt(m['id'])!,
              'title': _pickAniTitle(m['title']),
              'chapters': _asPositiveInt(m['chapters']),
            }
      ];
    }
    final token = secret('tracker.$service');
    switch (service) {
      case 'bangumi':
        final r = await _trackerSend(
          service,
          Uri.parse('https://api.bgm.tv/v0/search/subjects'),
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'User-Agent': 'Yomihime',
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
          body: utf8.encode(jsonEncode({
            'keyword': q,
            'filter': {
              'type': [1]
            },
          })),
        );
        final data = _decodeTrackerJson(r, service);
        if (data is! Map || data['data'] is! List) {
          throw StateError('Bangumi 搜索结果格式无效');
        }
        return [
          for (final item in (data['data'] as List).whereType<Map>())
            if (_asPositiveInt(item['id']) != null)
              {
                'id': _asPositiveInt(item['id'])!,
                'title': ((item['name_cn'] as String?)?.trim().isNotEmpty == true
                        ? (item['name_cn'] as String).trim()
                        : (item['name'] as String?)?.trim() ?? ''),
                'chapters': _asPositiveInt(
                    item['total_episodes'] ?? item['chapters'] ?? item['eps']),
              }
        ];
      case 'mal':
        final clientId = secret('tracker.mal.client_id');
        final r = await _trackerSend(
          service,
          Uri.https('api.myanimelist.net', '/v2/manga', {
            'q': q,
            'limit': '10',
            'fields': 'num_chapters',
          }),
          headers: {
            if (token.isNotEmpty)
              'Authorization': 'Bearer $token'
            else if (clientId.isNotEmpty)
              'X-MAL-CLIENT-ID': clientId,
          },
        );
        final data = _decodeTrackerJson(r, service);
        if (data is! Map || data['data'] is! List) {
          throw StateError('MyAnimeList 搜索结果格式无效');
        }
        return [
          for (final item in (data['data'] as List).whereType<Map>())
            if (item['node'] is Map &&
                _asPositiveInt((item['node'] as Map)['id']) != null)
              {
                'id': _asPositiveInt((item['node'] as Map)['id'])!,
                'title': ((item['node'] as Map)['title'] as String?)?.trim() ?? '',
                'chapters':
                    _asPositiveInt((item['node'] as Map)['num_chapters']),
              }
        ];
      case 'kitsu':
        final r = await _trackerSend(
          service,
          Uri.https('kitsu.io', '/api/edge/manga', {
            'filter[text]': q,
            'page[limit]': '10',
          }),
          headers: {
            'Accept': 'application/vnd.api+json',
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
        );
        final data = _decodeTrackerJson(r, service);
        if (data is! Map || data['data'] is! List) {
          throw StateError('Kitsu 搜索结果格式无效');
        }
        return [
          for (final item in (data['data'] as List).whereType<Map>())
            if (_asPositiveInt(item['id']) != null)
              () {
                final attrs = item['attributes'] is Map
                    ? item['attributes'] as Map
                    : const {};
                final titles =
                    attrs['titles'] is Map ? attrs['titles'] as Map : const {};
                final rawTitle = attrs['canonicalTitle'] ??
                    titles['en'] ??
                    titles['en_jp'] ??
                    titles['ja_jp'] ??
                    '';
                return <String, dynamic>{
                  'id': _asPositiveInt(item['id'])!,
                  'title': rawTitle is String ? rawTitle.trim() : '',
                  'chapters': _asPositiveInt(attrs['chapterCount']),
                };
              }()
        ];
      case 'mangaupdates':
        final r = await _trackerSend(
          service,
          Uri.parse('https://api.mangaupdates.com/v1/series/search'),
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
          body: utf8.encode(jsonEncode({'search': q})),
        );
        final data = _decodeTrackerJson(r, service);
        if (data is! Map || data['results'] is! List) {
          throw StateError('MangaUpdates 搜索结果格式无效');
        }
        return [
          for (final item in (data['results'] as List).whereType<Map>())
            if (item['record'] is Map &&
                _asPositiveInt((item['record'] as Map)['series_id'] ??
                        (item['record'] as Map)['id']) !=
                    null)
              () {
                final rec = item['record'] as Map;
                return <String, dynamic>{
                  'id': _asPositiveInt(rec['series_id'] ?? rec['id'])!,
                  'title': (rec['title'] as String?)?.trim() ?? '',
                  'chapters': _asPositiveInt(rec['latest_chapter']),
                };
              }()
        ];
      case 'shikimori':
        final r = await _trackerSend(
          service,
          Uri.https('shikimori.one', '/api/mangas', {
            'search': q,
            'limit': '10',
          }),
          headers: {
            'User-Agent': 'Yomihime',
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
        );
        final data = _decodeTrackerJson(r, service);
        if (data is! List) {
          throw StateError('Shikimori 搜索结果格式无效');
        }
        return [
          for (final item in data.whereType<Map>())
            if (_asPositiveInt(item['id']) != null)
              {
                'id': _asPositiveInt(item['id'])!,
                'title': ((item['name'] as String?)?.trim().isNotEmpty == true
                        ? (item['name'] as String).trim()
                        : (item['russian'] as String?)?.trim() ?? ''),
                'chapters': _asPositiveInt(item['chapters']),
              }
        ];
      case 'mangabaka':
        final r = await _trackerSend(
          service,
          Uri.https('api.mangabaka.org', '/v1/series/search', {'q': q}),
          headers: {
            'Accept': 'application/json',
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
        );
        final data = _decodeTrackerJson(r, service);
        final rawList = data is List
            ? data
            : (data is Map
                ? (data['data'] ?? data['results'])
                : null);
        if (rawList is! List) {
          throw StateError('MangaBaka 搜索结果格式无效');
        }
        return [
          for (final item in rawList.whereType<Map>())
            if (_asPositiveInt(item['id']) != null)
              {
                'id': _asPositiveInt(item['id'])!,
                'title': ((item['title'] as String?)?.trim().isNotEmpty == true
                    ? (item['title'] as String).trim()
                    : (item['native_title'] as String?)?.trim().isNotEmpty ==
                            true
                        ? (item['native_title'] as String).trim()
                        : (item['romanized_title'] as String?)?.trim() ?? ''),
                'chapters': _asPositiveInt(
                    item['total_chapters'] ?? item['chapters']),
              }
        ];
      default:
        throw ArgumentError.value(service, 'service', '不支持的追踪服务');
    }
  }

  String trackerOAuthUrl(String service) => _trackerOAuthUrl(service);

  JsonMap _readJsonOption(String key) {
    final raw = option(key);
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
    } catch (_) {
      return {};
    }
  }

  bool _hasStoredMeta(int bookId, String service) {
    final map = service == 'anilist'
        ? _readJsonOption('track.anilist.meta.$bookId')
        : _readJsonOption('track.$service.$bookId');
    return map.containsKey('status') ||
        map.containsKey('score') ||
        map.containsKey('startDate') ||
        map.containsKey('finishDate') ||
        map.containsKey('private');
  }

  double serviceTrackProgress(int bookId, String service) {
    _validateTrackerService(service);
    final binding = serviceTrack(bookId, service);
    if (binding == null) return 0.0;
    final raw = service == 'anilist'
        ? _readJsonOption('track.anilist.meta.$bookId')
        : _readJsonOption('track.$service.$bookId');
    final dec = _asDouble(raw['syncedProgress']);
    if (dec != null && dec >= 0) return dec;
    return (binding['synced'] as int).toDouble();
  }

  String trackerClientId(String service) {
    _validateTrackerService(service);
    return option('tracker.clientId.$service').trim();
  }

  void setTrackerClientId(String service, String clientId) {
    _validateTrackerService(service);
    setOption('tracker.clientId.$service', clientId.trim());
    _changed();
  }

  JsonMap trackerAccountStatus(String service) {
    _validateTrackerService(service);
    if (secret(trackerSecretKey(service)).isEmpty) {
      return {
        'state': 'unconfigured',
        'username': '',
        'checkedAt': '',
        'error': '',
      };
    }
    final meta = _readJsonOption('tracker.account.$service');
    final state = meta['state'] is String ? meta['state'] as String : '';
    const allowed = {'unverified', 'loggedIn', 'expired', 'networkError'};
    return {
      'state': allowed.contains(state) ? state : 'unverified',
      'username': meta['username'] is String ? meta['username'] as String : '',
      'checkedAt':
          meta['checkedAt'] is String ? meta['checkedAt'] as String : '',
      'error': meta['error'] is String ? meta['error'] as String : '',
    };
  }

  void _setTrackerAccountState(
    String service,
    String state, {
    String username = '',
    String error = '',
  }) {
    setOption(
      'tracker.account.$service',
      jsonEncode({
        'state': state,
        'username': username.trim(),
        'checkedAt': DateTime.now().toUtc().toIso8601String(),
        'error': error.trim(),
      }),
    );
  }

  Uri? buildTrackerAuthorizeUri(
    String service, {
    required String clientId,
    required Uri redirectUri,
    required String state,
    String? codeChallenge,
    bool useImplicit = false,
  }) {
    _validateTrackerService(service);
    final cid = clientId.trim();
    if (cid.isEmpty) {
      throw const FormatException('请先填写 Client ID');
    }
    final caps = trackerCapabilities(service);
    final redirect = redirectUri.toString();
    switch (service) {
      case 'anilist':
        if (useImplicit) {
          return Uri.https('anilist.co', '/api/v2/oauth/authorize', {
            'client_id': cid,
            'response_type': 'token',
            'state': state,
          });
        }
        return Uri.https('anilist.co', '/api/v2/oauth/authorize', {
          'client_id': cid,
          'response_type': 'code',
          'redirect_uri': redirect,
          'state': state,
          if (codeChallenge != null && caps.supportsPkce) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
          },
        });
      case 'mal':
        return Uri.https('myanimelist.net', '/v1/oauth2/authorize', {
          'client_id': cid,
          'response_type': 'code',
          'redirect_uri': redirect,
          'state': state,
          if (codeChallenge != null) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'plain',
          },
        });
      case 'bangumi':
        return Uri.https('bgm.tv', '/oauth/authorize', {
          'client_id': cid,
          'response_type': 'code',
          'redirect_uri': redirect,
          'state': state,
        });
      case 'shikimori':
        return Uri.https('shikimori.one', '/oauth/authorize', {
          'client_id': cid,
          'response_type': 'code',
          'redirect_uri': redirect,
          'state': state,
          'scope': 'user_rates',
          if (codeChallenge != null && caps.supportsPkce) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
          },
        });
      case 'mangabaka':
        return Uri.https('mangabaka.org', '/oauth/authorize', {
          'client_id': cid,
          'response_type': 'code',
          'redirect_uri': redirect,
          'state': state,
          if (codeChallenge != null && caps.supportsPkce) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
          },
        });
      default:
        return null;
    }
  }

  Future<String> exchangeTrackerAuthCode(
    String service, {
    required String code,
    required String clientId,
    required Uri redirectUri,
    String? codeVerifier,
    bool Function()? stillAuthorized,
  }) async {
    final previousAccount = option('secret.${trackerSecretKey(service)}');
    final caps = trackerCapabilities(service);
    if (!caps.supportsAuthCodeExchange) {
      throw UnsupportedError('${caps.label} 不支持授权码换取令牌');
    }
    final cleanCode = code.trim();
    final cleanClient = clientId.trim();
    if (cleanCode.isEmpty || cleanClient.isEmpty) {
      throw const FormatException('授权码和 Client ID 不能为空');
    }
    final Uri tokenUri = switch (service) {
      'anilist' => Uri.https('anilist.co', '/api/v2/oauth/token'),
      'bangumi' => Uri.https('bgm.tv', '/oauth/access_token'),
      'mal' => Uri.https('myanimelist.net', '/v1/oauth2/token'),
      'shikimori' => Uri.https('shikimori.one', '/oauth/token'),
      'mangabaka' => Uri.https('mangabaka.org', '/api/oauth/token'),
      _ => throw UnsupportedError('${caps.label} 不支持授权码换取令牌'),
    };
    final params = <String, String>{
      'grant_type': 'authorization_code',
      'client_id': cleanClient,
      'code': cleanCode,
      'redirect_uri': redirectUri.toString(),
      if (codeVerifier != null && codeVerifier.trim().isNotEmpty)
        'code_verifier': codeVerifier.trim(),
    };
    final useJson = service == 'anilist' || service == 'bangumi';
    final Reply r;
    try {
      r = await exchange(
        tokenUri,
        method: 'POST',
        headers: {
          'Content-Type': useJson
              ? 'application/json'
              : 'application/x-www-form-urlencoded',
          'Accept': 'application/json',
          'User-Agent': 'Yomihime',
        },
        body: utf8.encode(
            useJson ? jsonEncode(params) : Uri(queryParameters: params).query),
      );
    } on TimeoutException {
      throw StateError('${caps.label} 令牌交换超时，请重试');
    }
    if (r.status == 400 || r.status == 401) {
      throw StateError('${caps.label} 授权码无效、已过期或被拒绝（HTTP ${r.status}）');
    }
    if (r.status == 403) {
      throw StateError('${caps.label} 拒绝了令牌交换请求（HTTP 403）');
    }
    if (r.status < 200 || r.status >= 300) {
      throw StateError('${caps.label} 令牌交换失败（HTTP ${r.status}）');
    }
    final data = _decodeTrackerJson(r, service);
    final token = data is Map && data['access_token'] is String
        ? (data['access_token'] as String).trim()
        : '';
    if (token.isEmpty) {
      throw StateError('${caps.label} 响应中缺少访问令牌');
    }
    if (_disposed ||
        stillAuthorized?.call() == false ||
        option('secret.${trackerSecretKey(service)}') != previousAccount) {
      throw StateError('账号或锁定状态已变化，已取消登录');
    }
    setSecret(trackerSecretKey(service), token);
    _setTrackerAccountState(service, 'unverified');
    _changed();
    return token;
  }

  Future<String> loginTrackerWithPassword(
    String service, {
    required String username,
    required String password,
    bool Function()? stillAuthorized,
  }) async {
    final previousAccount = option('secret.${trackerSecretKey(service)}');
    final caps = trackerCapabilities(service);
    if (!caps.supportsPasswordLogin) {
      throw UnsupportedError('${caps.label} 不支持账号密码登录，请使用令牌或 OAuth 授权');
    }
    final user = username.trim();
    if (user.isEmpty || password.isEmpty) {
      throw const FormatException('请输入用户名和密码');
    }
    final Reply r;
    switch (service) {
      case 'kitsu':
        try {
          r = await exchange(
            Uri.https('kitsu.io', '/api/oauth/token'),
            method: 'POST',
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded',
              'Accept': 'application/json',
              'User-Agent': 'Yomihime',
            },
            body: utf8.encode(Uri(queryParameters: {
              'grant_type': 'password',
              'username': user,
              'password': password,
            }).query),
          );
        } on TimeoutException {
          throw StateError('Kitsu 登录请求超时，请重试');
        }
        if (r.status == 400 || r.status == 401 || r.status == 403) {
          throw StateError('Kitsu 用户名或密码无效（HTTP ${r.status}）');
        }
        if (r.status < 200 || r.status >= 300) {
          throw StateError('Kitsu 登录失败（HTTP ${r.status}）');
        }
        final data = _decodeTrackerJson(r, service);
        final token = data is Map && data['access_token'] is String
            ? (data['access_token'] as String).trim()
            : '';
        if (token.isEmpty) {
          throw StateError('Kitsu 响应中缺少访问令牌');
        }
        if (_disposed ||
            stillAuthorized?.call() == false ||
            option('secret.${trackerSecretKey(service)}') != previousAccount) {
          throw StateError('账号或锁定状态已变化，已取消登录');
        }
        setSecret(trackerSecretKey(service), token);
        _setTrackerAccountState(service, 'loggedIn', username: user);
        _changed();
        return user;
      case 'mangaupdates':
        try {
          r = await exchange(
            Uri.https('api.mangaupdates.com', '/v1/account/login'),
            method: 'PUT',
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'User-Agent': 'Yomihime',
            },
            body: utf8.encode(jsonEncode({
              'username': user,
              'password': password,
            })),
          );
        } on TimeoutException {
          throw StateError('MangaUpdates 登录请求超时，请重试');
        }
        if (r.status == 400 || r.status == 401 || r.status == 403) {
          throw StateError('MangaUpdates 用户名或密码无效（HTTP ${r.status}）');
        }
        if (r.status < 200 || r.status >= 300) {
          throw StateError('MangaUpdates 登录失败（HTTP ${r.status}）');
        }
        final data = _decodeTrackerJson(r, service);
        final ctx = data is Map && data['context'] is Map
            ? data['context'] as Map
            : null;
        final token = ctx != null && ctx['session_token'] is String
            ? (ctx['session_token'] as String).trim()
            : '';
        if (token.isEmpty) {
          throw StateError('MangaUpdates 响应中缺少会话令牌');
        }
        final displayUser = ctx != null &&
                ctx['username'] is String &&
                (ctx['username'] as String).trim().isNotEmpty
            ? (ctx['username'] as String).trim()
            : user;
        if (_disposed ||
            stillAuthorized?.call() == false ||
            option('secret.${trackerSecretKey(service)}') != previousAccount) {
          throw StateError('账号或锁定状态已变化，已取消登录');
        }
        setSecret(trackerSecretKey(service), token);
        _setTrackerAccountState(service, 'loggedIn', username: displayUser);
        _changed();
        return displayUser;
      default:
        throw UnsupportedError('${caps.label} 不支持账号密码登录');
    }
  }

  Future<JsonMap> verifyTrackerAccount(String service) async {
    _validateTrackerService(service);
    final label = trackerLabel(service);
    final token = secret(trackerSecretKey(service));
    if (token.isEmpty) {
      db.execute(
          'DELETE FROM options WHERE key=?', ['tracker.account.$service']);
      _changed();
      return trackerAccountStatus(service);
    }
    try {
      String username = '';
      if (service == 'anilist') {
        final data = await _ani('query { Viewer { name } }', const {});
        final viewer = data['Viewer'];
        username = viewer is Map && viewer['name'] is String
            ? (viewer['name'] as String).trim()
            : '';
      } else {
        final Uri uri = switch (service) {
          'bangumi' => Uri.https('api.bgm.tv', '/v0/me'),
          'mal' => Uri.https('api.myanimelist.net', '/v2/users/@me'),
          'kitsu' => Uri.https(
              'kitsu.io', '/api/edge/users', {'filter[self]': 'true'}),
          'mangaupdates' =>
            Uri.https('api.mangaupdates.com', '/v1/account/profile'),
          'shikimori' => Uri.https('shikimori.one', '/api/users/whoami'),
          'mangabaka' => Uri.https('api.mangabaka.org', '/v1/my/profile'),
          _ => throw ArgumentError.value(service, 'service', '不支持的追踪服务'),
        };
        final res = await _trackerSend(
          service,
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'User-Agent': 'Yomihime',
            'Accept': service == 'kitsu'
                ? 'application/vnd.api+json'
                : 'application/json',
          },
          allow404: service == 'mangabaka',
        );
        if (_disposed) return <String, dynamic>{};
        if (service == 'mangabaka' && res.status == 404) {
          _setTrackerAccountState(service, 'unverified',
              error: '平台未返回账户资料接口');
          _changed();
          return trackerAccountStatus(service);
        }
        final data = _decodeTrackerJson(res, service);
        if (service == 'kitsu') {
          final list = data is Map ? data['data'] : null;
          if (list is List && list.isNotEmpty && list.first is Map) {
            final attrs = (list.first as Map)['attributes'];
            if (attrs is Map && attrs['name'] is String) {
              username = (attrs['name'] as String).trim();
            }
          }
        } else if (data is Map) {
          final root = data['data'] is Map ? data['data'] as Map : data;
          for (final key in const ['username', 'nickname', 'name']) {
            final val = root[key];
            if (val is String && val.trim().isNotEmpty) {
              username = val.trim();
              break;
            }
          }
        }
      }
      if (_disposed) return <String, dynamic>{};
      _setTrackerAccountState(service, 'loggedIn', username: username);
    } on SocketException {
      if (_disposed) return <String, dynamic>{};
      if (secret(trackerSecretKey(service)) != token) {
        return trackerAccountStatus(service);
      }
      _setTrackerAccountState(service, 'networkError',
          error: '$label 网络连接失败');
    } on TimeoutException {
      if (_disposed) return <String, dynamic>{};
      if (secret(trackerSecretKey(service)) != token) {
        return trackerAccountStatus(service);
      }
      _setTrackerAccountState(service, 'networkError',
          error: '$label 验证请求超时');
    } on StateError catch (e) {
      if (_disposed) return <String, dynamic>{};
      if (secret(trackerSecretKey(service)) != token) {
        return trackerAccountStatus(service);
      }
      final msg = e.message;
      if (msg.contains('HTTP 401') ||
          msg.contains('令牌无效') ||
          msg.contains('已过期')) {
        _setTrackerAccountState(service, 'expired', error: '$label 令牌已失效或过期');
      } else {
        _setTrackerAccountState(service, 'networkError', error: msg);
      }
    } catch (_) {
      if (_disposed) return <String, dynamic>{};
      if (secret(trackerSecretKey(service)) != token) {
        return trackerAccountStatus(service);
      }
      _setTrackerAccountState(service, 'networkError',
          error: '$label 验证失败，请检查网络后重试');
    }
    if (_disposed) return <String, dynamic>{};
    _changed();
    return trackerAccountStatus(service);
  }

  /// Clears stored token and cached account status while preserving all book bindings.
  void logoutTracker(String service) {
    _validateTrackerService(service);
    _transaction(() {
      setSecret(trackerSecretKey(service), '');
      db.execute(
          'DELETE FROM options WHERE key=?', ['tracker.account.$service']);
    });
    _changed();
  }

  JsonMap? serviceTrack(int bookId, String service) {
    _validateTrackerService(service);
    if (service == 'anilist') {
      final t = track(bookId);
      if (t == null) return null;
      final meta = _readJsonOption('track.anilist.meta.$bookId');
      return {
        'media': t['media'] as int,
        'synced': t['synced'] as int,
        'title': meta['title'] is String ? meta['title'] as String : '',
        'status': _normalizeStatus(meta['status']),
        'score': _asScore(meta['score']),
        'startDate': _normalizeDate(meta['startDate']),
        'finishDate': _normalizeDate(meta['finishDate']),
        'private': meta['private'] == true,
      };
    }
    final raw = option('track.$service.$bookId');
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final media = _asPositiveInt(decoded['media']);
      if (media == null) return null;
      final synced = _asInt(decoded['synced']) ?? 0;
      final title = decoded['title'] is String ? decoded['title'] as String : '';
      return {
        'media': media,
        'synced': synced < 0 ? 0 : synced,
        'title': title,
        'status': _normalizeStatus(decoded['status']),
        'score': _asScore(decoded['score']),
        'startDate': _normalizeDate(decoded['startDate']),
        'finishDate': _normalizeDate(decoded['finishDate']),
        'private': decoded['private'] == true,
      };
    } catch (_) {
      return null;
    }
  }

  void bindServiceTrack(int bookId, String service, int mediaId,
      {String title = ''}) {
    _validateTrackerService(service);
    if (service == 'anilist') {
      final prev = track(bookId);
      final sameMedia = prev != null && prev['media'] == mediaId;
      bindTrack(bookId, mediaId);
      if (title.isNotEmpty) {
        final meta =
            sameMedia ? _readJsonOption('track.anilist.meta.$bookId') : <String, dynamic>{};
        meta['title'] = title;
        setOption('track.anilist.meta.$bookId', jsonEncode(meta));
      }
      return;
    }
    if (mediaId <= 0) throw const FormatException('漫画编号必须为正数');
    final existing = serviceTrack(bookId, service);
    final sameMedia = existing != null && existing['media'] == mediaId;
    final synced = sameMedia ? (existing['synced'] as int) : 0;
    final resolvedTitle =
        (title.isEmpty && sameMedia) ? (existing['title'] as String) : title;
    final payload = <String, dynamic>{
      'media': mediaId,
      'synced': synced,
      if (service == 'mangabaka' && sameMedia)
        'syncedProgress': serviceTrackProgress(bookId, service),
      'title': resolvedTitle,
    };
    if (sameMedia && _hasStoredMeta(bookId, service)) {
      payload['status'] = existing['status'];
      payload['score'] = existing['score'];
      payload['startDate'] = existing['startDate'];
      payload['finishDate'] = existing['finishDate'];
      payload['private'] = existing['private'];
    }
    setOption('track.$service.$bookId', jsonEncode(payload));
    _changed();
  }

  void unbindServiceTrack(int bookId, String service) {
    _validateTrackerService(service);
    if (service == 'anilist') {
      bindTrack(bookId, null);
      return;
    }
    db.execute('DELETE FROM options WHERE key=?', ['track.$service.$bookId']);
    _changed();
  }

  /// Only called after explicit remote deletion confirmation. The expected
  /// media ID prevents a delayed dialog from removing a replacement binding.
  Future<void> deleteRemoteTrackAndUnbind(int bookId, String service,
          {required int expectedMedia, required bool Function() authorized}) =>
      _syncLock.synchronized(() async {
        if (!remoteTrackDeletionServices.contains(service)) {
          throw UnsupportedError('该平台仅支持本地解绑');
        }
        final secretKey = service == 'anilist' ? 'ani' : 'tracker.$service';
        final token = secret(secretKey);
        if (token.isEmpty) throw StateError('请先配置访问令牌');
        void checkBinding() {
          if (!authorized() ||
              isBookHidden(bookId) ||
              secret(secretKey) != token ||
              serviceTrack(bookId, service)?['media'] != expectedMedia) {
            throw StateError('账号、绑定或锁定状态已变化，请重新确认');
          }
        }

        checkBinding();
        if (service == 'anilist') {
          final data = await _ani(
              r'query ($id:Int){Media(id:$id,type:MANGA){mediaListEntry{id}}}',
              {'id': expectedMedia});
          final entry = data['Media']?['mediaListEntry'];
          final id = entry is Map ? _asPositiveInt(entry['id']) : null;
          if (id == null) throw StateError('未找到对应追踪记录');
          checkBinding();
          final result = await _ani(
              r'mutation ($id:Int){DeleteMediaListEntry(id:$id){deleted}}',
              {'id': id});
          if (result['DeleteMediaListEntry']?['deleted'] != true) {
            throw StateError('AniList 未确认删除');
          }
        } else {
          final headers = {
            'Authorization': 'Bearer $token',
            'User-Agent': 'Yomihime',
            if (service == 'kitsu') 'Accept': 'application/vnd.api+json',
          };
          Future<dynamic> get(Uri url) async => _decodeTrackerJson(
              await _trackerSend(service, url, headers: headers), service);
          int singleId(dynamic list) {
            if (list is List && list.length == 1 && list.single is Map) {
              final id = _asPositiveInt(list.single['id']);
              if (id != null) return id;
            }
            throw StateError('无法唯一定位追踪记录，已停止删除');
          }

          final Uri url;
          switch (service) {
            case 'mal':
              url = Uri.https('api.myanimelist.net',
                  '/v2/manga/$expectedMedia/my_list_status');
            case 'mangabaka':
              url = Uri.https(
                  'api.mangabaka.org', '/v1/my/library/$expectedMedia');
            case 'kitsu':
              final me = await get(Uri.https(
                  'kitsu.io', '/api/edge/users', {'filter[self]': 'true'}));
              final user = singleId(me['data']);
              final entries =
                  await get(Uri.https('kitsu.io', '/api/edge/library-entries', {
                'filter[userId]': '$user',
                'filter[mangaId]': '$expectedMedia',
              }));
              final entry = singleId(entries['data']);
              url = Uri.https('kitsu.io', '/api/edge/library-entries/$entry');
            case 'shikimori':
              final me =
                  await get(Uri.https('shikimori.one', '/api/users/whoami'));
              final user = singleId([me]);
              final entries =
                  await get(Uri.https('shikimori.one', '/api/v2/user_rates', {
                'user_id': '$user',
                'target_id': '$expectedMedia',
                'target_type': 'Manga',
              }));
              final entry = singleId(entries);
              url = Uri.https('shikimori.one', '/api/v2/user_rates/$entry');
            case 'mangaupdates':
              checkBinding();
              final muRes = await _trackerSend(
                service,
                Uri.https('api.mangaupdates.com', '/v1/lists/series/delete'),
                method: 'POST',
                headers: {
                  ...headers,
                  'Content-Type': 'application/json',
                },
                body: utf8.encode(jsonEncode([expectedMedia])),
              );
              if (muRes.status != 200 && muRes.status != 204) {
                throw StateError('平台尚未确认删除');
              }
              if (serviceTrack(bookId, service)?['media'] == expectedMedia &&
                  secret(secretKey) == token) {
                unbindServiceTrack(bookId, service);
              }
              return;
            default:
              throw UnsupportedError('该平台仅支持本地解绑');
          }
          checkBinding();
          final res = await _trackerSend(service, url,
              method: 'DELETE', headers: headers);
          if (res.status != 200 && res.status != 204) {
            throw StateError('平台尚未确认删除');
          }
        }
        if (serviceTrack(bookId, service)?['media'] == expectedMedia &&
            secret(secretKey) == token) {
          unbindServiceTrack(bookId, service);
        }
      });

  void updateServiceTrackMeta(
    int bookId,
    String service, {
    String? status,
    double? score,
    String? startDate,
    String? finishDate,
    bool? private,
  }) {
    _validateTrackerService(service);
    final current = serviceTrack(bookId, service);
    if (current == null) throw StateError('尚未绑定');
    if (status != null && !_trackerStatuses.contains(status)) {
      throw ArgumentError.value(status, 'status', '不支持的追踪状态');
    }
    if (score != null && (!score.isFinite || score < 0)) {
      throw ArgumentError.value(score, 'score', '评分必须为非负数');
    }
    final nextStart = startDate?.trim();
    if (nextStart != null &&
        nextStart.isNotEmpty &&
        !_isoDatePattern.hasMatch(nextStart)) {
      throw const FormatException('开始日期格式必须为 YYYY-MM-DD');
    }
    final nextFinish = finishDate?.trim();
    if (nextFinish != null &&
        nextFinish.isNotEmpty &&
        !_isoDatePattern.hasMatch(nextFinish)) {
      throw const FormatException('完成日期格式必须为 YYYY-MM-DD');
    }
    final resolvedStatus = status ?? current['status'] as String;
    final resolvedScore = score ?? current['score'] as double;
    final resolvedStart = nextStart ?? current['startDate'] as String;
    final resolvedFinish = nextFinish ?? current['finishDate'] as String;
    final resolvedPrivate = private ?? current['private'] as bool;
    if (service == 'anilist') {
      final meta = _readJsonOption('track.anilist.meta.$bookId');
      meta['status'] = resolvedStatus;
      meta['score'] = resolvedScore;
      meta['startDate'] = resolvedStart;
      meta['finishDate'] = resolvedFinish;
      meta['private'] = resolvedPrivate;
      setOption('track.anilist.meta.$bookId', jsonEncode(meta));
    } else {
      setOption(
        'track.$service.$bookId',
        jsonEncode({
          'media': current['media'] as int,
          'synced': current['synced'] as int,
          if (service == 'mangabaka')
            'syncedProgress': serviceTrackProgress(bookId, service),
          'title': current['title'] as String,
          'status': resolvedStatus,
          'score': resolvedScore,
          'startDate': resolvedStart,
          'finishDate': resolvedFinish,
          'private': resolvedPrivate,
        }),
      );
    }
    _changed();
  }

  Future<JsonMap?> pullServiceTrack(int bookId, String service) =>
      _syncLock.synchronized(() async {
        _validateTrackerService(service);
        final binding = serviceTrack(bookId, service);
        if (binding == null) return null;
        final mediaId = binding['media'] as int;
        double? remoteProgress;
        String? remoteStatus;
        double? remoteScore;
        String? remoteStartDate;
        String? remoteFinishDate;
        bool? remotePrivate;
        String? remoteTitle;

        if (service == 'anilist') {
          final existing = await _ani(
            r'query ($id:Int){Media(id:$id,type:MANGA){title{native romaji} mediaListEntry{progress status score(format:POINT_10_DECIMAL) private startedAt{year month day} completedAt{year month day}}}}',
            {'id': mediaId},
          );
          final mediaNode = existing['Media'];
          if (mediaNode is! Map) {
            throw StateError('AniList 未找到已绑定的漫画，请重新绑定');
          }
          final t = _pickAniTitle(mediaNode['title']);
          if (t.isNotEmpty) remoteTitle = t;
          final entry = mediaNode['mediaListEntry'];
          if (entry is Map) {
            remoteProgress = _asInt(entry['progress'])?.toDouble();
            remoteStatus = _fromAniListStatus(entry['status']);
            if (entry['score'] != null) remoteScore = _asScore(entry['score']);
            if (entry['private'] is bool) {
              remotePrivate = entry['private'] as bool;
            }
            final sd = _formatFuzzyDate(entry['startedAt']);
            if (sd.isNotEmpty) remoteStartDate = sd;
            final fd = _formatFuzzyDate(entry['completedAt']);
            if (fd.isNotEmpty) remoteFinishDate = fd;
          }
        } else {
          final token = secret('tracker.$service');
          if (token.isEmpty) {
            throw StateError('请先配置 ${trackerLabel(service)} 访问令牌');
          }
          switch (service) {
            case 'bangumi':
              final getRes = await _trackerSend(
                service,
                Uri.https('api.bgm.tv', '/v0/users/-/collections/$mediaId'),
                headers: {
                  'Authorization': 'Bearer $token',
                  'User-Agent': 'Yomihime',
                  'Accept': 'application/json',
                },
                allow404: true,
              );
              if (getRes.status == 200) {
                final data = _decodeTrackerJson(getRes, service);
                if (data is Map) {
                  remoteProgress = _asInt(data['ep_status'])?.toDouble();
                  remoteStatus = _fromBangumiType(data['type']);
                  if (data['rate'] != null) remoteScore = _asScore(data['rate']);
                  if (data['private'] is bool) {
                    remotePrivate = data['private'] as bool;
                  }
                }
              }
            case 'mal':
              final getRes = await _trackerSend(
                service,
                Uri.https('api.myanimelist.net', '/v2/manga/$mediaId', {
                  'fields': 'my_list_status',
                }),
                headers: {'Authorization': 'Bearer $token'},
              );
              final data = _decodeTrackerJson(getRes, service);
              if (data is! Map) {
                throw StateError('MyAnimeList 返回的数据格式无效');
              }
              final st = data['my_list_status'];
              if (st is Map) {
                remoteProgress = _asInt(st['num_chapters_read'])?.toDouble();
                remoteStatus = _fromMalStatus(st['status']);
                if (st['score'] != null) remoteScore = _asScore(st['score']);
                final sd = _normalizeDate(st['start_date']);
                if (sd.isNotEmpty) remoteStartDate = sd;
                final fd = _normalizeDate(st['finish_date']);
                if (fd.isNotEmpty) remoteFinishDate = fd;
              }
            case 'kitsu':
              final headers = {
                'Authorization': 'Bearer $token',
                'Accept': 'application/vnd.api+json',
              };
              final meRes = await _trackerSend(
                service,
                Uri.https('kitsu.io', '/api/edge/users', {
                  'filter[self]': 'true',
                }),
                headers: headers,
              );
              final meData = _decodeTrackerJson(meRes, service);
              final meList = meData is Map ? meData['data'] : null;
              if (meList is! List || meList.isEmpty || meList.first is! Map) {
                throw StateError('Kitsu 无法识别当前账号');
              }
              final rawUserId = (meList.first as Map)['id'];
              final userId = rawUserId == null ? '' : '$rawUserId'.trim();
              if (userId.isEmpty) {
                throw StateError('Kitsu 无法识别当前账号');
              }
              final entryRes = await _trackerSend(
                service,
                Uri.https('kitsu.io', '/api/edge/library-entries', {
                  'filter[userId]': userId,
                  'filter[mangaId]': '$mediaId',
                }),
                headers: headers,
              );
              final entryData = _decodeTrackerJson(entryRes, service);
              final entryList = entryData is Map ? entryData['data'] : null;
              if (entryList is List &&
                  entryList.isNotEmpty &&
                  entryList.first is Map) {
                final attrs = (entryList.first as Map)['attributes'];
                if (attrs is Map) {
                  remoteProgress = _asInt(attrs['progress'])?.toDouble();
                  remoteStatus = _fromKitsuStatus(attrs['status']);
                  final r20 = _asInt(attrs['ratingTwenty']);
                  if (r20 != null && r20 > 0) remoteScore = r20 / 2.0;
                  if (attrs['private'] is bool) {
                    remotePrivate = attrs['private'] as bool;
                  }
                  final sd = _normalizeDate(attrs['startedAt']);
                  if (sd.isNotEmpty) remoteStartDate = sd;
                  final fd = _normalizeDate(attrs['finishedAt']);
                  if (fd.isNotEmpty) remoteFinishDate = fd;
                }
              }
            case 'mangaupdates':
              final getRes = await _trackerSend(
                service,
                Uri.https('api.mangaupdates.com', '/v1/lists/series/$mediaId'),
                headers: {
                  'Authorization': 'Bearer $token',
                  'Accept': 'application/json',
                },
                allow404: true,
              );
              if (getRes.status == 200) {
                final data = _decodeTrackerJson(getRes, service);
                if (data is Map) {
                  remoteStatus = _fromMangaUpdatesListId(data['list_id']);
                  if (data['status'] is Map) {
                    remoteProgress =
                        _asInt((data['status'] as Map)['chapter'])?.toDouble();
                  }
                }
              }
            case 'shikimori':
              final headers = {
                'Authorization': 'Bearer $token',
                'User-Agent': 'Yomihime',
              };
              final meRes = await _trackerSend(
                service,
                Uri.https('shikimori.one', '/api/users/whoami'),
                headers: headers,
              );
              final meData = _decodeTrackerJson(meRes, service);
              final userId = meData is Map ? _asPositiveInt(meData['id']) : null;
              if (userId == null) {
                throw StateError('Shikimori 无法识别当前账号');
              }
              final rateRes = await _trackerSend(
                service,
                Uri.https('shikimori.one', '/api/v2/user_rates', {
                  'user_id': '$userId',
                  'target_id': '$mediaId',
                  'target_type': 'Manga',
                }),
                headers: headers,
              );
              final rateData = _decodeTrackerJson(rateRes, service);
              if (rateData is List &&
                  rateData.isNotEmpty &&
                  rateData.first is Map) {
                final first = rateData.first as Map;
                remoteProgress = _asInt(first['chapters'])?.toDouble();
                remoteStatus = _fromShikimoriStatus(first['status']);
                if (first['score'] != null) {
                  remoteScore = _asScore(first['score']);
                }
              }
            case 'mangabaka':
              final headers = {
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
              };
              var res = await _trackerSend(
                service,
                Uri.https('api.mangabaka.org', '/v1/my/library/$mediaId'),
                headers: headers,
                allow404: true,
              );
              if (res.status == 404) {
                res = await _trackerSend(
                  service,
                  Uri.https('api.mangabaka.org', '/v1/series/$mediaId'),
                  headers: headers,
                  allow404: true,
                );
              }
              if (res.status == 200) {
                final data = _decodeTrackerJson(res, service);
                final root = (data is Map && data['data'] is Map)
                    ? data['data'] as Map
                    : (data is Map ? data : null);
                if (root != null) {
                  final entry = (root['library'] is Map)
                      ? root['library'] as Map
                      : (root['library_entry'] is Map)
                          ? root['library_entry'] as Map
                          : root;
                  remoteProgress = _asDouble(entry['progress_chapter'] ??
                      entry['chapters_read'] ??
                      entry['progress']);
                  remoteStatus =
                      _fromMangaBakaStatus(entry['state'] ?? entry['status']);
                  final rawScore = entry['rating'] ?? entry['score'];
                  if (rawScore != null) remoteScore = _asScore(rawScore);
                  final rawPrivate = entry['is_private'] ?? entry['private'];
                  if (rawPrivate is bool) remotePrivate = rawPrivate;
                  final sd = _normalizeDate(
                      entry['start_date'] ?? entry['started_at']);
                  if (sd.isNotEmpty) remoteStartDate = sd;
                  final fd = _normalizeDate(
                      entry['finish_date'] ?? entry['finished_at']);
                  if (fd.isNotEmpty) remoteFinishDate = fd;
                  final t = (root['title'] as String?)?.trim();
                  if (t != null && t.isNotEmpty) remoteTitle = t;
                }
              }
            default:
              throw ArgumentError.value(service, 'service', '不支持的追踪服务');
          }
        }

        if (_disposed) return null;
        final latest = serviceTrack(bookId, service);
        if (latest == null || latest['media'] != mediaId) {
          throw StateError('追踪绑定已变更');
        }
        final latestSynced = latest['synced'] as int;
        final latestProgress = serviceTrackProgress(bookId, service);
        final mergedProgress = (remoteProgress != null &&
                remoteProgress > latestProgress)
            ? remoteProgress
            : latestProgress;
        final mergedSynced = mergedProgress.floor();
        final mergedTitle = (remoteTitle != null &&
                remoteTitle.isNotEmpty &&
                (latest['title'] as String).isEmpty)
            ? remoteTitle
            : latest['title'] as String;
        final persistMeta = _hasStoredMeta(bookId, service) ||
            remoteStatus != null ||
            remoteScore != null ||
            remoteStartDate != null ||
            remoteFinishDate != null ||
            remotePrivate != null;

        if (service == 'anilist') {
          db.execute('UPDATE tracks SET synced=? WHERE book=? AND media=?',
              [mergedSynced > latestSynced ? mergedSynced : latestSynced, bookId, mediaId]);
          if (persistMeta) {
            setOption(
              'track.anilist.meta.$bookId',
              jsonEncode({
                'title': mergedTitle,
                'status': remoteStatus ?? latest['status'] as String,
                'score': remoteScore ?? latest['score'] as double,
                'startDate': remoteStartDate ?? latest['startDate'] as String,
                'finishDate': remoteFinishDate ?? latest['finishDate'] as String,
                'private': remotePrivate ?? latest['private'] as bool,
              }),
            );
          } else if (mergedTitle.isNotEmpty) {
            final meta = _readJsonOption('track.anilist.meta.$bookId');
            meta['title'] = mergedTitle;
            setOption('track.anilist.meta.$bookId', jsonEncode(meta));
          }
        } else {
          final payload = <String, dynamic>{
            'media': mediaId,
            'synced': mergedSynced > latestSynced ? mergedSynced : latestSynced,
            if (service == 'mangabaka') 'syncedProgress': mergedProgress,
            'title': mergedTitle,
          };
          if (persistMeta) {
            payload['status'] = remoteStatus ?? latest['status'] as String;
            payload['score'] = remoteScore ?? latest['score'] as double;
            payload['startDate'] =
                remoteStartDate ?? latest['startDate'] as String;
            payload['finishDate'] =
                remoteFinishDate ?? latest['finishDate'] as String;
            payload['private'] = remotePrivate ?? latest['private'] as bool;
          }
          setOption('track.$service.$bookId', jsonEncode(payload));
        }
        _changed();
        return serviceTrack(bookId, service);
      });

  /// Explicit user-initiated edit on a remote tracker record.
  /// Allows updating metadata independently and supports decimal chapters on
  /// capable platforms (MangaBaka). Progress rollback requires [allowRollback].
  Future<double> editServiceTrack(
    int bookId,
    String service, {
    String? status,
    double? score,
    String? startDate,
    String? finishDate,
    bool? private,
    num? progress,
    bool allowRollback = false,
  }) =>
      _syncLock.synchronized(() async {
        final caps = trackerCapabilities(service);
        final binding = serviceTrack(bookId, service);
        if (binding == null) throw StateError('尚未绑定');
        final mediaId = binding['media'] as int;
        final desiredProgress = progress != null
            ? _validateTrackerProgressValue(service, progress)
            : null;
        if (status != null && !_trackerStatuses.contains(status)) {
          throw ArgumentError.value(status, 'status', '不支持的追踪状态');
        }
        if (score != null && (!score.isFinite || score < 0 || score > 10)) {
          throw ArgumentError.value(score, 'score', '评分须在 0 到 10 之间');
        }
        final nextStart = caps.supportsReadingDates ? startDate?.trim() : null;
        if (nextStart != null &&
            nextStart.isNotEmpty &&
            !_isoDatePattern.hasMatch(nextStart)) {
          throw const FormatException('开始日期格式必须为 YYYY-MM-DD');
        }
        final nextFinish = caps.supportsReadingDates ? finishDate?.trim() : null;
        if (nextFinish != null &&
            nextFinish.isNotEmpty &&
            !_isoDatePattern.hasMatch(nextFinish)) {
          throw const FormatException('完成日期格式必须为 YYYY-MM-DD');
        }
        final token = secret(trackerSecretKey(service));
        if (token.isEmpty) {
          throw StateError('请先配置 ${caps.label} 访问令牌');
        }
        final resolvedStatus = status ?? binding['status'] as String;
        final resolvedScore =
            caps.supportsScore ? (score ?? binding['score'] as double) : 0.0;
        final resolvedStart = caps.supportsReadingDates
            ? (nextStart ?? binding['startDate'] as String)
            : '';
        final resolvedFinish = caps.supportsReadingDates
            ? (nextFinish ?? binding['finishDate'] as String)
            : '';
        final resolvedPrivate = caps.supportsPrivateTracking
            ? (private ?? binding['private'] as bool)
            : false;

        double actualProgress = serviceTrackProgress(bookId, service);

        void checkRollback(double remoteCurrent) {
          if (desiredProgress != null &&
              desiredProgress < remoteCurrent &&
              !allowRollback) {
            throw StateError(
                '${caps.label} 当前远端进度为 $remoteCurrent 章，回退至 $desiredProgress 章需明确确认');
          }
        }

        void checkBinding() {
          if (serviceTrack(bookId, service)?['media'] != mediaId ||
              secret(trackerSecretKey(service)) != token) {
            throw StateError('账号或绑定已变更，请重试');
          }
        }

        switch (service) {
          case 'anilist':
            final existing = await _ani(
              r'query ($id:Int){Media(id:$id,type:MANGA){mediaListEntry{progress}}}',
              {'id': mediaId},
            );
            final entry = existing['Media']?['mediaListEntry'];
            final remoteCurrent =
                (entry is Map ? (_asDouble(entry['progress']) ?? 0.0) : 0.0);
            checkRollback(remoteCurrent);
            final target = (desiredProgress ?? remoteCurrent).round();
            checkBinding();
            final vars = <String, dynamic>{
              'id': mediaId,
              'p': target,
              'status': _toAniListStatus(resolvedStatus),
              'score': resolvedScore,
              'private': resolvedPrivate,
            };
            final startFuzzy = _parseFuzzyDate(resolvedStart);
            final finishFuzzy = _parseFuzzyDate(resolvedFinish);
            if (startFuzzy != null) vars['startedAt'] = startFuzzy;
            if (finishFuzzy != null) vars['completedAt'] = finishFuzzy;
            final mutation = StringBuffer(
                r'mutation ($id:Int,$p:Int,$status:MediaListStatus,$score:Float,$private:Boolean');
            if (startFuzzy != null) mutation.write(r',$startedAt:FuzzyDateInput');
            if (finishFuzzy != null) {
              mutation.write(r',$completedAt:FuzzyDateInput');
            }
            mutation.write(
                r'){SaveMediaListEntry(mediaId:$id,progress:$p,status:$status,score:$score,private:$private');
            if (startFuzzy != null) mutation.write(r',startedAt:$startedAt');
            if (finishFuzzy != null) {
              mutation.write(r',completedAt:$completedAt');
            }
            mutation.write('){progress}}');
            final result = await _ani(mutation.toString(), vars);
            final saved = _asDouble(result['SaveMediaListEntry']?['progress']);
            actualProgress = saved ?? target.toDouble();
          case 'bangumi':
            final headers = {
              'Authorization': 'Bearer $token',
              'User-Agent': 'Yomihime',
              'Content-Type': 'application/json',
            };
            final getRes = await _trackerSend(
              service,
              Uri.https('api.bgm.tv', '/v0/users/-/collections/$mediaId'),
              headers: headers,
              allow404: true,
            );
            var exists = false;
            var remoteCurrent = 0.0;
            if (getRes.status == 200) {
              exists = true;
              final data = _decodeTrackerJson(getRes, service);
              if (data is Map) {
                remoteCurrent = _asDouble(data['ep_status']) ?? 0.0;
              }
            }
            checkRollback(remoteCurrent);
            final target = (desiredProgress ?? remoteCurrent).round();
            checkBinding();
            final bodyMap = <String, dynamic>{
              'type': _toBangumiType(resolvedStatus),
              'ep_status': target,
              'private': resolvedPrivate,
              'rate': resolvedScore.round().clamp(0, 10),
            };
            final writeRes = await _trackerSend(
              service,
              Uri.https('api.bgm.tv', '/v0/users/-/collections/$mediaId'),
              method: exists ? 'PATCH' : 'POST',
              headers: headers,
              body: utf8.encode(jsonEncode(bodyMap)),
            );
            if (writeRes.bytes.isNotEmpty) {
              final saved = _decodeTrackerJson(writeRes, service);
              actualProgress =
                  (saved is Map ? _asDouble(saved['ep_status']) : null) ??
                      target.toDouble();
            } else {
              actualProgress = target.toDouble();
            }
          case 'mal':
            final authHeaders = {'Authorization': 'Bearer $token'};
            final getRes = await _trackerSend(
              service,
              Uri.https('api.myanimelist.net', '/v2/manga/$mediaId',
                  {'fields': 'my_list_status'}),
              headers: authHeaders,
            );
            final data = _decodeTrackerJson(getRes, service);
            final st = data is Map ? data['my_list_status'] : null;
            final remoteCurrent = st is Map
                ? (_asDouble(st['num_chapters_read']) ?? 0.0)
                : 0.0;
            checkRollback(remoteCurrent);
            final target = (desiredProgress ?? remoteCurrent).round();
            checkBinding();
            final params = <String, String>{
              'num_chapters_read': '$target',
              'status': resolvedStatus,
              'score': '${resolvedScore.round().clamp(0, 10)}',
              if (resolvedStart.isNotEmpty) 'start_date': resolvedStart,
              if (resolvedFinish.isNotEmpty) 'finish_date': resolvedFinish,
            };
            final writeRes = await _trackerSend(
              service,
              Uri.https(
                  'api.myanimelist.net', '/v2/manga/$mediaId/my_list_status'),
              method: 'PATCH',
              headers: {
                ...authHeaders,
                'Content-Type': 'application/x-www-form-urlencoded',
              },
              body: utf8.encode(Uri(queryParameters: params).query),
            );
            final saved = _decodeTrackerJson(writeRes, service);
            actualProgress =
                (saved is Map ? _asDouble(saved['num_chapters_read']) : null) ??
                    target.toDouble();
          case 'kitsu':
            final headers = {
              'Authorization': 'Bearer $token',
              'Accept': 'application/vnd.api+json',
              'Content-Type': 'application/vnd.api+json',
            };
            final meRes = await _trackerSend(
              service,
              Uri.https('kitsu.io', '/api/edge/users',
                  {'filter[self]': 'true'}),
              headers: headers,
            );
            final meData = _decodeTrackerJson(meRes, service);
            final meList = meData is Map ? meData['data'] : null;
            if (meList is! List || meList.isEmpty || meList.first is! Map) {
              throw StateError('Kitsu 无法识别当前账号');
            }
            final userId = '${(meList.first as Map)['id'] ?? ''}'.trim();
            if (userId.isEmpty) {
              throw StateError('Kitsu 无法识别当前账号');
            }
            final entryRes = await _trackerSend(
              service,
              Uri.https('kitsu.io', '/api/edge/library-entries', {
                'filter[userId]': userId,
                'filter[mangaId]': '$mediaId',
              }),
              headers: headers,
            );
            final entryData = _decodeTrackerJson(entryRes, service);
            final entryList = entryData is Map ? entryData['data'] : null;
            String? entryId;
            var remoteCurrent = 0.0;
            if (entryList is List &&
                entryList.isNotEmpty &&
                entryList.first is Map) {
              final first = entryList.first as Map;
              entryId = '${first['id'] ?? ''}'.trim();
              final attrs = first['attributes'];
              if (attrs is Map) {
                remoteCurrent = _asDouble(attrs['progress']) ?? 0.0;
              }
            }
            checkRollback(remoteCurrent);
            final target = (desiredProgress ?? remoteCurrent).round();
            checkBinding();
            final attrs = <String, dynamic>{
              'progress': target,
              'status': _toKitsuStatus(resolvedStatus),
              'ratingTwenty': resolvedScore <= 0
                  ? null
                  : (resolvedScore * 2).round().clamp(2, 20),
              'private': resolvedPrivate,
              if (resolvedStart.isNotEmpty) 'startedAt': resolvedStart,
              if (resolvedFinish.isNotEmpty) 'finishedAt': resolvedFinish,
            };
            final writeRes = await _trackerSend(
              service,
              entryId != null && entryId.isNotEmpty
                  ? Uri.https(
                      'kitsu.io', '/api/edge/library-entries/$entryId')
                  : Uri.https('kitsu.io', '/api/edge/library-entries'),
              method: entryId != null && entryId.isNotEmpty ? 'PATCH' : 'POST',
              headers: headers,
              body: utf8.encode(jsonEncode(entryId != null && entryId.isNotEmpty
                  ? {
                      'data': {
                        'id': entryId,
                        'type': 'libraryEntries',
                        'attributes': attrs,
                      }
                    }
                  : {
                      'data': {
                        'type': 'libraryEntries',
                        'attributes': attrs,
                        'relationships': {
                          'manga': {
                            'data': {'type': 'manga', 'id': '$mediaId'}
                          },
                          'user': {
                            'data': {'type': 'users', 'id': userId}
                          },
                        },
                      }
                    })),
            );
            final saved = _decodeTrackerJson(writeRes, service);
            final savedAttrs = saved is Map &&
                    saved['data'] is Map &&
                    (saved['data'] as Map)['attributes'] is Map
                ? (saved['data'] as Map)['attributes'] as Map
                : null;
            actualProgress =
                (savedAttrs != null ? _asDouble(savedAttrs['progress']) : null) ??
                    target.toDouble();
          case 'mangaupdates':
            final headers = {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            };
            final getRes = await _trackerSend(
              service,
              Uri.https('api.mangaupdates.com', '/v1/lists/series/$mediaId'),
              headers: headers,
              allow404: true,
            );
            var exists = false;
            var remoteCurrent = 0.0;
            if (getRes.status == 200) {
              exists = true;
              final data = _decodeTrackerJson(getRes, service);
              if (data is Map && data['status'] is Map) {
                remoteCurrent =
                    _asDouble((data['status'] as Map)['chapter']) ?? 0.0;
              }
            }
            checkRollback(remoteCurrent);
            final target = (desiredProgress ?? remoteCurrent).round();
            checkBinding();
            await _trackerSend(
              service,
              Uri.parse(exists
                  ? 'https://api.mangaupdates.com/v1/lists/series/update'
                  : 'https://api.mangaupdates.com/v1/lists/series'),
              method: 'POST',
              headers: headers,
              body: utf8.encode(jsonEncode([
                {
                  'series': {'id': mediaId},
                  'list_id': _toMangaUpdatesListId(resolvedStatus),
                  'status': {'chapter': target},
                }
              ])),
            );
            actualProgress = target.toDouble();
          case 'shikimori':
            final headers = {
              'Authorization': 'Bearer $token',
              'User-Agent': 'Yomihime',
              'Content-Type': 'application/json',
            };
            final meRes = await _trackerSend(
              service,
              Uri.https('shikimori.one', '/api/users/whoami'),
              headers: headers,
            );
            final meData = _decodeTrackerJson(meRes, service);
            final userId = meData is Map ? _asPositiveInt(meData['id']) : null;
            if (userId == null) {
              throw StateError('Shikimori 无法识别当前账号');
            }
            final rateRes = await _trackerSend(
              service,
              Uri.https('shikimori.one', '/api/v2/user_rates', {
                'user_id': '$userId',
                'target_id': '$mediaId',
                'target_type': 'Manga',
              }),
              headers: headers,
            );
            final rateData = _decodeTrackerJson(rateRes, service);
            int? rateId;
            var remoteCurrent = 0.0;
            if (rateData is List &&
                rateData.isNotEmpty &&
                rateData.first is Map) {
              final first = rateData.first as Map;
              rateId = _asPositiveInt(first['id']);
              remoteCurrent = _asDouble(first['chapters']) ?? 0.0;
            }
            checkRollback(remoteCurrent);
            final target = (desiredProgress ?? remoteCurrent).round();
            checkBinding();
            final rateMap = <String, dynamic>{
              if (rateId == null) ...{
                'user_id': userId,
                'target_id': mediaId,
                'target_type': 'Manga',
              },
              'status': _toShikimoriStatus(resolvedStatus),
              'chapters': target,
              'score': resolvedScore.round().clamp(0, 10),
            };
            final writeRes = await _trackerSend(
              service,
              rateId != null
                  ? Uri.https('shikimori.one', '/api/v2/user_rates/$rateId')
                  : Uri.https('shikimori.one', '/api/v2/user_rates'),
              method: rateId != null ? 'PATCH' : 'POST',
              headers: headers,
              body: utf8.encode(jsonEncode({'user_rate': rateMap})),
            );
            final saved = _decodeTrackerJson(writeRes, service);
            actualProgress =
                (saved is Map ? _asDouble(saved['chapters']) : null) ??
                    target.toDouble();
          case 'mangabaka':
            final headers = {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            };
            final getRes = await _trackerSend(
              service,
              Uri.https('api.mangabaka.org', '/v1/my/library/$mediaId'),
              headers: headers,
              allow404: true,
            );
            final exists = getRes.status == 200;
            var remoteCurrent = 0.0;
            if (exists) {
              final data = _decodeTrackerJson(getRes, service);
              final root = (data is Map && data['data'] is Map)
                  ? data['data'] as Map
                  : (data is Map ? data : null);
              if (root != null) {
                final entry = (root['library'] is Map)
                    ? root['library'] as Map
                    : (root['library_entry'] is Map)
                        ? root['library_entry'] as Map
                        : root;
                remoteCurrent = _asDouble(entry['progress_chapter'] ??
                        entry['chapters_read'] ??
                        entry['progress']) ??
                    0.0;
              }
            }
            checkRollback(remoteCurrent);
            final target = desiredProgress ?? remoteCurrent;
            checkBinding();
            final bodyMap = <String, dynamic>{
              'progress_chapter': _jsonProgressValue(service, target),
              'state': _toMangaBakaStatus(resolvedStatus),
              'rating': resolvedScore <= 0 ? null : resolvedScore,
              'is_private': resolvedPrivate,
              if (resolvedStart.isNotEmpty) 'start_date': resolvedStart,
              if (resolvedFinish.isNotEmpty) 'finish_date': resolvedFinish,
            };
            final writeRes = await _trackerSend(
              service,
              Uri.https('api.mangabaka.org', '/v1/my/library/$mediaId'),
              method: exists ? 'PATCH' : 'POST',
              headers: headers,
              body: utf8.encode(jsonEncode(bodyMap)),
            );
            if (writeRes.bytes.isNotEmpty) {
              final saved = _decodeTrackerJson(writeRes, service);
              final root = (saved is Map && saved['data'] is Map)
                  ? saved['data'] as Map
                  : (saved is Map ? saved : null);
              final entry = root == null
                  ? null
                  : (root['library'] is Map)
                      ? root['library'] as Map
                      : (root['library_entry'] is Map)
                          ? root['library_entry'] as Map
                          : root;
              actualProgress = (entry != null
                      ? _asDouble(entry['progress_chapter'] ??
                          entry['chapters_read'] ??
                          entry['progress'])
                      : null) ??
                  target;
            } else {
              actualProgress = target;
            }
        }

        // Persist locally only after remote succeeded and binding is still intact.
        if (serviceTrack(bookId, service)?['media'] != mediaId) {
          throw StateError('追踪绑定已变更');
        }
        if (_disposed) return actualProgress;
        if (service == 'anilist') {
          db.execute('UPDATE tracks SET synced=? WHERE book=? AND media=?',
              [actualProgress.floor(), bookId, mediaId]);
          final meta = _readJsonOption('track.anilist.meta.$bookId');
          meta['status'] = resolvedStatus;
          meta['score'] = resolvedScore;
          meta['startDate'] = resolvedStart;
          meta['finishDate'] = resolvedFinish;
          meta['private'] = resolvedPrivate;
          setOption('track.anilist.meta.$bookId', jsonEncode(meta));
        } else {
          final latest = serviceTrack(bookId, service);
          final savedPayload = <String, dynamic>{
            'media': mediaId,
            'synced': actualProgress.floor(),
            if (service == 'mangabaka') 'syncedProgress': actualProgress,
            'title': latest?['title'] as String? ?? binding['title'] as String,
            'status': resolvedStatus,
            'score': resolvedScore,
            'startDate': resolvedStart,
            'finishDate': resolvedFinish,
            'private': resolvedPrivate,
          };
          setOption('track.$service.$bookId', jsonEncode(savedPayload));
        }
        _changed();
        return actualProgress;
      });

  Future<int> pushServiceTrack(int bookId, String service,
      {num? progress}) async {
    _validateTrackerService(service);
    final validatedTarget = progress != null
        ? _validateTrackerProgressValue(service, progress)
        : null;
    if (service == 'anilist') {
      return pushTrack(bookId, progress: validatedTarget?.round());
    }
    return _syncLock.synchronized(() async {
        final binding = serviceTrack(bookId, service);
        if (binding == null) throw StateError('尚未绑定');
        final mediaId = binding['media'] as int;
        final target = validatedTarget ?? completed(bookId).toDouble();
        if (target < 1 && progress == null) {
          throw StateError('未找到读完的章节编号，请手动指定进度');
        }
        final token = secret('tracker.$service');
        if (token.isEmpty) {
          throw StateError('请先配置 ${trackerLabel(service)} 访问令牌');
        }
        final hasMeta = _hasStoredMeta(bookId, service);
        final rawMeta = _readJsonOption('track.$service.$bookId');
        final storedStatus = rawMeta.containsKey('status')
            ? _normalizeOptionalStatus(rawMeta['status'])
            : '';
        final hasStatus = storedStatus.isNotEmpty;
        final hasScore = rawMeta.containsKey('score');
        final hasPrivate = rawMeta.containsKey('private');
        final hasStart =
            rawMeta.containsKey('startDate') && (binding['startDate'] as String).isNotEmpty;
        final hasFinish =
            rawMeta.containsKey('finishDate') && (binding['finishDate'] as String).isNotEmpty;
        final statusStr = hasStatus ? storedStatus : binding['status'] as String;
        final scoreVal = binding['score'] as double;
        final startDate = binding['startDate'] as String;
        final finishDate = binding['finishDate'] as String;
        final isPrivate = binding['private'] as bool;
        final int actual;
        double? actualDecimal;
        switch (service) {
          case 'bangumi':
            final headers = {
              'Authorization': 'Bearer $token',
              'User-Agent': 'Yomihime',
              'Content-Type': 'application/json',
            };
            final getRes = await _trackerSend(
              service,
              Uri.https('api.bgm.tv', '/v0/users/-/collections/$mediaId'),
              headers: headers,
              allow404: true,
            );
            var exists = false;
            var current = 0;
            if (getRes.status == 200) {
              exists = true;
              final data = _decodeTrackerJson(getRes, service);
              if (data is Map) {
                current = _asInt(data['ep_status']) ?? 0;
              }
            }
            if (current >= target && !hasMeta) {
              actual = current;
            } else {
              final desired = (current < target ? target : current).round();
              if (serviceTrack(bookId, service)?['media'] != mediaId) {
                throw StateError('追踪绑定已变更');
              }
              final Map<String, dynamic> bodyMap;
              if (!hasMeta) {
                bodyMap = exists
                    ? {'ep_status': desired}
                    : {'type': 3, 'ep_status': desired};
              } else {
                bodyMap = {
                  if (hasStatus)
                    'type': _toBangumiType(storedStatus)
                  else if (!exists)
                    'type': 3,
                  'ep_status': desired,
                  if (hasPrivate) 'private': isPrivate,
                };
                final rate = scoreVal.round().clamp(0, 10);
                if (hasScore && rate > 0) bodyMap['rate'] = rate;
              }
              final writeRes = await _trackerSend(
                service,
                Uri.https('api.bgm.tv', '/v0/users/-/collections/$mediaId'),
                method: exists ? 'PATCH' : 'POST',
                headers: headers,
                body: utf8.encode(jsonEncode(bodyMap)),
              );
              if (writeRes.bytes.isNotEmpty) {
                final saved = _decodeTrackerJson(writeRes, service);
                final savedEp =
                    saved is Map ? _asInt(saved['ep_status']) : null;
                actual =
                    (savedEp != null && savedEp >= desired) ? savedEp : desired;
              } else {
                actual = desired;
              }
            }
          case 'mal':
            final authHeaders = {'Authorization': 'Bearer $token'};
            final getRes = await _trackerSend(
              service,
              Uri.https('api.myanimelist.net', '/v2/manga/$mediaId', {
                'fields': 'my_list_status',
              }),
              headers: authHeaders,
            );
            final data = _decodeTrackerJson(getRes, service);
            if (data is! Map) {
              throw StateError('MyAnimeList 返回的数据格式无效');
            }
            final status = data['my_list_status'];
            final current =
                status is Map ? (_asInt(status['num_chapters_read']) ?? 0) : 0;
            if (current >= target && !hasMeta) {
              actual = current;
            } else {
              final desired = (current < target ? target : current).round();
              if (serviceTrack(bookId, service)?['media'] != mediaId) {
                throw StateError('追踪绑定已变更');
              }
              final String bodyStr;
              if (!hasMeta) {
                bodyStr = 'num_chapters_read=$desired';
              } else {
                final params = <String, String>{
                  'num_chapters_read': '$desired',
                  if (hasStatus) 'status': storedStatus,
                };
                final malScore = scoreVal.round().clamp(0, 10);
                if (hasScore && malScore > 0) params['score'] = '$malScore';
                if (hasStart) params['start_date'] = startDate;
                if (hasFinish) params['finish_date'] = finishDate;
                bodyStr = Uri(queryParameters: params).query;
              }
              final writeRes = await _trackerSend(
                service,
                Uri.https(
                    'api.myanimelist.net', '/v2/manga/$mediaId/my_list_status'),
                method: 'PATCH',
                headers: {
                  ...authHeaders,
                  'Content-Type': 'application/x-www-form-urlencoded',
                },
                body: utf8.encode(bodyStr),
              );
              final saved = _decodeTrackerJson(writeRes, service);
              final savedRead =
                  saved is Map ? _asInt(saved['num_chapters_read']) : null;
              actual = (savedRead != null && savedRead >= desired)
                  ? savedRead
                  : desired;
            }
          case 'kitsu':
            final headers = {
              'Authorization': 'Bearer $token',
              'Accept': 'application/vnd.api+json',
              'Content-Type': 'application/vnd.api+json',
            };
            final meRes = await _trackerSend(
              service,
              Uri.https('kitsu.io', '/api/edge/users', {
                'filter[self]': 'true',
              }),
              headers: headers,
            );
            final meData = _decodeTrackerJson(meRes, service);
            final meList = meData is Map ? meData['data'] : null;
            if (meList is! List || meList.isEmpty || meList.first is! Map) {
              throw StateError('Kitsu 无法识别当前账号');
            }
            final rawUserId = (meList.first as Map)['id'];
            final userId = rawUserId == null ? '' : '$rawUserId'.trim();
            if (userId.isEmpty) {
              throw StateError('Kitsu 无法识别当前账号');
            }
            final entryRes = await _trackerSend(
              service,
              Uri.https('kitsu.io', '/api/edge/library-entries', {
                'filter[userId]': userId,
                'filter[mangaId]': '$mediaId',
              }),
              headers: headers,
            );
            final entryData = _decodeTrackerJson(entryRes, service);
            final entryList = entryData is Map ? entryData['data'] : null;
            String? entryId;
            var current = 0;
            if (entryList is List &&
                entryList.isNotEmpty &&
                entryList.first is Map) {
              final first = entryList.first as Map;
              final rawEntryId = first['id'];
              final parsedEntryId =
                  rawEntryId == null ? '' : '$rawEntryId'.trim();
              if (parsedEntryId.isEmpty) {
                throw StateError('Kitsu 返回的数据格式无效');
              }
              entryId = parsedEntryId;
              final attrs = first['attributes'];
              if (attrs is Map) {
                current = _asInt(attrs['progress']) ?? 0;
              }
            }
            if (current >= target && !hasMeta) {
              actual = current;
            } else {
              final desired = (current < target ? target : current).round();
              if (serviceTrack(bookId, service)?['media'] != mediaId) {
                throw StateError('追踪绑定已变更');
              }
              final attrs = <String, dynamic>{'progress': desired};
              if (hasMeta && hasStatus) {
                attrs['status'] = _toKitsuStatus(storedStatus);
              } else if (entryId == null) {
                attrs['status'] = _toKitsuStatus(statusStr);
              }
              if (hasMeta) {
                if (hasScore && scoreVal > 0) {
                  attrs['ratingTwenty'] = (scoreVal * 2).round().clamp(2, 20);
                }
                if (hasPrivate) attrs['private'] = isPrivate;
                if (hasStart) attrs['startedAt'] = startDate;
                if (hasFinish) attrs['finishedAt'] = finishDate;
              }
              final writeRes = await _trackerSend(
                service,
                entryId != null
                    ? Uri.https(
                        'kitsu.io', '/api/edge/library-entries/$entryId')
                    : Uri.https('kitsu.io', '/api/edge/library-entries'),
                method: entryId != null ? 'PATCH' : 'POST',
                headers: headers,
                body: utf8.encode(jsonEncode(entryId != null
                    ? {
                        'data': {
                          'id': entryId,
                          'type': 'libraryEntries',
                          'attributes': attrs,
                        }
                      }
                    : {
                        'data': {
                          'type': 'libraryEntries',
                          'attributes': attrs,
                          'relationships': {
                            'manga': {
                              'data': {'type': 'manga', 'id': '$mediaId'}
                            },
                            'user': {
                              'data': {'type': 'users', 'id': userId}
                            },
                          },
                        }
                      })),
              );
              final saved = _decodeTrackerJson(writeRes, service);
              final savedProgress = saved is Map &&
                      saved['data'] is Map &&
                      (saved['data'] as Map)['attributes'] is Map
                  ? _asInt(((saved['data'] as Map)['attributes'] as Map)['progress'])
                  : null;
              actual = (savedProgress != null && savedProgress >= desired)
                  ? savedProgress
                  : desired;
            }
          case 'mangaupdates':
            final headers = {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            };
            final getRes = await _trackerSend(
              service,
              Uri.https('api.mangaupdates.com', '/v1/lists/series/$mediaId'),
              headers: headers,
              allow404: true,
            );
            var exists = false;
            var current = 0;
            if (getRes.status == 200) {
              exists = true;
              final data = _decodeTrackerJson(getRes, service);
              if (data is Map && data['status'] is Map) {
                current = _asInt((data['status'] as Map)['chapter']) ?? 0;
              }
            }
            if (current >= target && !hasMeta) {
              actual = current;
            } else {
              final desired = (current < target ? target : current).round();
              if (serviceTrack(bookId, service)?['media'] != mediaId) {
                throw StateError('追踪绑定已变更');
              }
              final muItem = <String, dynamic>{
                'series': {'id': mediaId},
                if (hasMeta && hasStatus)
                  'list_id': _toMangaUpdatesListId(storedStatus)
                else if (!exists)
                  'list_id': 0,
                'status': {'chapter': desired},
              };
              await _trackerSend(
                service,
                Uri.parse(exists
                    ? 'https://api.mangaupdates.com/v1/lists/series/update'
                    : 'https://api.mangaupdates.com/v1/lists/series'),
                method: 'POST',
                headers: headers,
                body: utf8.encode(jsonEncode([muItem])),
              );
              actual = desired;
            }
          case 'shikimori':
            final headers = {
              'Authorization': 'Bearer $token',
              'User-Agent': 'Yomihime',
              'Content-Type': 'application/json',
            };
            final meRes = await _trackerSend(
              service,
              Uri.https('shikimori.one', '/api/users/whoami'),
              headers: headers,
            );
            final meData = _decodeTrackerJson(meRes, service);
            final userId = meData is Map ? _asPositiveInt(meData['id']) : null;
            if (userId == null) {
              throw StateError('Shikimori 无法识别当前账号');
            }
            final rateRes = await _trackerSend(
              service,
              Uri.https('shikimori.one', '/api/v2/user_rates', {
                'user_id': '$userId',
                'target_id': '$mediaId',
                'target_type': 'Manga',
              }),
              headers: headers,
            );
            final rateData = _decodeTrackerJson(rateRes, service);
            int? rateId;
            var current = 0;
            if (rateData is List &&
                rateData.isNotEmpty &&
                rateData.first is Map) {
              final first = rateData.first as Map;
              rateId = _asPositiveInt(first['id']);
              current = _asInt(first['chapters']) ?? 0;
            }
            if (current >= target && !hasMeta) {
              actual = current;
            } else {
              final desired = (current < target ? target : current).round();
              if (serviceTrack(bookId, service)?['media'] != mediaId) {
                throw StateError('追踪绑定已变更');
              }
              final rateMap = <String, dynamic>{
                if (rateId == null) ...{
                  'user_id': userId,
                  'target_id': mediaId,
                  'target_type': 'Manga',
                  'status': _toShikimoriStatus(statusStr),
                },
                'chapters': desired,
              };
              if (hasMeta) {
                if (hasStatus) rateMap['status'] = _toShikimoriStatus(storedStatus);
                final shikiScore = scoreVal.round().clamp(0, 10);
                if (hasScore && shikiScore > 0) rateMap['score'] = shikiScore;
              }
              final writeRes = await _trackerSend(
                service,
                rateId != null
                    ? Uri.https('shikimori.one', '/api/v2/user_rates/$rateId')
                    : Uri.https('shikimori.one', '/api/v2/user_rates'),
                method: rateId != null ? 'PATCH' : 'POST',
                headers: headers,
                body: utf8.encode(jsonEncode({'user_rate': rateMap})),
              );
              final saved = _decodeTrackerJson(writeRes, service);
              final savedCh =
                  saved is Map ? _asInt(saved['chapters']) : null;
              actual =
                  (savedCh != null && savedCh >= desired) ? savedCh : desired;
            }
          case 'mangabaka':
            final headers = {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            };
            final getRes = await _trackerSend(
              service,
              Uri.https('api.mangabaka.org', '/v1/my/library/$mediaId'),
              headers: headers,
              allow404: true,
            );
            final exists = getRes.status == 200;
            var current = 0.0;
            if (exists) {
              final data = _decodeTrackerJson(getRes, service);
              final root = (data is Map && data['data'] is Map)
                  ? data['data'] as Map
                  : (data is Map ? data : null);
              if (root != null) {
                final entry = (root['library'] is Map)
                    ? root['library'] as Map
                    : (root['library_entry'] is Map)
                        ? root['library_entry'] as Map
                        : root;
                current = _asDouble(entry['progress_chapter'] ??
                        entry['chapters_read'] ??
                        entry['progress']) ??
                    0.0;
              }
            }
            if (current >= target && !hasMeta) {
              actualDecimal = current;
              actual = current.floor();
            } else {
              final desired = current < target ? target : current;
              if (serviceTrack(bookId, service)?['media'] != mediaId) {
                throw StateError('追踪绑定已变更');
              }
              final bodyMap = <String, dynamic>{
                'progress_chapter': _jsonProgressValue(service, desired),
              };
              if (hasMeta) {
                if (hasStatus) bodyMap['state'] = _toMangaBakaStatus(storedStatus);
                if (hasScore && scoreVal > 0) bodyMap['rating'] = scoreVal;
                if (hasPrivate) bodyMap['is_private'] = isPrivate;
                if (hasStart) bodyMap['start_date'] = startDate;
                if (hasFinish) bodyMap['finish_date'] = finishDate;
              }
              final writeRes = await _trackerSend(
                service,
                Uri.https('api.mangabaka.org', '/v1/my/library/$mediaId'),
                method: exists ? 'PATCH' : 'POST',
                headers: headers,
                body: utf8.encode(jsonEncode(bodyMap)),
              );
              if (writeRes.bytes.isNotEmpty) {
                final saved = _decodeTrackerJson(writeRes, service);
                final root = (saved is Map && saved['data'] is Map)
                    ? saved['data'] as Map
                    : (saved is Map ? saved : null);
                final entry = root == null
                    ? null
                    : (root['library'] is Map)
                        ? root['library'] as Map
                        : (root['library_entry'] is Map)
                            ? root['library_entry'] as Map
                            : root;
                final savedProgress = entry != null
                    ? _asDouble(entry['progress_chapter'] ??
                        entry['chapters_read'] ??
                        entry['progress'])
                    : null;
                final nextDec =
                    (savedProgress != null && savedProgress >= desired)
                        ? savedProgress
                        : desired;
                actualDecimal = nextDec;
                actual = nextDec.floor();
              } else {
                actualDecimal = desired;
                actual = desired.floor();
              }
            }
          default:
            throw ArgumentError.value(service, 'service', '不支持的追踪服务');
        }
        if (_disposed) return actual;
        final latest = serviceTrack(bookId, service);
        if (latest == null || latest['media'] != mediaId) {
          throw StateError('追踪绑定已变更');
        }
        final savedPayload = <String, dynamic>{
          'media': mediaId,
          'synced': actual,
          if (service == 'mangabaka')
            'syncedProgress': actualDecimal ?? actual.toDouble(),
          'title': latest['title'] as String? ?? '',
        };
        if (_hasStoredMeta(bookId, service)) {
          final prevRaw = _readJsonOption('track.$service.$bookId');
          if (prevRaw.containsKey('status')) {
            savedPayload['status'] = prevRaw['status'];
          }
          if (prevRaw.containsKey('score')) {
            savedPayload['score'] = prevRaw['score'];
          }
          if (prevRaw.containsKey('startDate')) {
            savedPayload['startDate'] = prevRaw['startDate'];
          }
          if (prevRaw.containsKey('finishDate')) {
            savedPayload['finishDate'] = prevRaw['finishDate'];
          }
          if (prevRaw.containsKey('private')) {
            savedPayload['private'] = prevRaw['private'];
          }
        }
        setOption('track.$service.$bookId', jsonEncode(savedPayload));
        _changed();
        return actual;
      });
  }

  Future<String> testDavConnection({bool createMissingDir = true}) async {
    final base = checkedEndpoint(option('dav'));
    if (base.hasQuery || base.hasFragment) {
      throw const FormatException('请填写现有 WebDAV 文件夹');
    }
    final cleanFolder = sanitizeDavFolder(option('dav.folder'));
    final uri = resolveDavFolderUri();
    final user = option('davUser');
    final headers = <String, String>{
      if (user.isNotEmpty)
        'Authorization':
            'Basic ${base64Encode(utf8.encode("$user:${secret('dav')}"))}',
    };
    final Reply r;
    try {
      r = await exchange(
        uri,
        method: 'PROPFIND',
        headers: {...headers, 'Depth': '0'},
        limit: 4 * 1024 * 1024,
      );
    } on TimeoutException {
      throw StateError('WebDAV 连接超时，请稍后重试');
    }
    if (r.status == 200 || r.status == 207) {
      return 'WebDAV 连接正常（HTTP ${r.status}）';
    }
    if (r.status == 401 || r.status == 403) {
      throw StateError('WebDAV 身份验证或权限失败（HTTP ${r.status}），请检查用户名和密码');
    }
    if (r.status == 404 && createMissingDir) {
      final baseSegments = base.pathSegments.where((s) => s.isNotEmpty).toList();
      final folderSegments =
          cleanFolder.isEmpty ? const <String>[] : cleanFolder.split('/');
      final targets = <Uri>[];
      if (folderSegments.isEmpty) {
        targets.add(uri);
      } else {
        final current = <String>[...baseSegments];
        for (final seg in folderSegments) {
          current.add(seg);
          targets.add(base.replace(pathSegments: [...current, '']));
        }
      }
      for (var i = 0; i < targets.length; i++) {
        final target = targets[i];
        final isFinal = i == targets.length - 1;
        final Reply mk;
        try {
          mk = await exchange(
            target,
            method: 'MKCOL',
            headers: headers,
            limit: 1024 * 1024,
          );
        } on TimeoutException {
          throw StateError('WebDAV 创建目录超时，请稍后重试');
        }
        if (mk.status == 401 || mk.status == 403) {
          throw StateError('WebDAV 创建目录失败：身份验证或权限不足（HTTP ${mk.status}）');
        }
        if (mk.status == 200 ||
            mk.status == 201 ||
            mk.status == 204 ||
            (!isFinal && mk.status == 405)) {
          continue;
        }
        if (isFinal && (mk.status == 301 || mk.status == 405)) {
          // Verify the directory actually exists instead of blindly trusting 301/405.
          final verify = await exchange(
            uri,
            method: 'PROPFIND',
            headers: {...headers, 'Depth': '0'},
            limit: 4 * 1024 * 1024,
          );
          if (verify.status == 200 || verify.status == 207) continue;
        }
        throw StateError('WebDAV 创建目录失败（HTTP ${mk.status}）');
      }
      return '已创建 WebDAV 目录并验证连接';
    }
    if (r.status == 404) {
      throw StateError('WebDAV 目录不存在（HTTP 404）');
    }
    throw StateError('WebDAV 连接测试失败（HTTP ${r.status}）');
  }

  String get koPolicy {
    final raw = option('ko.policy', 'ask');
    return _koPolicies.contains(raw) ? raw : 'ask';
  }

  void setKoPolicy(String policy) {
    if (!_koPolicies.contains(policy)) {
      throw ArgumentError.value(policy, 'policy', '不支持的 KOReader 冲突策略');
    }
    setOption('ko.policy', policy);
  }

  String get koBackwardPolicy {
    final raw = option('ko.backward', 'keep_local');
    return _koPolicies.contains(raw) ? raw : 'keep_local';
  }

  void setKoBackwardPolicy(String policy) {
    if (!_koPolicies.contains(policy)) {
      throw ArgumentError.value(policy, 'policy', '不支持的 KOReader 冲突策略');
    }
    setOption('ko.backward', policy);
  }

  double? get koPercentageTolerance {
    final n = double.tryParse(option('ko.percentage'));
    return n != null && n >= 0 && n <= 1 ? n : null;
  }

  void setKoPercentageTolerance(double? value) {
    if (value != null && (!value.isFinite || value < 0 || value > 1)) {
      throw ArgumentError.value(value, 'value', '容差须在 0 到 1 之间');
    }
    setOption('ko.percentage', value?.toString() ?? '');
    _changed();
  }

  String get koToleranceLabel => koPercentageTolerance == null
      ? '$koTolerance 页'
      : '${(koPercentageTolerance! * 100).toStringAsFixed(1)}%';

  String get koChecksumMode {
    final raw = option('ko.checksum', 'filename');
    return _koChecksumModes.contains(raw) ? raw : 'filename';
  }

  void setKoChecksumMode(String mode) {
    if (!_koChecksumModes.contains(mode)) {
      throw ArgumentError.value(mode, 'mode', '不支持的 KOReader 校验模式');
    }
    setOption('ko.checksum', mode);
  }

  int get koTolerance =>
      (int.tryParse(option('ko.tolerance', '0')) ?? 0).clamp(0, 50);

  void setKoTolerance(int pages) {
    setOption('ko.tolerance', '${pages.clamp(0, 50)}');
  }

  Future<String> koSync(
    JsonMap chapter, {
    required bool push,
    Future<bool> Function(int localPage, int remotePage)? confirmOverwrite,
  }) =>
      _syncLock.synchronized(() async {
        final path = chapter['url'] as String;
        if (book(chapter['book'])['source'] != 'local' ||
            !_archives.contains(p.extension(path).toLowerCase())) {
          throw StateError('KOReader 同步仅支持本地 CBZ / ZIP 压缩包（可在设置中切换文件名或内容哈希匹配）');
        }
        final mode = koChecksumMode;
        final baseName = p.basename(path);
        if (mode == 'filename') {
          final collisions = rows(
            '''SELECT c.id, c.url FROM chapters c JOIN books b ON c.book=b.id
             WHERE b.source='local' AND c.id!=?''',
            [chapter['id']],
          ).where((r) => p.basename(r['url'] as String) == baseName).toList();
          if (collisions.isNotEmpty) {
            throw StateError('检测到同名压缩包文件（$baseName），已停止 KOReader 同步以避免进度冲突');
          }
        }
        final rawBase = option('ko').trim();
        final user = option('koUser');
        final authKey = secret('ko');
        if (rawBase.isEmpty || user.isEmpty || authKey.isEmpty) {
          throw StateError('请先在更多中设置 KOReader 同步');
        }
        final base = rawBase.replaceFirst(RegExp('/+\$'), '');
        final String name;
        if (mode == 'content') {
          final file = File(path);
          if (!file.existsSync()) {
            throw StateError('本地压缩包文件不存在');
          }
          name = (await md5.bind(file.openRead()).first).toString();
        } else {
          name = md5.convert(utf8.encode(baseName)).toString();
        }
        final url = checkedEndpoint('$base/syncs/progress');
        final headers = {
          'x-auth-user': user,
          'x-auth-key': authKey,
          'accept': 'application/vnd.koreader.v1+json',
          'content-type': 'application/json'
        };
        final total = (await pages(book(chapter['book']), chapter)).length;
        final page = chapter['page'] as int;
        if (page < 1 || page > total) throw StateError('该章节页数已改变');
        final Reply res;
        try {
          res = await exchange(push ? url : url.resolve('progress/$name'),
              method: push ? 'PUT' : 'GET',
              headers: headers,
              body: push
                  ? utf8.encode(jsonEncode({
                      'document': name,
                      'progress': '$page',
                      'percentage': page / total,
                      'device': 'Yomihime',
                      'device_id': option('device')
                    }))
                  : null);
        } on TimeoutException {
          throw StateError('KOReader 请求超时，请稍后重试');
        }
        if (res.status == 401 || res.status == 403) {
          throw StateError('KOReader 身份验证失败（HTTP ${res.status}），请检查用户名和密码');
        }
        if (!push && res.status == 404) {
          throw StateError('KOReader 远端暂无此章节的进度记录');
        }
        if (res.status < 200 || res.status >= 300) {
          throw StateError('KOReader 请求失败 HTTP ${res.status}');
        }
        if (push) return '已上传第 $page 页';
        final dynamic remote;
        try {
          remote = jsonDecode(utf8.decode(res.bytes));
        } catch (_) {
          throw StateError('KOReader 返回的数据格式无效');
        }
        if (remote is! Map) throw StateError('KOReader 返回的数据格式无效');
        final next = int.tryParse('${remote['progress']}');
        if (next == null || next < 1 || next > total) {
          throw StateError('远端页码无效');
        }
        final fresh =
            rows('SELECT page FROM chapters WHERE id=?', [chapter['id']])
                .single['page'] as int;
        if (next == fresh) return '本机进度更靠前或一致';
        final policy = next > fresh ? koPolicy : koBackwardPolicy;
        if (policy == 'disabled') return '该方向的进度同步已关闭';
        final delta = (next - fresh).abs();
        final ratio = koPercentageTolerance;
        if (ratio == null ? delta <= koTolerance : delta / total <= ratio) {
          return '进度差异在容差范围内，已跳过';
        }
        if (policy == 'keep_local') {
          return '已按策略保留本机进度';
        }
        if (policy == 'ask') {
          final confirmed =
              confirmOverwrite != null && await confirmOverwrite(fresh, next);
          if (!confirmed) {
            return '已取消同步，保留本机进度';
          }
        }
        if (rows('SELECT page FROM chapters WHERE id=?', [chapter['id']])
                .firstOrNull?['page'] !=
            fresh) {
          return '阅读进度已变化，请重新同步';
        }
        progress(chapter['id'], next, total, finished: next == total);
        _changed();
        return '已同步到第 $next 页';
      });

  void configure(
    String type,
    String endpoint,
    String user,
    String password, {
    String? folder,
  }) {
    if (endpoint.isNotEmpty) {
      final parsed = checkedEndpoint(endpoint);
      if (parsed.hasQuery || parsed.hasFragment) {
        throw const FormatException('请填写无查询参数的服务地址');
      }
    }
    final cleanFolder =
        type == 'dav' && folder != null ? sanitizeDavFolder(folder) : null;
    _transaction(() {
      if (type == 'ko' && option('device').isEmpty) {
        setOption(
            'device',
            sha256
                .convert(utf8.encode('$_now-${home.path}'))
                .toString()
                .substring(0, 24));
      }
      if (endpoint != option(type) ||
          option('${type}User') != user ||
          password.isNotEmpty ||
          endpoint.isEmpty) {
        setSecret(
            type,
            password.isEmpty
                ? ''
                : type == 'ko'
                    ? md5.convert(utf8.encode(password)).toString()
                    : password);
      }
      setOption(type, endpoint);
      setOption('${type}User', user);
      if (type == 'dav') {
        if (endpoint.isEmpty) {
          setOption('dav.folder', '');
        } else if (cleanFolder != null) {
          setOption('dav.folder', cleanFolder);
        }
      }
    });
  }

  void schedule() {
    if (_timer != null) return;
    _timer = Timer.periodic(
        const Duration(minutes: 1), (_) => unawaited(runTasks()));
    unawaited(runTasks());
  }

  Future<void> runTasks({bool force = false, DateTime Function()? now}) async {
    if (_running || _disposed) return;
    _running = true;
    final errors = <String>[];
    var ran = false;
    try {
      for (final task in ['refresh', 'plugins', 'backup', 'dav', 'track']) {
        final hours = int.tryParse(option('interval.$task')) ?? 0;
        if (hours <= 0 || _disposed) continue;
        final nowTime = _clockNow(now);
        final nowUs = nowTime.microsecondsSinceEpoch;
        final cycleUs = Duration(hours: hours).inMicroseconds;
        final lastSuccess = int.tryParse(option('run.$task')) ?? 0;
        final lastAttempt = int.tryParse(option('attempt.$task')) ?? 0;
        final fails = int.tryParse(option('fail.$task')) ?? 0;
        final clockSkewBack = const Duration(minutes: 5).inMicroseconds;
        final elapsedSinceSuccess = nowUs - lastSuccess;
        final dueBySuccess = lastSuccess == 0 ||
            elapsedSinceSuccess >= cycleUs ||
            elapsedSinceSuccess < -clockSkewBack;
        if (!force) {
          if (!dueBySuccess) continue;
          if (fails > 0 && lastAttempt > 0) {
            final elapsedSinceAttempt = nowUs - lastAttempt;
            final backoffUs = _retryBackoffUs(fails, cycleUs);
            if (elapsedSinceAttempt >= -clockSkewBack &&
                elapsedSinceAttempt < backoffUs) {
              continue;
            }
          }
        }
        ran = true;
        setOption('attempt.$task', '$nowUs');
        var taskFailed = false;
        try {
          switch (task) {
            case 'refresh':
              for (final b in books) {
                if (_disposed) return;
                final id = b['id'] as int;
                if (!shouldUpdateBook(id)) continue;
                try {
                  await updateBook(b);
                } catch (error) {
                  if (!_disposed) {
                    recordUpdateError(b['title'], error.toString(), bookId: id);
                  }
                  taskFailed = true;
                  errors.add('更新 ${b["title"]} 失败');
                }
              }
            case 'plugins':
              for (final r in repos.where((e) => e['automatic'] == 1)) {
                if (_disposed) return;
                try {
                  for (final e in (await catalog(r['url'])).where(upgrade)) {
                    if (_disposed ||
                        !repos.any((row) =>
                            row['url'] == r['url'] && row['automatic'] == 1)) {
                      break;
                    }
                    try {
                      await installEntry(e, automatic: true);
                    } catch (err) {
                      taskFailed = true;
                      errors.add('${e["name"]} 更新失败：$err');
                    }
                  }
                } catch (_) {
                  taskFailed = true;
                  errors.add('检查仓库更新失败');
                }
              }
            case 'backup':
              await backup(now: () => nowTime, prune: true);
            case 'dav':
              await syncDav(now: () => nowTime);
            case 'track':
              if (shouldSyncProgress?.call(false) != true) break;
              for (final svc in kTrackerServices) {
                if (_disposed) return;
                if (svc == 'anilist') {
                  for (final t in rows('SELECT * FROM tracks')) {
                    if (_disposed) return;
                    if (shouldSyncProgress?.call(false) != true) break;
                    final bookId = t['book'] as int;
                    if (isBookHidden(bookId)) continue;
                    if (completed(bookId) > (t['synced'] as int)) {
                      try {
                        if (shouldSyncProgress?.call(false) != true) break;
                        if (isBookHidden(bookId)) continue;
                        await pushTrack(bookId);
                      } catch (_) {
                        taskFailed = true;
                        errors.add('追踪同步失败');
                      }
                    }
                  }
                } else {
                  final prefix = 'track.$svc.';
                  for (final row in rows(
                      'SELECT key FROM options WHERE substr(key, 1, length(?)) = ?',
                      [prefix, prefix])) {
                    if (_disposed) return;
                    if (shouldSyncProgress?.call(false) != true) break;
                    final key = row['key'] as String;
                    final bookId = int.tryParse(key.substring(prefix.length));
                    if (bookId == null) continue;
                    if (isBookHidden(bookId)) continue;
                    final binding = serviceTrack(bookId, svc);
                    if (binding == null) continue;
                    if (completed(bookId) > (binding['synced'] as int)) {
                      try {
                        if (shouldSyncProgress?.call(false) != true) break;
                        if (isBookHidden(bookId)) continue;
                        await pushServiceTrack(bookId, svc);
                      } catch (_) {
                        taskFailed = true;
                        errors.add('${trackerLabel(svc)} 追踪同步失败');
                      }
                    }
                  }
                }
              }
          }
        } catch (_) {
          taskFailed = true;
          errors.add('$task 执行失败');
        }
        if (_disposed) return;
        if (taskFailed) {
          setOption('fail.$task', '${fails + 1}');
        } else {
          setOption('run.$task', '$nowUs');
          setOption('fail.$task', '0');
        }
      }
    } finally {
      _running = false;
      if (!_disposed && ran) {
        setOption('taskStatus',
            '${_clockNow(now).toString().split(".").first} · ${errors.isEmpty ? "已完成" : errors.join("，")}');
        _changed();
      }
    }
  }
}
