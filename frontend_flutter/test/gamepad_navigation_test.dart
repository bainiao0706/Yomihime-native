import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/gamepad_overlay.dart';
import 'package:pica_comic/suwayomi/gamepad_navigation.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

typedef B = GamepadButton;
typedef C = PadCommand;
void main() {
  test('L3 double click, held click, cancellation, and reader isolation', () {
    final pad = PadNavigation();
    C? sample(int time, bool down, {bool reader = false, bool nav = false}) =>
        pad.update({if (down) B.lStickClick}, time,
            reader: reader, navigating: nav);
    expect(sample(0, true), isNull);
    expect(sample(80, true), isNull);
    expect(sample(120, false), isNull);
    expect(sample(210, true), C.toggleNavigation);
    pad.reset();
    sample(300, true);
    sample(350, false);
    expect(sample(660, false), C.togglePointer);
    expect(sample(680, false), isNull);
    sample(700, true);
    pad.reset();
    expect(sample(1200, false), isNull);
    expect(sample(1300, true, reader: true), C.togglePointer);
    sample(1350, false, reader: true);
    expect(sample(1410, true, reader: true), C.togglePointer);
    pad.reset();
    sample(1600, true, nav: true);
    sample(1700, false, nav: true);
    expect(sample(1800, true, nav: true), C.toggleNavigation);
  });
  test('dominant axis repeats but actions do not', () {
    final pad = PadNavigation();
    C? sample(int time, {bool press = false}) =>
        pad.update({if (press) B.a}, time,
            reader: false, navigating: true, x: .7, y: .5);
    expect(sample(0), C.right);
    expect(sample(180), isNull);
    expect(sample(330), C.right);
    expect(sample(350, press: true), C.confirm);
    expect(sample(360, press: true), isNull);
  });
  final pad = XboxGamepadService.instance;
  Future<void> show(WidgetTester t, Widget body) async {
    pad.navigating.value = true;
    addTearDown(() {
      pad.navigating.value = false;
      pad.keyboardVisible.value = false;
    });
    await t.pumpWidget(MaterialApp(
        builder: (_, child) => Stack(
            fit: StackFit.expand, children: [child!, const GamepadOverlay()]),
        home: Scaffold(body: body)));
    await t.pumpAndSettle();
  }

  testWidgets('focus appears after loading and pages SingleChildScrollView',
      (t) async {
    final ready = ValueNotifier(false);
    final scroll = ScrollController();
    addTearDown(ready.dispose);
    addTearDown(scroll.dispose);
    var clicked = false;
    await show(
        t,
        ValueListenableBuilder<bool>(
            valueListenable: ready,
            builder: (_, value, child) => !value
                ? const Text('loading')
                : SingleChildScrollView(
                    controller: scroll,
                    child: Column(children: [
                      TextButton(
                          onPressed: () => clicked = true,
                          child: const Text('first')),
                      const SizedBox(height: 1600)
                    ]))));
    ready.value = true;
    await t.pumpAndSettle();
    pad.onNavigate!(C.confirm);
    expect(clicked, isTrue);
    pad.onNavigate!(C.scrollDown);
    await t.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
  });
  testWidgets(
      'move from a gesture card to Material button, respect dialog barrier',
      (t) async {
    var tap = 0, hold = 0, ok = 0;
    await show(
        t,
        Row(children: [
          GestureDetector(
              onTap: () => tap++,
              onLongPress: () => hold++,
              child:
                  const SizedBox(width: 100, height: 80, child: Text('card'))),
          FilledButton(onPressed: () => ok++, child: const Text('button'))
        ]));
    final send = pad.onNavigate!;
    send(C.confirm);
    send(C.secondary);
    expect([tap, hold], [1, 1]);
    send(C.right);
    await t.pumpAndSettle();
    send(C.confirm);
    expect(ok, 1);
    showDialog<void>(
        context: t.element(find.text('card')),
        builder: (ctx) => AlertDialog(actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('dismiss'))
            ]));
    await t.pumpAndSettle();
    send(C.confirm);
    await t.pumpAndSettle();
    expect(ok, 1);
    expect(find.text('dismiss'), findsNothing);
  });
  testWidgets('scroll shelf and keep keyboard input isolated', (t) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var taps = 0;
    await show(
        t,
        ListView.builder(
            controller: scroll,
            itemCount: 30,
            itemBuilder: (_, i) =>
                ListTile(title: Text('item $i'), onTap: () => taps++)));
    final send = pad.onNavigate!;
    send(C.scrollDown);
    await t.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    send(C.confirm);
    expect(taps, 1);
    pad.keyboardVisible.value = true;
    await t.pumpAndSettle();
    send(C.right);
    send(C.confirm);
    expect(taps, 1);
  });

  testWidgets(
      'AlertDialog scrolls vertical SingleChildScrollView before jumping to actions',
      (t) async {
    await t.binding.setSurfaceSize(const Size(800, 500));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var tapped = -1;
    var cancelled = false;
    await show(
      t,
      AlertDialog(
        title: const Text('Options'),
        content: SizedBox(
          width: 360,
          height: 220,
          child: SingleChildScrollView(
            controller: scroll,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < 8; i++)
                  SizedBox(
                    height: 56,
                    width: double.infinity,
                    child: TextButton(
                      onPressed: () => tapped = i,
                      child: Text('opt $i'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => cancelled = true,
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    final send = pad.onNavigate!;
    // Move down from opt 0 through visible items; must scroll instead of jumping to Cancel.
    for (int i = 0; i < 5; i++) {
      send(C.down);
      await t.pumpAndSettle();
    }
    expect(scroll.offset, greaterThan(0));
    send(C.confirm);
    expect(cancelled, isFalse);
    expect(tapped, greaterThanOrEqualTo(0));
    // Now scroll all the way to the bottom and move down -> should reach Cancel.
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await t.pumpAndSettle();
    for (int i = 0; i < 8; i++) {
      send(C.down);
      await t.pumpAndSettle();
    }
    send(C.confirm);
    expect(cancelled, isTrue);
  });

  testWidgets(
      'horizontal pill bar scrolls right instead of jumping diagonally into grid',
      (t) async {
    await t.binding.setSurfaceSize(const Size(420, 600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final hScroll = ScrollController();
    addTearDown(hScroll.dispose);
    var gridTapped = false;
    var pillTapped = -1;
    await show(
      t,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 56,
            child: SingleChildScrollView(
              controller: hScroll,
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (int i = 0; i < 8; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: SizedBox(
                        width: 110,
                        height: 44,
                        child: TextButton(
                          onPressed: () => pillTapped = i,
                          child: Text('pill $i'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 80),
          SizedBox(
            height: 120,
            child: TextButton(
              onPressed: () => gridTapped = true,
              child: const Text('grid card'),
            ),
          ),
        ],
      ),
    );
    final send = pad.onNavigate!;
    for (int i = 0; i < 5; i++) {
      send(C.right);
      await t.pumpAndSettle();
    }
    expect(hScroll.offset, greaterThan(0));
    send(C.confirm);
    expect(gridTapped, isFalse);
    expect(pillTapped, greaterThanOrEqualTo(0));
  });

  testWidgets(
      'left/right inside vertical SingleChildScrollView does not drop focus',
      (t) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var taps = 0;
    await show(
      t,
      SingleChildScrollView(
        controller: scroll,
        child: Column(
          children: [
            TextButton(onPressed: () => taps++, child: const Text('only')),
            const SizedBox(height: 1600),
          ],
        ),
      ),
    );
    final send = pad.onNavigate!;
    send(C.right);
    await t.pumpAndSettle();
    send(C.left);
    await t.pumpAndSettle();
    send(C.confirm);
    expect(taps, 1);
    expect(scroll.offset, 0);
  });

  testWidgets('closing overlay keyboard restores previously focused target',
      (t) async {
    var first = 0, second = 0;
    await show(
      t,
      Row(
        children: [
          TextButton(onPressed: () => first++, child: const Text('first')),
          const SizedBox(width: 80),
          TextButton(onPressed: () => second++, child: const Text('second')),
        ],
      ),
    );
    final send = pad.onNavigate!;
    send(C.right);
    await t.pumpAndSettle();
    send(C.confirm);
    expect([first, second], [0, 1]);
    pad.keyboardVisible.value = true;
    await t.pumpAndSettle();
    pad.keyboardVisible.value = false;
    await t.pumpAndSettle();
    send(C.confirm);
    expect([first, second], [0, 2]);
  });

  test('L3 long press >= 420ms emits quickPreview once without single/double click',
      () {
    final nav = PadNavigation();
    C? sample(int time, bool down, {bool reader = false, bool navigating = true}) =>
        nav.update({if (down) B.lStickClick}, time,
            reader: reader, navigating: navigating);

    // Hold from 0 to 419 -> nothing yet
    expect(sample(0, true), isNull);
    expect(sample(200, true), isNull);
    expect(sample(419, true), isNull);
    // At 420ms -> emits quickPreview once
    expect(sample(420, true), C.quickPreview);
    // Keeping held -> does not emit again
    expect(sample(600, true), isNull);
    expect(sample(900, true), isNull);
    // Releasing -> does not emit togglePointer or toggleNavigation
    expect(sample(920, false), isNull);
    expect(sample(1400, false), isNull);
    // Clicking right after release starts a fresh pending click (not double-click)
    expect(sample(950, true), isNull);
    expect(sample(1000, false), isNull);
    // Still works as double-click when pressed again within 340ms
    expect(sample(1150, true), C.toggleNavigation);

    // Short hold (< 420ms) does not emit quickPreview
    nav.reset();
    expect(sample(0, true), isNull);
    expect(sample(300, true), isNull);
    expect(sample(410, false), isNull);
    expect(sample(800, false), isNull);

    // Reader mode does not emit quickPreview on hold
    nav.reset();
    expect(sample(0, true, reader: true), C.togglePointer);
    expect(sample(500, true, reader: true), isNull);

    // Non-navigating mode does not emit quickPreview on hold (keeps togglePointer)
    nav.reset();
    expect(sample(0, true, navigating: false), isNull);
    expect(sample(500, true, navigating: false), C.togglePointer);
  });

  test('previewLocked routes RS X/Y (0.55 deadzone, 280ms repeat), LB/RB, and B/A/X',
      () {
    final service = XboxGamepadService.instance;
    final steps = <int>[];
    var closes = 0;
    var reads = 0;
    var details = 0;

    bool onStep(int delta) {
      steps.add(delta);
      return true;
    }

    void onClose() => closes++;
    void onRead() => reads++;
    void onDetail() => details++;

    service.previewPageSteps.add(onStep);
    service.previewCloseHandlers.add(onClose);
    service.previewReadHandlers.add(onRead);
    service.previewDetailHandlers.add(onDetail);
    addTearDown(() {
      service.previewLocked.value = false;
      service.previewPageSteps.remove(onStep);
      service.previewCloseHandlers.remove(onClose);
      service.previewReadHandlers.remove(onRead);
      service.previewDetailHandlers.remove(onDetail);
      service.chooseConsole(false);
    });

    bool send({
      Set<B> buttons = const {},
      double rx = 0,
      double ry = 0,
      double lx = 0,
      double ly = 0,
      required int nowMs,
    }) =>
        service.handleOverlayInput(
          activeCount: 1,
          primary: 0,
          window: 1,
          analogPicked: rx != 0 || ry != 0 || lx != 0 || ly != 0,
          analogLeftX: lx,
          analogLeftY: ly,
          analogRightX: rx,
          analogRightY: ry,
          currentPressed: buttons,
          nowMs: nowMs,
        );

    // Connect controller first, then enter console mode & lock preview
    send(nowMs: 0);
    service.chooseConsole(true);
    service.previewLocked.value = true;
    // Clear _waitForNeutral set by chooseConsole(true)
    send(nowMs: 5);

    // D-pad / LS are consumed and never step pages
    expect(send(buttons: {B.dpadRight}, lx: 1.0, nowMs: 10), isTrue);
    expect(steps, isEmpty);

    // RS inside deadzone (< 0.55) does nothing
    expect(send(rx: 0.54, nowMs: 20), isTrue);
    expect(steps, isEmpty);

    // RS right >= 0.55 triggers +1 immediately, cools down for 280ms
    expect(send(rx: 0.8, nowMs: 100), isTrue);
    expect(steps, [1]);
    expect(send(rx: 0.8, nowMs: 250), isTrue);
    expect(steps, [1]);
    expect(send(rx: 0.8, nowMs: 380), isTrue);
    expect(steps, [1, 1]);

    // Neutral reset allows immediate re-trigger before 280ms
    expect(send(rx: 0.0, nowMs: 400), isTrue);
    expect(send(rx: -0.7, nowMs: 420), isTrue);
    expect(steps, [1, 1, -1]);

    // RS Up -> -1, RS Down -> +1
    expect(send(nowMs: 440), isTrue);
    expect(send(ry: 0.9, nowMs: 460), isTrue);
    expect(send(nowMs: 480), isTrue);
    expect(send(ry: -0.9, nowMs: 500), isTrue);
    expect(steps, [1, 1, -1, -1, 1]);

    // LB / RB are edge-triggered
    expect(send(buttons: {B.lb}, nowMs: 520), isTrue);
    expect(send(buttons: {B.lb}, nowMs: 540), isTrue);
    expect(send(buttons: {B.rb}, nowMs: 560), isTrue);
    expect(send(buttons: {B.rb}, nowMs: 580), isTrue);
    expect(steps, [1, 1, -1, -1, 1, -1, 1]);

    // A / X / B are edge-triggered
    expect(send(buttons: {B.a}, nowMs: 600), isTrue);
    expect(send(buttons: {B.a}, nowMs: 620), isTrue);
    expect(send(buttons: {B.x}, nowMs: 640), isTrue);
    expect(send(buttons: {B.x}, nowMs: 660), isTrue);
    expect(send(buttons: {B.b}, nowMs: 680), isTrue);
    expect(send(buttons: {B.b}, nowMs: 700), isTrue);
    expect([reads, details, closes], [1, 1, 1]);
  });

  test('guide triggers menu only, View triggers onViewAction in console and flows through in reader',
      () {
    final service = XboxGamepadService.instance;
    var menuCalls = 0;
    var viewCalls = 0;
    var readerMenuCalls = 0;
    final readerOwner = Object();

    bool onReaderMenu() {
      readerMenuCalls++;
      return true;
    }

    service.wheelAvailable = () => true;
    service.onConsoleMenu = () => menuCalls++;
    service.onViewAction = () => viewCalls++;
    service.readerMenus.add(onReaderMenu);
    addTearDown(() {
      service.wheelAvailable = null;
      service.onConsoleMenu = null;
      service.onViewAction = null;
      service.readerMenus.remove(onReaderMenu);
      service.leaveReader(readerOwner);
      service.chooseConsole(false);
    });

    bool send({bool guide = false, Set<B> buttons = const {}, required int t}) =>
        service.handleOverlayInput(
          guide: guide,
          activeCount: 1,
          primary: 0,
          window: 1,
          analogPicked: false,
          analogLeftX: 0,
          analogLeftY: 0,
          currentPressed: buttons,
          nowMs: t,
        );

    // Connect controller first, then enter console mode & clear _waitForNeutral
    send(t: 0);
    service.chooseConsole(true);
    send(t: 5);

    // Back (View) triggers onViewAction, NOT console menu
    expect(send(buttons: {B.back}, t: 10), isTrue);
    expect(viewCalls, 1);
    expect(menuCalls, 0);

    // Wait for neutral, then guide triggers console menu
    send(t: 20);
    expect(send(guide: true, t: 30), isTrue);
    expect(menuCalls, 1);
    expect(viewCalls, 1);

    // Enter reader mode
    service.enterReader(readerOwner);
    send(t: 40);
    send(t: 50); // neutral

    // Back (View) is NOT hijacked by readerMenus; flows through (returns false)
    expect(send(buttons: {B.back}, t: 60), isFalse);
    expect(readerMenuCalls, 0);
    expect(viewCalls, 1);

    // Guide DOES trigger readerMenus
    expect(send(guide: true, t: 70), isTrue);
    expect(readerMenuCalls, 1);
  });

  testWidgets('GamepadFocus invokes onQuickPreview and freezes while previewLocked',
      (t) async {
    var firstTaps = 0, secondTaps = 0, previews = 0;
    addTearDown(() => pad.previewLocked.value = false);
    await show(
      t,
      Row(
        children: [
          PadTile(
            onTap: () => firstTaps++,
            onQuickPreview: () => previews++,
            child: const SizedBox(width: 120, height: 120, child: Text('one')),
          ),
          const SizedBox(width: 40),
          PadTile(
            onTap: () => secondTaps++,
            child: const SizedBox(width: 120, height: 120, child: Text('two')),
          ),
        ],
      ),
    );
    final ringFinder = find.descendant(
      of: find.byType(GamepadFocus),
      matching: find.byType(AnimatedPositioned),
    );
    expect(ringFinder, findsOneWidget);
    final ringRect = t.getRect(ringFinder);
    final send = pad.onNavigate!;
    send(C.quickPreview);
    expect(previews, 1);

    // Lock focus on 'one' and verify ring is hidden and input is ignored
    pad.previewLocked.value = true;
    await t.pump();
    expect(ringFinder, findsNothing);
    send(C.right);
    send(C.confirm);
    send(C.quickPreview);
    await t.pump();
    expect(ringFinder, findsNothing);
    expect([firstTaps, secondTaps, previews], [0, 0, 1]);

    // Unlock and verify ring reappears at the same card rect and confirm hits 'one'
    pad.previewLocked.value = false;
    await t.pump();
    expect(ringFinder, findsOneWidget);
    expect(t.getRect(ringFinder), ringRect);
    send(C.confirm);
    expect([firstTaps, secondTaps, previews], [1, 0, 1]);
  });
}
