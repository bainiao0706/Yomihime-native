import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pica_comic/embedded/mdm_adapter.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/extension_host.dart';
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

Widget _wrapPanel(Library lib) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: LabsDownloadPanel(library: lib),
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

  testWidgets(
      'registerLabsDownloadPanel wires LabsSettingsPage.downloadBuilder',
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

    await tester
        .tap(find.byKey(const ValueKey('labs-download-enabled-switch')));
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

    await tester
        .tap(find.byKey(const ValueKey('labs-download-enabled-switch')));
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

  testWidgets(
      'conservative mode banner appears when conservativeRequests is true',
      (tester) async {
    lib.setLabsDownloadEnabled(true);
    lib.setLabsDownloadChapters(8);
    lib.setLabsDownloadImages(32);
    lib.setConservativeRequests(false);

    await tester.pumpWidget(_wrapPanel(lib));
    await tester.pump();

    expect(
        find.byKey(const ValueKey('labs-conservative-warning')), findsNothing);

    lib.setConservativeRequests(true);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('labs-conservative-warning')),
      findsOneWidget,
    );
    expect(find.text('保守请求模式已开启，当前总并发已自动收紧至 1/1。'), findsOneWidget);
    expect(find.textContaining('当前生效：1 章节 / 1 全局图片并发'), findsOneWidget);
  });

  testWidgets('two modes and custom downloader confirmation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(_wrapPanel(lib));
    expect(find.text('MDM'), findsNothing);
    await tester.ensureVisible(find.text('自定义'));
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    expect(lib.downloadMode, 'builtin');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(lib.downloadMode, 'builtin');
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    expect(find.textContaining('每话创建一个 CBZ'), findsOneWidget);
    await tester.enterText(
        find.byType(TextField).first, r'C:\missing\fake.exe');
    await tester.tap(find.text('保存并启用'));
    await tester.pumpAndSettle();
    expect(find.textContaining('找不到指定程序'), findsOneWidget);
    expect(lib.downloadMode, 'builtin');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    lib.setDownloadMode('external_mdm');
    await tester.pumpAndSettle();
    expect(find.text('更改下载器'), findsOneWidget);
    await tester.tap(find.text('内置'));
    await tester.pumpAndSettle();
    expect(lib.downloadMode, 'builtin');
  });

  test('explicit output parameters, local settings and real curl loopback',
      () async {
    SharedPreferences.setMockInitialValues({LabsConfig.prefsKeyUnlocked: true});
    final program = '${Platform.environment['SystemRoot']}\\System32\\curl.exe';
    final config = CustomDownloader(
        program, CustomDownloader.templates['curl']!,
        idleTimeout: const Duration(seconds: 5));
    await lib.configureDownloader(config);
    expect(lib.downloadMode, 'custom');
    LabsConfig.instance.resetForTesting();
    await LabsConfig.instance.load();
    final adapter = lib.externalDownloader as CustomDownloader;
    expect(adapter.program, program);
    expect(adapter.arguments, config.arguments);
    final archive = File('${root.path}/test.tmp')
      ..writeAsBytesSync(List.generate(1024, (i) => i % 256));
    var submitted = false;
    final ok = await adapter.receiveChapter(
        archive: archive,
        fileName: '测试 章节 & 1.cbz',
        finished: () => true,
        cancelled: () => false,
        onSubmitted: () {
          submitted = true;
        });
    expect(submitted, isTrue);
    expect(ok, isTrue);
    expect(File('${root.path}/chapter.cbz').readAsBytesSync(),
        archive.readAsBytesSync());
    await LabsConfig.instance.lockAndResetDefaults();
    await LabsConfig.instance.unlock();
    expect(lib.customDownloader, isNull);
    expect(lib.downloadMode, 'builtin');
  }, skip: !Platform.isWindows);

  test('templates keep paths in a single argument and reject invalid settings',
      () {
    final program = File('example.exe').absolute.path;
    final url = Uri.parse('http://127.0.0.1:12345/token/chapter.cbz');
    final target = File('${root.path}/file & {url}.cbz');
    final config =
        CustomDownloader(program, CustomDownloader.templates['IDM']!);
    expect(config.expand(url, target), [
      '/d',
      url.toString(),
      '/p',
      root.path,
      '/f',
      'file & {url}.cbz',
      '/n'
    ]);
    expect(CustomDownloader(program, ['{url}']).expectsFile, isFalse);
    expect(() => CustomDownloader(program, ['{file}']), throwsFormatException);
    expect(() => CustomDownloader(program, ['{url}', '{dir}']),
        throwsFormatException);
    expect(() => CustomDownloader('example.bat', ['{url}']),
        throwsFormatException);
  });
}
