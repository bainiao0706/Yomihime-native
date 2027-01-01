import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

enum AppInputMode { pointer, keyboard, gamepad }

final inputMode = ValueNotifier(AppInputMode.pointer);

class InteractionTheme extends ThemeExtension<InteractionTheme> {
  const InteractionTheme(
      {this.enableBlur = false,
      this.enableLiquidGlass = false,
      this.reduceMotion = false});
  final bool enableBlur, enableLiquidGlass, reduceMotion;
  static InteractionTheme of(BuildContext c) =>
      Theme.of(c).extension<InteractionTheme>() ?? const InteractionTheme();
  static bool reduced(BuildContext c) =>
      of(c).reduceMotion || MediaQuery.disableAnimationsOf(c);
  static Duration duration(BuildContext c) =>
      Duration(milliseconds: reduced(c) ? 140 : 240);
  @override
  InteractionTheme copyWith(
          {bool? enableBlur, bool? enableLiquidGlass, bool? reduceMotion}) =>
      InteractionTheme(
          enableBlur: enableBlur ?? this.enableBlur,
          enableLiquidGlass: enableLiquidGlass ?? this.enableLiquidGlass,
          reduceMotion: reduceMotion ?? this.reduceMotion);
  @override
  InteractionTheme lerp(InteractionTheme? other, double t) =>
      t < .5 ? this : other ?? this;
}

class InputTracker extends StatefulWidget {
  const InputTracker({super.key, required this.child});
  final Widget child;
  @override
  State<InputTracker> createState() => _InputTrackerState();
}

class _InputTrackerState extends State<InputTracker> {
  Offset? origin;
  bool keyEvent(KeyEvent e) {
    if (e is! KeyUpEvent &&
        !e.synthesized &&
        {
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.space,
          LogicalKeyboardKey.tab
        }.contains(e.logicalKey)) {
      origin = null;
      inputMode.value = AppInputMode.keyboard;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(keyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(keyEvent);
    super.dispose();
  }

  void pointer(PointerEvent e) {
    origin = e.position;
    inputMode.value = AppInputMode.pointer;
  }

  void move(PointerEvent e) {
    origin ??= e.position - e.delta;
    if ((e.position - origin!).distanceSquared >= 9) pointer(e);
  }

  @override
  Widget build(BuildContext context) => Listener(
      onPointerDown: pointer,
      onPointerSignal: pointer,
      onPointerHover: move,
      onPointerMove: move,
      child: widget.child);
}

class PadFade extends StatelessWidget {
  const PadFade({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: inputMode,
      child: child,
      builder: (context, mode, child) => AnimatedOpacity(
          opacity: mode == AppInputMode.gamepad ? 1 : 0,
          duration: InteractionTheme.duration(context),
          curve: Curves.easeOutCubic,
          child: child));
}
