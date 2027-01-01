import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'gamepad_pointer.dart';

/// XInput is global, so only allow new input inside this application's
/// foreground window. Always send a matching mouse-up, even after blur.
class WindowsPadInput implements PadInputSink {
  final _point = calloc<POINT>();
  final _rect = calloc<RECT>();
  final _owner = calloc<Uint32>();
  final _input = calloc<INPUT>(4);
  int _window = 0;
  double dpi = 1;

  void dispose() {
    calloc.free(_input);
    calloc.free(_point);
    calloc.free(_owner);
    calloc.free(_rect);
  }

  bool _ours(int hwnd) =>
      hwnd != 0 &&
      GetWindowThreadProcessId(hwnd, _owner) != 0 &&
      _owner.value == pid;

  int foreground() {
    final window = GetForegroundWindow();
    if (!_ours(window) || IsIconic(window) != 0) return 0;
    if (_window != window) {
      _window = window;
      final value = GetDpiForWindow(window);
      dpi = value > 0 ? value / 96 : 1;
    }
    return window;
  }

  bool _canClick() {
    if (foreground() == 0 || GetCursorPos(_point) == 0) return false;
    final target = WindowFromPoint(_point.ref);
    return _ours(target) || _ours(GetAncestor(target, GA_ROOT));
  }

  @override
  void move(int x, int y) {
    final window = foreground();
    if (window == 0 ||
        GetWindowRect(window, _rect) == 0 ||
        GetCursorPos(_point) == 0) {
      return;
    }
    final r = _rect.ref;
    if (r.right <= r.left || r.bottom <= r.top) return;
    final px = _point.ref.x, py = _point.ref.y;
    final outside =
        px < r.left || px >= r.right || py < r.top || py >= r.bottom;
    final cx = outside ? (r.left + r.right) ~/ 2 : px;
    final cy = outside ? (r.top + r.bottom) ~/ 2 : py;
    SetCursorPos((cx + x).clamp(r.left, r.right - 1),
        (cy + y).clamp(r.top, r.bottom - 1));
  }

  void _mouseEvent(int index, int flags, int data) {
    final input = _input[index];
    input.type = INPUT_MOUSE;
    input.mi
      ..dx = 0
      ..dy = 0
      ..mouseData = data
      ..dwFlags = flags
      ..time = 0
      ..dwExtraInfo = 0;
  }

  bool _mouse(int flags, [int data = 0]) {
    _mouseEvent(0, flags, data);
    return SendInput(1, _input, sizeOf<INPUT>()) == 1;
  }

  @override
  bool button(PadMouseButton button, bool down) {
    if (down && !_canClick()) return false;
    return switch (button) {
      PadMouseButton.left =>
        _mouse(down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP),
      PadMouseButton.right =>
        _mouse(down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP),
      PadMouseButton.middle =>
        _mouse(down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP),
      PadMouseButton.back || PadMouseButton.forward => _mouse(
          down ? MOUSEEVENTF_XDOWN : MOUSEEVENTF_XUP,
          button == PadMouseButton.back ? 1 : 2),
    };
  }

  @override
  void wheel(int horizontal, int vertical, {required bool zoom}) {
    if (!_canClick()) return;
    if (zoom && vertical != 0 && (GetAsyncKeyState(VK_CONTROL) & 0x8000) == 0) {
      // One atomic input batch avoids leaving Ctrl held on disconnect.
      _keyEvent(0, VK_CONTROL, false);
      _mouseEvent(1, MOUSEEVENTF_WHEEL, vertical);
      _keyEvent(2, VK_CONTROL, true);
      _send(3);
      return;
    }
    if (vertical != 0) _mouse(MOUSEEVENTF_WHEEL, vertical);
    if (horizontal != 0) _mouse(MOUSEEVENTF_HWHEEL, horizontal);
  }

  void _keyEvent(int index, int code, bool up) {
    final input = _input[index];
    input.type = INPUT_KEYBOARD;
    final extended = code >= 0x21 && code <= 0x2e;
    input.ki
      ..wVk = code
      ..wScan = MapVirtualKey(code, 0)
      ..dwFlags =
          (up ? KEYEVENTF_KEYUP : 0) | (extended ? KEYEVENTF_EXTENDEDKEY : 0)
      ..time = 0
      ..dwExtraInfo = 0;
  }

  void _send(int count) {
    final sent = SendInput(count, _input, sizeOf<INPUT>());
    if (sent > 0 && sent < count) {
      // Complete only key-up events if a batch was partially accepted.
      for (var i = sent; i < count; i++) {
        if (_input[i].type == INPUT_KEYBOARD &&
            (_input[i].ki.dwFlags & KEYEVENTF_KEYUP) != 0) {
          SendInput(1, _input + i, sizeOf<INPUT>());
        }
      }
    }
  }

  @override
  void key(int vk, {int? modifier}) {
    if (foreground() == 0) return;
    var count = 0;
    if (modifier != null && (GetAsyncKeyState(modifier) & 0x8000) != 0) {
      modifier = null;
    }
    if (modifier != null) _keyEvent(count++, modifier, false);
    _keyEvent(count++, vk, false);
    _keyEvent(count++, vk, true);
    if (modifier != null) _keyEvent(count++, modifier, true);
    _send(count);
  }
}
