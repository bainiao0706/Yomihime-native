/// Utilities for deriving short, human-readable display names from
/// Tachiyomi / Aniyomi / Suwayomi extension repository URLs.

const Set<String> _gitHosts = <String>{
  'github.com',
  'www.github.com',
  'raw.githubusercontent.com',
  'gist.githubusercontent.com',
  'gitlab.com',
  'www.gitlab.com',
  'codeberg.org',
  'gitea.com',
  'bitbucket.org',
  'git.sr.ht',
};

const Set<String> _jsDelivrHosts = <String>{
  'cdn.jsdelivr.net',
  'fastly.jsdelivr.net',
  'gcore.jsdelivr.net',
};

const List<String> _pagesSuffixes = <String>[
  '.github.io',
  '.gitlab.io',
  '.codeberg.page',
];

const int _maxUnwrapDepth = 8;

/// Extracts a concise display name (typically the repository owner/organization)
/// from an extension repository URL.
///
/// Supports `tachiyomi://` and `aniyomi://` deep links, GitHub proxy mirrors,
/// major Git hosts, jsDelivr `/gh/...` URLs, and GitHub/GitLab/Codeberg Pages.
String extractExtensionRepoName(String? rawUrl) {
  return _extractRepoIdentity(rawUrl).owner;
}

/// Builds a map from each URL in [urls] to its short display name.
///
/// When multiple distinct URLs resolve to the same owner name and have distinct
/// repository segments, only those colliding entries are disambiguated as
/// `owner/repo` (while non-colliding owners stay short).
Map<String, String> buildExtensionRepoDisplayNames(Iterable<String> urls) {
  final distinctUrls = urls.toSet();
  final identities = <String, _RepoIdentity>{
    for (final url in distinctUrls) url: _extractRepoIdentity(url),
  };

  final groupsByOwner = <String, List<String>>{};
  for (final url in distinctUrls) {
    final owner = identities[url]!.owner;
    if (owner.isEmpty) {
      continue;
    }
    final key = owner.toLowerCase();
    groupsByOwner.putIfAbsent(key, () => <String>[]).add(url);
  }

  final result = <String, String>{};
  for (final url in distinctUrls) {
    final identity = identities[url]!;
    if (identity.owner.isEmpty) {
      result[url] = '';
      continue;
    }

    final group = groupsByOwner[identity.owner.toLowerCase()]!;
    if (group.length > 1) {
      final distinctRepos = group
          .map((member) => (identities[member]!.repo ?? '').toLowerCase())
          .toSet();
      if (distinctRepos.length > 1 &&
          identity.repo != null &&
          identity.repo!.isNotEmpty) {
        result[url] = '${identity.owner}/${identity.repo}';
        continue;
      }
    }

    result[url] = identity.owner;
  }

  return result;
}

class _RepoIdentity {
  const _RepoIdentity({
    required this.owner,
    this.repo,
  });

  final String owner;
  final String? repo;
}

String _unwrapUrl(String rawUrl) {
  var current = rawUrl.trim();
  for (var depth = 0; depth < _maxUnwrapDepth && current.isNotEmpty; depth++) {
    final uri = Uri.tryParse(current);
    if (uri == null) {
      break;
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'tachiyomi' || scheme == 'aniyomi') {
      final nested = uri.queryParameters['url']?.trim();
      if (nested != null && nested.isNotEmpty && nested != current) {
        current = nested;
        continue;
      }
      break;
    }

    if (uri.host.isNotEmpty) {
      final strippedPath = uri.path.replaceFirst(RegExp(r'^/+'), '');
      final lowerPath = strippedPath.toLowerCase();
      if (lowerPath.startsWith('http://') || lowerPath.startsWith('https://')) {
        final rebuilt = uri.hasQuery ? '$strippedPath?${uri.query}' : strippedPath;
        final next = rebuilt.trim();
        if (next.isNotEmpty && next != current) {
          current = next;
          continue;
        }
      }
    }

    break;
  }
  return current;
}

_RepoIdentity _extractRepoIdentity(String? rawUrl) {
  if (rawUrl == null) {
    return const _RepoIdentity(owner: '');
  }

  final unwrapped = _unwrapUrl(rawUrl);
  if (unwrapped.isEmpty) {
    return const _RepoIdentity(owner: '');
  }

  final uri = Uri.tryParse(unwrapped);
  if (uri == null || uri.host.isEmpty) {
    return _RepoIdentity(owner: unwrapped);
  }

  final host = uri.host.toLowerCase();
  final segments = uri.pathSegments.where((segment) => segment.isNotEmpty).toList();

  if (_gitHosts.contains(host) && segments.isNotEmpty) {
    var owner = segments[0];
    if (host == 'git.sr.ht' && owner.startsWith('~')) {
      owner = owner.substring(1);
    }
    if (owner.isNotEmpty) {
      final repo = segments.length >= 2 ? segments[1] : null;
      return _RepoIdentity(owner: owner, repo: repo);
    }
  }

  if (_jsDelivrHosts.contains(host) &&
      segments.length >= 2 &&
      segments[0].toLowerCase() == 'gh') {
    final owner = segments[1];
    String? repo;
    if (segments.length >= 3) {
      final rawRepo = segments[2];
      final atIndex = rawRepo.indexOf('@');
      final cleanedRepo = atIndex >= 0 ? rawRepo.substring(0, atIndex) : rawRepo;
      if (cleanedRepo.isNotEmpty) {
        repo = cleanedRepo;
      }
    }
    return _RepoIdentity(owner: owner, repo: repo);
  }

  for (final suffix in _pagesSuffixes) {
    if (host.endsWith(suffix) && host.length > suffix.length) {
      final owner = host.substring(0, host.length - suffix.length);
      final repo = segments.length >= 2 ? segments[0] : null;
      return _RepoIdentity(owner: owner, repo: repo);
    }
  }

  final fallbackHost = host.startsWith('www.') ? host.substring(4) : host;
  return _RepoIdentity(owner: fallbackHost);
}
