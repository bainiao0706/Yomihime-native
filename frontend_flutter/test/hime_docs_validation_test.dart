import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/hime/hime_declarative_page.dart';
import 'package:pica_comic/hime/hime_manifest.dart';

void main() {
  final repoRoot = p.normalize(p.join(Directory.current.path, '..'));

  test('manifest.schema.json and page.schema.json are valid JSON Schema Draft 2020-12', () {
    for (final rel in const [
      'docs/hime/manifest.schema.json',
      'docs/hime/page.schema.json',
    ]) {
      final file = File(p.join(repoRoot, rel));
      expect(file.existsSync(), isTrue, reason: 'Missing $rel');
      final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(decoded[r'$schema'], contains('2020-12'));
    }
  });

  test('all manifest.json and pages/*.json snippets in HIME_PLUGIN_GUIDE_zh-CN.md validate cleanly', () {
    final guide = File(p.join(repoRoot, 'docs', 'HIME_PLUGIN_GUIDE_zh-CN.md'));
    expect(guide.existsSync(), isTrue);
    final text = guide.readAsStringSync();
    final blockRegex = RegExp(r'```json\r?\n([\s\S]*?)```');
    var manifestCount = 0;
    var pageCount = 0;

    for (final match in blockRegex.allMatches(text)) {
      final body = match.group(1)!.trim();
      final decoded = jsonDecode(body);
      expect(decoded, isA<Map<String, dynamic>>());
      final map = decoded as Map<String, dynamic>;
      if (map.containsKey('apiVersion') && map.containsKey('id')) {
        HimeManifest.fromJson(map);
        manifestCount++;
      } else if (map.containsKey('schemaVersion') && map.containsKey('body')) {
        validatePageDefinition(map);
        pageCount++;
      }
    }

    expect(manifestCount, greaterThanOrEqualTo(1));
    expect(pageCount, greaterThanOrEqualTo(1));
  });
}
