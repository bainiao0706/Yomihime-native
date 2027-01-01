import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_view/photo_view.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/appdata.dart';
import 'package:pica_comic/foundation/image_enhance_shader.dart';
import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/pages/reader/comic_reading_page.dart';
import 'package:pica_comic/pages/reader/shader_image.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

class _FakeReadingData extends ReadingData {
  _FakeReadingData({this.onRequestDetail});

  final VoidCallback? onRequestDetail;
  static final _png = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
    0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
    0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
    0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]);

  @override
  VoidCallback? get onRequestBookDetail => onRequestDetail;
  @override
  bool get recordHistory => false;
  @override
  bool get downloaded => false;
  @override
  String get title => '测试手柄阅读漫画';
  @override
  String get id => 'pad-reader-test';
  @override
  String get downloadId => id;
  @override
  ComicType get type => ComicType.other;
  @override
  String get sourceKey => 'test';
  @override
  bool get hasEp => true;
  @override
  Map<String, String> get eps => {'1': '第01话', '2': '第02话', '3': '第03话'};
  @override
  FavoriteType get favoriteType => const FavoriteType(1);
  @override
  Future<Res<List<String>>> loadEpNetwork(int ep) async =>
      const Res(['p1', 'p2', 'p3', 'p4', 'p5']);
  @override
  Stream<DownloadProgress> loadImageNetwork(int ep, int page, String url) async* {
    yield DownloadProgress(_png.length, _png.length, url, '', _png);
  }
}

void main() {
  final pad = XboxGamepadService.instance;

  bool sample(int time,
          {bool guide = false,
          Set<GamepadButton> buttons = const {},
          double x = 0,
          double y = 0}) =>
      pad.handleOverlayInput(
          guide: guide,
          activeCount: 1,
          primary: 0,
          window: 1,
          analogPicked: x != 0 || y != 0,
          analogLeftX: x,
          analogLeftY: y,
          currentPressed: buttons,
          nowMs: time);

  testWidgets('console reader overlay reacts to Guide, LB/RB, B and tabs',
      (t) async {
    var detailRequested = false;
    pad.console.value = true;
    addTearDown(() {
      pad.console.value = false;
      pad.readerMenuOpen.value = false;
      pad.navigating.value = false;
      EnhancedComicImage.bypass.value = false;
      ImageEnhanceShader.writeSetting(
        ImageEnhanceShader.enabledSettingIndex,
        '0',
      );
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final data = _FakeReadingData(onRequestDetail: () {
      detailRequested = true;
    });
    await t.pumpWidget(MaterialApp(
      navigatorKey: App.navigatorKey,
      home: ComicReadingPage(data, 1, 1),
    ));
    await t.pumpAndSettle();

    // Closed by default: reader is immersive and navigating is off.
    final logic = StateController.find<ComicReadingPageLogic>();
    expect(logic.consoleMenuOpen, isFalse);
    expect(pad.readerMenuOpen.value, isFalse);
    expect(pad.readerMenus, isNotEmpty);
    expect(find.text('Xbox'), findsOneWidget);
    expect(find.byType(XboxLogoIcon), findsOneWidget);

    // Clear neutral state and press Xbox Guide button to open overlay.
    sample(0);
    sample(20, guide: true);
    await t.pumpAndSettle();
    expect(logic.consoleMenuOpen, isTrue);
    expect(pad.readerMenuOpen.value, isTrue);
    expect(find.text('阅读'), findsOneWidget);
    expect(find.text('画质'), findsOneWidget);
    expect(find.text('章节'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);
    expect(find.text('AI翻译'), findsOneWidget);

    // Neutral, then RB switches to tab 1 (画质).
    sample(40);
    sample(60, buttons: {GamepadButton.rb});
    await t.pumpAndSettle();
    expect(logic.consoleMenuTab, 1);
    expect(find.text('启用图像增强'), findsOneWidget);
    expect(find.text('对比原图'), findsOneWidget);
    await t.tap(find.text('启用图像增强'));
    await t.pumpAndSettle();
    final drawerScroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await t.scrollUntilVisible(
      find.text('锐化强度'),
      200,
      scrollable: drawerScroll.first,
    );
    expect(find.text('锐化强度'), findsOneWidget);

    // Toggling compare original flips EnhancedComicImage.bypass without losing state.
    expect(appdata.settings[ImageEnhanceShader.enabledSettingIndex], '1');
    logic.setConsoleCompareOriginal(true);
    await t.pumpAndSettle();
    expect(EnhancedComicImage.bypass.value, isTrue);
    expect(appdata.settings[ImageEnhanceShader.enabledSettingIndex], '1');

    // RB again switches to tab 2 (章节).
    sample(80);
    sample(100, buttons: {GamepadButton.rb});
    await t.pumpAndSettle();
    expect(logic.consoleMenuTab, 2);
    expect(find.text('第02话'), findsOneWidget);

    // LB switches back to tab 1 (画质), then RB twice to tab 3 (更多).
    sample(120);
    sample(140, buttons: {GamepadButton.lb});
    await t.pumpAndSettle();
    expect(logic.consoleMenuTab, 1);
    sample(160);
    sample(180, buttons: {GamepadButton.rb});
    sample(200);
    sample(220, buttons: {GamepadButton.rb});
    await t.pumpAndSettle();
    expect(logic.consoleMenuTab, 3);
    expect(find.text('阅读背景'), findsOneWidget);
    expect(find.text('画面滤镜'), findsOneWidget);

    // RB again switches to tab 4 (AI翻译), verify key translation actions.
    sample(240);
    sample(260, buttons: {GamepadButton.rb});
    await t.pumpAndSettle();
    expect(logic.consoleMenuTab, 4);
    expect(find.text('为此漫画启用 AI 翻译'), findsOneWidget);
    expect(find.text('翻译处理窗口'), findsOneWidget);
    expect(find.text('完整 AI 翻译设置'), findsOneWidget);

    // RB wraps back to tab 0, scroll to 作品详情 and tap it.
    sample(270);
    sample(275, buttons: {GamepadButton.rb});
    await t.pumpAndSettle();
    expect(logic.consoleMenuTab, 0);
    final tab0Scroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await t.scrollUntilVisible(
      find.text('作品详情'),
      200,
      scrollable: tab0Scroll.first,
    );
    await t.tap(find.text('作品详情'));
    await t.pumpAndSettle();
    expect(detailRequested, isTrue);
    expect(logic.consoleMenuOpen, isFalse);

    // Re-open with Xbox Guide button and close cleanly with handleConsoleBack (B).
    sample(280);
    sample(300, guide: true);
    await t.pumpAndSettle();
    expect(logic.consoleMenuOpen, isTrue);
    expect(pad.onReaderBack!(), isTrue);
    await t.pumpAndSettle();
    expect(logic.consoleMenuOpen, isFalse);
    expect(EnhancedComicImage.bypass.value, isFalse);
    // Holding B right after closing overlay must be absorbed until neutral.
    expect(sample(316, buttons: {GamepadButton.b}), isTrue);
    expect(sample(332), isTrue);
    expect(sample(348), isFalse);

    // Ensure reader route remained mounted and clean up.
    await t.pumpWidget(const SizedBox.shrink());
    expect(pad.readerMenus, isEmpty);
  });

  testWidgets('console reader overlay has no overflow across viewports & 1.5x scale',
      (t) async {
    pad.console.value = true;
    addTearDown(() {
      pad.console.value = false;
      pad.readerMenuOpen.value = false;
      EnhancedComicImage.bypass.value = false;
    });

    for (final (size, scale) in const [
      (Size(1280, 720), 1.0),
      (Size(1920, 1080), 1.0),
      (Size(620, 680), 1.0),
      (Size(1280, 720), 1.5),
    ]) {
      await t.binding.setSurfaceSize(size);
      await t.pumpWidget(MaterialApp(
        navigatorKey: App.navigatorKey,
        builder: (_, child) => MediaQuery(
          data: MediaQuery.of(_).copyWith(
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: ComicReadingPage(_FakeReadingData(), 1, 1),
      ));
      await t.pumpAndSettle();
      final logic = StateController.find<ComicReadingPageLogic>();
      logic.openConsoleMenu(tab: 0);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'tab 0 @ $size scale $scale');
      logic.stepConsoleMenuTab(1);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'tab 1 @ $size scale $scale');
      logic.stepConsoleMenuTab(1);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'tab 2 @ $size scale $scale');
      logic.stepConsoleMenuTab(1);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'tab 3 @ $size scale $scale');
      logic.stepConsoleMenuTab(1);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'tab 4 @ $size scale $scale');
      logic.closeConsoleMenu();
      await t.pumpWidget(const SizedBox.shrink());
    }
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('desktop mode keeps desktop reader UI intact', (t) async {
    pad.console.value = false;
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      navigatorKey: App.navigatorKey,
      home: ComicReadingPage(_FakeReadingData(), 1, 1),
    ));
    await t.pumpAndSettle();
    final logic = StateController.find<ComicReadingPageLogic>();
    logic.toggleTools();
    await t.pumpAndSettle();
    expect(logic.tools, isTrue);
    expect(logic.consoleMenuOpen, isFalse);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'console reader L3 pointer toggle preserves pointerMode and resets cleanly',
      (t) async {
    final config = InputControlConfig.instance;
    final origPointerMode = config.pointerMode;
    config.pointerMode = true;
    pad.chooseConsole(true);
    addTearDown(() {
      pad.chooseConsole(false);
      config.pointerMode = origPointerMode;
      pad.readerMenuOpen.value = false;
      pad.readerErrorFocus.value = false;
      pad.fullscreenTransitioning.value = false;
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await t.pumpWidget(MaterialApp(
      navigatorKey: App.navigatorKey,
      home: ComicReadingPage(_FakeReadingData(), 1, 1),
    ));
    await t.pumpAndSettle();

    // Activate reader state inside XboxGamepadService.
    sample(0);
    expect(pad.readerPointerOverride.value, isFalse);
    expect(pad.shouldUsePointer, isFalse);

    // Toggle L3 inside console reader -> enables transient override without touching pointerMode.
    pad.handlePointerToggle();
    expect(pad.readerPointerOverride.value, isTrue);
    expect(pad.shouldUsePointer, isTrue);
    expect(config.pointerMode, isTrue);
    expect(pad.notice.value, contains('阅读器光标拖拽模式'));

    // Menu open suppresses pointer mode without clearing override.
    pad.readerMenuOpen.value = true;
    expect(pad.shouldUsePointer, isFalse);
    pad.readerMenuOpen.value = false;
    expect(pad.shouldUsePointer, isTrue);

    // Toggling L3 again returns to gamepad reader mode cleanly.
    pad.handlePointerToggle();
    expect(pad.readerPointerOverride.value, isFalse);
    expect(pad.shouldUsePointer, isFalse);
    expect(config.pointerMode, isTrue);
    expect(pad.notice.value, contains('手柄阅读模式'));

    // Turn override back on, then simulate disconnect (_endSession via activeCount: 0).
    pad.handlePointerToggle();
    expect(pad.readerPointerOverride.value, isTrue);
    pad.handleOverlayInput(
      activeCount: 0,
      primary: -1,
      window: 1,
      analogPicked: false,
      analogLeftX: 0,
      analogLeftY: 0,
      currentPressed: const {},
      nowMs: 100,
    );
    expect(pad.readerPointerOverride.value, isFalse);
    expect(pad.console.value, isFalse);
    expect(config.pointerMode, isTrue);

    // Re-enter console mode, turn override on, verify chooseConsole(false) clears it.
    pad.chooseConsole(true);
    sample(200);
    pad.handlePointerToggle();
    expect(pad.readerPointerOverride.value, isTrue);
    pad.chooseConsole(false);
    expect(pad.readerPointerOverride.value, isFalse);
    expect(config.pointerMode, isTrue);

    // Re-enter console mode, turn override on, verify leaving reader clears it.
    pad.chooseConsole(true);
    sample(300);
    pad.handlePointerToggle();
    expect(pad.readerPointerOverride.value, isTrue);
    await t.pumpWidget(const SizedBox.shrink());
    sample(350);
    expect(pad.readerPointerOverride.value, isFalse);
  });

  testWidgets(
      'analog left stick pans zoomed PhotoView and suppresses stick page turns',
      (t) async {
    final config = InputControlConfig.instance;
    final origGamepadEnabled = config.gamepadEnabled;
    final origPinchZoom = appdata.appSettings.readerPinchZoom;
    config.gamepadEnabled = true;
    appdata.appSettings.readerPinchZoom = true;
    pad.chooseConsole(true);
    addTearDown(() {
      config.gamepadEnabled = origGamepadEnabled;
      appdata.appSettings.readerPinchZoom = origPinchZoom;
      pad.chooseConsole(false);
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await t.pumpWidget(MaterialApp(
      navigatorKey: App.navigatorKey,
      home: ComicReadingPage(_FakeReadingData(), 1, 1),
    ));
    await t.pumpAndSettle();

    final logic = StateController.find<ComicReadingPageLogic>();
    final ctrl = PhotoViewController();
    ctrl.getInitialScale = () => 1.0;
    ctrl.updateMultiple(scale: 2.0, position: Offset.zero);
    logic.photoViewControllers[logic.index] = ctrl;

    final startIndex = logic.index;

    // Left stick right & up should pan (dx < 0, dy > 0).
    pad.emitAnalogForTesting(
      const GamepadAnalogEvent(leftX: 1.0, leftY: 1.0, rightX: 0, rightY: 0),
    );
    await t.pump();
    expect(ctrl.position.dx, lessThan(0));
    expect(ctrl.position.dy, greaterThan(0));

    // Left stick button events should be suppressed while zoomed.
    pad.emitButtonEventForTesting(
      const GamepadButtonEvent(GamepadButton.lStickRight),
    );
    pad.emitButtonEventForTesting(
      const GamepadButtonEvent(GamepadButton.lStickLeft),
    );
    pad.emitButtonEventForTesting(
      const GamepadButtonEvent(GamepadButton.lStickUp),
    );
    pad.emitButtonEventForTesting(
      const GamepadButtonEvent(GamepadButton.lStickDown),
    );
    await t.pump();
    expect(logic.index, startIndex);

    // Zooming back out to initial scale resets position to Offset.zero.
    // Force scale close to base so a single zoomOut step lands <= initial * 1.02.
    ctrl.updateMultiple(scale: 1.05, position: const Offset(-100, 80));
    for (var i = 0; i < 6; i++) {
      pad.emitAnalogForTesting(
        const GamepadAnalogEvent(leftX: 0, leftY: 0, rightX: 0, rightY: -1.0),
      );
      await t.pump(const Duration(milliseconds: 80));
    }
    expect(ctrl.position, Offset.zero);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'console exit and fullscreenTransitioning clear overlay, bypass, and noScroll',
      (t) async {
    pad.console.value = true;
    addTearDown(() {
      pad.console.value = false;
      pad.fullscreenTransitioning.value = false;
      pad.readerMenuOpen.value = false;
      EnhancedComicImage.bypass.value = false;
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await t.pumpWidget(MaterialApp(
      navigatorKey: App.navigatorKey,
      home: ComicReadingPage(_FakeReadingData(), 1, 1),
    ));
    await t.pumpAndSettle();

    final logic = StateController.find<ComicReadingPageLogic>();
    logic.openConsoleMenu(tab: 1);
    logic.setConsoleCompareOriginal(true);
    logic.noScroll = true;
    await t.pump();

    expect(logic.consoleMenuOpen, isTrue);
    expect(logic.consoleCompareOriginal, isTrue);
    expect(EnhancedComicImage.bypass.value, isTrue);
    expect(logic.noScroll, isTrue);

    // Leaving console mode closes overlay, clears compare bypass, and resets noScroll.
    pad.console.value = false;
    await t.pumpAndSettle();
    expect(logic.consoleMenuOpen, isFalse);
    expect(logic.consoleCompareOriginal, isFalse);
    expect(EnhancedComicImage.bypass.value, isFalse);
    expect(logic.noScroll, isFalse);

    // fullscreenTransitioning also resets noScroll.
    logic.noScroll = true;
    pad.fullscreenTransitioning.value = true;
    await t.pump();
    expect(logic.noScroll, isFalse);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'console reader parity: dimLevel up to 80, crop borders, mode 3, enhance preset save & AI translation tab',
      (t) async {
    final origDim = appdata.appSettings.readerDimLevel;
    final origCrop = appdata.appSettings.readerCropBorders;
    final origMode = appdata.settings[9];
    pad.console.value = true;
    addTearDown(() {
      pad.console.value = false;
      pad.readerMenuOpen.value = false;
      appdata.appSettings.readerDimLevel = origDim;
      appdata.appSettings.readerCropBorders = origCrop;
      appdata.settings[9] = origMode;
      ImageEnhanceShader.writeSetting(
        ImageEnhanceShader.enabledSettingIndex,
        '0',
      );
      ImageEnhanceShader.writeSetting(
        ImageEnhanceShader.customPresetsSettingIndex,
        '',
      );
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await t.pumpWidget(MaterialApp(
      navigatorKey: App.navigatorKey,
      home: ComicReadingPage(_FakeReadingData(), 1, 1),
    ));
    await t.pumpAndSettle();

    final logic = StateController.find<ComicReadingPageLogic>();

    // Tab 0: mode 3 (从上至下) and 裁剪边缘 toggle.
    appdata.appSettings.readerCropBorders = false;
    logic.openConsoleMenu(tab: 0);
    await t.pumpAndSettle();
    expect(find.text('从上至下'), findsOneWidget);
    final tab0Scroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await t.scrollUntilVisible(
      find.text('裁剪边缘'),
      200,
      scrollable: tab0Scroll.first,
    );
    await t.tap(find.text('裁剪边缘'));
    await t.pumpAndSettle();
    expect(appdata.appSettings.readerCropBorders, isTrue);

    // Tab 1: save custom preset action appears when enhance is enabled.
    logic.openConsoleMenu(tab: 1);
    await t.pumpAndSettle();
    await t.tap(find.text('启用图像增强'));
    await t.pumpAndSettle();
    final tab1Scroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await t.scrollUntilVisible(
      find.text('保存为自定义预设'),
      200,
      scrollable: tab1Scroll.first,
    );
    expect(find.text('保存为自定义预设'), findsOneWidget);

    // Tab 3: readerDimLevel allows values up to 80 (not clamped to 60).
    appdata.appSettings.readerDimLevel = 75;
    logic.openConsoleMenu(tab: 3);
    await t.pumpAndSettle();
    final tab3Scroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await t.scrollUntilVisible(
      find.text('亮度遮罩'),
      200,
      scrollable: tab3Scroll.first,
    );
    expect(find.text('75%'), findsOneWidget);
    // Tap the '+' button inside the 亮度遮罩 stepper row to step 75 -> 80.
    final dimRow = find.ancestor(
      of: find.text('亮度遮罩'),
      matching: find.byType(Container),
    );
    final plusInRow = find.descendant(
      of: dimRow.first,
      matching: find.byIcon(Icons.add_rounded),
    );
    await t.tap(plusInRow);
    await t.pumpAndSettle();
    expect(appdata.appSettings.readerDimLevel, 80);
    expect(find.text('80%'), findsOneWidget);

    // Tab 4: two-page mode shows both primary and secondary page translate actions.
    appdata.settings[9] = '5';
    logic.applyReadingMode(5);
    logic.jumpToPage(2, true);
    logic.openConsoleMenu(tab: 4);
    await t.pumpAndSettle();
    expect(find.textContaining('翻译本页（第'), findsOneWidget);
    expect(find.textContaining('翻译另一页（第'), findsOneWidget);
    expect(find.text('保存译图'), findsOneWidget);
    expect(find.text('保存当前章节已翻译图片'), findsOneWidget);

    logic.closeConsoleMenu();
    await t.pumpWidget(const SizedBox.shrink());
  });
}
