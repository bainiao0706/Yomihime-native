import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/extension_repo_name.dart';

void main() {
  group('extractExtensionRepoName', () {
    test('returns empty string for null, empty, or whitespace', () {
      expect(extractExtensionRepoName(null), '');
      expect(extractExtensionRepoName(''), '');
      expect(extractExtensionRepoName('   \t\n  '), '');
    });

    test('extracts owner from GitHub and raw.githubusercontent URLs', () {
      expect(
        extractExtensionRepoName(
          'https://github.com/keiyoushi/extensions/raw/repo/index.pb',
        ),
        'keiyoushi',
      );
      expect(
        extractExtensionRepoName(
          'https://www.github.com/keiyoushi/extensions/raw/repo/index.min.json',
        ),
        'keiyoushi',
      );
      expect(
        extractExtensionRepoName(
          'https://raw.githubusercontent.com/yuzono/manga-repo/repo/index.min.json',
        ),
        'yuzono',
      );
      expect(
        extractExtensionRepoName(
          'https://gist.githubusercontent.com/someuser/123456/raw/index.min.json',
        ),
        'someuser',
      );
    });

    test('extracts owner from jsDelivr GitHub CDN URLs', () {
      expect(
        extractExtensionRepoName(
          'https://cdn.jsdelivr.net/gh/keiyoushi/extensions@repo/index.min.json',
        ),
        'keiyoushi',
      );
      expect(
        extractExtensionRepoName(
          'https://fastly.jsdelivr.net/gh/yuzono/manga-repo@repo/index.min.json',
        ),
        'yuzono',
      );
      expect(
        extractExtensionRepoName(
          'https://gcore.jsdelivr.net/gh/kohiden/extensions@main/index.min.json',
        ),
        'kohiden',
      );
    });

    test('extracts owner from GitLab, Codeberg, Gitea, Bitbucket, and SourceHut', () {
      expect(
        extractExtensionRepoName(
          'https://gitlab.com/myorg/extensions/-/raw/main/index.min.json',
        ),
        'myorg',
      );
      expect(
        extractExtensionRepoName(
          'https://www.gitlab.com/myorg/extensions/-/raw/main/index.min.json',
        ),
        'myorg',
      );
      expect(
        extractExtensionRepoName(
          'https://codeberg.org/cbuser/repo/raw/branch/main/index.min.json',
        ),
        'cbuser',
      );
      expect(
        extractExtensionRepoName(
          'https://gitea.com/gtuser/repo/raw/branch/main/index.min.json',
        ),
        'gtuser',
      );
      expect(
        extractExtensionRepoName(
          'https://bitbucket.org/bbuser/repo/raw/main/index.min.json',
        ),
        'bbuser',
      );
      expect(
        extractExtensionRepoName(
          'https://git.sr.ht/~user/extensions/blob/main/index.min.json',
        ),
        'user',
      );
    });

    test('extracts subdomain from github.io, gitlab.io, and codeberg.page', () {
      expect(
        extractExtensionRepoName(
          'https://keiyoushi.github.io/extensions/index.min.json',
        ),
        'keiyoushi',
      );
      expect(
        extractExtensionRepoName(
          'https://mygroup.gitlab.io/repo/index.min.json',
        ),
        'mygroup',
      );
      expect(
        extractExtensionRepoName(
          'https://cbowner.codeberg.page/index.min.json',
        ),
        'cbowner',
      );
    });

    test('unwraps GitHub proxy mirror prefixes', () {
      expect(
        extractExtensionRepoName(
          'https://mirror.ghproxy.com/https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.min.json',
        ),
        'keiyoushi',
      );
      expect(
        extractExtensionRepoName(
          'https://ghproxy.net/https://github.com/yuzono/manga-repo/raw/repo/index.pb',
        ),
        'yuzono',
      );
    });

    test('unwraps tachiyomi:// and aniyomi:// deep links recursively', () {
      expect(
        extractExtensionRepoName(
          'tachiyomi://add-repo?url=https%3A%2F%2Fraw.githubusercontent.com%2Fkeiyoushi%2Fextensions%2Frepo%2Findex.min.json',
        ),
        'keiyoushi',
      );
      expect(
        extractExtensionRepoName(
          'aniyomi://add-repo?url=https%3A%2F%2Fmirror.ghproxy.com%2Fhttps%3A%2F%2Fraw.githubusercontent.com%2Fyuzono%2Fanime-repo%2Frepo%2Findex.min.json',
        ),
        'yuzono',
      );
      expect(
        extractExtensionRepoName(
          'tachiyomi://add-repo?url=tachiyomi%3A%2F%2Fadd-repo%3Furl%3Dhttps%253A%252F%252Fgithub.com%252Fkeiyoushi%252Fextensions%252Fraw%252Frepo%252Findex.pb',
        ),
        'keiyoushi',
      );
    });

    test('falls back to lowercase host without leading www. for custom domains', () {
      expect(
        extractExtensionRepoName('https://extensions.suwayomi.org/index.pb'),
        'extensions.suwayomi.org',
      );
      expect(
        extractExtensionRepoName('https://WWW.Example.COM/repo/index.min.json'),
        'example.com',
      );
    });

    test('returns trimmed input when URL is unparseable or has no host', () {
      expect(extractExtensionRepoName('  not-a-valid-url  '), 'not-a-valid-url');
      expect(extractExtensionRepoName('/local/path/index.json'), '/local/path/index.json');
    });
  });

  group('buildExtensionRepoDisplayNames', () {
    test('disambiguates only colliding owners with distinct repos', () {
      const keiyoushiExt =
          'https://github.com/keiyoushi/extensions/raw/repo/index.pb';
      const keiyoushiOther =
          'https://github.com/keiyoushi/other-repo/raw/repo/index.pb';
      const yuzono =
          'https://raw.githubusercontent.com/yuzono/manga-repo/repo/index.min.json';

      final names = buildExtensionRepoDisplayNames(<String>[
        keiyoushiExt,
        keiyoushiOther,
        yuzono,
      ]);

      expect(names[keiyoushiExt], 'keiyoushi/extensions');
      expect(names[keiyoushiOther], 'keiyoushi/other-repo');
      expect(names[yuzono], 'yuzono');
    });

    test('handles jsDelivr @branch, proxy, and tachiyomi:// in disambiguation', () {
      const jsDelivrUrl =
          'https://cdn.jsdelivr.net/gh/keiyoushi/extensions@repo/index.min.json';
      const proxyUrl =
          'https://mirror.ghproxy.com/https://raw.githubusercontent.com/keiyoushi/other-repo/repo/index.min.json';
      const tachiyomiUrl =
          'tachiyomi://add-repo?url=https%3A%2F%2Fraw.githubusercontent.com%2Fyuzono%2Fmanga-repo%2Frepo%2Findex.min.json';

      final names = buildExtensionRepoDisplayNames(<String>[
        jsDelivrUrl,
        proxyUrl,
        tachiyomiUrl,
      ]);

      expect(names[jsDelivrUrl], 'keiyoushi/extensions');
      expect(names[proxyUrl], 'keiyoushi/other-repo');
      expect(names[tachiyomiUrl], 'yuzono');
    });

    test('keeps short owner name when duplicate URL or same owner+repo appears', () {
      const rawUrl =
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.min.json';
      const jsDelivrSameRepo =
          'https://cdn.jsdelivr.net/gh/keiyoushi/extensions@repo/index.min.json';

      final sameRepoNames = buildExtensionRepoDisplayNames(<String>[
        rawUrl,
        jsDelivrSameRepo,
      ]);
      expect(sameRepoNames[rawUrl], 'keiyoushi');
      expect(sameRepoNames[jsDelivrSameRepo], 'keiyoushi');

      final duplicateUrlNames = buildExtensionRepoDisplayNames(<String>[
        rawUrl,
        rawUrl,
      ]);
      expect(duplicateUrlNames.length, 1);
      expect(duplicateUrlNames[rawUrl], 'keiyoushi');
    });
  });
}
