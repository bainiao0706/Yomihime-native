import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart'
    show EmbeddedSettingsBridge;

class _GapFakeHost extends ExtensionHost {
  _GapFakeHost(
    super.home, {
    required this.onRequest,
  });

  final Future<dynamic> Function(String sourceId, JsonMap command) onRequest;

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    return onRequest(id, command);
  }

  @override
  Future<JsonMap?> reloadJar(String jar) async => null;

  @override
  Future<void> close() async {}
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
    root = await Directory.systemTemp.createTemp('yomihime-source-gaps-');
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  testWidgets('A08: unsupported preference displays read-only badge and class',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final host = _GapFakeHost(root, onRequest: (source, cmd) async {
      if (cmd['op'] != 'settings') return const [];
      return <JsonMap>[
        {
          'key': 'custom_pref',
          'name': '高级滑动条',
          'type': 'readonly',
          'readOnly': true,
          'unsupported': true,
          'preferenceClass': 'CustomPref',
          'summary': '原插件自定义选项',
          'value': '42',
          'enabled': false,
        },
        {
          'key': 'info_pref',
          'name': '版本说明',
          'type': 'info',
          'readOnly': true,
          'summary': '仅用于展示信息',
          'value': '',
          'enabled': false,
        },
      ];
    });
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '9101', 'GapSource');
      await tester.pumpWidget(MaterialApp(home: Bookshelf(library: lib, tab: 3)));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('图源设置'));
      await tester.pumpAndSettle();

      expect(find.text('高级滑动条'), findsOneWidget);
      expect(find.text('只读 / 暂不支持'), findsOneWidget);
      expect(find.textContaining('暂不支持此设置项类型（CustomPref）'), findsOneWidget);
      expect(find.textContaining('原插件自定义选项'), findsOneWidget);
      expect(find.text('保存此项'), findsNothing);

      // Existing read-only info preference keeps rendering cleanly without the unsupported tag.
      expect(find.text('版本说明'), findsOneWidget);
      expect(find.text('仅用于展示信息'), findsOneWidget);
      expect(find.byIcon(Icons.info_outline), findsOneWidget);
      expect(find.byIcon(Icons.block_outlined), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  testWidgets('A08: unsupported filter displays disabled tag and class',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final host = _GapFakeHost(root, onRequest: (source, cmd) async {
      switch (cmd['op']) {
        case 'filters':
          return <JsonMap>[
            {
              'key': '0',
              'name': '自定义筛选器',
              'type': 'unsupported',
              'unsupported': true,
              'filterClass': 'CustomFilter',
            },
            {
              'key': '1',
              'name': '状态',
              'type': 'choice',
              'labels': ['全部', '连载'],
              'value': 0,
            },
          ];
        case 'site':
          return <String, dynamic>{'latest': true};
        case 'search':
          return <String, dynamic>{'items': const [], 'more': false};
        default:
          return const [];
      }
    });
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '9102', 'FilterGapSource');
      await tester.pumpWidget(MaterialApp(home: Bookshelf(library: lib, tab: 3)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('FilterGapSource'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('筛选条件'));
      await tester.pumpAndSettle();

      expect(find.text('自定义筛选器'), findsOneWidget);
      expect(find.text('暂不支持此筛选类型'), findsOneWidget);
      expect(find.text('CustomFilter'), findsOneWidget);

      // Verify the row is wrapped in an IgnorePointer (non-interactive).
      final ignoreAncestor = find.ancestor(
        of: find.text('暂不支持此筛选类型'),
        matching: find.byType(IgnorePointer),
      );
      expect(ignoreAncestor, findsWidgets);
      final ignoreWidget = tester.widget<IgnorePointer>(ignoreAncestor.first);
      expect(ignoreWidget.ignoring, isTrue);

      await tester.tap(find.text('自定义筛选器'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  testWidgets('A10: repo signer pin dialog validates, saves, quick-fills, and clears cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final host = _GapFakeHost(root, onRequest: (_, __) async => const []);
    final lib = Library(root, host: host);
    const repoUrl = 'https://example.com/repo/index.min.json';
    final installedFp = List.filled(64, 'b').join();
    final manualRaw = 'AA:AA:${List.filled(30, 'AA').join(':')} ';
    final manualNormalized = List.filled(64, 'a').join();

    try {
      lib.addRepo(repoUrl);
      final jar = p.join(lib.home.path, 'pkg-demo.jar');
      lib.db.execute(
        'INSERT INTO plugins(jar, label, runtime) VALUES(?,?,0)',
        [jar, 'demo.jar'],
      );
      lib.db.execute(
        'INSERT INTO packages(repo, pkg, code, jar) VALUES(?,?,?,?)',
        [repoUrl, 'eu.kanade.tachiyomi.extension.zh.demo', 1, jar],
      );
      lib.pinPackageSigners(
        repoUrl,
        'eu.kanade.tachiyomi.extension.zh.demo',
        [installedFp],
      );

      await tester.pumpWidget(MaterialApp(home: Bookshelf(library: lib, tab: 3)));
      await tester.pumpAndSettle();

      EmbeddedSettingsBridge.openRepositories?.call();
      await tester.pumpAndSettle();

      expect(find.byTooltip('可信签名指纹'), findsOneWidget);
      expect(find.textContaining('已固定'), findsNothing);

      // Open dialog.
      await tester.tap(find.byTooltip('可信签名指纹'));
      await tester.pumpAndSettle();

      expect(
        find.text(
            '可选安全设置：仅在自动更新时校验此处固定的 SHA-256 签名指纹；留空时不会阻止手动安装或更新。'),
        findsOneWidget,
      );
      // Installed package quick-fill chip is shown.
      final chipFinder = find.widgetWithText(
        ActionChip,
        'eu.kanade.tachiyomi.extension.zh.demo (${installedFp.substring(0, 8)}…${installedFp.substring(installedFp.length - 6)})',
      );
      expect(chipFinder, findsOneWidget);

      final dialog = find.byType(AlertDialog);
      final dialogField = find.descendant(
        of: dialog,
        matching: find.byType(TextField),
      );
      final saveBtn = find.descendant(
        of: dialog,
        matching: find.text('保存'),
      );
      final clearBtn = find.descendant(
        of: dialog,
        matching: find.text('清除固定'),
      );

      // Validation rejects invalid fingerprint and keeps dialog open.
      await tester.enterText(dialogField, 'invalid-fingerprint');
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('无效的 SHA-256 指纹'), findsOneWidget);
      expect(lib.repoPinnedSigners(repoUrl), isEmpty);

      // Quick-fill appends installed signer after clearing invalid text.
      await tester.enterText(dialogField, '');
      await tester.tap(chipFinder);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(lib.repoPinnedSigners(repoUrl), [installedFp]);
      expect(find.textContaining('已固定 1 个签名'), findsOneWidget);

      // Re-open, enter colon-delimited uppercase fingerprint with spaces, save.
      await tester.tap(find.byTooltip('可信签名指纹'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SelectableText),
          matching: find.text(installedFp),
        ),
        findsOneWidget,
      );
      await tester.enterText(dialogField, manualRaw);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(lib.repoPinnedSigners(repoUrl), [manualNormalized]);

      // Verify icon is highlighted with primary color.
      final ctx = tester.element(find.byTooltip('可信签名指纹'));
      final icon = tester.widget<Icon>(find.descendant(
        of: find.byTooltip('可信签名指纹'),
        matching: find.byIcon(Icons.verified_user_outlined),
      ));
      expect(icon.color, Theme.of(ctx).colorScheme.primary);

      // Re-open and clear pins.
      await tester.tap(find.byTooltip('可信签名指纹'));
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(lib.repoPinnedSigners(repoUrl), isEmpty);
      expect(find.textContaining('已固定'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  testWidgets('A08: number preference edits via stepper/slider, saves, and reads back',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var savedValue = 15;
    final recordedWrites = <dynamic>[];
    final host = _GapFakeHost(root, onRequest: (source, cmd) async {
      if (cmd['op'] != 'settings') return const [];
      final edit = cmd['edit'];
      if (edit is Map) {
        recordedWrites.add(edit['value']);
        savedValue = (edit['value'] as num).toInt();
        return true;
      }
      return <JsonMap>[
        {
          'key': 'page_limit',
          'name': '页数限制',
          'title': '页数限制',
          'class': 'androidx.preference.SeekBarPreference',
          'type': 'number',
          'min': 10,
          'max': 30,
          'step': 5,
          'default': 15,
          'value': savedValue,
          'summary': '每次加载 %s 页',
          'enabled': true,
        },
        {
          'key': 'fixed_val',
          'name': '固定范围',
          'class': 'androidx.preference.SeekBarPreference',
          'type': 'number',
          'min': 5,
          'max': 3,
          'step': 0,
          'value': 99,
          'enabled': true,
        },
      ];
    });
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '9103', 'NumberGapSource');
      await tester.pumpWidget(MaterialApp(home: Bookshelf(library: lib, tab: 3)));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('图源设置'));
      await tester.pumpAndSettle();

      expect(find.text('页数限制'), findsOneWidget);
      expect(find.text('15'), findsOneWidget);
      expect(find.text('每次加载 15 页'), findsOneWidget);
      expect(find.text('固定值：5'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);

      // Stepper + increases 15 -> 20.
      await tester.tap(find.byTooltip('增加').first);
      await tester.pumpAndSettle();
      expect(find.text('20'), findsOneWidget);
      expect(find.text('每次加载 20 页'), findsOneWidget);
      expect(find.text('保存此项'), findsOneWidget);

      // Slider snaps unaligned 26 -> 25.
      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(26.0);
      await tester.pumpAndSettle();
      expect(find.text('25'), findsOneWidget);
      expect(find.text('每次加载 25 页'), findsOneWidget);

      // Save and verify write.
      await tester.tap(find.text('保存此项'));
      await tester.pumpAndSettle();
      expect(recordedWrites, [25]);
      expect(savedValue, 25);
      expect(find.text('保存此项'), findsNothing);

      // Close and reopen panel to confirm persisted read-back.
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('图源设置'));
      await tester.pumpAndSettle();
      expect(find.text('25'), findsOneWidget);
      expect(find.text('每次加载 25 页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  testWidgets('A08: button-like preferences without supported action render read-only',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final host = _GapFakeHost(root, onRequest: (source, cmd) async {
      if (cmd['op'] != 'settings') return const [];
      return <JsonMap>[
        {
          'key': 'btn_native',
          'name': '原生按钮',
          'type': 'readonly',
          'readOnly': true,
          'unsupported': true,
          'clickable': false,
          'preferenceClass': 'CustomButtonPreference',
          'reason': '该按钮依赖原生界面事件，当前内置版暂不支持触发',
          'enabled': true,
        },
        {
          'key': 'btn_no_action',
          'name': '无协议按钮',
          'type': 'button',
          'enabled': true,
        },
      ];
    });
    final lib = Library(root, host: host);
    try {
      _registerSource(lib, '9104', 'ButtonGapSource');
      await tester.pumpWidget(MaterialApp(home: Bookshelf(library: lib, tab: 3)));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('图源设置'));
      await tester.pumpAndSettle();

      expect(find.text('原生按钮'), findsOneWidget);
      expect(find.text('该按钮依赖原生界面事件，当前内置版暂不支持触发'), findsOneWidget);
      expect(find.text('无协议按钮'), findsOneWidget);
      expect(find.text('暂不支持此按钮操作'), findsOneWidget);
      expect(find.text('只读 / 暂不支持'), findsNWidgets(2));
      expect(find.text('保存此项'), findsNothing);

      final ignoreAncestor = find.ancestor(
        of: find.text('原生按钮'),
        matching: find.byType(IgnorePointer),
      );
      expect(ignoreAncestor, findsWidgets);
      expect(tester.widget<IgnorePointer>(ignoreAncestor.first).ignoring, isTrue);

      await tester.tap(find.text('原生按钮'), warnIfMissed: false);
      await tester.tap(find.text('无协议按钮'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lib.dispose();
    }
  });

  test('A09: skipped-source notice helpers format structured entries cleanly', () {
    expect(formatSkippedSourcesNotice(null), isNull);
    expect(formatSkippedSourcesNotice(const {'sources': []}), isNull);
    expect(formatSkippedSourcesNotice(const {'skipped': []}), isNull);
    expect(
      formatInstallResultNotice('已安装 Demo', const {'skipped': []}),
      '已安装 Demo',
    );

    final report = <String, dynamic>{
      'sources': [
        {'id': '1', 'name': 'Demo', 'lang': 'zh'},
      ],
      'skipped': [
        {
          'className': 'com.example.LocalOnlySource',
          'reason': '不是 HttpSource，当前内置版仅支持 HTTP 图源',
        },
        {
          'className': 'null',
          'reason': '图源实例为空（null），无法加载',
        },
      ],
    };
    final notice = formatSkippedSourcesNotice(report);
    expect(
      notice,
      '已跳过 2 个不支持的图源：com.example.LocalOnlySource（不是 HttpSource，当前内置版仅支持 HTTP 图源）；null（图源实例为空（null），无法加载）',
    );
    expect(
      formatInstallResultNotice('已安装 Demo', report),
      '已安装 Demo\n$notice',
    );
  });
}
