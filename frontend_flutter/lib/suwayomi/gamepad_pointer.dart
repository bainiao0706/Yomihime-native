import 'dart:math' as math;
import 'suwayomi_input_config.dart';

enum PadMouseButton { left, right, middle, back, forward }

abstract interface class PadInputSink {
  void move(int x, int y);
  void wheel(int horizontal, int vertical, {required bool zoom});
  bool button(PadMouseButton button, bool down);
  void key(int vk, {int? modifier});
}

/// Convert complete XInput snapshots to transitions. Button auto-repeat is
/// deliberately separate from mouse holds, including when both A and RT
/// are used for the same drag.
class GamepadPointer {
  GamepadPointer(this.sink, this.keyboard);
  final PadInputSink sink;
  final void Function(bool toggle) keyboard;
  final _held = <PadMouseButton>{};
  final _blocked = <PadMouseButton>{};
  final _next = <GamepadButton, int>{};
  Set<GamepadButton> _previous = {};
  double _x = 0, _y = 0, _h = 0, _v = 0;
  int? _time;

  void release() {
    for (final b in _held) {
      sink.button(b, false);
    }
    _held.clear();
    _blocked.clear();
    _previous = {};
    _next.clear();
    _time = null;
    _x = _y = _v = _h = 0;
  }

  static const _keys = {
    GamepadButton.dpadLeft: 0x25,
    GamepadButton.dpadRight: 0x27,
    GamepadButton.dpadUp: 0x26,
    GamepadButton.dpadDown: 0x28,
    GamepadButton.start: 0x0D,
  };

  void update(
    Set<GamepadButton> buttons,
    int now, {
    double x = 0,
    double y = 0,
    double scrollX = 0,
    double scrollY = 0,
    double speed = 1,
    double wheelSpeed = 1,
    double dpi = 1,
    bool keyboardOpen = false,
    int delay = 320,
    int interval = 110,
  }) {
    final dt = ((now - (_time ?? now - 16)).clamp(1, 40)) / 1000;
    _time = now;
    bool first(GamepadButton b) =>
        buttons.contains(b) && !_previous.contains(b);
    final precision = buttons.contains(GamepadButton.lt);
    final scale = dt * speed * dpi * (precision ? 240 : 1250);
    double curve(double v) => v * (0.15 + 0.85 * v.abs());
    _x = x == 0 ? 0 : _x + curve(x) * scale;
    _y = y == 0 ? 0 : _y - curve(y) * scale;
    final dx = _x.truncate(), dy = _y.truncate();
    if (dx != 0 || dy != 0) sink.move(dx, dy);
    _x -= dx;
    _y -= dy;

    final desired = <PadMouseButton>{
      if (buttons.contains(GamepadButton.a) ||
          buttons.contains(GamepadButton.rt))
        PadMouseButton.left,
      if (buttons.contains(GamepadButton.x)) PadMouseButton.right,
      if (buttons.contains(GamepadButton.rStickClick)) PadMouseButton.middle,
      if (buttons.contains(GamepadButton.lb)) PadMouseButton.back,
      if (buttons.contains(GamepadButton.rb)) PadMouseButton.forward,
    };
    for (final b in _held.difference(desired)) {
      sink.button(b, false);
      _held.remove(b);
    }
    // A press outside our window must not become a click on re-entry.
    _blocked.retainAll(desired);
    for (final b in desired.difference(_held)) {
      if (_blocked.contains(b)) continue;
      if (sink.button(b, true)) {
        _held.add(b);
      } else {
        _blocked.add(b);
      }
    }
    if (first(GamepadButton.back) && desired.isEmpty) {
      for (var i = 0; i < 2; i++) {
        if (!sink.button(PadMouseButton.left, true)) break;
        sink.button(PadMouseButton.left, false);
      }
    }
    if (first(GamepadButton.y)) keyboard(true);
    if (first(GamepadButton.b)) {
      if (keyboardOpen) {
        keyboard(false);
      } else {
        sink.key(0x1B);
      }
    }
    for (final entry in _keys.entries) {
      final b = entry.key;
      if (!buttons.contains(b)) {
        _next.remove(b);
        continue;
      }
      if (first(b)) {
        sink.key(entry.value);
        _next[b] = now + delay;
      } else if (b != GamepadButton.start && now >= (_next[b] ?? now + 1)) {
        sink.key(entry.value);
        _next[b] = now + interval;
      }
    }
    // Use complete wheel notches: some native controls discard partial ones.
    double accumulate(double axis, double old) {
      if (axis == 0) return 0;
      if (old.sign != axis.sign) old = 0;
      return old + axis * dt * math.max(0.1, wheelSpeed) * (precision ? 3 : 14);
    }

    if (precision != _previous.contains(GamepadButton.lt)) _v = 0;
    _h = precision ? 0 : accumulate(scrollX, _h);
    _v = accumulate(scrollY, _v);
    final h = _h.truncate(), v = _v.truncate();
    if (h != 0 || v != 0) sink.wheel(h * 120, v * 120, zoom: precision);
    _h -= h;
    _v -= v;
    _previous = {...buttons};
  }
}
