import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/idm_adapter.dart';
import 'package:pica_comic/embedded/labs_download_panel.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/pages/settings/labs_settings_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart'
    show EmbeddedSettingsBridge;

class _FakeHost extends ExtensionHost {
  _FakeHost(super.home);

  @override
  Future<dynamic> request(
    String jar,
    String id,
    JsonMap command, {
    String? runtime,
    JsonMap? Function()? session,
    String profileId = '0',
  }) async {
    return <String, dynamic>{'items': <JsonMap>[]};
  }

  @override
  Future<void> close() async {}
}

Widget _wrapPanel(
  Library lib, {
  Future<String?> Function()? pickIdmExecutable,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: LabsDownloadPanel(
          library: lib,
          pickIdmExecutable: pickIdmExecutable,
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Library lib;

  setUp(() {
    LabsConfig.instance.resetForTesting(unlocked: true);
    root = Directory.systemTemp.createTempSync('labs_dl_panel_test_');
    lib = Library(root, host: _FakeHost(root));
  });

  tearDown(() async {
    LabsSettingsPage.downloadBuilder = null;
    EmbeddedSettingsBridge.library = null;
    LabsConfig.instance.resetForTesting(unlocked: false);
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  testWidgets('registerLabsDownloadPanel wires LabsSettingsPage.downloadBuilder',
      (tester) async {
    EmbeddedSettingsBridge.library = lib;
    final before = LabsSettingsPage.hooksVersion.value;

    registerLabsDownloadPanel();

    expect(LabsSettingsPage.downloadBuilder, isNotNull);
    expect(LabsSettingsPage.hooksVersion.value, greaterThan(before));

    await tester.pumpWidget(
      const MaterialApp(
        home: LabsSettingsPage(embedded: false),
      ),
    );
    await tester.pump();

    expect(find.byType(LabsDownloadPanel), findsOneWidget);
    expect(find.text('启用实验性并发下载'), findsOneWidget);
  });

  testWidgets(
      'toggle labsDownloadEnabled ON/OFF updates Library and shows legacy 4/8 note when OFF',
      (tester) async {
    lib.setLabsDownloadEnabled(false);

    await tester.pumpWidget(_wrapPanel(lib));
    await tester.pump();

    expect(lib.labsDownloadEnabled, isFalse);
    expect(find.textContaining('4/8'), findsOneWidget);

    final chaptersSliderOff = tester.widget<Slider>(
      find.byKey(const ValueKey('labs-download-chapters-slider')),
    );
    final imagesSliderOff = tester.widget<Slider>(
      find.byKey(const ValueKey('labs-download-images-slider')),
    );
    expect(chaptersSliderOff.onChanged, isNull);
    expect(imagesSliderOff.onChanged, isNull);

    await tester.tap(find.byKey(const ValueKey('labs-download-enabled-switch')));
    await tester.pumpAndSettle();

    expect(lib.labsDownloadEnabled, isTrue);
    expect(find.textContaining('4/8'), findsNothing);
    expect(
      find.textContaining(
        '当前生效：${lib.effectiveDownloadChapters} 章节 / ${lib.effectiveGlobalImageConcurrency} 全局图片并发',
      ),
      findsOneWidget,
    );

    final chaptersSliderOn = tester.widget<Slider>(
      find.byKey(const ValueKey('labs-download-chapters-slider')),
    );
    final imagesSliderOn = tester.widget<Slider>(
      find.byKey(const ValueKey('labs-download-images-slider')),
    );
    expect(chaptersSliderOn.onChanged, isNotNull);
    expect(imagesSliderOn.onChanged, isNotNull);

    await tester.tap(find.byKey(const ValueKey('labs-download-enabled-switch')));
    await tester.pumpAndSettle();

    expect(lib.labsDownloadEnabled, isFalse);
    expect(find.textContaining('4/8'), findsOneWidget);
  });

  testWidgets(
      'adjusting chapter and global image concurrency sliders persists values and explains non-multiplication',
      (tester) async {
    lib.setLabsDownloadEnabled(true);
    lib.setConservativeRequests(false);

    await tester.pumpWidget(_wrapPanel(lib));
    await tester.pump();

    expect(find.textContaining('不会叠加为 12×128'), findsOneWidget);

    final chaptersSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('labs-download-chapters-slider')),
    );
    expect(chaptersSlider.min, 1);
    expect(chaptersSlider.max, 12);
    chaptersSlider.onChanged!(9);
    await tester.pumpAndSettle();

    expect(lib.labsDownloadChapters, 9);
    expect(find.text('9 章'), findsOneWidget);

    final imagesSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('labs-download-images-slider')),
    );
    expect(imagesSlider.min, 1);
    expect(imagesSlider.max, 128);
    imagesSlider.onChanged!(64);
    await tester.pumpAndSettle();

    expect(lib.labsDownloadImages, 64);
    expect(find.text('64 并发'), findsOneWidget);
    expect(find.textContaining('当前生效：9 章节 / 64 全局图片并发'), findsOneWidget);
  });

  testWidgets('conservative mode banner appears when conservativeRequests is true',
      (tester) async {
    lib.setLabsDownloadEnabled(true);
    lib.setLabsDownloadChapters(8);
    lib.setLabsDownloadImages(32);
    lib.setConservativeRequests(false);

    await tester.pumpWidget(_wrapPanel(lib));
    await tester.pump();

    expect(find.byKey(const ValueKey('labs-conservative-warning')), findsNothing);

    lib.setConservativeRequests(true);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('labs-conservative-warning')),
      findsOneWidget,
    );
    expect(find.text('保守请求模式已开启，当前总并发已自动收紧至 1/1。'), findsOneWidget);
    expect(find.textContaining('当前生效：1 章节 / 1 全局图片并发'), findsOneWidget);
  });

  testWidgets(
      'switching to IDM mode validates picked executable path cleanly',
      (tester) async {
    final validExe = File(p.join(root.path, 'IDMan.exe'));
    validExe.writeAsStringSync('stub-exe');
    final missingPath = p.join(root.path, 'MissingIDMan.exe');
    var nextPickedPath = missingPath;

    await tester.pumpWidget(
      _wrapPanel(
        lib,
        pickIdmExecutable: () async => nextPickedPath,
      ),
    );
    await tester.pump();

    expect(lib.downloadMode, 'builtin');
    expect(find.byKey(const ValueKey('labs-idm-pick-button')), findsNothing);

    await tester.tap(find.text('外部下载器（IDM）'));
    await tester.pumpAndSettle();

    expect(lib.downloadMode, 'external_idm');
    expect(find.text('未选择 IDMan.exe'), findsOneWidget);
    expect(find.text('未找到 IDMan.exe'), findsOneWidget);
    expect(
      find.textContaining('不传递 Cookie、认证头或浏览器配置'),
      findsOneWidget,
    );
    expect(
      find.textContaining('依赖登录、解密或动态请求头的图源会自动回退至内置下载'),
      findsOneWidget,
    );
    expect(
      find.textContaining('交给 IDM 后仅显示「已提交」'),
      findsOneWidget,
    );
    expect(
      find.textContaining('普通浏览器打开链接与 IDM 批量入队为不同功能'),
      findsOneWidget,
    );

    // Pick a missing path -> error badge.
    final pickBtn = find.byKey(const ValueKey('labs-idm-pick-button'));
    await tester.ensureVisible(pickBtn);
    await tester.tap(pickBtn);
    await tester.pumpAndSettle();

    expect(lib.option('dl.idmPath'), missingPath);
    expect(find.text(missingPath), findsOneWidget);
    expect(find.textContaining('找不到指定的下载器可执行文件'), findsOneWidget);
    expect(find.text('已就绪'), findsNothing);

    // Pick an existing executable -> green ready badge.
    nextPickedPath = validExe.path;
    await tester.ensureVisible(pickBtn);
    await tester.tap(pickBtn);
    await tester.pumpAndSettle();

    expect(lib.option('dl.idmPath'), validExe.path);
    expect(find.text(validExe.path), findsOneWidget);
    expect(find.text('已就绪'), findsOneWidget);
  });

  testWidgets(
      'showIdmSubmitPreviewDialog displays preview details and returns bool decision',
      (tester) async {
    const preview = ExternalDownloadPreview(
      targetDomains: <String>['img1.example.com', 'cdn2.example.org'],
      fileCount: 12,
      saveDirectory: r'D:\Comics\Sample\Ch01',
      hasSignedUrls: true,
      eligibleItems: <ExternalDownloadItem>[],
      fallbackBuiltinItems: <ExternalDownloadItem>[
        ExternalDownloadItem(
          pageIndex: 0,
          url: 'https://auth.example.com/1.jpg',
          suggestedFileName: '1.jpg',
          requiresAuthOrCustomHeaders: true,
        ),
        ExternalDownloadItem(
          pageIndex: 1,
          url: 'https://enc.example.com/2.jpg',
          suggestedFileName: '2.jpg',
          requiresDecryption: true,
        ),
      ],
      signedUrlReasons: <String>['img1.example.com 包含疑似签名或时效参数：token, expires'],
    );

    bool? decision;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  decision = await showIdmSubmitPreviewDialog(context, preview);
                },
                child: const Text('打开预览'),
              ),
            ),
          ),
        ),
      ),
    );

    // Test cancel -> false
    await tester.tap(find.text('打开预览'));
    await tester.pumpAndSettle();

    expect(find.text('img1.example.com'), findsOneWidget);
    expect(find.text('cdn2.example.org'), findsOneWidget);
    expect(find.text('12 个文件'), findsOneWidget);
    expect(find.text(r'D:\Comics\Sample\Ch01'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('idm-preview-signed-url-warning')),
      findsOneWidget,
    );
    expect(find.textContaining('token, expires'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('idm-preview-fallback-notice')),
      findsOneWidget,
    );
    expect(find.textContaining('2 项'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(decision, isFalse);

    // Test confirm -> true
    await tester.tap(find.text('打开预览'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认提交到 IDM'));
    await tester.pumpAndSettle();
    expect(decision, isTrue);
  });
}
