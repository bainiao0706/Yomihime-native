import 'package:pica_comic/components/input_mode.dart';
import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'suwayomi_input_config.dart';
import 'gamepad_pointer.dart';
import 'gamepad_navigation.dart';
import 'pad_route_tracker.dart';
import 'windows_pad_input.dart';

final class _XInputGamepad extends Struct {
  @Uint16()
  external int wButtons;

  @Uint8()
  external int bLeftTrigger;

  @Uint8()
  external int bRightTrigger;

  @Int16()
  external int sThumbLX;

  @Int16()
  external int sThumbLY;

  @Int16()
  external int sThumbRX;

  @Int16()
  external int sThumbRY;
}

final class _XInputState extends Struct {
  @Uint32()
  external int dwPacketNumber;

  external _XInputGamepad gamepad;
}

typedef _XInputGetStateNative = Uint32 Function(
  Uint32 dwUserIndex,
  Pointer<_XInputState> pState,
);
typedef _XInputGetStateDart = int Function(
  int dwUserIndex,
  Pointer<_XInputState> pState,
);

class GamepadButtonEvent {
  const GamepadButtonEvent(this.button, {this.isRepeat = false});

  final GamepadButton button;
  final bool isRepeat;
}

class GamepadAnalogEvent {
  const GamepadAnalogEvent({
    required this.leftX,
    required this.leftY,
    required this.rightX,
    required this.rightY,
  });

  final double leftX;
  final double leftY;
  final double rightX;
  final double rightY;

  bool get isZero => leftX == 0 && leftY == 0 && rightX == 0 && rightY == 0;
}

class XboxGamepadService {
  XboxGamepadService._();

  static final XboxGamepadService instance = XboxGamepadService._();

  static const int _kErrorSuccess = 0;
  static const int _kTriggerThreshold = 110;
  static const int _kPollIntervalMs = 16;

  static const int _kBtnDpadUp = 0x0001;
  static const int _kBtnDpadDown = 0x0002;
  static const int _kBtnDpadLeft = 0x0004;
  static const int _kBtnDpadRight = 0x0008;
  static const int _kBtnStart = 0x0010;
  static const int _kBtnBack = 0x0020;
  static const int _kBtnLeftThumb = 0x0040;
  static const int _kBtnRightThumb = 0x0080;
  static const int _kBtnLeftShoulder = 0x0100;
  static const int _kBtnRightShoulder = 0x0200;
  static const int _kBtnA = 0x1000;
  static const int _kBtnB = 0x2000;
  static const int _kBtnX = 0x4000;
  static const int _kBtnY = 0x8000;

  final ValueNotifier<bool> connected = ValueNotifier<bool>(false);
  final ValueNotifier<int> connectedCount = ValueNotifier<int>(0);

  final StreamController<GamepadButton> _buttonController =
      StreamController<GamepadButton>.broadcast();
  final StreamController<GamepadButtonEvent> _buttonEventController =
      StreamController<GamepadButtonEvent>.broadcast();
  final StreamController<GamepadAnalogEvent> _analogController =
      StreamController<GamepadAnalogEvent>.broadcast();

  Stream<GamepadButton> get onButton => _buttonController.stream;
  Stream<GamepadButtonEvent> get onButtonEvent => _buttonEventController.stream;
  Stream<GamepadAnalogEvent> get onAnalog => _analogController.stream;

  void Function(GamepadButton button)? captureCallback;
  bool get isCapturing => captureCallback != null;

  bool _loadAttempted = false;
  _XInputGetStateDart? _xinputGetState;
  Pointer<_XInputState>? _statePtr;

  // The console shell is separate from the legacy L3 spatial navigation.
  final _wheel = PadWheel();
  final wheelSector = ValueNotifier<int?>(null);
  bool Function()? wheelAvailable;
  void Function(WheelAction)? onWheel;
  void Function(int)? onTabStep;
  VoidCallback? onConsoleMenu;
  VoidCallback? onViewAction;
  final previewLocked = ValueNotifier<bool>(false);
  final List<bool Function(int)> previewPageSteps = [];
  final List<VoidCallback> previewCloseHandlers = [];
  final List<VoidCallback> previewReadHandlers = [];
  final List<VoidCallback> previewDetailHandlers = [];
  Set<GamepadButton> _previewPrevButtons = <GamepadButton>{};
  int _previewStepDir = 0;
  int _previewNextStepMs = 0;
  Set<GamepadButton> _prevOverlayButtons = <GamepadButton>{};
  bool _prevGuide = false;
  int _lastPollMs = -1000;
  int _lastNavDispatchedMs = -1000;
  PadCommand? _pendingNavCommand;
  bool _pendingNavScheduled = false;
  final detailMenus = <bool Function()>[];
  final readerMenus = <bool Function()>[];
  final detailPageSteps = <bool Function(int)>[];
  bool Function()? onReaderBack;
  bool Function(int)? onReaderTabStep;
  final readerMenuOpen = ValueNotifier<bool>(false);
  bool _readerMenuOpen = false;
  final readerErrorFocus = ValueNotifier<bool>(false);
  bool _readerErrorFocus = false;
  final readerPointerOverride = ValueNotifier<bool>(false);
  bool _supportsGuide = false;
  bool wheelRight = false;
  List<WheelAction> wheelItems = WheelAction.left;
  final console = ValueNotifier(false);
  final invitation = ValueNotifier<bool?>(null);
  final entering = ValueNotifier(false);
  final fullscreenTransitioning = ValueNotifier<bool>(false);
  Timer? _enteringTimer;
  bool _offerPending = false;

  void chooseConsole(bool useConsole, {bool animate = false}) {
    invitation.value = null;
    _offerPending = false;
    readerPointerOverride.value = false;
    _pauseInput();
    _enteringTimer?.cancel();
    _enteringTimer = null;
    _bigScreen = useConsole;
    console.value = useConsole;
    entering.value = useConsole && animate;
    if (entering.value && !Platform.environment.containsKey('FLUTTER_TEST')) {
      _enteringTimer = Timer(const Duration(milliseconds: 850), () {
        if (!_disposed && entering.value) entering.value = false;
      });
    }
    _setNoticeSafe('');
    if (!useConsole) {
      previewLocked.value = false;
      readerMenuOpen.value = false;
      _readerMenuOpen = false;
      readerErrorFocus.value = false;
      _readerErrorFocus = false;
      InputControlConfig.instance.pointerMode = true;
      _announceMode();
    }
  }

  void _endSession() {
    final wasConsole = console.value;
    _offerPending = false;
    _enteringTimer?.cancel();
    _enteringTimer = null;
    invitation.value = null;
    console.value = false;
    entering.value = false;
    _bigScreen = false;
    previewLocked.value = false;
    readerPointerOverride.value = false;
    readerMenuOpen.value = false;
    _readerMenuOpen = false;
    readerErrorFocus.value = false;
    _readerErrorFocus = false;
    _pauseInput();
    if (wasConsole &&
        InputControlConfig.instance.autoConsoleOnConnect &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      showNotice('手柄已断开，已切回 PC 模式');
    }
  }

  void _answer(PadCommand? command) {
    switch (command) {
      case PadCommand.left:
      case PadCommand.up:
        invitation.value = true;
      case PadCommand.down:
      case PadCommand.right:
        invitation.value = false;
      case PadCommand.confirm:
        chooseConsole(invitation.value == true);
      case PadCommand.back:
        chooseConsole(false);
      default:
        break;
    }
  }

  final navigating = ValueNotifier(false);
  final _navigation = PadNavigation();
  void Function(PadCommand)? onNavigate;
  // Modal lists own navigation until their route finishes reversing.
  final modalCommands = ValueNotifier<void Function(PadCommand)?>(null);
  final _readers = <Object>{};
  void enterReader(Object owner) => _readers.add(owner);
  void leaveReader(Object owner) => _readers.remove(owner);
  bool _reader = false;
  bool _bigScreen = false;
  bool _capturing = false;
  final keyboardVisible = ValueNotifier(false);
  final notice = ValueNotifier('');
  Timer? _noticeTimer;
  WindowsPadInput? _native;
  GamepadPointer? _pointer;
  int _window = 0;
  int _slot = -1;
  bool _waitForNeutral = true;
  bool _mouseMode = true;
  final _retryAt = List.filled(4, 0);

  void sendKey(int key, {int? modifier}) {
    if (keyboardVisible.value) _native?.key(key, modifier: modifier);
  }

  void _setNoticeSafe(String value) {
    if (_disposed) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notice.value = value;
      });
    } else {
      notice.value = value;
    }
  }

  void showNotice(
    String message, {
    Duration duration = const Duration(seconds: 4),
  }) {
    _setNoticeSafe(message);
    _noticeTimer?.cancel();
    _noticeTimer = Timer(duration, () => _setNoticeSafe(''));
  }

  void _announceMode() {
    if (console.value && _reader) {
      showNotice(
        readerPointerOverride.value
            ? '阅读器光标拖拽模式 · 左摇杆移动 · A/RT 拖拽 · LT+右摇杆缩放 · 单击左摇杆返回'
            : '手柄阅读模式 · 右摇杆缩放 · 左摇杆缩放后可平移 · 单击左摇杆切光标',
      );
      return;
    }
    final current = _mouseMode ? '手柄鼠标 · A 点击 · X 右键 · Y 键盘' : '手柄快捷键';
    showNotice(
      _bigScreen && !_reader
          ? '大屏导航 · 左摇杆或十字键移动 · A 确认 · B 返回 · 双击左摇杆退出'
          : '$current · 单击左摇杆切换${_reader ? "" : " · 双击左摇杆进入手柄界面"}',
    );
  }

  void _pauseInput() {
    _wheel.reset();
    wheelSector.value = null;
    _navigation.reset();
    navigating.value = false;
    _previewPrevButtons = <GamepadButton>{};
    _previewStepDir = 0;
    _previewNextStepMs = 0;
    _prevOverlayButtons = <GamepadButton>{};
    _prevGuide = false;
    _pendingNavCommand = null;
    _pendingNavScheduled = false;
    _lastNavDispatchedMs = -1000;
    _pointer?.release();
    _waitForNeutral = true;
    _nextRepeatAtMs.clear();
    _previousPressed = {};
    keyboardVisible.value = false;
    if (_lastAnalogWasNonZero) {
      _lastAnalogWasNonZero = false;
      _analogController.add(
          const GamepadAnalogEvent(leftX: 0, leftY: 0, rightX: 0, rightY: 0));
    }
  }

  bool _started = false;
  bool _disposed = false;
  Timer? _pollTimer;
  final Stopwatch _clock = Stopwatch();
  Set<GamepadButton> _previousPressed = <GamepadButton>{};
  final Map<GamepadButton, int> _nextRepeatAtMs = <GamepadButton, int>{};
  bool _lastAnalogWasNonZero = false;

  bool get isSupported => Platform.isWindows && _ensureLoaded();

  bool _ensureLoaded() {
    if (!Platform.isWindows) return false;
    if (_xinputGetState != null) return true;
    if (_loadAttempted) return false;
    _loadAttempted = true;

    const candidates = <String>[
      'xinput1_4.dll',
      'xinput9_1_0.dll',
      'xinput1_3.dll',
    ];
    for (final dll in candidates) {
      try {
        final lib = DynamicLibrary.open(dll);
        _xinputGetState =
            lib.lookupFunction<_XInputGetStateNative, _XInputGetStateDart>(
                'XInputGetState');
        // XInputGetStateEx is optional. Never interpret the reserved guide bit
        // on standard XInputGetState readings.
        if (dll == 'xinput1_4.dll') {
          final proc = DynamicLibrary.open('kernel32.dll').lookupFunction<
              Pointer<NativeFunction<_XInputGetStateNative>> Function(
                  Pointer<Void>, Pointer<Uint8>),
              Pointer<NativeFunction<_XInputGetStateNative>> Function(
                  Pointer<Void>, Pointer<Uint8>)>('GetProcAddress');
          final extended = proc(lib.handle, Pointer<Uint8>.fromAddress(100));
          if (extended != nullptr) {
            _xinputGetState = extended.asFunction<_XInputGetStateDart>();
            _supportsGuide = true;
          }
        }
        return true;
      } catch (_) {
        // Try next XInput DLL version.
      }
    }
    return false;
  }

  void start() {
    if (_disposed || _started) return;
    _started = true;
    InputControlConfig.instance.addListener(_onConfigChanged);
    _syncPollingState();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    InputControlConfig.instance.removeListener(_onConfigChanged);
    _stopTimer();
    _resetTransientState();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    stop();
    captureCallback = null;
    if (_statePtr != null) {
      calloc.free(_statePtr!);
      _statePtr = null;
    }
    _enteringTimer?.cancel();
    _enteringTimer = null;
    _noticeTimer?.cancel();
    _native?.dispose();
    wheelSector.dispose();
    previewLocked.dispose();
    readerMenuOpen.dispose();
    readerErrorFocus.dispose();
    readerPointerOverride.dispose();
    console.dispose();
    modalCommands.dispose();
    entering.dispose();
    fullscreenTransitioning.dispose();
    invitation.dispose();
    navigating.dispose();
    keyboardVisible.dispose();
    notice.dispose();
    _buttonController.close();
    _buttonEventController.close();
    _analogController.close();
    connected.dispose();
    connectedCount.dispose();
  }

  void _onConfigChanged() {
    if (!_started || _disposed) return;
    _syncPollingState();
  }

  void _syncPollingState() {
    if (!InputControlConfig.instance.gamepadEnabled) {
      _stopTimer();
      _resetTransientState();
      return;
    }
    if (!_ensureLoaded()) return;
    _native ??= WindowsPadInput();
    _pointer ??= GamepadPointer(_native!, (toggle) {
      keyboardVisible.value = toggle && !keyboardVisible.value;
    });
    final mode = InputControlConfig.instance.pointerMode;
    if (_mouseMode != mode) {
      _mouseMode = mode;
      _pauseInput();
      if (connected.value) _announceMode();
    }
    _statePtr ??= calloc<_XInputState>();
    if (!_clock.isRunning) {
      _clock.start();
    }
    _pollTimer ??= Timer.periodic(
      const Duration(milliseconds: _kPollIntervalMs),
      (_) => _poll(),
    );
  }

  void _stopTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _resetTransientState() {
    _pauseInput();
    _endSession();
    _window = 0;
    _slot = -1;
    _setNoticeSafe("");
    if (connectedCount.value != 0) connectedCount.value = 0;
    if (connected.value) connected.value = false;
  }

  @visibleForTesting
  void dispatchNavForTesting(PadCommand command, int nowMs) =>
      _dispatchNavCoalesced(command, nowMs);

  void _dispatchNavCoalesced(PadCommand command, int nowMs) {
    final isDirection = command == PadCommand.up ||
        command == PadCommand.down ||
        command == PadCommand.left ||
        command == PadCommand.right ||
        command == PadCommand.scrollUp ||
        command == PadCommand.scrollDown;
    if (!isDirection) {
      onNavigate?.call(command);
      return;
    }
    final binding = SchedulerBinding.instance;
    final sinceLastMs = nowMs - _lastNavDispatchedMs;
    final sameActiveFrame =
        binding.hasScheduledFrame && sinceLastMs >= 0 && sinceLastMs < 16;
    if (sameActiveFrame) {
      // Latest-wins coalescing prevents directional command backlog within a
      // single active frame without ever reading currentFrameTimeStamp outside
      // a frame callback. Always schedule a frame so the callback fires.
      _pendingNavCommand = command;
      if (!_pendingNavScheduled) {
        _pendingNavScheduled = true;
        binding.addPostFrameCallback((_) {
          _pendingNavScheduled = false;
          final next = _pendingNavCommand;
          _pendingNavCommand = null;
          if (!_disposed && next != null && navigating.value) {
            _lastNavDispatchedMs = _clock.elapsedMilliseconds;
            onNavigate?.call(next);
          }
        });
        binding.scheduleFrame();
      }
      return;
    }
    _lastNavDispatchedMs = nowMs;
    onNavigate?.call(command);
  }

  void _poll() {
    if (_disposed) return;
    final config = InputControlConfig.instance;
    if (!config.gamepadEnabled) return;
    final getState = _xinputGetState;
    final statePtr = _statePtr;
    if (getState == null || statePtr == null) return;

    final nowMs = _clock.elapsedMilliseconds;
    if (nowMs - _lastPollMs >= 0 && nowMs - _lastPollMs < 6) {
      // Skip duplicate timer bursts fired after a frame stall.
      return;
    }
    _lastPollMs = nowMs;

    final deadzone = config.stickDeadzone;
    bool guide = false;
    int activeCount = 0;
    final currentPressed = <GamepadButton>{};

    double analogLeftX = 0;
    double analogLeftY = 0;
    double analogRightX = 0;
    double analogRightY = 0;
    bool analogPicked = false;

    var primary = -1;
    for (int slot = 0; slot < 4; slot++) {
      if (nowMs < _retryAt[slot]) continue;
      final result = getState(slot, statePtr);
      if (result != _kErrorSuccess) {
        _retryAt[slot] = nowMs + 750;
        continue;
      }
      activeCount++;
      // Do not combine a drag and movement from different controllers.
      if (primary >= 0 && (_mouseMode || _bigScreen)) continue;
      if (primary < 0) primary = slot;

      final pad = statePtr.ref.gamepad;
      final buttons = pad.wButtons;
      if (_supportsGuide && (buttons & 0x0400) != 0) guide = true;

      if ((buttons & _kBtnDpadUp) != 0) {
        currentPressed.add(GamepadButton.dpadUp);
      }
      if ((buttons & _kBtnDpadDown) != 0) {
        currentPressed.add(GamepadButton.dpadDown);
      }
      if ((buttons & _kBtnDpadLeft) != 0) {
        currentPressed.add(GamepadButton.dpadLeft);
      }
      if ((buttons & _kBtnDpadRight) != 0) {
        currentPressed.add(GamepadButton.dpadRight);
      }
      if ((buttons & _kBtnStart) != 0) {
        currentPressed.add(GamepadButton.start);
      }
      if ((buttons & _kBtnBack) != 0) {
        currentPressed.add(GamepadButton.back);
      }
      if ((buttons & _kBtnLeftThumb) != 0) {
        currentPressed.add(GamepadButton.lStickClick);
      }
      if ((buttons & _kBtnRightThumb) != 0) {
        currentPressed.add(GamepadButton.rStickClick);
      }
      if ((buttons & _kBtnLeftShoulder) != 0) {
        currentPressed.add(GamepadButton.lb);
      }
      if ((buttons & _kBtnRightShoulder) != 0) {
        currentPressed.add(GamepadButton.rb);
      }
      if ((buttons & _kBtnA) != 0) {
        currentPressed.add(GamepadButton.a);
      }
      if ((buttons & _kBtnB) != 0) {
        currentPressed.add(GamepadButton.b);
      }
      if ((buttons & _kBtnX) != 0) {
        currentPressed.add(GamepadButton.x);
      }
      if ((buttons & _kBtnY) != 0) {
        currentPressed.add(GamepadButton.y);
      }

      if (pad.bLeftTrigger > _kTriggerThreshold) {
        currentPressed.add(GamepadButton.lt);
      }
      if (pad.bRightTrigger > _kTriggerThreshold) {
        currentPressed.add(GamepadButton.rt);
      }

      final lx = _normalizeAxis(pad.sThumbLX, deadzone);
      final ly = _normalizeAxis(pad.sThumbLY, deadzone);
      final rx = _normalizeAxis(pad.sThumbRX, deadzone);
      final ry = _normalizeAxis(pad.sThumbRY, deadzone);

      if (ly > 0) currentPressed.add(GamepadButton.lStickUp);
      if (ly < 0) currentPressed.add(GamepadButton.lStickDown);
      if (lx < 0) currentPressed.add(GamepadButton.lStickLeft);
      if (lx > 0) currentPressed.add(GamepadButton.lStickRight);
      if (ry > 0) currentPressed.add(GamepadButton.rStickUp);
      if (ry < 0) currentPressed.add(GamepadButton.rStickDown);

      if (!analogPicked && (lx != 0 || ly != 0 || rx != 0 || ry != 0)) {
        analogLeftX = lx;
        analogLeftY = ly;
        analogRightX = rx;
        analogRightY = ry;
        analogPicked = true;
      }
    }

    if (handleOverlayInput(
        guide: guide,
        activeCount: activeCount,
        primary: primary,
        window: activeCount > 0 ? _native!.foreground() : 0,
        analogPicked: analogPicked,
        analogLeftX: analogLeftX,
        analogLeftY: analogLeftY,
        analogRightX: analogRightX,
        analogRightY: analogRightY,
        currentPressed: currentPressed,
        nowMs: nowMs)) {
      return;
    }
    if (!isCapturing) {
      final command = _navigation.update(currentPressed, nowMs,
          reader: _reader,
          navigating: navigating.value,
          x: analogLeftX,
          y: analogLeftY,
          scroll: analogRightY,
          delay: config.repeatDelayMs,
          interval: config.repeatIntervalMs);
      if (handleNavigationCommand(command)) return;
      if (command == PadCommand.togglePointer) {
        handlePointerToggle();
        return;
      }
      if (navigating.value) {
        if (command == PadCommand.keyboard) {
          keyboardVisible.value = !keyboardVisible.value;
        } else if (command == PadCommand.back) {
          if (keyboardVisible.value) {
            keyboardVisible.value = false;
          } else if (_reader &&
              console.value &&
              readerMenuOpen.value &&
              onReaderBack?.call() == true) {
            _readerMenuOpen = readerMenuOpen.value;
            return;
          } else if (PadRouteTracker.instance.handlePadBack()) {
            return;
          } else {
            _native?.key(0x1B);
          }
        } else if (command != null) {
          _dispatchNavCoalesced(command, nowMs);
        }
        return;
      }
      currentPressed.remove(GamepadButton.lStickClick);
    }
    if (shouldUsePointer) {
      _pointer!.update(currentPressed, nowMs,
          x: analogLeftX,
          y: analogLeftY,
          scrollX: analogRightX,
          scrollY: analogRightY,
          speed: config.pointerSpeed,
          wheelSpeed: config.stickScrollSpeed,
          dpi: _native!.dpi,
          keyboardOpen: keyboardVisible.value,
          delay: config.repeatDelayMs,
          interval: config.repeatIntervalMs);
      return;
    }
    final delayMs = config.repeatDelayMs;
    final intervalMs = config.repeatIntervalMs;

    for (final button in currentPressed) {
      if (!_previousPressed.contains(button)) {
        _nextRepeatAtMs[button] = nowMs + delayMs;
        final capture = captureCallback;
        if (capture != null) {
          capture(button);
        } else {
          if (!_buttonController.isClosed) {
            _buttonController.add(button);
          }
          if (!_buttonEventController.isClosed) {
            _buttonEventController.add(GamepadButtonEvent(button));
          }
        }
      } else if (captureCallback == null) {
        final nextAt = _nextRepeatAtMs[button];
        if (nextAt != null && nowMs >= nextAt) {
          _nextRepeatAtMs[button] = nowMs + intervalMs;
          if (!_buttonController.isClosed) {
            _buttonController.add(button);
          }
          if (!_buttonEventController.isClosed) {
            _buttonEventController.add(
              GamepadButtonEvent(button, isRepeat: true),
            );
          }
        }
      }
    }

    _nextRepeatAtMs
        .removeWhere((button, _) => !currentPressed.contains(button));
    _previousPressed = currentPressed;

    if (captureCallback == null && !_analogController.isClosed) {
      if (analogPicked) {
        _lastAnalogWasNonZero = true;
        _analogController.add(
          GamepadAnalogEvent(
            leftX: analogLeftX,
            leftY: analogLeftY,
            rightX: analogRightX,
            rightY: analogRightY,
          ),
        );
      } else if (_lastAnalogWasNonZero) {
        _lastAnalogWasNonZero = false;
        _analogController.add(
          const GamepadAnalogEvent(leftX: 0, leftY: 0, rightX: 0, rightY: 0),
        );
      }
    }
  }

  @visibleForTesting
  bool get shouldUsePointer =>
      !isCapturing &&
      ((console.value && _reader)
          ? (readerPointerOverride.value &&
              !readerMenuOpen.value &&
              !readerErrorFocus.value)
          : _mouseMode);

  @visibleForTesting
  void handlePointerToggle() {
    if (console.value && _reader) {
      readerPointerOverride.value = !readerPointerOverride.value;
      _pauseInput();
      showNotice(
        readerPointerOverride.value
            ? '阅读器光标拖拽模式 · 左摇杆移动 · A/RT 拖拽 · LT+右摇杆缩放 · 单击左摇杆返回'
            : '手柄阅读模式 · 右摇杆缩放 · 左摇杆缩放后可平移 · 单击左摇杆切光标',
      );
    } else {
      InputControlConfig.instance.pointerMode = !_mouseMode;
    }
  }

  @visibleForTesting
  void emitAnalogForTesting(GamepadAnalogEvent event) {
    if (!_analogController.isClosed) {
      _analogController.add(event);
    }
  }

  @visibleForTesting
  void emitButtonEventForTesting(GamepadButtonEvent event) {
    if (!_buttonEventController.isClosed) {
      _buttonEventController.add(event);
    }
  }

  @visibleForTesting
  bool handleNavigationCommand(PadCommand? command) {
    if (command == PadCommand.toggleNavigation) {
      if (console.value) {
        chooseConsole(false);
      } else if (connected.value) {
        chooseConsole(true, animate: false);
        if (!Platform.environment.containsKey('FLUTTER_TEST')) {
          showNotice('已进入手柄界面 · 双击左摇杆切回 PC 模式');
        }
      }
      return true;
    }
    return false;
  }

  /// Consume connection, modal and wheel input before sending mouse or focus events.
  @visibleForTesting
  bool handleOverlayInput(
      {bool guide = false,
      required int activeCount,
      required int primary,
      required int window,
      required bool analogPicked,
      required double analogLeftX,
      required double analogLeftY,
      double analogRightX = 0,
      double analogRightY = 0,
      required Set<GamepadButton> currentPressed,
      required int nowMs}) {
    if (connectedCount.value != activeCount) {
      connectedCount.value = activeCount;
    }
    final isConnected = activeCount > 0;
    if (connected.value != isConnected) {
      if (isConnected) {
        _offerPending = true;
      } else {
        _endSession();
      }
      connected.value = isConnected;
    }

    if (_reader != _readers.isNotEmpty ||
        _capturing != isCapturing ||
        _readerMenuOpen != readerMenuOpen.value ||
        _readerErrorFocus != readerErrorFocus.value) {
      _reader = _readers.isNotEmpty;
      if (!_reader) {
        readerPointerOverride.value = false;
        readerMenuOpen.value = false;
        readerErrorFocus.value = false;
      }
      _readerMenuOpen = readerMenuOpen.value;
      _readerErrorFocus = readerErrorFocus.value;
      _capturing = isCapturing;
      _pauseInput();
      _setNoticeSafe('');
    }
    if (window != _window || primary != _slot) {
      _pauseInput();
      if (window != 0 && primary != _slot && !_offerPending && !console.value) {
        _announceMode();
      }
      _window = window;
      _slot = primary;
    }
    if (window == 0 || entering.value) return true;
    if (guide || currentPressed.isNotEmpty ||
        analogLeftX.abs() > .18 || analogLeftY.abs() > .18 ||
        analogRightX.abs() > .18 || analogRightY.abs() > .18) {
      inputMode.value = AppInputMode.gamepad;
    }
    if (_offerPending && !isCapturing && invitation.value == null) {
      if (InputControlConfig.instance.autoConsoleOnConnect) {
        // Hot-switch is intentionally instant and non-blocking so reconnect
        // never triggers the full-screen splash overlay or locks input.
        chooseConsole(true, animate: false);
        if (!Platform.environment.containsKey('FLUTTER_TEST')) {
          showNotice('已连接手柄，自动切换至手柄界面');
        }
      } else if (!_reader) {
        _setNoticeSafe('');
        invitation.value = true;
      }
    }
    if (_waitForNeutral) {
      if (currentPressed.isEmpty && !analogPicked && !guide) {
        _waitForNeutral = false;
      }
      return true;
    }
    if (invitation.value != null) {
      _answer(_navigation.update(currentPressed, nowMs,
          reader: false, navigating: true, x: analogLeftX, y: analogLeftY));
      return true;
    }
    final modal = modalCommands.value;
    if (modal != null && !isCapturing) {
      final command = _navigation.update(currentPressed, nowMs, reader: false,
          navigating: true, x: analogLeftX, y: analogLeftY, scroll: analogRightY);
      if (keyboardVisible.value) {
        navigating.value = true;
        if (command == PadCommand.back || command == PadCommand.keyboard) {
          keyboardVisible.value = false;
        } else if (command != null) {
          onNavigate?.call(command);
        }
      } else if (command != null) {
        modal(command);
      }
      return true;
    }
    final readerNav = _reader &&
        console.value &&
        (readerMenuOpen.value || readerErrorFocus.value);
    navigating.value = (_bigScreen && !_reader && !isCapturing) ||
        (readerNav && !isCapturing);
    if (previewLocked.value && !isCapturing && !keyboardVisible.value) {
      final prev = _previewPrevButtons;
      _previewPrevButtons = {...currentPressed};
      bool edge(GamepadButton b) =>
          currentPressed.contains(b) && !prev.contains(b);

      if (edge(GamepadButton.b)) {
        _navigation.reset();
        for (final h in previewCloseHandlers.reversed.toList()) {
          h();
        }
        if (!previewLocked.value) _waitForNeutral = true;
        return true;
      }
      if (edge(GamepadButton.a)) {
        _navigation.reset();
        for (final h in previewReadHandlers.reversed.toList()) {
          h();
        }
        if (!previewLocked.value) _waitForNeutral = true;
        return true;
      }
      if (edge(GamepadButton.x)) {
        _navigation.reset();
        for (final h in previewDetailHandlers.reversed.toList()) {
          h();
        }
        if (!previewLocked.value) _waitForNeutral = true;
        return true;
      }

      final lb = edge(GamepadButton.lb);
      final rb = edge(GamepadButton.rb);
      if (lb != rb) {
        final delta = lb ? -1 : 1;
        previewPageSteps.reversed.any((s) => s(delta));
        return true;
      }

      int rsDir = 0;
      if (analogRightX.abs() >= 0.55 || analogRightY.abs() >= 0.55) {
        if (analogRightX.abs() >= analogRightY.abs()) {
          rsDir = analogRightX > 0 ? 1 : -1;
        } else {
          rsDir = analogRightY > 0 ? -1 : 1;
        }
      }
      if (rsDir == 0) {
        _previewStepDir = 0;
        _previewNextStepMs = 0;
      } else if (rsDir != _previewStepDir || nowMs >= _previewNextStepMs) {
        _previewStepDir = rsDir;
        _previewNextStepMs = nowMs + 280;
        previewPageSteps.reversed.any((s) => s(rsDir));
      }
      return true;
    } else if (_previewPrevButtons.isNotEmpty || _previewStepDir != 0) {
      _previewPrevButtons = <GamepadButton>{};
      _previewStepDir = 0;
      _previewNextStepMs = 0;
    }
    final prevButtons = _prevOverlayButtons;
    final prevGuide = _prevGuide;
    _prevOverlayButtons = {...currentPressed};
    _prevGuide = guide;
    bool risingEdge(GamepadButton b) =>
        currentPressed.contains(b) && !prevButtons.contains(b);
    final guideEdge = guide && !prevGuide;

    if (console.value && _reader && !isCapturing && !keyboardVisible.value) {
      if (guideEdge) {
        _navigation.reset();
        _waitForNeutral = true;
        readerMenus.reversed.any((toggle) => toggle());
        return true;
      }
      if (readerMenuOpen.value && onReaderTabStep != null) {
        final lbHeld = currentPressed.contains(GamepadButton.lb);
        final rbHeld = currentPressed.contains(GamepadButton.rb);
        if (lbHeld || rbHeld) {
          final lb = risingEdge(GamepadButton.lb);
          final rb = risingEdge(GamepadButton.rb);
          if ((lb || rb) && lb != rb && onReaderTabStep!(lb ? -1 : 1)) {
            _navigation.reset();
          }
          // Absorb held LB/RB frames so they do not leak into PadNavigation scroll.
          return true;
        }
      }
      return false;
    }
    if (console.value && navigating.value && !keyboardVisible.value && !_reader) {
      if (!_wheel.tracking && guideEdge) {
        _navigation.reset();
        if (!detailMenus.reversed.any((open) => open()) &&
            wheelAvailable?.call() == true) {
          onConsoleMenu?.call();
        }
        return true;
      }
      if (!_wheel.tracking && risingEdge(GamepadButton.back)) {
        _navigation.reset();
        onViewAction?.call();
        return true;
      }
      final lt = currentPressed.contains(GamepadButton.lt);
      final rt = currentPressed.contains(GamepadButton.rt);
      final lbHeld = currentPressed.contains(GamepadButton.lb);
      final rbHeld = currentPressed.contains(GamepadButton.rb);
      final lb = risingEdge(GamepadButton.lb);
      final rb = risingEdge(GamepadButton.rb);
      if (!_wheel.tracking && !lt && !rt && !lbHeld && !rbHeld) return false;
      final available = wheelAvailable?.call() == true;
      if (_wheel.tracking || ((lt || rt) && available)) {
        if (!_wheel.tracking) {
          wheelRight = rt && !lt;
          wheelItems = InputControlConfig.instance.wheel(wheelRight);
        }
        final held = wheelRight ? rt : lt;
        final cancel = currentPressed.contains(GamepadButton.b) || !available;
        final choice = _wheel.sample(nowMs,
            held: held,
            x: analogLeftX,
            y: analogLeftY,
            count: wheelItems.length,
            cancel: cancel);
        wheelSector.value = _wheel.sector;
        if (cancel || !held) {
          _navigation.reset();
          _waitForNeutral = true;
          if (choice != null) onWheel?.call(wheelItems[choice]);
        }
        return true;
      }
      if (lbHeld || rbHeld) {
        final hasDetailSteps = detailPageSteps.isNotEmpty;
        if ((lb || rb) && lb != rb) {
          final delta = lb ? -1 : 1;
          // Prioritize active subpage/preview step handlers (e.g. console detail
          // inline preview) over global tab switching, mirroring detailMenus.
          if (hasDetailSteps &&
              detailPageSteps.reversed.any((step) => step(delta))) {
            _navigation.reset();
            return true;
          }
          if (available) {
            _navigation.reset();
            onTabStep?.call(delta);
            return true;
          }
        }
        // Absorb held LB/RB frames when handled by subpage preview or tab bar
        // so PadNavigation never turns a normal shoulder press into page scroll.
        if (available || hasDetailSteps) {
          return true;
        }
      }
    }
    return false;
  }

  static double _normalizeAxis(int raw, double deadzone) {
    final normalized =
        (raw < 0 ? raw / 32768.0 : raw / 32767.0).clamp(-1.0, 1.0);
    final absVal = normalized.abs();
    if (absVal <= deadzone) return 0.0;
    final rescaled = ((absVal - deadzone) / (1.0 - deadzone)).clamp(0.0, 1.0);
    return normalized < 0 ? -rescaled : rescaled;
  }
}
