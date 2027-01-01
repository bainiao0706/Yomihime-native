import 'package:material_ui/material_ui.dart';

import 'input_mode.dart';

/// Unified motion tokens combining Apple-inspired spring damping with
/// Material 3 container transform rhythm, anchored to the Bangumi rating card
/// open/close feel.
class AppMotion {
  AppMotion._();

  /// Press-down / micro state feedback.
  static Duration micro(BuildContext context) =>
      Duration(milliseconds: InteractionTheme.reduced(context) ? 60 : 105);

  /// Interruptible reverse, dismiss, chip/toggle feedback, and light notices.
  static Duration quick(BuildContext context) =>
      Duration(milliseconds: InteractionTheme.reduced(context) ? 100 : 175);

  /// Standard reveal / expand / dialog entrance (matches rating card rhythm).
  static Duration standard(BuildContext context) =>
      Duration(milliseconds: InteractionTheme.reduced(context) ? 140 : 240);

  /// Drawers, large sheets, and page transitions.
  static Duration emphasized(BuildContext context) =>
      Duration(milliseconds: InteractionTheme.reduced(context) ? 140 : 290);

  /// Apple soft damping + Material 3 emphasized deceleration.
  static const Curve morphIn = Cubic(0.18, 0.89, 0.24, 1.0);

  /// Crisp, clean exit curve with zero sluggish tail.
  static const Curve morphOut = Cubic(0.32, 0.0, 0.67, 0.0);

  /// General spring snap parameters.
  static const SpringDescription springSnap = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 35.0,
  );

  /// Console gamepad focus ring magnetic spring (~220ms settle, velocity-safe).
  static const SpringDescription focusSpring = SpringDescription(
    mass: 1.0,
    stiffness: 460.0,
    damping: 38.0,
  );

  /// Explicit settling tolerance so widget tests converge reliably.
  static const Tolerance focusTolerance = Tolerance(
    distance: 0.001,
    velocity: 0.01,
  );
}

/// Reusable in-place grow/collapse container modeled on `BangumiCard`.
/// Keeps layout heights smooth, avoids clipping flicker, and excludes focus on
/// outgoing children while reversing cleanly on mid-flight interruption.
class AppMotionReveal extends StatelessWidget {
  const AppMotionReveal({
    super.key,
    required this.expanded,
    required this.child,
    this.collapsed = const SizedBox.shrink(),
    this.alignment = Alignment.topCenter,
    this.switchAlignment = Alignment.topLeft,
  });

  final bool expanded;
  final Widget child;
  final Widget collapsed;
  final Alignment alignment;
  final Alignment switchAlignment;

  @override
  Widget build(BuildContext context) {
    final reduced = InteractionTheme.reduced(context);
    final duration = AppMotion.standard(context);
    final reverse = AppMotion.quick(context);
    return AnimatedSize(
      duration: reduced ? Duration.zero : duration,
      reverseDuration: reduced ? Duration.zero : reverse,
      curve: AppMotion.morphIn,
      alignment: alignment,
      child: AnimatedSwitcher(
        duration: duration,
        reverseDuration: reverse,
        switchInCurve: AppMotion.morphIn,
        switchOutCurve: AppMotion.morphOut,
        layoutBuilder: (current, previous) => Stack(
          alignment: switchAlignment,
          children: [
            for (final prev in previous)
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeFocus(
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: alignment,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: prev,
                      ),
                    ),
                  ),
                ),
              ),
            if (current != null) current,
          ],
        ),
        child: expanded ? child : collapsed,
      ),
    );
  }
}

/// Soft damped popover transition growing in-place from [alignment].
class AppMotionPopoverTransition extends StatelessWidget {
  const AppMotionPopoverTransition({
    super.key,
    required this.animation,
    required this.child,
    this.alignment = Alignment.topLeft,
    this.beginScale = 0.94,
    this.beginOffset = const Offset(0, -0.025),
  });

  final Animation<double> animation;
  final Widget child;
  final Alignment alignment;
  final double beginScale;
  final Offset beginOffset;

  @override
  Widget build(BuildContext context) {
    final reduced = InteractionTheme.reduced(context);
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.morphIn,
      reverseCurve: AppMotion.morphOut,
    );
    if (reduced) {
      return FadeTransition(opacity: curved, child: child);
    }
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: beginOffset,
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          alignment: alignment,
          scale: Tween<double>(
            begin: beginScale,
            end: 1.0,
          ).animate(curved),
          child: child,
        ),
      ),
    );
  }
}

/// Drawer transition combining damped slide with gentle fade.
class AppMotionDrawerTransition extends StatelessWidget {
  const AppMotionDrawerTransition({
    super.key,
    required this.animation,
    required this.child,
    this.fromLeft = false,
  });

  final Animation<double> animation;
  final Widget child;
  final bool fromLeft;

  @override
  Widget build(BuildContext context) {
    final reduced = InteractionTheme.reduced(context);
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.morphIn,
      reverseCurve: AppMotion.morphOut,
    );
    if (reduced) {
      return FadeTransition(opacity: curved, child: child);
    }
    final opacity = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.0, 0.72, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.0, 0.85, curve: Curves.easeInCubic),
    );
    return FadeTransition(
      opacity: opacity,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset(fromLeft ? -1.0 : 1.0, 0.0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// Interruptible Material 3 + Apple damped dialog route.
class AppMotionDialogRoute<T> extends RawDialogRoute<T> {
  AppMotionDialogRoute({
    required BuildContext context,
    required WidgetBuilder builder,
    bool barrierDismissible = true,
    Color? barrierColor,
    String? barrierLabel,
    bool useSafeArea = true,
    RouteSettings? settings,
    Alignment originAlignment = Alignment.center,
    double beginScale = 0.945,
    Duration? duration,
    Duration? reverseDuration,
    Offset? anchorPoint,
  }) : super(
          pageBuilder: (buildContext, animation, secondaryAnimation) {
            final dialog = Builder(builder: builder);
            return useSafeArea ? SafeArea(child: dialog) : dialog;
          },
          barrierDismissible: barrierDismissible,
          barrierLabel: barrierLabel ??
              MaterialLocalizations.of(context).modalBarrierDismissLabel,
          barrierColor: barrierColor ?? Colors.black54,
          transitionDuration: duration ?? AppMotion.standard(context),
          transitionBuilder: (ctx, animation, secondaryAnimation, child) {
            final reduced = InteractionTheme.reduced(ctx);
            final curved = CurvedAnimation(
              parent: animation,
              curve: AppMotion.morphIn,
              reverseCurve: AppMotion.morphOut,
            );
            if (reduced) {
              return FadeTransition(opacity: curved, child: child);
            }
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                alignment: originAlignment,
                scale: Tween<double>(
                  begin: beginScale,
                  end: 1.0,
                ).animate(curved),
                child: child,
              ),
            );
          },
          settings: settings,
          anchorPoint: anchorPoint,
        ) {
    _reverseDuration = reverseDuration ?? AppMotion.quick(context);
  }

  late final Duration _reverseDuration;

  @override
  Duration get reverseTransitionDuration => _reverseDuration;
}

/// Displays a modal dialog using [AppMotionDialogRoute].
Future<T?> showAppMotionDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Alignment originAlignment = Alignment.center,
  double beginScale = 0.945,
  Duration? transitionDuration,
  Duration? reverseTransitionDuration,
  Offset? anchorPoint,
}) {
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context, rootNavigator: useRootNavigator).context,
  );
  return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
    AppMotionDialogRoute<T>(
      context: context,
      builder: (ctx) => themes.wrap(builder(ctx)),
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      useSafeArea: useSafeArea,
      settings: routeSettings,
      originAlignment: originAlignment,
      beginScale: beginScale,
      duration: transitionDuration,
      reverseDuration: reverseTransitionDuration,
      anchorPoint: anchorPoint,
    ),
  );
}
