import 'package:material_ui/material_ui.dart';

import '../foundation/app.dart';
import 'suwayomi_service.dart';

enum PadRouteEvent { none, push, pop, remove, replace }

/// Tracks active Navigator routes so gamepad Back (B) stays synchronized with
/// route transition animations:
/// - Mid-forward route: immediately reverses (interrupts open animation).
/// - Mid-reverse route: absorbs duplicate B presses (prevents double-pop).
/// - Supports multiple Navigators (root + nested NaviPane) via [createObserver].
/// - Also notifies [GamepadFocus] via [stackRevision] to preserve/restore focus.
class PadRouteTracker extends NavigatorObserver {
  PadRouteTracker._();

  static final PadRouteTracker instance = PadRouteTracker._();

  final List<Route<dynamic>> _routes = <Route<dynamic>>[];
  final Set<Route<dynamic>> _reversingRoutes = <Route<dynamic>>{};
  final ValueNotifier<int> stackRevision = ValueNotifier<int>(0);
  final Stopwatch _clock = Stopwatch()..start();

  Route<dynamic>? _lastPoppedRoute;
  int _lastPopAtMs = -1000;

  PadRouteEvent lastEvent = PadRouteEvent.none;
  Route<dynamic>? lastPushedRoute;
  Route<dynamic>? lastPoppedEventRoute;
  Route<dynamic>? lastPreviousRoute;

  List<Route<dynamic>> get routes => List<Route<dynamic>>.unmodifiable(_routes);

  int get stackDepth => _routes.length;

  Route<dynamic>? get topRoute => _routes.isEmpty ? null : _routes.last;

  /// Creates an independent [NavigatorObserver] proxy bound to this tracker.
  /// Flutter asserts if the same observer instance is attached to two Navigators.
  NavigatorObserver createObserver() => _PadRouteProxyObserver(this);

  bool get isTopRouteReversing {
    if (_reversingRoutes.isNotEmpty) {
      return true;
    }
    final top = topRoute;
    if (top is TransitionRoute<dynamic>) {
      final status = top.animation?.status;
      return status == AnimationStatus.reverse;
    }
    return false;
  }

  void _bump() {
    stackRevision.value = stackRevision.value + 1;
  }

  void _handlePush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _routes.add(route);
    lastEvent = PadRouteEvent.push;
    lastPushedRoute = route;
    lastPreviousRoute = previousRoute;
    lastPoppedEventRoute = null;
    _bump();
  }

  void _handlePop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    if (route is TransitionRoute<dynamic> &&
        route.animation != null &&
        !route.animation!.isDismissed) {
      // Navigator notifies observers before calling route.didPop/controller.reverse(),
      // so animation.status may still be forward/completed at this exact instant.
      _reversingRoutes.add(route);
      route.completed.whenComplete(() {
        _reversingRoutes.remove(route);
      });
    }
    lastEvent = PadRouteEvent.pop;
    lastPoppedEventRoute = route;
    lastPreviousRoute = previousRoute;
    lastPushedRoute = null;
    _bump();
  }

  void _handleRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _reversingRoutes.remove(route);
    lastEvent = PadRouteEvent.remove;
    lastPoppedEventRoute = route;
    lastPreviousRoute = previousRoute;
    lastPushedRoute = null;
    _bump();
  }

  void _handleReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) {
      final idx = _routes.indexOf(oldRoute);
      if (idx >= 0) {
        if (newRoute != null) {
          _routes[idx] = newRoute;
        } else {
          _routes.removeAt(idx);
        }
        lastEvent = PadRouteEvent.replace;
        lastPushedRoute = newRoute;
        lastPoppedEventRoute = oldRoute;
        lastPreviousRoute = null;
        _bump();
        return;
      }
    }
    if (newRoute != null) {
      _routes.add(newRoute);
      lastEvent = PadRouteEvent.replace;
      lastPushedRoute = newRoute;
      lastPoppedEventRoute = oldRoute;
      lastPreviousRoute = null;
      _bump();
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _handlePush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _handlePop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _handleRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _handleReplace(newRoute: newRoute, oldRoute: oldRoute);
  }

  /// Synchronizes gamepad B-button back with the active Flutter route stack.
  /// Returns `true` if the press was handled or safely absorbed.
  bool handlePadBack() {
    final service = SuwayomiService.instance;
    if (service.appLockEnabled && !service.appUnlocked) {
      return true;
    }

    if (isTopRouteReversing) {
      // Absorb duplicate B presses while any popped route is still reversing.
      return true;
    }

    final nowMs = _clock.elapsedMilliseconds;
    for (final route in _routes.reversed) {
      final nav = route.navigator;
      if (nav == null || !nav.canPop() || !route.isCurrent) continue;
      if (identical(_lastPoppedRoute, route) && nowMs - _lastPopAtMs < 140) {
        return true;
      }
      _lastPoppedRoute = route;
      _lastPopAtMs = nowMs;
      nav.maybePop();
      return true;
    }

    final globalNav = App.navigatorKey.currentState;
    if (globalNav != null && globalNav.canPop()) {
      globalNav.maybePop();
      return true;
    }
    final mainNav = App.mainNavigatorKey?.currentState;
    if (mainNav != null && mainNav.canPop()) {
      mainNav.maybePop();
      return true;
    }
    return false;
  }

  @visibleForTesting
  void reset() {
    _routes.clear();
    _reversingRoutes.clear();
    _lastPoppedRoute = null;
    _lastPopAtMs = -1000;
    lastEvent = PadRouteEvent.none;
    lastPushedRoute = null;
    lastPoppedEventRoute = null;
    lastPreviousRoute = null;
    stackRevision.value = 0;
  }
}

class _PadRouteProxyObserver extends NavigatorObserver {
  _PadRouteProxyObserver(this._tracker);
  final PadRouteTracker _tracker;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _tracker._handlePush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _tracker._handlePop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _tracker._handleRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _tracker._handleReplace(newRoute: newRoute, oldRoute: oldRoute);
  }
}
