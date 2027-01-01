import 'dart:math' as math;
import 'suwayomi_input_config.dart';

/// Equal sectors clockwise from twelve o'clock. Null hides the wheel,
/// -1 is its neutral center. Hysteresis keeps diagonal choices stable.
class PadWheel {
  int? sector;
  int? _start;
  bool get tracking => _start != null;
  void reset() {
    _start = null;
    sector = null;
  }

  int? sample(int now,
      {required bool held,
      required double x,
      required double y,
      int count = 8,
      bool cancel = false}) {
    assert(count >= 1 && count <= WheelAction.maxItems);
    if (cancel || !held) {
      final result = cancel ? null : sector;
      reset();
      return result != null && result >= 0 ? result : null;
    }
    _start ??= now;
    if (now - _start! < 180) return null;
    final radius = x * x + y * y;
    if (radius < .07) {
      sector = -1;
    } else if (radius > .18) {
      final position = math.atan2(x, y) * count / (2 * math.pi);
      final current = sector;
      if (current == null ||
          current < 0 ||
          ((position - current + count / 2) % count - count / 2).abs() > .59) {
        sector = position.round() % count;
      }
    } else {
      sector ??= -1;
    }
    return null;
  }
}

enum PadCommand {
  up,
  down,
  left,
  right,
  confirm,
  secondary,
  quickPreview,
  scrollUp,
  scrollDown,
  back,
  keyboard,
  toggleNavigation,
  togglePointer
}

/// State machine for complete XInput samples, using monotonic milliseconds.
class PadNavigation {
  static const doubleClickMs = 340;
  static const longPressMs = 420;
  int? _pending;
  int? _l3DownAt;
  bool _longFired = false;
  Set<GamepadButton> _previous = {};
  PadCommand? _held;
  int _next = 0;
  int _repeatCount = 0;

  void reset() {
    _pending = null;
    _l3DownAt = null;
    _longFired = false;
    _previous = {};
    _held = null;
    _next = 0;
    _repeatCount = 0;
  }

  PadCommand? update(
    Set<GamepadButton> buttons,
    int now, {
    required bool reader,
    required bool navigating,
    double x = 0,
    double y = 0,
    double scroll = 0,
    int delay = 320,
    int interval = 110,
  }) {
    final before = _previous;
    _previous = {...buttons};
    bool first(GamepadButton b) => buttons.contains(b) && !before.contains(b);
    if (reader) {
      _pending = null;
      _l3DownAt = null;
      _longFired = false;
    }
    if (_pending != null && now - _pending! > doubleClickMs) {
      _pending = null;
      if (!navigating) return PadCommand.togglePointer;
    }
    if (first(GamepadButton.lStickClick)) {
      if (reader) return PadCommand.togglePointer;
      if (_pending != null) {
        _pending = null;
        _l3DownAt = null;
        _longFired = false;
        return PadCommand.toggleNavigation;
      }
      _pending = now;
      if (navigating) {
        _l3DownAt = now;
        _longFired = false;
      }
    }
    if (!buttons.contains(GamepadButton.lStickClick)) {
      _l3DownAt = null;
      _longFired = false;
    } else if (navigating &&
        !reader &&
        _l3DownAt != null &&
        !_longFired &&
        now - _l3DownAt! >= longPressMs) {
      _longFired = true;
      _pending = null;
      _held = null;
      return PadCommand.quickPreview;
    }
    if (!navigating || buttons.contains(GamepadButton.lStickClick)) {
      _held = null;
      return null;
    }
    if (first(GamepadButton.b)) return PadCommand.back;
    if (first(GamepadButton.y)) return PadCommand.keyboard;
    if (first(GamepadButton.a) || first(GamepadButton.start)) {
      return PadCommand.confirm;
    }
    if (first(GamepadButton.x)) return PadCommand.secondary;
    PadCommand? direction;
    if (buttons.contains(GamepadButton.dpadUp)) {
      direction = PadCommand.up;
    } else if (buttons.contains(GamepadButton.dpadDown)) {
      direction = PadCommand.down;
    } else if (buttons.contains(GamepadButton.dpadLeft)) {
      direction = PadCommand.left;
    } else if (buttons.contains(GamepadButton.dpadRight)) {
      direction = PadCommand.right;
    } else if (scroll.abs() > .32 ||
        buttons.contains(GamepadButton.rb) ||
        buttons.contains(GamepadButton.lb)) {
      direction = buttons.contains(GamepadButton.lb) || scroll > .32
          ? PadCommand.scrollUp
          : PadCommand.scrollDown;
    } else if (x.abs() > .3 || y.abs() > .3) {
      direction = x.abs() > y.abs()
          ? (x > 0 ? PadCommand.right : PadCommand.left)
          : (y > 0 ? PadCommand.up : PadCommand.down);
    }
    if (_held != direction) {
      _held = direction;
      _repeatCount = 0;
      _next = now + delay;
      return direction;
    }
    if (direction != null && now >= _next) {
      _repeatCount++;
      final baseInterval = interval.clamp(75, 500);
      // Keep the first 3 repeats strictly at baseInterval; gently accelerate on
      // sustained holds (PS5/Switch feel) while never catching up missed ticks.
      final effectiveInterval = _repeatCount >= 4
          ? math.max(68, (baseInterval * 0.78).round())
          : baseInterval;
      _next = now + effectiveInterval;
      return direction;
    }
    return null;
  }
}
