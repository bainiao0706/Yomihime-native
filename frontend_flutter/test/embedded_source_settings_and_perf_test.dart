import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

final _png1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
final _png2 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
final _b64_1 = base64Encode(_png1);
final _b64_2 = base64Encode(_png2);

class _PerfFakeHost extends ExtensionHost {
  _PerfFakeHost(
    super.home, {
    required this.onRequest,
  });

  final Future<dynamic> Function(String sourceId, JsonMap command) onRequest;
  final calls = <(String, JsonMap)>[];
  final reloadedJars = <String>[];
  int closeCount = 0;

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    calls.add((id, JsonMap.from(command)));
    return onRequest(id, command);
  }

  @override
  Future<JsonMap?> reloadJar(String jar) async {
    reloadedJars.add(jar);
    return null;
  }

  @override
  Future<void> close() async {
    closeCount++;
  }
}

void _registerSource(Library lib, String id, String name) {
  final jar = p.join(lib.home.path, 'ext-$id.jar');
  lib.db.execute(
    'INSERT OR IGNORE INTO plugins(jar, label, runtime) VALUES(?,?,0)',
    [jar, '$name.jar'],
  );
  lib.db.execute(
    'INSERT OR REPLACE INTO sources(id, name, lang, jar) VALUES(?,?,?,?)',
    [id, name, 'zh', jar],
  );
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('yomihime-settings-perf-');
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  testWidgets('source settings hide echoed values but keep other lines',
      (tester) async {
    final host = _PerfFakeHost(root, onRequest: (source, cmd) async {
      if (cmd['op'] != 'settings') return const [];
      return <JsonMap>[
        {
          'key': 'site',
          'type': 'text',
          'name': '插件资讯',
          'value': 'https://example.org',
          'summary': ' https://example.org  \r\n支持作者\r\n联系方式',
          'enabled': true,
        },
        {
          'key': 'domain',
          'type': 'choice',
          'name': 'API 域名',
          'labels': ['主站线路', '备用线路'],
          'values': ['a', 'b'],
          'value': 'a',
          'summary': '%s',
          'enabled': true,
        },
        {
          'key': 'custom',
          'type': 'text',
          'name': '自订域名',
          'value': 'https://custom.example',
          'summary': 'https://custom.example',
          'enabled': true,
        },
      ];
    });
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '9001', 'DemoSource');
      await tester.pumpWidget(MaterialApp(home: Bookshelf(library: lib, tab: 3)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('图源设置'));
      await tester.pumpAndSettle();
      expect(find.text('支持作者\n联系方式'), findsOneWidget);
      expect(find.text('主站线路'), findsOneWidget);
      expect(find.text('https://custom.example'), findsOneWidget);
      await tester.enterText(find.text('https://custom.example'), 'new');
      await tester.pumpAndSettle();
      expect(find.text('https://custom.example'), findsNothing);
      expect(find.text('保存此项'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  testWidgets('source settings format %s summaries, mask secrets, and hot-reload jar',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settingsData = <JsonMap>[
      {
        'key': 'api_domain',
        'class': 'androidx.preference.ListPreference',
        'name': 'API 域名',
        'summary': '当前：%s (100%%)',
        'type': 'choice',
        'labels': ['主站线路', '备用线路'],
        'values': ['https://a.example', 'https://b.example'],
        'value': 'https://a.example',
        'enabled': true,
      },
      {
        'key': 'custom_api',
        'class': 'androidx.preference.EditTextPreference',
        'name': '自订 API 域名',
        'summary': '自定义地址：%s',
        'type': 'text',
        'value': 'https://custom.example',
        'enabled': true,
      },
      {
        'key': 'user_token',
        'class': 'androidx.preference.EditTextPreference',
        'name': '访问令牌 Token',
        'summary': '当前令牌：%s',
        'type': 'text',
        'value': 'super-secret-value',
        'enabled': true,
      },
      {
        'key': 'tags',
        'class': 'androidx.preference.MultiSelectListPreference',
        'name': '默认标签',
        'summary': '已选：%s',
        'type': 'multi',
        'labels': ['热血', '科幻', '校园'],
        'values': ['hot', 'sci', 'school'],
        'value': ['hot', 'school'],
        'enabled': true,
      },
    ];

    final host = _PerfFakeHost(
      root,
      onRequest: (sourceId, cmd) async {
        if (cmd['op'] == 'settings') {
          final edit = cmd['edit'] as Map?;
          if (edit != null) {
            final item =
                settingsData.firstWhere((e) => e['key'] == edit['key']);
            item['value'] = edit['value'];
            return true;
          }
          return settingsData.map((e) => JsonMap.from(e)).toList();
        }
        return const [];
      },
    );
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '9001', 'DemoSource');
      await tester.pumpWidget(
        MaterialApp(
          home: Bookshelf(
            library: lib,
            tab: 3,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('图源设置'));
      await tester.pumpAndSettle();

      expect(find.textContaining('%s'), findsNothing);
      expect(find.text('当前：主站线路 (100%)'), findsOneWidget);
      expect(find.text('自定义地址：https://custom.example'), findsOneWidget);
      expect(find.text('当前令牌：••••'), findsOneWidget);
      final tokenField = tester.widget<EditableText>(
        find.byWidgetPredicate(
          (w) => w is EditableText && w.controller.text == 'super-secret-value',
        ),
      );
      expect(tokenField.obscureText, isTrue);
      expect(find.text('已选：热血, 校园'), findsOneWidget);

      await lib.savePreference('9001', settingsData[0], 'https://b.example');
      expect(host.reloadedJars.length, 1);
      expect(host.closeCount, 0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  test(
      'clearing covers invalidates pending replies without losing next request',
      () async {
    final started = Completer<void>();
    final old = Completer<String>();
    final host = _PerfFakeHost(root, onRequest: (source, cmd) async {
      if (!started.isCompleted) {
        started.complete();
        return old.future;
      }
      return _b64_2;
    });
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '77', 'BatchSrc');
      final book = {'source': '77', 'cover': 'https://img.example/old'};
      final stale = lib.coverBytes(book);
      await started.future;
      await lib.clearCoverCache();
      old.complete(_b64_1);
      expect(await stale, equals(_png1));
      expect(lib.cachedCoverBytes(book), isNull);
      expect(await lib.coverBytes(book), equals(_png2));
    } finally {
      lib.dispose();
    }
  });

  test(
      'coverBytes coalesces concurrent requests into images batch and caches synchronously',
      () async {
    final host = _PerfFakeHost(
      root,
      onRequest: (sourceId, cmd) async {
        if (cmd['op'] == 'images') {
          final items = cmd['items'] as List;
          return [
            for (var i = 0; i < items.length; i++)
              {'data': i.isEven ? _b64_1 : _b64_2},
          ];
        }
        if (cmd['op'] == 'image') {
          return _b64_1;
        }
        throw StateError('Unexpected op: ${cmd['op']}');
      },
    );
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '77', 'BatchSrc');
      final books = [
        for (var i = 0; i < 4; i++)
          {'source': '77', 'cover': 'https://img.example/$i.png'},
      ];

      expect(lib.cachedCoverBytes(books.first), isNull);
      final results = await Future.wait(books.map(lib.coverBytes));
      expect(results.length, 4);
      expect(results[0], equals(_png1));
      expect(results[1], equals(_png2));
      expect(
        host.calls.where((c) => c.$2['op'] == 'images').length,
        1,
      );
      expect(
        host.calls.where((c) => c.$2['op'] == 'image').length,
        0,
      );
      expect(lib.cachedCoverBytes(books.first), equals(_png1));
    } finally {
      lib.dispose();
    }
  });

  test('coverBytes falls back gracefully to single image op when images op fails',
      () async {
    final host = _PerfFakeHost(
      root,
      onRequest: (sourceId, cmd) async {
        if (cmd['op'] == 'images') {
          throw StateError('Unknown request');
        }
        if (cmd['op'] == 'image') {
          return _b64_2;
        }
        throw StateError('Unexpected op: ${cmd['op']}');
      },
    );
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '88', 'FallbackSrc');
      final books = [
        {'source': '88', 'cover': 'https://img.example/a.png'},
        {'source': '88', 'cover': 'https://img.example/b.png'},
      ];
      final results = await Future.wait(books.map(lib.coverBytes));
      expect(results[0], equals(_png2));
      expect(results[1], equals(_png2));
      expect(
        host.calls.where((c) => c.$2['op'] == 'images').length,
        1,
      );
      expect(
        host.calls.where((c) => c.$2['op'] == 'image').length,
        2,
      );
    } finally {
      lib.dispose();
    }
  });
}
