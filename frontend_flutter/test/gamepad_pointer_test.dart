import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/suwayomi/gamepad_pointer.dart';
import 'package:pica_comic/suwayomi/gamepad_overlay.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

typedef B = GamepadButton;

class FakeInput implements PadInputSink {
  final events = <String>[];
  bool allowed = true;
  @override
  void move(int x, int y) => events.add('move $x $y');
  @override
  bool button(PadMouseButton b, bool down) {
    if (!allowed && down) return false;
    events.add('${b.name} $down');
    return true;
  }

  @override
  void wheel(int x, int y, {required bool zoom}) =>
      events.add(zoom ? "zoom $y" : 'wheel $x $y');
  @override
  void key(int code, {int? modifier}) => events.add('key $code');
}

void main() {
  late FakeInput sink;
  late GamepadPointer pad;
  setUp(() {
    sink = FakeInput();
    pad = GamepadPointer(sink, (v) => sink.events.add('keyboard $v'));
  });
  test('A and RT share one drag, blur or unplug releases all holds once', () {
    pad.update({B.a}, 0);
    pad.update({B.a, B.rt}, 16, x: 1, y: 1);
    pad.update({B.rt, B.x, B.rStickClick}, 32);
    sink.allowed = false;
    pad.release();
    pad.release();
    expect(sink.events, [
      'left true',
      'move 20 -20',
      'right true',
      'middle true',
      'left false',
      'right false',
      'middle false'
    ]);
  });
  test('held View double clicks once and shoulder buttons release', () {
    pad.update({B.back}, 0);
    pad.update({B.back}, 1000);
    pad.update({B.lb, B.rb}, 1020);
    pad.update({}, 1036);
    expect(sink.events, [
      'left true',
      'left false',
      'left true',
      'left false',
      'back true',
      'forward true',
      'back false',
      'forward false'
    ]);
  });
  test('precision mode accumulates small movements and wheels change direction',
      () {
    for (var i = 0; i < 20; i++) {
      pad.update({B.lt}, i * 16, x: .1);
    }
    expect(sink.events, contains('move 1 0'));
    for (var i = 20; i < 25; i++) {
      pad.update({}, i * 16, scrollX: -1, scrollY: 1);
    }
    expect(sink.events.last, 'wheel -120 120');
    for (var i = 25; i < 30; i++) {
      pad.update({}, i * 16, scrollX: 1, scrollY: -1);
    }
    expect(sink.events.last, 'wheel 120 -120');
  });
  test('keyboard, return and escape are edge triggered, arrows repeat', () {
    pad.update({B.y}, 0);
    pad.update({B.y}, 400);
    pad.update({B.b}, 410, keyboardOpen: true);
    pad.update({B.start}, 420);
    pad.update({B.start}, 900);
    pad.update({B.dpadRight}, 910);
    pad.update({B.dpadRight}, 1300);
    pad.update({B.b}, 1400);
    expect(sink.events, [
      'keyboard true',
      'keyboard false',
      'key 13',
      'key 39',
      'key 39',
      'key 27'
    ]);
  });
  test('clicks blocked outside the app stay suppressed until released', () {
    sink.allowed = false;
    pad.update({B.a}, 0);
    sink.allowed = true;
    pad.update({B.a}, 16);
    pad.update({}, 32);
    expect(sink.events, isEmpty);
    pad.update({B.a}, 48);
    pad.update({}, 64);
    expect(sink.events, ['left true', 'left false']);
  });
  test('LT + vertical wheel zooms without horizontal drift', () {
    for (var i = 0; i < 22; i++) {
      pad.update({B.lt}, i * 16, scrollX: 1, scrollY: 1);
    }
    expect(sink.events, ['zoom 120']);
  });
  testWidgets(
      'overlay keyboard preserves input focus and can move away from a field',
      (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final visible = XboxGamepadService.instance.keyboardVisible;
    addTearDown(() => visible.value = false);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [
      Align(
          alignment: Alignment.topCenter,
          child: TextField(focusNode: focus, autofocus: true)),
      const Positioned.fill(child: GamepadOverlay())
    ]))));
    await tester.pump();
    visible.value = true;
    await tester.pump();
    await tester.tap(find.text('Shift'), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(find.text('Q'), findsOneWidget);
    expect(focus.hasFocus, isTrue);
    await tester.tap(find.text('移到顶部'), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(find.text('移到底部'), findsOneWidget);
    await tester.tap(find.text('关闭'), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(visible.value, isFalse);
    expect(focus.hasFocus, isTrue);
  });
  test('Windows resolves the XInput runtime', () {
    expect(XboxGamepadService.instance.isSupported, isTrue);
  }, skip: !Platform.isWindows);
}
