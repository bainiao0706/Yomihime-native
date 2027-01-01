import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/pages/settings/settings_page.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/gamepad_cover_tint.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_settings_page.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final temp = Directory.systemTemp.createTempSync('pad-theme-');
  App.dataPath = temp.path;
  tearDownAll(() => temp.delete(recursive: true));
  final pad = XboxGamepadService.instance;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
    pad.console.value = true;
  });
  tearDown(() => pad.console.value = false);
  test('ignore grayscale, transparent pixels and prefer the dominant hue', () {
    expect(
        PadCoverTint.dominant(Uint8List.fromList(
            [250, 250, 250, 255, 1, 1, 1, 255, 253, 0, 0, 0])),
        isNull);
    final result = PadCoverTint.dominant(
        Uint8List.fromList([0, 0, 255, 255, 0, 255, 0, 255, 0, 255, 0, 255]));
    expect(HSLColor.fromColor(result!).hue, closeTo(120, 1));
  });
  test('quickMenu sanitises, deduplicates, clamps, resets and persists',
      () async {
    expect(
      WheelAction.decodeQuickMenu(['invalid', 'stats', 'stats', 'search']),
      [WheelAction.stats, WheelAction.search],
    );
    expect(WheelAction.decodeQuickMenu([]), WheelAction.defaultQuickMenu);
    expect(
      WheelAction.decodeQuickMenu(
        WheelAction.values.map((e) => e.name).toList(),
      ).length,
      WheelAction.maxQuickMenuItems,
    );

    final config = InputControlConfig.instance;
    config.setQuickMenu([WheelAction.stats, WheelAction.library]);
    await config.save();
    await config.load();
    expect(config.quickMenuItems, [WheelAction.stats, WheelAction.library]);

    final file = File('${App.dataPath}/input_controls.json');
    final decoded =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(decoded['quickMenu'], ['stats', 'library']);

    config.resetQuickMenu();
    await config.save();
    await config.load();
    expect(config.quickMenuItems, WheelAction.defaultQuickMenu);
  });
  test('viewButtonAction persists under viewAction and decodes safely',
      () async {
    final config = InputControlConfig.instance;
    config.viewButtonAction = WheelAction.stats;
    await config.save();
    final file = File('${App.dataPath}/input_controls.json');
    final decoded =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(decoded['viewAction'], 'stats');

    config.viewButtonAction = WheelAction.library;
    await config.save();
    decoded['viewAction'] = 'stats';
    await file.writeAsString(jsonEncode(decoded));
    await config.load();
    expect(config.viewButtonAction, WheelAction.stats);

    // Invalid persisted value falls back safely to WheelAction.search
    decoded['viewAction'] = 'not_a_real_action';
    await file.writeAsString(jsonEncode(decoded));
    await config.load();
    expect(config.viewButtonAction, WheelAction.search);
  });
  testWidgets('PadKeyHint renders XboxLogoIcon and PadShell shows View action live',
      (t) async {
    final config = InputControlConfig.instance;
    config.viewButtonAction = WheelAction.search;
    addTearDown(() => config.viewButtonAction = WheelAction.search);

    await t.pumpWidget(MaterialApp(
      home: PadShell(
        onMenu: () {},
        child: const Center(child: Text('body')),
      ),
    ));
    await t.pumpAndSettle();

    expect(find.byType(XboxLogoIcon), findsOneWidget);
    expect(find.text('Xbox'), findsOneWidget);
    expect(find.text('菜单'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);
    expect(find.text(WheelAction.search.label), findsOneWidget);

    config.viewButtonAction = WheelAction.stats;
    await t.pumpAndSettle();
    expect(find.text(WheelAction.stats.label), findsOneWidget);
  });
  testWidgets('only last focused cover tints the shelf', (t) async {
    final tint = PadCoverTint();
    final images = await t.runAsync(() async {
      final result = <ui.Image>[];
      for (final color in [const Color(0xffff0000), const Color(0xff0000ff)]) {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
        final picture = recorder.endRecording();
        result.add(await picture.toImage(128, 128));
        picture.dispose();
      }
      return result;
    });
    await t.pumpWidget(MaterialApp(
        home: PadShell(
            tint: tint,
            onMenu: () {},
            child: Row(children: [
              for (final img in images!)
                PadTile(
                    coverTint: tint,
                    onTap: () {},
                    child: ClipRRect(child: RawImage(image: img)))
            ]))));
    expect(find.text('YOMIHIME'), findsNothing);
    expect(find.text('菜单'), findsOneWidget);
    final boxes = t
        .renderObjectList<RenderBox>(
            find.byWidgetPredicate((w) => w is PadTile && w.coverTint != null))
        .toList();
    await t.runAsync(() async {
      tint.observe(boxes.first);
      tint.observe(boxes.last);
      for (int i = 0; i < 50 && tint.value == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(HSLColor.fromColor(tint.value!).hue, closeTo(240, 1));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox.shrink());
    tint.dispose();
    for (final img in images) {
      img.dispose();
    }
  });
  testWidgets(
      'settings uses console grid, filters, opens appearance and goes back',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1240, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(const MaterialApp(home: SettingsPage()));
    await t.pumpAndSettle();
    expect(find.byType(PadShell), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-settings-appearance-0')),
        findsOneWidget);
    expect(find.textContaining('实验性功能'), findsNothing);
    await t.enterText(find.byType(TextField).first, 'Xbox');
    await t.pumpAndSettle();
    expect(find.text('按键与手柄'), findsWidgets);
    await t.enterText(find.byType(TextField).first, '');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pad-settings-appearance-0')));
    await t.pumpAndSettle();
    expect(find.text('书架背景跟随漫画封面'), findsOneWidget);
    expect(find.byType(PadSwitchRow), findsWidgets);
    await t.tap(find.text('返回').first);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('pad-settings-appearance-0')),
        findsOneWidget);
    pad.console.value = false;
    await t.pumpAndSettle();
    expect(find.byType(PadShell), findsNothing);
  });

  testWidgets('input and AI translation settings render >=64lp console rows',
      (t) async {
    addTearDown(() => pad.stop());
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(const MaterialApp(
      home: SuwayomiInputSettingsPage(),
    ));
    await t.pumpAndSettle();
    expect(find.byType(PadSwitchRow), findsWidgets);
    expect(find.byType(PadActionRow), findsWidgets);
    expect(find.byType(PadStepperRow), findsWidgets);
    for (final el in find.byType(PadSwitchRow).evaluate()) {
      final size = (el.renderObject! as RenderBox).size;
      expect(size.height, greaterThanOrEqualTo(64));
    }
    expect(t.takeException(), isNull);

    await t.pumpWidget(const MaterialApp(
      home: Scaffold(body: AiTranslationSettingsPage()),
    ));
    await t.pumpAndSettle();
    expect(find.byType(PadSwitchRow), findsWidgets);
    expect(find.byType(PadActionRow), findsWidgets);
    for (final el in find.byType(PadSwitchRow).evaluate()) {
      final size = (el.renderObject! as RenderBox).size;
      expect(size.height, greaterThanOrEqualTo(64));
    }
    expect(t.takeException(), isNull);

    pad.console.value = false;
    await t.pumpWidget(const MaterialApp(
      home: SuwayomiInputSettingsPage(),
    ));
    await t.pumpAndSettle();
    expect(find.byType(PadSwitchRow), findsNothing);
    expect(find.byType(PadStepperRow), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    pad.stop();
    await t.pump(const Duration(seconds: 9));
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('PadCoverTint ignores small <=32px icon images and picks largest cover',
      (t) async {
    final tint = PadCoverTint();
    final images = await t.runAsync(() async {
      Future<ui.Image> solid(Color color, int size) async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final img = await picture.toImage(size, size);
        picture.dispose();
        return img;
      }

      return (
        small: await solid(const Color(0xffff0000), 24),
        cover: await solid(const Color(0xff00ff00), 96),
      );
    });
    await t.pumpWidget(MaterialApp(
      home: Row(
        children: [
          PadTile(
            key: const ValueKey('icon-only'),
            coverTint: tint,
            onTap: () {},
            child: RawImage(image: images!.small, width: 24, height: 24),
          ),
          PadTile(
            key: const ValueKey('icon-and-cover'),
            coverTint: tint,
            onTap: () {},
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RawImage(image: images.small, width: 18, height: 18),
                RawImage(image: images.cover, width: 96, height: 96),
              ],
            ),
          ),
        ],
      ),
    ));
    final iconBox =
        t.renderObject<RenderBox>(find.byKey(const ValueKey('icon-only')));
    final coverBox =
        t.renderObject<RenderBox>(find.byKey(const ValueKey('icon-and-cover')));
    await t.runAsync(() async {
      tint.observe(iconBox);
      await Future<void>.delayed(const Duration(milliseconds: 240));
    });
    expect(tint.value, isNull);
    await t.runAsync(() async {
      tint.observe(coverBox);
      for (int i = 0; i < 50 && tint.value == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(HSLColor.fromColor(tint.value!).hue, closeTo(120, 1));
    await t.pumpWidget(const SizedBox.shrink());
    tint.dispose();
    images.small.dispose();
    images.cover.dispose();
  });

  testWidgets('PadShell top tab bar renders tabs without YOMIHIME and keeps menu',
      (t) async {
    int selected = 0;
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => PadShell(
          onMenu: () {},
          activeTab: selected,
          onSelectTab: (i) => setState(() => selected = i),
          tabs: const [
            (label: '书架', icon: Icons.collections_bookmark_rounded, badge: 12),
            (label: '更新', icon: Icons.new_releases_rounded, badge: 3),
            (label: '历史', icon: Icons.history_rounded, badge: null),
          ],
          headerStatus: const [Text('已连接')],
          child: const Center(child: Text('body')),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('YOMIHIME'), findsNothing);
    expect(find.text('菜单'), findsOneWidget);
    expect(find.text('书架'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('已连接'), findsOneWidget);
    await t.tap(find.text('更新'));
    await t.pumpAndSettle();
    expect(selected, 1);
  });

  testWidgets('showPadConfirmDialog defaults preferred focus to Cancel',
      (t) async {
    bool? result;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () async {
            result = await showPadConfirmDialog(
              context: ctx,
              title: '删除章节',
              message: '确定删除已下载章节？',
              destructive: true,
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('删除章节'), findsOneWidget);
    expect(find.text('← → 选择 · A 确认 · B 取消'), findsOneWidget);
    final cancelTile = t.widget<PadTile>(
      find.ancestor(of: find.text('取消'), matching: find.byType(PadTile)),
    );
    final confirmTile = t.widget<PadTile>(
      find.ancestor(of: find.text('确定'), matching: find.byType(PadTile)),
    );
    expect(cancelTile.preferred, isTrue);
    expect(confirmTile.preferred, isFalse);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(result, isFalse);

    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('PadFilterChip, PadSearchField, PadSectionHeader render cleanly',
      (t) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var cleared = false;
    var selected = false;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (ctx, setState) => Column(
            children: [
              const PadSectionHeader(title: '筛选', subtitle: '按标签过滤'),
              PadSearchField(
                controller: controller,
                hintText: '搜索漫画',
                onClear: () => cleared = true,
              ),
              PadFilterChip(
                label: '全部',
                selected: selected,
                count: 5,
                onTap: () => setState(() => selected = !selected),
              ),
            ],
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('筛选'), findsOneWidget);
    expect(find.text('Y 键盘'), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    await t.enterText(find.byType(TextField), 'test');
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    await t.tap(find.byIcon(Icons.close_rounded));
    await t.pumpAndSettle();
    expect(cleared, isTrue);
    expect(controller.text, isEmpty);
    await t.tap(find.text('全部'));
    await t.pumpAndSettle();
    expect(selected, isTrue);
  });

  testWidgets(
      'PadShell centers tab strip horizontally with headerStatus and handles narrow width',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    Widget buildShell() => MaterialApp(
          home: PadShell(
            onMenu: () {},
            activeTab: 0,
            onSelectTab: (_) {},
            tabs: const [
              (label: '书架', icon: Icons.collections_bookmark_rounded, badge: 12),
              (label: '更新', icon: Icons.new_releases_rounded, badge: 3),
              (label: '历史', icon: Icons.history_rounded, badge: null),
              (label: '浏览', icon: Icons.explore_rounded, badge: null),
              (label: '更多', icon: Icons.more_horiz_rounded, badge: null),
            ],
            headerStatus: const [
              SizedBox(width: 140, height: 32, child: Center(child: Text('已连接'))),
            ],
            child: const Center(child: Text('body')),
          ),
        );
    await t.pumpWidget(buildShell());
    await t.pumpAndSettle();
    expect(find.text('YOMIHIME'), findsNothing);
    expect(find.text('菜单'), findsOneWidget);
    final lbRect = t.getRect(find.text('LB'));
    final rbRect = t.getRect(find.text('RB'));
    final stripCenterX = (lbRect.left + rbRect.right) / 2;
    expect(stripCenterX, closeTo(640.0, 2.0));
    expect(t.takeException(), isNull);

    await t.binding.setSurfaceSize(const Size(480, 720));
    await t.pumpWidget(buildShell());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('showPadTextInputDialog omits Y 键盘 pill button', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () => showPadTextInputDialog(
            context: ctx,
            title: '重命名',
            hintText: '输入名称',
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.widgetWithText(PadTile, 'Y 键盘'), findsNothing);
    expect(find.text('Y 键盘 · A 确认 · B 取消'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
  });

  testWidgets(
      'PadQuickMenuEditor reorders, removes, adds, and resets quickMenuItems',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final config = InputControlConfig.instance;
    config.resetQuickMenu();
    addTearDown(config.resetQuickMenu);

    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () => showDialog<void>(
            context: ctx,
            builder: (_) => const PadQuickMenuEditor(),
          ),
          child: const Text('edit-quick-menu'),
        ),
      ),
    ));
    await t.tap(find.text('edit-quick-menu'));
    await t.pumpAndSettle();

    expect(find.text('快捷菜单配置    9 / 14'), findsOneWidget);
    expect(config.quickMenuItems.take(2).toList(),
        [WheelAction.library, WheelAction.updates]);

    // Move first item (书架) down
    await t.tap(find.byIcon(Icons.arrow_downward).first);
    await t.pumpAndSettle();
    expect(config.quickMenuItems.take(2).toList(),
        [WheelAction.updates, WheelAction.library]);

    // Remove first item (更新)
    await t.tap(find.byIcon(Icons.remove_circle_outline).first);
    await t.pumpAndSettle();
    expect(config.quickMenuItems, isNot(contains(WheelAction.updates)));
    expect(find.text('快捷菜单配置    8 / 14'), findsOneWidget);

    // Add an item (阅读统计)
    await t.ensureVisible(find.text('添加功能'));
    await t.tap(find.text('添加功能'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('阅读统计'));
    await t.tap(find.text('阅读统计'));
    await t.pumpAndSettle();
    expect(config.quickMenuItems, contains(WheelAction.stats));
    expect(find.text('快捷菜单配置    9 / 14'), findsOneWidget);

    // Reset to default and close
    await t.tap(find.text('恢复默认'));
    await t.pumpAndSettle();
    expect(config.quickMenuItems, WheelAction.defaultQuickMenu);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    expect(find.byType(PadQuickMenuEditor), findsNothing);
  });

  testWidgets(
      'GamepadFocus ring stays unclipped inside showPadChoiceDialog and showPadMenu',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(() => pad.stop());

    await t.pumpWidget(MaterialApp(
      builder: (context, child) => Stack(
        children: [
          child!,
          const GamepadFocus(),
        ],
      ),
      home: Builder(
        builder: (ctx) => Column(
          children: [
            TextButton(
              onPressed: () => showPadChoiceDialog<int>(
                context: ctx,
                title: '选择项',
                current: 0,
                options: [
                  for (int i = 0; i < 12; i++)
                    (value: i, label: '选项 $i', subtitle: '副标题 $i'),
                ],
              ),
              child: const Text('open-choice'),
            ),
            TextButton(
              onPressed: () => showPadMenu(
                ctx,
                [
                  for (int i = 0; i < 10; i++)
                    (
                      label: '菜单 $i',
                      icon: Icons.star_rounded,
                      run: () {},
                    ),
                ],
                active: '菜单 0',
              ),
              child: const Text('open-menu'),
            ),
          ],
        ),
      ),
    ));
    await t.pumpAndSettle();

    void assertRingUnclipped() {
      final clipFinder = find.descendant(
        of: find.byType(GamepadFocus),
        matching: find.byType(ClipRect),
      );
      final ringFinder = find.descendant(
        of: find.byType(GamepadFocus),
        matching: find.byType(AnimatedPositioned),
      );
      expect(ringFinder, findsOneWidget);
      if (clipFinder.evaluate().isNotEmpty) {
        final clipWidget = t.widget<ClipRect>(clipFinder);
        final bounds = clipWidget.clipper!.getClip(const Size(1280, 720));
        final positioned = t.widget<AnimatedPositioned>(ringFinder);
        final ringRect = Rect.fromLTWH(
          positioned.left!,
          positioned.top!,
          positioned.width!,
          positioned.height!,
        );
        expect(ringRect.left, greaterThanOrEqualTo(bounds.left));
        expect(ringRect.top, greaterThanOrEqualTo(bounds.top));
        expect(ringRect.right, lessThanOrEqualTo(bounds.right));
        expect(ringRect.bottom, lessThanOrEqualTo(bounds.bottom));
      }
    }

    await t.tap(find.text('open-choice'));
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 160));
    assertRingUnclipped();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();

    await t.tap(find.text('open-menu'));
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 160));
    assertRingUnclipped();
    await t.tapAt(const Offset(1000, 360));
    await t.pumpAndSettle();

    await t.pumpWidget(const SizedBox.shrink());
    pad.stop();
    await t.pump(const Duration(seconds: 9));
    await t.pump(const Duration(seconds: 5));
  });
}
