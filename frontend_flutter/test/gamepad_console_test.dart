import 'dart:io';
import 'package:flutter/services.dart';
import 'package:pica_comic/components/window_frame.dart';
import 'package:pica_comic/embedded/classic_detail_page.dart';
import 'package:pica_comic/embedded/extension_host.dart' show JsonMap;
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_settings_page.dart';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/suwayomi/gamepad_overlay.dart';
import 'package:pica_comic/suwayomi/gamepad_navigation.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

class PreviewLibrary extends Library {
  PreviewLibrary(super.home);
  @override
  Future<JsonMap> fetchDetails(JsonMap book) async => book;
  @override
  Future<List<JsonMap>> pages(JsonMap book, JsonMap ch) async => [];
}

class MultiPagePreviewLibrary extends Library {
  MultiPagePreviewLibrary(super.home);
  final requested = <int>[];
  static final _png = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
    0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
    0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
    0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]);
  @override
  Future<JsonMap> fetchDetails(JsonMap book) async => book;
  @override
  Future<List<JsonMap>> pages(JsonMap book, JsonMap ch) async =>
      [{'url': 'p1'}, {'url': 'p2'}, {'url': 'p3'}];
  @override
  Future<Uint8List> image(
      JsonMap book, JsonMap ch, JsonMap page, int index,
      {bool useCache = true}) async {
    requested.add(index);
    return _png;
  }
}

void main() {
  final temp = Directory.systemTemp.createTempSync('pad-controls-');
  App.dataPath = temp.path;
  tearDownAll(() => temp.delete(recursive: true));
  test('all wheel sizes use equal sectors, sanitise and persist independently',
      () async {
    for (int n = 1; n <= 10; n++) {
      for (int i = 0; i < n; i++) {
        final w = PadWheel();
        w.sample(0, held: true, x: 0, y: 0, count: n);
        w.sample(200,
            held: true,
            x: math.sin(i * 2 * math.pi / n),
            y: math.cos(i * 2 * math.pi / n),
            count: n);
        expect(w.sample(210, held: false, x: 0, y: 0, count: n), i);
      }
    }
    final cfg = InputControlConfig.instance;
    expect(WheelAction.decode(['invalid', 'stats', 'stats'], true),
        [WheelAction.stats]);
    cfg.setWheel(false, WheelAction.values);
    cfg.setWheel(true, [WheelAction.more, WheelAction.browse]);
    await cfg.save();
    await cfg.load();
    expect(cfg.wheel(false).length, 10);
    expect(cfg.wheel(true), [WheelAction.more, WheelAction.browse]);
    cfg.setWheel(false, WheelAction.left);
    cfg.setWheel(true, WheelAction.right);
    await cfg.save();
  });
  final pad = XboxGamepadService.instance;
  bool sample(int time,
          {bool guide = false,
          bool connected = true,
          Set<GamepadButton> buttons = const {},
          double x = 0,
          double y = 0}) =>
      pad.handleOverlayInput(
          guide: guide,
          activeCount: connected ? 1 : 0,
          primary: connected ? 0 : -1,
          window: connected ? 1 : 0,
          analogPicked: x != 0 || y != 0,
          analogLeftX: x,
          analogLeftY: y,
          currentPressed: buttons,
          nowMs: time);
  testWidgets(
      'connection waits for reader, declines once and prompts on reconnect',
      (t) async {
    final reader = Object();
    pad.enterReader(reader);
    sample(0);
    expect(pad.invitation.value, isNull);
    pad.leaveReader(reader);
    sample(20);
    expect(pad.invitation.value, isTrue);
    sample(40, buttons: {GamepadButton.dpadRight});
    expect(pad.invitation.value, isFalse);
    sample(60, buttons: {GamepadButton.a});
    expect(pad.console.value, isFalse);
    expect(pad.invitation.value, isNull);
    sample(80);
    expect(sample(100), isFalse);
    sample(120, connected: false);
    sample(140);
    expect(pad.invitation.value, isTrue);
    sample(160, connected: false);
    expect(pad.invitation.value, isNull);
    await t.pump(const Duration(seconds: 5));
  });
  testWidgets('fullscreen restores previous bounds on console exit', (t) async {
    const channel = MethodChannel('window_manager');
    final messenger = t.binding.defaultBinaryMessenger;
    final calls = <bool>[];
    final bounds = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getBounds':
          return {'x': 12.0, 'y': 18.0, 'width': 880.0, 'height': 710.0};
        case 'isFullScreen':
        case 'isMaximized':
          return false;
        case 'setFullScreen':
          calls.add(call.arguments['isFullScreen']);
        case 'setBounds':
          bounds.add(call.arguments as Map);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      pad.console.value = false;
    });
    await t.pumpWidget(const MaterialApp(home: WindowFrame(SizedBox.shrink())));
    pad.console.value = true;
    await t.pump(const Duration(milliseconds: 450));
    await t.pumpAndSettle();
    pad.console.value = false;
    await t.pump(const Duration(milliseconds: 250));
    await t.pumpAndSettle();
    expect(calls, [true, false]);
    expect(bounds.last['x'], 12);
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(milliseconds: 300));
  }, skip: !Platform.isWindows);
  test('LT hold selects all eight sectors once, release and B cancel', () {
    final w = PadWheel();
    for (int i = 0; i < 8; i++) {
      final x = math.sin(i * math.pi / 4), y = math.cos(i * math.pi / 4);
      w.sample(0, held: true, x: x, y: y);
      expect(w.sector, isNull);
      w.sample(220, held: true, x: x, y: y);
      expect(w.sector, i);
      expect(w.sample(230, held: false, x: 0, y: 0), i);
      expect(w.sample(250, held: false, x: 0, y: 0), isNull);
    }
    for (final cancel in [true, false]) {
      w.sample(0, held: true, x: 0, y: 0);
      w.sample(200, held: true, x: 1, y: 0);
      w.sample(225, held: true, x: 0, y: 0, cancel: cancel);
      expect(w.sample(230, held: false, x: 0, y: 0), isNull);
    }
  });
  testWidgets('controller tabs, editor and responsive manga detail', (t) async {
    final lib = PreviewLibrary(temp);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
    });
    for (int i = 1; i < 5; i++) {
      await t.pumpWidget(MaterialApp(home: Bookshelf(tab: i, library: lib)));
      await t.pumpAndSettle();
      expect(find.text('LT / RT'), findsOneWidget);
      expect(t.takeException(), isNull);
    }
    await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: PadWheelEditor(right: true))));
    await t.pumpAndSettle();
    expect(find.text('添加功能'), findsOneWidget);
    await t.ensureVisible(find.text('添加功能'));
    await t.tap(find.text('添加功能'));
    await t.pumpAndSettle();
    await t.tap(find.text('书架'));
    await t.pumpAndSettle();
    expect(find.textContaining('6 / 10'), findsOneWidget);
    expect(find.textContaining('6  书架'), findsOneWidget);
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '星海漫游',
          'url': '/test',
          'cover': '',
          'labels': <String>[],
          'chapters': [
            {
              'name': '序章',
              'url': '/test/1',
              'ordinal': 0,
              'added': 12345,
              'page': 1,
              'total': 4,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0
            }
          ]
        }
      ]
    });
    final book = lib.rows('SELECT * FROM books ORDER BY id DESC LIMIT 1').first;
    int? opened;
    for (final width in [1024.0, 620.0]) {
      await t.binding.setSurfaceSize(Size(width, 680));
      await t.pumpWidget(MaterialApp(
          home: EmbeddedMangaDetailPage(
              library: lib,
              bookId: book['id'],
              onReadChapter: (_, id) async {
                opened = id;
              })));
      await t.pumpAndSettle();
      expect(find.text('开始阅读'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('开始阅读'));
      expect(opened, lib.chapters(book['id']).first['id']);
    }
    expect(pad.detailMenus.single(), isTrue);
    await t.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    await t.binding.setSurfaceSize(null);
    await t.pumpWidget(const SizedBox.shrink());
    expect(pad.detailMenus, isEmpty);
  });
  testWidgets('prompt, console library, wheel and mouse preserve the navigator',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_library_');
    final lib = Library(dir);
    addTearDown(() async {
      pad.wheelSector.value = null;
      pad.console.value = false;
      pad.invitation.value = null;
      pad.entering.value = false;
      pad.navigating.value = false;
      pad.notice.value = '';
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });
    var tab = 0;
    final key = GlobalKey<NavigatorState>();
    final observer = NaviObserver();
    await t.pumpWidget(MaterialApp(
        builder: (_, child) => Stack(
            fit: StackFit.expand, children: [child!, const GamepadOverlay()]),
        home: NaviPane(
            observer: observer,
            navigatorKey: key,
            paneItems: [
              PaneItemEntry(
                  label: 'Home', icon: Icons.home, activeIcon: Icons.home)
            ],
            paneActions: const [],
            pageBuilder: (_) => Bookshelf(
                tab: 0, library: lib, onSelectTab: (id) => tab = id))));
    await t.pumpAndSettle();
    final navigator = key.currentState;
    sample(0);
    await t.pumpAndSettle();
    expect(find.text('是，进入手柄界面'), findsOneWidget);
    sample(30, buttons: {GamepadButton.a});
    await t.pump();
    expect(pad.console.value, isTrue);
    expect(pad.entering.value, isFalse);
    await t.pumpAndSettle();
    expect(pad.entering.value, isFalse);
    expect(key.currentState, same(navigator));
    expect(find.text('我的书架   0'), findsOneWidget);
    sample(900);
    sample(930);
    await t.pumpAndSettle();
    pad.onNavigate!(PadCommand.confirm);
    expect(tab, 3);
    expect(pad.wheelAvailable!(), isTrue);
    sample(1000, buttons: {GamepadButton.lt});
    sample(1230, buttons: {GamepadButton.lt}, x: 1);
    await t.pumpAndSettle();
    expect(find.text('松开 LT 前往'), findsOneWidget);
    sample(1260);
    expect(tab, 2);
    sample(1280);
    sample(1290, buttons: {GamepadButton.rb});
    expect(tab, 1);
    sample(1300);
    sample(1310, buttons: {GamepadButton.lb});
    expect(tab, 4);
    sample(1320);
    sample(1330, buttons: {GamepadButton.rt});
    sample(1540, buttons: {GamepadButton.rt}, y: 1);
    expect(pad.wheelItems, WheelAction.right);
    sample(1550, buttons: {GamepadButton.b});
    sample(1560);
    sample(1570, guide: true);
    await t.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    await t.tap(find.text('历史').last);
    await t.pumpAndSettle();
    expect(tab, 2);
    sample(1580);
    await t.pumpAndSettle();
    navigator!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('detail'))));
    await t.pumpAndSettle();
    expect(pad.wheelAvailable!(), isFalse);
    pad.onWheel!(WheelAction.browse);
    expect(tab, 2);
    pad.chooseConsole(false);
    await t.pumpAndSettle();
    expect(find.text('detail'), findsOneWidget);
    expect(key.currentState, same(navigator));
    sample(1600, connected: false);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('detail preview flips pages with LB/RB and clears hook on dispose',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_preview_');
    final lib = MultiPagePreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      pad.detailPageSteps.clear();
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '非书架试读作品',
          'url': '/preview',
          'cover': '',
          'favorite': 0,
          'labels': <String>[],
          'chapters': [
            {
              'name': '第1话',
              'url': '/preview/1',
              'ordinal': 0,
              'added': 12345,
              'page': 1,
              'total': 3,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            }
          ]
        }
      ]
    });
    final book = lib.rows('SELECT * FROM books ORDER BY id DESC LIMIT 1').first;
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: EmbeddedMangaDetailPage(
        library: lib,
        bookId: book['id'],
        onReadChapter: (_, __) async {},
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('未在书架'), findsOneWidget);
    expect(find.textContaining('第 1-2 页'), findsOneWidget);
    expect(pad.detailPageSteps, hasLength(1));
    expect(pad.detailPageSteps.single(1), isTrue);
    await t.pumpAndSettle();
    expect(find.textContaining('第 3 页'), findsOneWidget);
    expect(find.textContaining('第 1-2 页'), findsNothing);
    expect(pad.detailPageSteps.single(-1), isTrue);
    await t.pumpAndSettle();
    expect(find.textContaining('第 1-2 页'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    expect(pad.detailPageSteps, isEmpty);
  });

  testWidgets('console bookshelf card A reads directly and X opens detail',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_shelf_direct_');
    final lib = PreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '已入书架漫画',
          'url': '/fav',
          'cover': '',
          'favorite': 1,
          'labels': <String>[],
          'chapters': [
            {
              'name': '第1话',
              'url': '/fav/1',
              'ordinal': 0,
              'added': 12345,
              'page': 1,
              'total': 5,
              'visited': 1,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            }
          ]
        }
      ]
    });
    final bookId = lib.books.first['id'];
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: Bookshelf(tab: 0, library: lib),
    ));
    await t.pumpAndSettle();
    expect(find.text('我的书架   1'), findsOneWidget);
    expect(find.text('书架精选'), findsNothing);
    expect(find.text('开始阅读'), findsNothing);
    expect(find.text('快速查找'), findsNothing);
    expect(find.text('继续阅读'), findsWidgets);
    expect(find.text('作品详情'), findsWidgets);
    final tile = t.widget<PadTile>(find.byKey(ValueKey(bookId)));
    expect(tile.preferred, isTrue);
    // Holding (X) opens the detail page instead of starting the reader directly.
    tile.onHold!();
    await t.pumpAndSettle();
    expect(find.byType(EmbeddedMangaDetailPage), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tracker popup is disabled by default and gated by master toggle',
      (t) async {
    final service = SuwayomiService.instance;
    final prevSync = service.trackingSyncEnabled;
    final prevAutoOpen = service.trackAutoOpenOnAdd;
    final prevFetch = service.libraryAutoFetchOnAdd;
    service.trackingSyncEnabled = false;
    service.trackAutoOpenOnAdd = true;
    service.libraryAutoFetchOnAdd = false;
    pad.console.value = true;
    final dir = Directory.systemTemp.createTempSync('pad_tracker_gate_');
    final lib = PreviewLibrary(dir);
    addTearDown(() async {
      service.trackingSyncEnabled = prevSync;
      service.trackAutoOpenOnAdd = prevAutoOpen;
      service.libraryAutoFetchOnAdd = prevFetch;
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });
    expect(prevSync, isFalse);
    expect(service.shouldAutoOpenTrackOnAdd, isFalse);

    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '待加入书架漫画',
          'url': '/gate',
          'cover': '',
          'favorite': 0,
          'labels': <String>[],
          'chapters': [
            {
              'name': '第1话',
              'url': '/gate/1',
              'ordinal': 0,
              'added': 12345,
              'page': 1,
              'total': 5,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            }
          ]
        }
      ]
    });
    final bookId =
        lib.rows('SELECT id FROM books ORDER BY id DESC LIMIT 1').first['id']
            as int;
    var trackerOpened = 0;
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: EmbeddedMangaDetailPage(
        library: lib,
        bookId: bookId,
        onReadChapter: (_, __) async {},
        onOpenTrackers: (_) async {
          trackerOpened++;
        },
      ),
    ));
    await t.pumpAndSettle();

    // Master toggle OFF -> adding to bookshelf does NOT pop up trackers.
    await t.tap(find.text('加入书架'));
    await t.pumpAndSettle();
    expect(trackerOpened, 0);

    // Reset to non-favorite, enable master toggle -> pops up trackers.
    lib.favorite(bookId, false);
    service.trackingSyncEnabled = true;
    await t.pumpAndSettle();
    await t.tap(find.text('加入书架'));
    await t.pumpAndSettle();
    expect(trackerOpened, 1);

    // Sub-toggle OFF suppresses popup even when master toggle is ON.
    lib.favorite(bookId, false);
    service.trackAutoOpenOnAdd = false;
    await t.pumpAndSettle();
    await t.tap(find.text('加入书架'));
    await t.pumpAndSettle();
    expect(trackerOpened, 1);

    // Console vs desktop rendering of SuwayomiTrackingSettingsSection.
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: SuwayomiTrackingSettingsSection())),
    ));
    await t.pumpAndSettle();
    expect(find.text('启用追踪与同步'), findsOneWidget);
    expect(find.byType(PadSwitchRow), findsNWidgets(4));
    for (final el in find.byType(PadSwitchRow).evaluate()) {
      expect((el.renderObject! as RenderBox).size.height, greaterThanOrEqualTo(64));
    }

    pad.console.value = false;
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: SuwayomiTrackingSettingsSection())),
    ));
    await t.pumpAndSettle();
    expect(find.text('启用追踪与同步'), findsOneWidget);
    expect(find.byType(PadSwitchRow), findsNothing);
    expect(find.byType(SwitchListTile), findsNWidgets(4));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hot-switch auto-enters console on connect and returns to PC on disconnect',
      (t) async {
    final cfg = InputControlConfig.instance;
    final prevHotSwitch = cfg.autoConsoleOnConnect;
    addTearDown(() {
      cfg.autoConsoleOnConnect = prevHotSwitch;
      pad.console.value = false;
      pad.entering.value = false;
      pad.invitation.value = null;
      pad.stop();
    });

    // Persistence check
    expect(prevHotSwitch, isFalse);
    await t.runAsync(() async {
      cfg.autoConsoleOnConnect = true;
      await cfg.save();
      await cfg.load();
    });
    expect(cfg.autoConsoleOnConnect, isTrue);

    // Connect outside reader -> instant non-blocking auto enter console.
    sample(0, connected: true);
    expect(pad.console.value, isTrue);
    expect(pad.entering.value, isFalse);
    expect(pad.invitation.value, isNull);

    // Disconnect -> auto returns to PC mode.
    sample(20, connected: false);
    expect(pad.console.value, isFalse);
    expect(pad.entering.value, isFalse);

    // Rapid reconnect -> disconnect -> reconnect cycle stays responsive.
    sample(25, connected: true);
    expect(pad.console.value, isTrue);
    expect(pad.entering.value, isFalse);
    sample(30, connected: false);
    expect(pad.console.value, isFalse);

    // Connect inside reader -> auto enters console WITHOUT splash.
    final reader = Object();
    pad.enterReader(reader);
    sample(40, connected: true);
    expect(pad.console.value, isTrue);
    expect(pad.entering.value, isFalse);
    expect(pad.invitation.value, isNull);

    // Disconnect -> returns to PC mode cleanly.
    sample(60, connected: false);
    pad.leaveReader(reader);
    expect(pad.console.value, isFalse);

    // UI toggle appears in both console and desktop modes.
    pad.console.value = true;
    await t.pumpWidget(const MaterialApp(home: SuwayomiInputSettingsPage()));
    await t.pumpAndSettle();
    expect(find.text('手柄热切换'), findsOneWidget);
    expect(find.textContaining('已开启热切换'), findsOneWidget);

    pad.console.value = false;
    await t.pumpWidget(const MaterialApp(home: SuwayomiInputSettingsPage()));
    await t.pumpAndSettle();
    expect(find.text('手柄热切换'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    pad.stop();
  });

  testWidgets('WindowFrame preserves GamepadOverlay across repeated hot-switches',
      (t) async {
    const channel = MethodChannel('window_manager');
    final messenger = t.binding.defaultBinaryMessenger;
    var full = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getBounds':
          return {'x': 12.0, 'y': 18.0, 'width': 1024.0, 'height': 720.0};
        case 'isFullScreen':
          return full;
        case 'isMaximized':
          return false;
        case 'setFullScreen':
          full = call.arguments['isFullScreen'] == true;
      }
      return null;
    });
    final cfg = InputControlConfig.instance;
    final prev = cfg.autoConsoleOnConnect;
    cfg.autoConsoleOnConnect = true;
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      cfg.autoConsoleOnConnect = prev;
      pad.console.value = false;
      pad.entering.value = false;
      pad.stop();
    });
    final navKey = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
      navigatorKey: navKey,
      builder: (_, child) => WindowFrame(
        Stack(fit: StackFit.expand, children: [child!, const GamepadOverlay()]),
      ),
      home: const Scaffold(body: Text('home')),
    ));
    await t.pumpAndSettle();
    final navState = navKey.currentState;
    for (int i = 0; i < 3; i++) {
      sample(i * 100, connected: true);
      await t.pumpAndSettle();
      expect(pad.console.value, isTrue);
      expect(pad.entering.value, isFalse);
      expect(navKey.currentState, same(navState));
      expect(t.takeException(), isNull);
      sample(i * 100 + 50, connected: false);
      await t.pumpAndSettle();
      expect(pad.console.value, isFalse);
      expect(navKey.currentState, same(navState));
      expect(t.takeException(), isNull);
    }
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(milliseconds: 300));
  }, skip: !Platform.isWindows);

  testWidgets('double-click L3 toggles cleanly between console UI and PC mode',
      (t) async {
    addTearDown(() {
      pad.console.value = false;
      pad.entering.value = false;
      pad.connected.value = false;
      pad.notice.value = '';
    });
    pad.connected.value = true;
    pad.chooseConsole(true);
    expect(pad.console.value, isTrue);
    expect(pad.entering.value, isFalse);

    expect(pad.handleNavigationCommand(PadCommand.toggleNavigation), isTrue);
    expect(pad.console.value, isFalse);
    expect(InputControlConfig.instance.pointerMode, isTrue);

    expect(pad.handleNavigationCommand(PadCommand.toggleNavigation), isTrue);
    expect(pad.console.value, isTrue);
    expect(pad.entering.value, isFalse);

    expect(pad.handleNavigationCommand(PadCommand.toggleNavigation), isTrue);
    expect(pad.console.value, isFalse);

    // Wait out any notice timer created by exiting console mode.
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'explicit animated entry renders without Opacity SaveLayer and showNotice keeps timer intact',
      (t) async {
    addTearDown(() {
      pad.console.value = false;
      pad.entering.value = false;
      pad.notice.value = '';
    });
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: PadWelcome())));
    pad.chooseConsole(true, animate: true);
    pad.showNotice('test');
    expect(pad.entering.value, isTrue);
    await t.pump();
    expect(find.byType(Opacity), findsNothing);
    await t.pumpAndSettle();
    expect(pad.entering.value, isFalse);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'rapidly toggling console mode 20 times preserves Bookshelf State and Navigator without exception',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_rapid_toggle_');
    final lib = Library(dir);
    const channel = MethodChannel('window_manager');
    final messenger = t.binding.defaultBinaryMessenger;
    var full = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getBounds':
          return {'x': 12.0, 'y': 18.0, 'width': 1024.0, 'height': 720.0};
        case 'isFullScreen':
          return full;
        case 'isMaximized':
          return false;
        case 'setFullScreen':
          full = call.arguments['isFullScreen'] == true;
      }
      return null;
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      pad.console.value = false;
      pad.entering.value = false;
      pad.navigating.value = false;
      pad.notice.value = '';
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });
    final navKey = GlobalKey<NavigatorState>();
    final observer = NaviObserver();
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => WindowFrame(
        Stack(fit: StackFit.expand, children: [child!, const GamepadOverlay()]),
      ),
      home: NaviPane(
        observer: observer,
        navigatorKey: navKey,
        paneItems: [
          PaneItemEntry(
            label: 'Home',
            icon: Icons.home,
            activeIcon: Icons.home,
          ),
        ],
        paneActions: const [],
        pageBuilder: (_) => Bookshelf(tab: 0, library: lib),
      ),
    ));
    await t.pumpAndSettle();
    final initialShelfState = t.state(find.byType(Bookshelf));
    final initialNavState = navKey.currentState;
    for (int i = 0; i < 20; i++) {
      pad.chooseConsole(i.isEven);
      if (i % 4 == 0) {
        await t.pump();
      } else if (i % 4 == 1) {
        await t.pump(const Duration(milliseconds: 25));
      } else {
        await t.pumpAndSettle();
      }
      expect(t.state(find.byType(Bookshelf)), same(initialShelfState));
      expect(navKey.currentState, same(initialNavState));
      expect(t.takeException(), isNull);
    }
    await t.pump(const Duration(seconds: 5));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(milliseconds: 300));
  }, skip: !Platform.isWindows);

  testWidgets('console category bar filters books, handles empty and hidden categories',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_categories_');
    final lib = PreviewLibrary(dir);
    pad.connected.value = true;
    pad.chooseConsole(true);
    addTearDown(() async {
      pad.chooseConsole(false);
      pad.connected.value = false;
      pad.wheelSector.value = null;
      pad.invitation.value = null;
      pad.entering.value = false;
      pad.navigating.value = false;
      pad.notice.value = '';
      lib.setHiddenCategoriesUnlocked(false);
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '热血漫A',
          'url': '/cat/a',
          'cover': '',
          'favorite': 1,
          'labels': ['热血'],
          'chapters': const <JsonMap>[],
        },
        {
          'source': '42',
          'title': '未分类漫B',
          'url': '/cat/b',
          'cover': '',
          'favorite': 1,
          'labels': const <String>[],
          'chapters': const <JsonMap>[],
        },
        {
          'source': '42',
          'title': '私密漫C',
          'url': '/cat/c',
          'cover': '',
          'favorite': 1,
          'labels': ['私密'],
          'chapters': const <JsonMap>[],
        },
      ]
    });
    // Add an empty category directly.
    lib.db.execute('INSERT OR IGNORE INTO categories(name) VALUES(?)', ['空分类']);
    lib.setCategoryMeta('私密', isHidden: true);

    var tab = 0;
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
          fit: StackFit.expand, children: [child!, const GamepadOverlay()]),
      home: Bookshelf(tab: 0, library: lib, onSelectTab: (id) => tab = id),
    ));
    await t.pumpAndSettle();

    // Hidden category stays hidden when locked; counts reflect visible books only.
    expect(find.text('我的书架   2'), findsOneWidget);
    expect(find.byKey(const ValueKey('console-cat-__all__')), findsOneWidget);
    expect(find.text('全部 (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('console-cat-')), findsOneWidget);
    expect(find.text('未分类 (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('console-cat-热血')), findsOneWidget);
    expect(find.text('热血 (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('console-cat-空分类')), findsOneWidget);
    expect(find.text('空分类 (0)'), findsOneWidget);
    expect(find.byKey(const ValueKey('console-cat-私密')), findsNothing);
    expect(find.byKey(const ValueKey('console-cat-__hidden_toggle__')),
        findsOneWidget);
    expect(find.text('解锁隐藏'), findsOneWidget);
    expect(find.text('热血漫A'), findsOneWidget);
    expect(find.text('未分类漫B'), findsOneWidget);
    expect(find.text('私密漫C'), findsNothing);

    // Filter by named category pill.
    await t.tap(find.byKey(const ValueKey('console-cat-热血')));
    await t.pumpAndSettle();
    expect(find.text('我的书架   1'), findsOneWidget);
    expect(find.text('热血漫A'), findsOneWidget);
    expect(find.text('未分类漫B'), findsNothing);

    // Filter by uncategorized pill.
    await t.tap(find.byKey(const ValueKey('console-cat-')));
    await t.pumpAndSettle();
    expect(find.text('我的书架   1'), findsOneWidget);
    expect(find.text('未分类漫B'), findsOneWidget);
    expect(find.text('热血漫A'), findsNothing);

    // Empty category shows category-empty card with 查看全部 (preferred: true).
    await t.tap(find.byKey(const ValueKey('console-cat-空分类')));
    await t.pumpAndSettle();
    expect(find.text('我的书架   0'), findsOneWidget);
    expect(find.text('「空分类」暂无漫画'), findsOneWidget);
    expect(find.text('查看全部'), findsOneWidget);
    expect(find.text('欢迎来到 YOMIHIME'), findsNothing);
    final emptyCard =
        t.widget<PadTile>(find.byKey(const ValueKey('console-cat-empty')));
    expect(emptyCard.preferred, isTrue);

    // Confirming empty category card resets back to 全部.
    emptyCard.onTap();
    await t.pumpAndSettle();
    expect(find.text('我的书架   2'), findsOneWidget);
    expect(find.text('热血漫A'), findsOneWidget);
    expect(find.text('未分类漫B'), findsOneWidget);

    // Unlock hidden categories -> shows 私密 with lock icon.
    await t.ensureVisible(
        find.byKey(const ValueKey('console-cat-__hidden_toggle__')));
    await t.tap(find.byKey(const ValueKey('console-cat-__hidden_toggle__')));
    await t.pumpAndSettle();
    expect(lib.hiddenCategoriesUnlocked, isTrue);
    expect(find.text('锁定隐藏'), findsOneWidget);
    expect(find.text('我的书架   3'), findsOneWidget);
    final secretPill = find.byKey(const ValueKey('console-cat-私密'));
    expect(secretPill, findsOneWidget);
    expect(find.text('私密 (1)'), findsOneWidget);
    expect(
        find.descendant(
            of: secretPill, matching: find.byIcon(Icons.lock_outline)),
        findsOneWidget);

    // Select hidden category, then lock -> resets to 全部 and hides it.
    await t.ensureVisible(secretPill);
    await t.tap(secretPill);
    await t.pumpAndSettle();
    expect(find.text('我的书架   1'), findsOneWidget);
    expect(find.text('私密漫C'), findsOneWidget);
    expect(find.text('热血漫A'), findsNothing);

    await t.ensureVisible(
        find.byKey(const ValueKey('console-cat-__hidden_toggle__')));
    await t.tap(find.byKey(const ValueKey('console-cat-__hidden_toggle__')));
    await t.pumpAndSettle();
    expect(lib.hiddenCategoriesUnlocked, isFalse);
    expect(find.byKey(const ValueKey('console-cat-私密')), findsNothing);
    expect(find.text('我的书架   2'), findsOneWidget);
    expect(find.text('热血漫A'), findsOneWidget);
    expect(find.text('未分类漫B'), findsOneWidget);

    // LB/RB still switches top-level tabs when category bar is present.
    sample(2000);
    sample(2020, buttons: {GamepadButton.rb});
    expect(tab, 1);
    tab = 0;
    sample(2040);
    sample(2060, buttons: {GamepadButton.lb});
    expect(tab, 4);

    // Quick menu exposes 切换分类 and switches categories (and cancels cleanly).
    sample(2080);
    sample(2100, guide: true);
    await t.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('切换分类'), findsOneWidget);
    await t.tap(find.text('切换分类'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await t.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('热血')));
    await t.pumpAndSettle();
    expect(find.text('我的书架   1'), findsOneWidget);
    expect(find.text('热血漫A'), findsOneWidget);
    expect(find.text('未分类漫B'), findsNothing);

    // Re-open 切换分类 and choose 取消 -> stays on 热血.
    sample(2120);
    sample(2140, guide: true);
    await t.pumpAndSettle();
    await t.tap(find.text('切换分类'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(find.text('我的书架   1'), findsOneWidget);
    expect(find.text('热血漫A'), findsOneWidget);

    // Re-open 切换分类 and choose 全部 -> distinct from cancel (value: null).
    sample(2160);
    sample(2180, guide: true);
    await t.pumpAndSettle();
    await t.tap(find.text('切换分类'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('全部')));
    await t.pumpAndSettle();
    expect(find.text('我的书架   2'), findsOneWidget);
    expect(find.text('热血漫A'), findsOneWidget);
    expect(find.text('未分类漫B'), findsOneWidget);

    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('console book cards display badges, local tag, finished label, list view and filtered empty',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_badges_');
    final lib = PreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    // Insert local book directly (LocalSync.merge rejects 'local' online rows).
    lib.db.execute(
      'INSERT INTO books(source, url, title, cover, favorite) VALUES(?, ?, ?, ?, ?)',
      ['local', '/local/a', '本地未读漫', '', 1],
    );
    final localBookId = lib.db.lastInsertRowId;
    lib.db.execute(
      'INSERT INTO chapters(book, url, name, ordinal, added, active, page, total, visited, finished, bookmark, offline) VALUES(?, ?, ?, ?, ?, 1, 1, 5, 0, 0, 0, ?)',
      [localBookId, '/local/a/1', '第1话', 0, 1000, '/tmp/ch1'],
    );
    lib.db.execute(
      'INSERT INTO chapters(book, url, name, ordinal, added, active, page, total, visited, finished, bookmark, offline) VALUES(?, ?, ?, ?, ?, 1, 1, 5, 0, 0, 0, NULL)',
      [localBookId, '/local/a/2', '第2话', 1, 2000],
    );
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '已读完作品',
          'url': '/online/b',
          'cover': '',
          'favorite': 1,
          'labels': const <String>[],
          'chapters': [
            {
              'name': '第1话',
              'url': '/online/b/1',
              'ordinal': 0,
              'added': 3000,
              'page': 5,
              'total': 5,
              'visited': 1700000000,
              'finished': 1,
              'bookmark': 0,
              'marked': 0,
            },
          ],
        },
      ],
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: Bookshelf(tab: 0, library: lib)));
    await t.pumpAndSettle();

    expect(find.text('我的书架   2'), findsOneWidget);
    // Unread count pill (2), downloaded pill (1), local pill, exact '已读完' (no leading space).
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('本地'), findsOneWidget);
    expect(find.text('已读完'), findsOneWidget);
    expect(find.text(' 已读完'), findsNothing);
    expect(t.takeException(), isNull);

    // Switch to list view mode and rebuild (setOption writes SQLite without notifying).
    lib.setOption('ui.viewMode', 'list');
    await t.binding.setSurfaceSize(const Size(1280, 900));
    await t.pumpWidget(
      MaterialApp(home: Bookshelf(key: UniqueKey(), tab: 0, library: lib)),
    );
    await t.pumpAndSettle();
    expect(find.text('本地未读漫'), findsOneWidget);
    // Appears in both the continue-reading strip and the list view.
    expect(find.text('已读完作品'), findsNWidgets(2));
    expect(find.textContaining('2 未读'), findsOneWidget);
    expect(find.textContaining('1 离线'), findsOneWidget);

    // Toggle downloaded-only filter via the consolidated 筛选排序 menu -> shows only the local book.
    await t.tap(find.text('筛选排序'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('仅限已下载'));
    await t.pumpAndSettle();
    expect(find.text('我的书架   1'), findsOneWidget);
    expect(find.text('本地未读漫'), findsOneWidget);
    expect(find.text('已读完作品'), findsNothing);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('console Tab 1 Updates shows action pills, date groups, error banner and offline indicator',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_updates_');
    final lib = PreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '更新测试漫',
          'url': '/upd/1',
          'cover': '',
          'favorite': 1,
          'labels': const <String>[],
          'chapters': [
            {
              'name': '第10话',
              'url': '/upd/1/10',
              'ordinal': 0,
              'added': nowMs,
              'page': 3,
              'total': 12,
              'visited': nowMs,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            },
          ],
        },
      ],
    });
    lib.db.execute(
      "UPDATE chapters SET offline='/tmp/upd10' WHERE url='/upd/1/10'",
    );
    lib.recordUpdateError('失败作品', '网络超时');

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: Bookshelf(tab: 1, library: lib)));
    await t.pumpAndSettle();

    expect(find.text('最近更新'), findsOneWidget);
    expect(find.text('筛选'), findsOneWidget);
    expect(find.widgetWithText(PadFilterChip, '更多'), findsOneWidget);
    expect(find.textContaining('1 条更新错误 · 失败作品'), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('第10话 · 3/12'), findsOneWidget);
    expect(find.byIcon(Icons.offline_pin_rounded), findsOneWidget);

    // Consolidated 更多 menu exposes update actions.
    await t.tap(find.widgetWithText(PadFilterChip, '更多'));
    await t.pumpAndSettle();
    expect(find.text('更新书架'), findsOneWidget);
    expect(find.text('全部标记已读 (1)'), findsOneWidget);
    expect(find.text('下载未下载 (0)'), findsOneWidget);
    expect(find.text('日历'), findsOneWidget);
    await t.tapAt(const Offset(1000, 360));
    await t.pumpAndSettle();

    // Consolidated 筛选 menu exposes all 6 filter options.
    await t.tap(find.widgetWithText(PadFilterChip, '筛选'));
    await t.pumpAndSettle();
    for (final label in const ['全部', '未读', '已开始', '已下载', '已加书签', '排除屏蔽组']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('console Tab 2 History renders enriched subtitle, not-favorite badge and X chapter menu',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_history_');
    final lib = PreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '历史测试漫',
          'url': '/hist/1',
          'cover': '',
          'favorite': 0,
          'labels': const <String>[],
          'chapters': [
            {
              'name': '第5话',
              'url': '/hist/1/5',
              'ordinal': 0,
              'added': nowMs,
              'page': 7,
              'total': 20,
              'visited': nowMs,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            },
          ],
        },
      ],
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: Bookshelf(tab: 2, library: lib)));
    await t.pumpAndSettle();

    expect(find.text('阅读历史'), findsOneWidget);
    expect(find.widgetWithText(PadFilterChip, '搜索'), findsOneWidget);
    expect(find.widgetWithText(PadFilterChip, '筛选'), findsOneWidget);
    expect(find.widgetWithText(PadFilterChip, '更多'), findsOneWidget);
    expect(find.text('未收藏'), findsOneWidget);
    expect(find.textContaining('第5话'), findsOneWidget);
    expect(find.textContaining('第 7 页'), findsOneWidget);

    // Consolidated 筛选 menu exposes history filters.
    await t.tap(find.widgetWithText(PadFilterChip, '筛选'));
    await t.pumpAndSettle();
    expect(find.text('不在书架'), findsOneWidget);
    await t.tapAt(const Offset(1000, 360));
    await t.pumpAndSettle();

    // Consolidated 更多 menu exposes 清空历史.
    await t.tap(find.widgetWithText(PadFilterChip, '更多'));
    await t.pumpAndSettle();
    expect(find.text('清空历史'), findsOneWidget);
    await t.tapAt(const Offset(1000, 360));
    await t.pumpAndSettle();

    // Hold (X) opens contextual chapter action menu with 加入书架 / 清除该作历史 / 清除此章历史 / 作品详情.
    final card = t.widget<PadTile>(
      find.ancestor(
        of: find.text('历史测试漫'),
        matching: find.byType(PadTile),
      ).first,
    );
    card.onHold!();
    await t.pumpAndSettle();
    expect(find.text('加入书架'), findsOneWidget);
    expect(find.text('清除该作历史'), findsOneWidget);
    expect(find.text('清除此章历史'), findsOneWidget);
    expect(find.text('作品详情'), findsWidgets);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('console Tab 3 Browse switches all 4 sub-tabs and opens source menu',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_browse_');
    final lib = PreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    lib.db.execute(
      'INSERT INTO plugins(jar, label, runtime) VALUES(?, ?, ?)',
      ['test.jar', 'Test Plugin', 0],
    );
    lib.db.execute(
      'INSERT INTO sources(id, name, lang, jar) VALUES(?, ?, ?, ?)',
      ['src1', '演示图源', 'zh', 'test.jar'],
    );
    lib.setOption('site.latest.src1', '1');

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: Bookshelf(tab: 3, library: lib)),
    ));
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('console-browse-tab-sources')), findsOneWidget);
    expect(find.byKey(const ValueKey('console-browse-tab-pins')), findsOneWidget);
    expect(find.byKey(const ValueKey('console-browse-tab-plugins')), findsOneWidget);
    expect(find.byKey(const ValueKey('console-browse-tab-migrate')), findsOneWidget);
    expect(find.text('演示图源'), findsOneWidget);
    expect(find.text('支持最新'), findsOneWidget);

    // Hold (X) opens source menu.
    final sourceTile = t.widget<PadTile>(
      find.ancestor(
        of: find.text('演示图源'),
        matching: find.byType(PadTile),
      ).first,
    );
    sourceTile.onHold!();
    await t.pumpAndSettle();
    expect(find.text('打开图源'), findsOneWidget);
    expect(find.text('置顶图源'), findsOneWidget);
    expect(find.text('图源设置'), findsOneWidget);
    expect(find.text('隐藏图源'), findsOneWidget);
    expect(find.text('复制图源 ID'), findsOneWidget);
    await t.tap(find.text('置顶图源'));
    await t.pumpAndSettle();
    expect(lib.pinnedSources.contains('src1'), isTrue);

    // Switch to 已置顶 sub-tab.
    await t.tap(find.byKey(const ValueKey('console-browse-tab-pins')));
    await t.pumpAndSettle();
    expect(find.text('演示图源'), findsOneWidget);

    // Switch to 插件 sub-tab (single compact row: 搜索 / 筛选 / 更多).
    await t.tap(find.byKey(const ValueKey('console-browse-tab-plugins')));
    await t.pumpAndSettle();
    expect(find.widgetWithText(PadFilterChip, '搜索'), findsOneWidget);
    expect(find.widgetWithText(PadFilterChip, '筛选'), findsOneWidget);
    expect(find.widgetWithText(PadFilterChip, '更多'), findsOneWidget);

    await t.tap(find.widgetWithText(PadFilterChip, '更多'));
    await t.pumpAndSettle();
    expect(find.text('全局搜索'), findsWidgets);
    expect(find.text('添加仓库'), findsWidgets);
    expect(find.text('检测更新'), findsOneWidget);
    expect(find.text('导入 APK/.jar'), findsOneWidget);
    expect(find.text('管理仓库'), findsOneWidget);
    expect(find.text('管理图源'), findsOneWidget);
    await t.tapAt(const Offset(1000, 360));
    await t.pumpAndSettle();

    await t.tap(find.widgetWithText(PadFilterChip, '筛选'));
    await t.pumpAndSettle();
    expect(find.text('按仓库筛选'), findsOneWidget);
    expect(find.text('按语言筛选'), findsOneWidget);
    expect(find.text('安装状态'), findsOneWidget);
    await t.tap(find.text('安装状态'));
    await t.pumpAndSettle();
    expect(find.textContaining('已安装 ('), findsOneWidget);
    expect(find.textContaining('有更新 ('), findsOneWidget);
    expect(find.textContaining('未安装 ('), findsOneWidget);
    await t.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('取消'),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();

    // Switch to 迁移 sub-tab.
    await t.tap(find.byKey(const ValueKey('console-browse-tab-migrate')));
    await t.pumpAndSettle();
    expect(find.text('迁移中心'), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('console Tab 4 More renders grouped sections, working switches and PC entries',
      (t) async {
    const prefsChannel = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger = t.binding.defaultBinaryMessenger;
    final store = <String, Object>{};
    messenger.setMockMethodCallHandler(prefsChannel, (call) async {
      if (call.method == 'getAll') return store;
      if (call.method == 'setBool') {
        final args = call.arguments as Map;
        store[args['key'] as String] = args['value'] as bool;
        return true;
      }
      return true;
    });
    final dir = Directory.systemTemp.createTempSync('pad_more_');
    final lib = PreviewLibrary(dir);
    final prefs = SuwayomiService.instance;
    final prevIncognito = prefs.incognitoMode;
    pad.console.value = true;
    addTearDown(() async {
      await prefs.setIncognitoMode(prevIncognito);
      messenger.setMockMethodCallHandler(prefsChannel, null);
      lib.setDownloadedOnly(false);
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    await t.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: Bookshelf(tab: 4, library: lib)));
    await t.pumpAndSettle();

    expect(find.text('隐私与离线'), findsOneWidget);
    expect(find.text('下载管理'), findsOneWidget);
    expect(find.text('书架工具'), findsOneWidget);
    expect(find.text('备份与同步'), findsWidgets);
    expect(find.text('仅限已下载内容'), findsOneWidget);
    expect(find.text('无痕模式'), findsOneWidget);
    expect(find.text('分类管理'), findsOneWidget);
    expect(find.text('相关推荐'), findsNothing);
    expect(find.text('重复漫画检测'), findsOneWidget);
    expect(find.text('下载与更新设置'), findsOneWidget);
    expect(find.text('导入旧书架备份'), findsOneWidget);
    expect(find.text('导入本地 CBZ / ZIP'), findsOneWidget);
    expect(find.text('导入本地文件夹'), findsOneWidget);
    expect(find.text('图源仓库'), findsOneWidget);
    expect(find.text('图源管理'), findsOneWidget);
    expect(find.byType(PadSwitchRow), findsNWidgets(2));

    // Toggle both switches.
    expect(lib.downloadedOnly, isFalse);
    await t.tap(find.text('仅限已下载内容'));
    await t.pumpAndSettle();
    expect(lib.downloadedOnly, isTrue);

    expect(prefs.incognitoMode, isFalse);
    await t.tap(find.text('无痕模式'));
    await t.pumpAndSettle();
    expect(prefs.incognitoMode, isTrue);

    // Scroll down to verify System section entries.
    await t.scrollUntilVisible(
      find.text('鼠标模式'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await t.pumpAndSettle();
    expect(find.text('系统'), findsOneWidget);
    expect(find.text('自定义快捷菜单'), findsOneWidget);
    expect(find.text('自定义导航栏顺序'), findsOneWidget);
    expect(find.text('清理缓存'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('鼠标模式'), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('console plugin Browse filters by repository via unified filter menu',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_plugin_repo_');
    final lib = PreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    const repoAlice = 'https://raw.githubusercontent.com/alice/ext/main/index.min.json';
    const repoBob = 'https://raw.githubusercontent.com/bob/ext/main/index.min.json';
    lib.db.execute(
      'INSERT INTO plugins(jar, label, runtime) VALUES(?, ?, ?)',
      ['alice.jar', 'Alice 插件', 0],
    );
    lib.db.execute(
      'INSERT INTO packages(repo, pkg, code, jar) VALUES(?, ?, ?, ?)',
      [repoAlice, 'eu.alice.ext', 1, 'alice.jar'],
    );
    lib.db.execute(
      'INSERT INTO plugins(jar, label, runtime) VALUES(?, ?, ?)',
      ['bob.jar', 'Bob 插件', 0],
    );
    lib.db.execute(
      'INSERT INTO packages(repo, pkg, code, jar) VALUES(?, ?, ?, ?)',
      [repoBob, 'eu.bob.ext', 2, 'bob.jar'],
    );

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: Bookshelf(tab: 3, library: lib)),
    ));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('console-browse-tab-plugins')));
    await t.pumpAndSettle();
    expect(find.text('Alice 插件'), findsOneWidget);
    expect(find.text('Bob 插件'), findsOneWidget);
    expect(find.textContaining('仓库: '), findsNothing);

    await t.tap(find.text('筛选'));
    await t.pumpAndSettle();
    await t.tap(find.text('按仓库筛选'));
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('全部仓库'),
      ),
      findsOneWidget,
    );
    expect(find.text('alice'), findsWidgets);
    expect(find.text('bob'), findsWidgets);

    await t.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('alice'),
    ));
    await t.pumpAndSettle();
    // Staged draft: not yet applied until pressing 确定.
    expect(find.text('确定'), findsOneWidget);
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
    expect(find.text('Alice 插件'), findsOneWidget);
    expect(find.text('Bob 插件'), findsNothing);
    expect(find.text('仓库: alice'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    // Clear repository filter using the removable active chip.
    await t.tap(find.text('仓库: alice'));
    await t.pumpAndSettle();
    expect(find.text('Alice 插件'), findsOneWidget);
    expect(find.text('Bob 插件'), findsOneWidget);
    expect(find.textContaining('仓库: '), findsNothing);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('console quick menu respects custom order and opens quick menu editor',
      (t) async {
    final cfg = InputControlConfig.instance;
    final prevOrder = cfg.quickMenuItems.toList();
    cfg.setQuickMenu([
      WheelAction.stats,
      WheelAction.browse,
      WheelAction.library,
    ]);
    final dir = Directory.systemTemp.createTempSync('pad_quick_menu_');
    final lib = PreviewLibrary(dir);
    pad.connected.value = true;
    pad.chooseConsole(true);
    addTearDown(() async {
      cfg.setQuickMenu(prevOrder);
      pad.chooseConsole(false);
      pad.connected.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const GamepadOverlay()],
      ),
      home: Bookshelf(tab: 0, library: lib),
    ));
    await t.pumpAndSettle();

    sample(3000);
    sample(3020, guide: true);
    await t.pumpAndSettle();

    expect(find.text('快捷菜单'), findsOneWidget);
    final menuSheet = find.ancestor(
      of: find.text('快捷菜单'),
      matching: find.byType(ListView),
    );
    final statsY = t
        .getTopLeft(find.descendant(
            of: menuSheet, matching: find.text(WheelAction.stats.label)))
        .dy;
    final browseY = t
        .getTopLeft(find.descendant(
            of: menuSheet, matching: find.text(WheelAction.browse.label)))
        .dy;
    final libraryY = t
        .getTopLeft(find.descendant(
            of: menuSheet, matching: find.text(WheelAction.library.label)))
        .dy;
    expect(statsY, lessThan(browseY));
    expect(browseY, lessThan(libraryY));

    await t.ensureVisible(find.text('自定义菜单'));
    await t.tap(find.text('自定义菜单'));
    await t.pumpAndSettle();
    expect(find.byType(PadQuickMenuEditor), findsOneWidget);
    expect(find.textContaining('快捷菜单配置'), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'console staged plugin filter dialog stages changes, discards on cancel, and applies all on confirm',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_staged_filter_');
    final lib = PreviewLibrary(dir);
    pad.console.value = true;
    addTearDown(() async {
      pad.console.value = false;
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    const repoAlice =
        'https://raw.githubusercontent.com/alice/ext/main/index.min.json';
    const repoBob =
        'https://raw.githubusercontent.com/bob/ext/main/index.min.json';
    lib.db.execute(
      'INSERT INTO plugins(jar, label, runtime) VALUES(?, ?, ?)',
      ['alice.jar', 'Alice 插件', 0],
    );
    lib.db.execute(
      'INSERT INTO packages(repo, pkg, code, jar) VALUES(?, ?, ?, ?)',
      [repoAlice, 'eu.alice.ext', 1, 'alice.jar'],
    );
    lib.db.execute(
      'INSERT INTO plugins(jar, label, runtime) VALUES(?, ?, ?)',
      ['bob.jar', 'Bob 插件', 0],
    );
    lib.db.execute(
      'INSERT INTO packages(repo, pkg, code, jar) VALUES(?, ?, ?, ?)',
      [repoBob, 'eu.bob.ext', 2, 'bob.jar'],
    );

    lib.setShowNsfw(false);
    expect(lib.showNsfw, isFalse);

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: Bookshelf(tab: 3, library: lib)),
    ));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('console-browse-tab-plugins')));
    await t.pumpAndSettle();

    // Open staged plugin filter dialog and modify all 3 options.
    await t.tap(find.widgetWithText(PadFilterChip, '筛选'));
    await t.pumpAndSettle();
    expect(find.text('插件筛选'), findsOneWidget);
    expect(find.text('重置'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('确定'), findsOneWidget);

    // 1. Toggle 显示 18+
    await t.tap(find.text('显示 18+'));
    await t.pumpAndSettle();
    lib.setShowNsfw(false);
    expect(lib.showNsfw, isFalse); // NOT applied yet!

    // 2. Change 安装状态 -> 已安装
    await t.tap(find.text('安装状态'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('已安装 ('));
    await t.pumpAndSettle();
    expect(find.text('插件筛选'), findsOneWidget);

    // 3. Pick 按仓库筛选 -> alice
    await t.tap(find.text('按仓库筛选'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('alice'),
    ));
    await t.pumpAndSettle();
    expect(find.text('插件筛选'), findsOneWidget);

    // Verify none of the changes applied while dialog is still open.
    lib.setShowNsfw(false);
    expect(lib.showNsfw, isFalse);
    expect(find.text('Bob 插件'), findsOneWidget);
    expect(find.text('仓库: alice'), findsNothing);

    // Press 取消 -> discards all 3 staged changes.
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    lib.setShowNsfw(false);
    expect(lib.showNsfw, isFalse);
    expect(find.text('Alice 插件'), findsOneWidget);
    expect(find.text('Bob 插件'), findsOneWidget);
    expect(find.text('仓库: alice'), findsNothing);

    // Re-open, apply all 3 staged changes, and press 确定.
    await t.tap(find.widgetWithText(PadFilterChip, '筛选'));
    await t.pumpAndSettle();

    await t.tap(find.text('显示 18+'));
    await t.pumpAndSettle();

    await t.tap(find.text('安装状态'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('已安装 ('));
    await t.pumpAndSettle();

    await t.tap(find.text('按仓库筛选'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('alice'),
    ));
    await t.pumpAndSettle();

    await t.tap(find.text('确定'));
    await t.pumpAndSettle();

    // All 3 changes applied in one shot!
    expect(lib.showNsfw, isTrue);
    expect(find.text('Alice 插件'), findsOneWidget);
    expect(find.text('Bob 插件'), findsNothing);
    expect(find.text('仓库: alice'), findsOneWidget);
    expect(find.widgetWithText(PadFilterChip, '已安装'), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'PadCommand.quickPreview opens quick preview, locks focus, flips pages via RS, and unlocks on B',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('pad_quick_preview_');
    final lib = MultiPagePreviewLibrary(dir);
    pad.connected.value = true;
    pad.chooseConsole(true);
    addTearDown(() async {
      pad.previewLocked.value = false;
      pad.previewPageSteps.clear();
      pad.previewCloseHandlers.clear();
      pad.previewReadHandlers.clear();
      pad.previewDetailHandlers.clear();
      pad.chooseConsole(false);
      pad.connected.value = false;
      pad.navigating.value = false;
      pad.notice.value = '';
      await lib.host.close();
      lib.dispose();
      await dir.delete(recursive: true);
    });

    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': '快览测试漫',
          'url': '/qp/1',
          'cover': '',
          'favorite': 1,
          'labels': const <String>[],
          'chapters': [
            {
              'name': '第1话',
              'url': '/qp/1/1',
              'ordinal': 0,
              'added': 12345,
              'page': 1,
              'total': 3,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            }
          ]
        }
      ]
    });

    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const GamepadOverlay()],
      ),
      home: Bookshelf(tab: 0, library: lib),
    ));
    await t.pumpAndSettle();

    // Activate focus tracking on the preferred Tab 0 manga card.
    pad.navigating.value = true;
    sample(4000);
    await t.pumpAndSettle();
    expect(pad.onNavigate, isNotNull);
    expect(pad.previewLocked.value, isFalse);

    // Trigger L3 long-press quickPreview command on focused manga card.
    pad.onNavigate!(PadCommand.quickPreview);
    await t.pumpAndSettle();

    expect(pad.previewLocked.value, isTrue);
    expect(find.text('虚标已锁定'), findsNothing);
    expect(find.text('第 1 / 3 页'), findsOneWidget);

    // Flip page forward via Right Stick (RS) while focus remains locked.
    pad.handleOverlayInput(
      guide: false,
      activeCount: 1,
      primary: 0,
      window: 1,
      analogPicked: false,
      analogLeftX: 0,
      analogLeftY: 0,
      analogRightX: 0.9,
      analogRightY: 0,
      currentPressed: const {},
      nowMs: 4100,
    );
    await t.pumpAndSettle();
    expect(pad.previewLocked.value, isTrue);
    expect(find.text('第 2 / 3 页'), findsOneWidget);

    // Return RS to neutral, then press B to close quick preview.
    pad.handleOverlayInput(
      guide: false,
      activeCount: 1,
      primary: 0,
      window: 1,
      analogPicked: false,
      analogLeftX: 0,
      analogLeftY: 0,
      analogRightX: 0,
      analogRightY: 0,
      currentPressed: const {},
      nowMs: 4200,
    );
    pad.handleOverlayInput(
      guide: false,
      activeCount: 1,
      primary: 0,
      window: 1,
      analogPicked: false,
      analogLeftX: 0,
      analogLeftY: 0,
      analogRightX: 0,
      analogRightY: 0,
      currentPressed: {GamepadButton.b},
      nowMs: 4250,
    );
    await t.pumpAndSettle();

    expect(pad.previewLocked.value, isFalse);
    expect(find.text('虚标已锁定'), findsNothing);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
  });
}
