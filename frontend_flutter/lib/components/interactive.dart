import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../suwayomi/gamepad_focus.dart';
import 'input_mode.dart';
import 'motion.dart';
import '../suwayomi/xbox_gamepad_service.dart';

class AppInteractiveButton extends StatefulWidget {
  const AppInteractiveButton(
      {super.key,
      required this.child,
      required this.onPressed,
      this.focusNode,
      this.loading = false,
      this.selected = false,
      this.radius = 12,
      this.autofocus = false,
      this.onFocus});
  final Widget child;
  final VoidCallback? onPressed, onFocus;
  final FocusNode? focusNode;
  final bool loading, selected, autofocus;
  final double radius;
  @override
  State<AppInteractiveButton> createState() => _ButtonState();
}

class _ButtonState extends State<AppInteractiveButton> {
  bool hover = false, focused = false, pressed = false, spatial = false;
  Timer? release;
  bool get enabled => !widget.loading && widget.onPressed != null;
  void press(bool down) {
    release?.cancel();
    if (mounted && pressed != down) setState(() => pressed = down);
  }

  void _reveal(bool reduced, Duration duration) {
    if (!mounted || !focused) return;
    final scroll = Scrollable.maybeOf(context);
    final viewport = scroll?.context.findRenderObject();
    final target = context.findRenderObject();
    if (viewport is! RenderBox ||
        target is! RenderBox ||
        !target.hasSize ||
        !viewport.hasSize) {
      return;
    }
    final rect =
        target.localToGlobal(Offset.zero, ancestor: viewport) & target.size;
    final bounds = Offset.zero & viewport.size;
    if (bounds.contains(rect.center) &&
        rect.top >= 0 &&
        rect.bottom <= bounds.bottom &&
        rect.left >= 0 &&
        rect.right <= bounds.right) {
      return;
    }
    Scrollable.ensureVisible(context,
        duration: reduced ? Duration.zero : AppMotion.standard(context),
        curve: AppMotion.morphIn,
        alignment: .5);
  }

  void trigger() {
    if (!enabled) return;
    press(true);
    release = Timer(const Duration(milliseconds: 110), () => press(false));
    widget.onPressed?.call();
  }

  @override
  void dispose() {
    release?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final duration = InteractionTheme.duration(context);
    final reduced = InteractionTheme.reduced(context);
    return FocusableActionDetector(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        enabled: enabled,
        mouseCursor:
            enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onFocusChange: (v) {
          if (!mounted) return;
          setState(() => focused = v);
          if (v) {
            widget.onFocus?.call();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _reveal(reduced, duration);
            });
          }
        },
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent()
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            trigger();
            return null;
          })
        },
        child: MouseRegion(
            onEnter: (_) => setState(() => hover = true),
            onExit: (_) => setState(() => hover = false),
            child: Listener(
                onPointerDown: (_) => press(true),
                onPointerCancel: (_) => press(false),
                onPointerUp: (_) => press(false),
                child: ValueListenableBuilder(
                    valueListenable: inputMode,
                    child: widget.loading
                        ? const Center(
                            child: SizedBox.square(
                                dimension: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2)))
                        : widget.child,
                    builder: (context, mode, child) {
                      final active = enabled &&
                          switch (mode) {
                            AppInputMode.pointer => hover,
                            AppInputMode.keyboard => focused,
                            AppInputMode.gamepad => spatial ||
                                (focused &&
                                    (XboxGamepadService
                                                .instance.modalCommands.value !=
                                            null ||
                                        !XboxGamepadService
                                            .instance.navigating.value)),
                          };
                      final ring = active &&
                          mode != AppInputMode.pointer &&
                          (mode == AppInputMode.keyboard || !spatial);
                      final body = Semantics(
                          button: true,
                          enabled: enabled,
                          child: AnimatedScale(
                              scale: pressed && enabled && !reduced ? .972 : 1,
                              duration: pressed && !reduced
                                  ? AppMotion.micro(context)
                                  : duration,
                              curve: AppMotion.morphIn,
                              child: AnimatedContainer(
                                  duration: duration,
                                  curve: AppMotion.morphIn,
                                  foregroundDecoration: BoxDecoration(
                                      borderRadius:
                                          BorderRadius.circular(widget.radius),
                                      color: scheme.primary.withValues(
                                          alpha: active
                                              ? .085
                                              : widget.selected
                                                  ? .08
                                                  : 0),
                                      border: Border.all(
                                          width: ring ? 2 : 1,
                                          color: scheme.primary.withValues(
                                              alpha: ring
                                                  ? 1
                                                  : active
                                                      ? .34
                                                      : widget.selected
                                                          ? .25
                                                          : 0))),
                                  child: child)));
                      return enabled
                          ? PadTile(
                              onTap: trigger,
                              focusNode: widget.focusNode,
                              borderRadius: widget.radius,
                              onSpatialFocus: (v) {
                                if (mounted) setState(() => spatial = v);
                              },
                              child: body)
                          : Opacity(
                              opacity: widget.loading ? 1 : .55, child: body);
                    }))));
  }
}
